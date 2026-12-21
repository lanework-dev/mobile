import Foundation
import LaneworkProtocol
import LaneworkStore

/// An event that was applied to a transcript, with its cursor.
public struct AppliedEvent: Sendable, Equatable {
    public let seq: Int
    public let event: TranscriptEvent

    public init(seq: Int, event: TranscriptEvent) {
        self.seq = seq
        self.event = event
    }
}

/// A transcript read back from the cache, with when it was last confirmed live.
public struct CachedTranscript: Sendable, Equatable {
    public var state: TranscriptState
    public var confirmedAt: Date?

    public init(state: TranscriptState = TranscriptState(), confirmedAt: Date? = nil) {
        self.state = state
        self.confirmedAt = confirmedAt
    }
}

/// The cached Assistant conversation binding for one desktop.
public struct CachedAssistantConversation: Codable, Sendable, Equatable {
    public let project: String
    public let conversation: String

    public init(project: String, conversation: String) {
        self.project = project
        self.conversation = conversation
    }
}

/// What the Sessions feature keeps on disk. `LaneworkStore` is the real one.
public protocol SessionsCaching: Sendable {
    func replaceSessions(desktopId: String, _ items: [SessionItem], at date: Date) async throws
    func sessions(desktopId: String) async throws -> [SessionItem]
    func sessionsConfirmed(desktopId: String) async -> Date?
    func replaceProjects(desktopId: String, _ items: [ProjectItem], at date: Date) async throws
    func projects(desktopId: String) async throws -> [ProjectItem]
    func saveAssistantConversation(
        desktopId: String, project: String, conversation: String, at date: Date
    ) async throws
    func assistantConversation(desktopId: String) async throws -> CachedAssistantConversation?
    func clearAssistantConversation(desktopId: String, at date: Date) async throws
    func storeSnapshot(desktopId: String, conversation: String, snapshot: WireSnapshot, at date: Date)
        async throws
    func appendEvents(
        desktopId: String, conversation: String, epoch: String, events: [AppliedEvent], at date: Date
    ) async throws
    func transcript(desktopId: String, conversation: String) async throws -> CachedTranscript
    /// Marks the transcript as confirmed live now, with nothing new in it.
    func confirm(desktopId: String, conversation: String, at date: Date) async throws
    func saveDraft(desktopId: String, conversation: String, text: String, at date: Date) async throws
    func draft(desktopId: String, conversation: String) async throws -> String?
}

extension LaneworkStore: SessionsCaching {
    /// Event kind of a snapshot kept as one entry at the snapshot's `seq`.
    static let snapshotKind = "snapshot"

    public func replaceSessions(desktopId: String, _ items: [SessionItem], at date: Date) async throws {
        let entries = try items.map { try CacheEntry(id: $0.conversation, encoding: $0) }
        try replaceList(.session, desktopId: desktopId, scope: "all", entries: entries, observedAt: date)
    }

    public func sessions(desktopId: String) async throws -> [SessionItem] {
        try items(.session, desktopId: desktopId, scope: "all").compactMap {
            try? $0.decode(SessionItem.self)
        }
    }

    public func sessionsConfirmed(desktopId: String) async -> Date? {
        try? lastConfirmed(desktopId: desktopId, scope: .list(.session, scope: "all"))
    }

    public func replaceProjects(desktopId: String, _ items: [ProjectItem], at date: Date) async throws {
        let entries = try items.map { try CacheEntry(id: $0.id, encoding: $0) }
        try replaceList(.project, desktopId: desktopId, scope: "all", entries: entries, observedAt: date)
    }

    public func projects(desktopId: String) async throws -> [ProjectItem] {
        try items(.project, desktopId: desktopId, scope: "all").compactMap {
            try? $0.decode(ProjectItem.self)
        }
    }

    public func saveAssistantConversation(
        desktopId: String, project: String, conversation: String, at date: Date
    ) async throws {
        let value = CachedAssistantConversation(project: project, conversation: conversation)
        let entry = try CacheEntry(id: "current", encoding: value)
        try replaceList(.assistant, desktopId: desktopId, scope: "all", entries: [entry], observedAt: date)
    }

    public func assistantConversation(desktopId: String) async throws -> CachedAssistantConversation? {
        try item(.assistant, desktopId: desktopId, id: "current")?
            .decode(CachedAssistantConversation.self)
    }

    public func clearAssistantConversation(desktopId: String, at date: Date) async throws {
        try remove(.assistant, desktopId: desktopId, id: "current", observedAt: date)
    }

    public func storeSnapshot(
        desktopId: String, conversation: String, snapshot: WireSnapshot, at date: Date
    ) async throws {
        let entry = EventEntry(
            seq: snapshot.seq, kind: Self.snapshotKind, payload: try JSONEncoder().encode(snapshot))
        try applySnapshot(
            desktopId: desktopId, conversationId: conversation,
            snapshot: StoreSnapshot(epoch: snapshot.epoch, seq: snapshot.seq, events: [entry]),
            observedAt: date)
    }

    public func appendEvents(
        desktopId: String, conversation: String, epoch: String, events: [AppliedEvent], at date: Date
    ) async throws {
        let entries = try events.map {
            EventEntry(seq: $0.seq, kind: $0.event.cacheKind, payload: try JSONEncoder().encode($0.event))
        }
        try appendEvents(
            desktopId: desktopId, conversationId: conversation, epoch: epoch, events: entries,
            observedAt: date)
    }

    public func transcript(desktopId: String, conversation: String) async throws -> CachedTranscript {
        var state = TranscriptState()
        for stored in try events(desktopId: desktopId, conversationId: conversation) {
            if stored.kind == Self.snapshotKind {
                guard let snapshot = try? JSONDecoder().decode(WireSnapshot.self, from: stored.payload)
                else { continue }
                state = TranscriptState(snapshot: snapshot)
            } else if let event = try? JSONDecoder().decode(TranscriptEvent.self, from: stored.payload) {
                state.apply(event: event)
                state.advance(to: stored.seq)
            }
        }
        let confirmed = try lastConfirmed(
            desktopId: desktopId, scope: .transcript(conversationId: conversation))
        return CachedTranscript(state: state, confirmedAt: confirmed)
    }

    public func confirm(desktopId: String, conversation: String, at date: Date) async throws {
        try markConfirmed(desktopId: desktopId, scope: .transcript(conversationId: conversation), at: date)
    }

    public func saveDraft(
        desktopId: String, conversation: String, text: String, at date: Date
    ) async throws {
        try saveDraft(desktopId: desktopId, conversationId: conversation, text: text, updatedAt: date)
    }

    public func draft(desktopId: String, conversation: String) async throws -> String? {
        try draft(desktopId: desktopId, conversationId: conversation)?.text
    }
}

extension TranscriptEvent {
    /// The `kind` the cache stores an event under.
    var cacheKind: String {
        switch self {
        case .turn: "turn"
        case .delta: "delta"
        case .state: "state"
        case .moved: "moved"
        case .unknown: "unknown"
        }
    }
}
