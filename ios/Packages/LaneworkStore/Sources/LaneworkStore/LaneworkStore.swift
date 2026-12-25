import Foundation
import SwiftData

/// Offline cache for one phone, keyed by `desktopId`.
///
/// - Cached rows stay readable offline.
/// - Every write carries `observedAt`, when the data was seen live (capture it
///   when the request is sent or the event arrives, not when it is stored). A
///   write older than the stored row is ignored, so a late or cached response
///   never overwrites newer live data.
/// - Freshness stamps say when a scope was last confirmed live. They are not
///   transport health.
/// - `wipe(desktopId:)` removes everything for a desktop; call it on unpair.
/// - On disk it lives in its own directory, protected while the phone is locked and left out of
///   backups (`StoreFiles`). Conversations untouched for 30 days are dropped at launch
///   (`StoreRetention`).
///
/// Payloads are opaque JSON `Data` for now: `LaneworkProtocol` is still a stub.
@ModelActor
public actor LaneworkStore {
    /// Builds the container. `inMemory` is for tests; otherwise `url` or the app's cache location
    /// (`Application Support/LaneworkCache`). A store that cannot be opened is rebuilt empty, and
    /// conversations past `StoreRetention.maxAge` are dropped.
    public static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        try makeContainer(inMemory: inMemory, files: url.map { StoreFiles(file: $0) }, now: Date())
    }

    static func makeContainer(inMemory: Bool, files: StoreFiles?, now: Date) throws -> ModelContainer {
        let schema = Schema(StoreSchema.models)
        if inMemory {
            return try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        }
        let container = try (files ?? StoreFiles.standard()).openContainer(schema: schema)
        let context = ModelContext(container)
        if (try? prune(context, before: StoreRetention.cutoff(now: now))) ?? 0 > 0 {
            try? context.save()
        }
        return container
    }

    // MARK: Items (sessions, board cards)

    /// Upserts rows of one list. Rows already stored with a newer `observedAt` are kept.
    @discardableResult
    public func upsert(
        _ kind: ItemKind, desktopId: String, scope: String, entries: [CacheEntry], observedAt: Date
    ) throws -> MergeResult {
        var result = MergeResult()
        for entry in entries {
            merge(kind, desktopId, scope, entry, observedAt, &result)
        }
        try modelContext.save()
        return result
    }

    /// Applies a full list snapshot: upserts its rows, drops rows missing from it
    /// that are not newer than the snapshot, and stamps the list as confirmed.
    @discardableResult
    public func replaceList(
        _ kind: ItemKind, desktopId: String, scope: String, entries: [CacheEntry], observedAt: Date
    ) throws -> MergeResult {
        var result = MergeResult()
        for entry in entries {
            merge(kind, desktopId, scope, entry, observedAt, &result)
        }
        let present = Set(entries.map(\.id))
        for row in try rows(kind, desktopId, scope) where !present.contains(row.itemId) {
            if row.observedAt <= observedAt {
                modelContext.delete(row)
                result.applied += 1
            } else {
                result.ignored += 1
            }
        }
        stamp(desktopId, .list(kind, scope: scope), observedAt)
        try modelContext.save()
        return result
    }

    /// Removes one row if it is not newer than `observedAt` (for example a `gone` answer).
    public func remove(_ kind: ItemKind, desktopId: String, id: String, observedAt: Date) throws {
        let key = Self.itemKey(desktopId, kind, id)
        let row = try fetchOne(CachedItem.self, #Predicate { $0.key == key })
        if let row, row.observedAt <= observedAt {
            modelContext.delete(row)
            try modelContext.save()
        }
    }

    public func items(_ kind: ItemKind, desktopId: String, scope: String) throws -> [StoredRecord] {
        try rows(kind, desktopId, scope).map(Self.record).sorted { $0.id < $1.id }
    }

    public func item(_ kind: ItemKind, desktopId: String, id: String) throws -> StoredRecord? {
        let key = Self.itemKey(desktopId, kind, id)
        return try fetchOne(CachedItem.self, #Predicate { $0.key == key }).map(Self.record)
    }

    // MARK: Epoch and cursors

    /// Records the desktop epoch from a snapshot or hello. A new epoch means the
    /// desktop restarted: seq restarted at 1, so cursors and cached events are
    /// dropped and the caller must take a snapshot. Items stay readable.
    @discardableResult
    public func observeEpoch(desktopId: String, epoch: String, observedAt: Date) throws -> EpochChange {
        let change: EpochChange
        if let state = try fetchOne(CachedDesktop.self, #Predicate { $0.desktopId == desktopId }) {
            if observedAt < state.epochObservedAt {
                return .ignoredStale
            }
            if let previous = state.epoch, previous != epoch {
                try dropTranscripts(desktopId: desktopId)
                change = .changed(previous: previous)
            } else {
                change = state.epoch == nil ? .first : .unchanged
            }
            state.epoch = epoch
            state.epochObservedAt = observedAt
        } else {
            modelContext.insert(
                CachedDesktop(desktopId: desktopId, epoch: epoch, epochObservedAt: observedAt))
            change = .first
        }
        try modelContext.save()
        return change
    }

    public func epoch(desktopId: String) throws -> String? {
        try fetchOne(CachedDesktop.self, #Predicate { $0.desktopId == desktopId })?.epoch
    }

    public func cursor(desktopId: String, conversationId: String) throws -> Cursor? {
        let key = Self.cursorKey(desktopId, conversationId)
        return try fetchOne(CachedCursor.self, #Predicate { $0.key == key }).map {
            Cursor(epoch: $0.epoch, seq: $0.seq, confirmedAt: $0.confirmedAt)
        }
    }

    // MARK: Transcripts

    /// Replaces a conversation's events with a snapshot taken at `seq` in `epoch`.
    /// Ignored when the stored cursor is newer (same epoch with a higher seq, or confirmed later).
    @discardableResult
    public func applySnapshot(
        desktopId: String, conversationId: String, snapshot: TranscriptSnapshot, observedAt: Date
    ) throws -> Bool {
        let (epoch, seq, events) = (snapshot.epoch, snapshot.seq, snapshot.events)
        try observeEpoch(desktopId: desktopId, epoch: epoch, observedAt: observedAt)
        if let current = try cursor(desktopId: desktopId, conversationId: conversationId) {
            let olderSeq = current.epoch == epoch && current.seq > seq
            if olderSeq || observedAt < current.confirmedAt { return false }
        }
        try dropEvents(desktopId: desktopId, conversationId: conversationId)
        for event in events {
            insertEvent(desktopId, conversationId, event, observedAt)
        }
        setCursor(desktopId, conversationId, epoch: epoch, seq: seq, confirmedAt: observedAt)
        stamp(desktopId, .transcript(conversationId: conversationId), observedAt)
        try modelContext.save()
        return true
    }

    /// Appends live or replayed events. Events at or below the cursor are duplicates and skipped.
    /// An epoch different from the stored cursor's resets that conversation first.
    @discardableResult
    public func appendEvents(
        desktopId: String, conversationId: String, epoch: String, events: [EventEntry], observedAt: Date
    ) throws -> MergeResult {
        var result = MergeResult()
        let change = try observeEpoch(desktopId: desktopId, epoch: epoch, observedAt: observedAt)
        if change == .ignoredStale {
            result.ignored = events.count
            return result
        }
        var current = try cursor(desktopId: desktopId, conversationId: conversationId)
        if let held = current, held.epoch != epoch {
            try dropEvents(desktopId: desktopId, conversationId: conversationId)
            current = nil
        }
        var top = current?.seq ?? 0
        for event in events.sorted(by: { $0.seq < $1.seq }) {
            if event.seq <= top {
                result.ignored += 1
                continue
            }
            insertEvent(desktopId, conversationId, event, observedAt)
            top = event.seq
            result.applied += 1
        }
        if result.applied > 0 || current == nil {
            setCursor(
                desktopId, conversationId, epoch: epoch, seq: top,
                confirmedAt: max(observedAt, current?.confirmedAt ?? observedAt))
        }
        stamp(desktopId, .transcript(conversationId: conversationId), observedAt)
        try modelContext.save()
        return result
    }

    public func events(desktopId: String, conversationId: String) throws -> [StoredEvent] {
        let descriptor = FetchDescriptor<CachedEvent>(
            predicate: #Predicate { $0.desktopId == desktopId && $0.conversationId == conversationId },
            sortBy: [SortDescriptor(\.seq)])
        return try modelContext.fetch(descriptor).map {
            StoredEvent(seq: $0.seq, kind: $0.eventKind, payload: $0.payload)
        }
    }

    // MARK: Freshness

    /// Marks a scope as confirmed live at `date`. Never moves a stamp backwards.
    public func markConfirmed(desktopId: String, scope: FreshnessScope, at date: Date) throws {
        stamp(desktopId, scope, date)
        try modelContext.save()
    }

    /// When the scope was last confirmed live, or nil if never.
    public func lastConfirmed(desktopId: String, scope: FreshnessScope) throws -> Date? {
        let key = Self.freshnessKey(desktopId, scope)
        return try fetchOne(CachedFreshness.self, #Predicate { $0.key == key })?.confirmedAt
    }

    // MARK: Drafts

    /// Saves a draft; an older write never replaces a newer one. Empty text clears it.
    public func saveDraft(desktopId: String, conversationId: String, text: String, updatedAt: Date) throws {
        let key = Self.cursorKey(desktopId, conversationId)
        let existing = try fetchOne(CachedDraft.self, #Predicate { $0.key == key })
        if let existing, existing.updatedAt > updatedAt { return }
        if text.isEmpty {
            if let existing { modelContext.delete(existing) }
        } else if let existing {
            existing.text = text
            existing.updatedAt = updatedAt
        } else {
            modelContext.insert(
                CachedDraft(
                    key: key, desktopId: desktopId, conversationId: conversationId, text: text,
                    updatedAt: updatedAt))
        }
        try modelContext.save()
    }

    public func draft(desktopId: String, conversationId: String) throws -> Draft? {
        let key = Self.cursorKey(desktopId, conversationId)
        return try fetchOne(CachedDraft.self, #Predicate { $0.key == key }).map {
            Draft(text: $0.text, updatedAt: $0.updatedAt)
        }
    }

    // MARK: Wipe

    /// Deletes everything stored for a desktop: items, events, cursors, epoch, drafts, stamps, outbox and
    /// held sends.
    /// Call it on unpair. Then folds the write-ahead log and rewrites the file, so the deleted rows
    /// do not linger in free pages or WAL frames.
    public func wipe(desktopId: String) throws {
        try modelContext.delete(model: CachedItem.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedEvent.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedCursor.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedDesktop.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedDraft.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedFreshness.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedOutbox.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(
            model: CachedHeldLedger.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.save()
        if let configuration = modelContainer.configurations.first, !configuration.isStoredInMemoryOnly {
            StoreFiles.compact(configuration.url)
        }
    }
}

extension LaneworkStore {
    // swiftlint:disable:next function_parameter_count
    fileprivate func merge(
        _ kind: ItemKind, _ desktopId: String, _ scope: String, _ entry: CacheEntry, _ observedAt: Date,
        _ result: inout MergeResult
    ) {
        let key = Self.itemKey(desktopId, kind, entry.id)
        let existing = try? fetchOne(CachedItem.self, #Predicate { $0.key == key })
        if let existing {
            guard observedAt >= existing.observedAt else {
                result.ignored += 1
                return
            }
            existing.scope = scope
            existing.payload = entry.payload
            existing.observedAt = observedAt
        } else {
            modelContext.insert(
                CachedItem(
                    key: key, desktopId: desktopId, kind: kind.rawValue, scope: scope, itemId: entry.id,
                    payload: entry.payload, observedAt: observedAt))
        }
        result.applied += 1
    }

    fileprivate func rows(_ kind: ItemKind, _ desktopId: String, _ scope: String) throws -> [CachedItem] {
        let raw = kind.rawValue
        return try modelContext.fetch(
            FetchDescriptor<CachedItem>(
                predicate: #Predicate { $0.desktopId == desktopId && $0.kind == raw && $0.scope == scope }))
    }

    func fetchOne<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>) throws -> T? {
        var descriptor = FetchDescriptor<T>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    fileprivate func insertEvent(
        _ desktopId: String, _ conversationId: String, _ event: EventEntry, _ observedAt: Date
    ) {
        modelContext.insert(
            CachedEvent(
                key: "\(Self.cursorKey(desktopId, conversationId))\u{1F}\(event.seq)", desktopId: desktopId,
                conversationId: conversationId, seq: event.seq, eventKind: event.kind, payload: event.payload,
                observedAt: observedAt))
    }

    fileprivate func setCursor(
        _ desktopId: String, _ conversationId: String, epoch: String, seq: Int, confirmedAt: Date
    ) {
        let key = Self.cursorKey(desktopId, conversationId)
        if let row = try? fetchOne(CachedCursor.self, #Predicate { $0.key == key }) {
            row.epoch = epoch
            row.seq = seq
            row.confirmedAt = confirmedAt
        } else {
            modelContext.insert(
                CachedCursor(
                    key: key, desktopId: desktopId, conversationId: conversationId, epoch: epoch, seq: seq,
                    confirmedAt: confirmedAt))
        }
    }

    fileprivate func stamp(_ desktopId: String, _ scope: FreshnessScope, _ date: Date) {
        let key = Self.freshnessKey(desktopId, scope)
        if let row = try? fetchOne(CachedFreshness.self, #Predicate { $0.key == key }) {
            row.confirmedAt = max(row.confirmedAt, date)
        } else {
            modelContext.insert(
                CachedFreshness(key: key, desktopId: desktopId, scope: scope.rawValue, confirmedAt: date))
        }
    }

    fileprivate func dropEvents(desktopId: String, conversationId: String) throws {
        try modelContext.delete(
            model: CachedEvent.self,
            where: #Predicate { $0.desktopId == desktopId && $0.conversationId == conversationId })
    }

    fileprivate func dropTranscripts(desktopId: String) throws {
        try modelContext.delete(model: CachedEvent.self, where: #Predicate { $0.desktopId == desktopId })
        try modelContext.delete(model: CachedCursor.self, where: #Predicate { $0.desktopId == desktopId })
    }

    fileprivate static func record(_ row: CachedItem) -> StoredRecord {
        StoredRecord(id: row.itemId, scope: row.scope, payload: row.payload, observedAt: row.observedAt)
    }

    fileprivate static func itemKey(_ desktopId: String, _ kind: ItemKind, _ id: String) -> String {
        [desktopId, kind.rawValue, id].joined(separator: "\u{1F}")
    }

    static func cursorKey(_ desktopId: String, _ conversationId: String) -> String {
        [desktopId, conversationId].joined(separator: "\u{1F}")
    }

    fileprivate static func freshnessKey(_ desktopId: String, _ scope: FreshnessScope) -> String {
        [desktopId, scope.rawValue].joined(separator: "\u{1F}")
    }
}
