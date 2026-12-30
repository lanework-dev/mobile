import Foundation
import SwiftData

// SwiftData rows. Internal: callers only see the Sendable value types in
// `Types.swift`, so no `@Model` object ever crosses an actor boundary.
// Payloads are opaque JSON `Data` because `LaneworkProtocol` is still a stub;
// once its models exist the store can decode them without a schema change.

/// A session summary or a board card, one row per (desktop, kind, id).
@Model
final class CachedItem {
    @Attribute(.unique) var key: String
    var desktopId: String
    var kind: String
    /// Project id (the list the row belongs to).
    var scope: String
    var itemId: String
    var payload: Data
    /// When the payload was observed live; the merge rule compares this.
    var observedAt: Date

    init(
        key: String, desktopId: String, kind: String, scope: String, itemId: String, payload: Data,
        observedAt: Date
    ) {
        self.key = key
        self.desktopId = desktopId
        self.kind = kind
        self.scope = scope
        self.itemId = itemId
        self.payload = payload
        self.observedAt = observedAt
    }
}

/// One transcript event, immutable once stored (conversation, seq) within an epoch.
@Model
final class CachedEvent {
    @Attribute(.unique) var key: String
    var desktopId: String
    var conversationId: String
    var seq: Int
    var eventKind: String
    var payload: Data
    var observedAt: Date

    init(
        key: String, desktopId: String, conversationId: String, seq: Int, eventKind: String, payload: Data,
        observedAt: Date
    ) {
        self.key = key
        self.desktopId = desktopId
        self.conversationId = conversationId
        self.seq = seq
        self.eventKind = eventKind
        self.payload = payload
        self.observedAt = observedAt
    }
}

/// The per-conversation resume point: epoch and highest stored seq.
@Model
final class CachedCursor {
    @Attribute(.unique) var key: String
    var desktopId: String
    var conversationId: String
    var epoch: String
    var seq: Int
    var confirmedAt: Date

    init(key: String, desktopId: String, conversationId: String, epoch: String, seq: Int, confirmedAt: Date) {
        self.key = key
        self.desktopId = desktopId
        self.conversationId = conversationId
        self.epoch = epoch
        self.seq = seq
        self.confirmedAt = confirmedAt
    }
}

/// The last epoch seen from a desktop.
@Model
final class CachedDesktop {
    @Attribute(.unique) var desktopId: String
    var epoch: String?
    var epochObservedAt: Date

    init(desktopId: String, epoch: String?, epochObservedAt: Date) {
        self.desktopId = desktopId
        self.epoch = epoch
        self.epochObservedAt = epochObservedAt
    }
}

/// A composer draft per conversation.
@Model
final class CachedDraft {
    @Attribute(.unique) var key: String
    var desktopId: String
    var conversationId: String
    var text: String
    var updatedAt: Date

    init(key: String, desktopId: String, conversationId: String, text: String, updatedAt: Date) {
        self.key = key
        self.desktopId = desktopId
        self.conversationId = conversationId
        self.text = text
        self.updatedAt = updatedAt
    }
}

/// When a scope (a list, a transcript) was last confirmed live. This is data
/// freshness only; transport health lives in `LaneworkTransport`.
@Model
final class CachedFreshness {
    @Attribute(.unique) var key: String
    var desktopId: String
    var scope: String
    var confirmedAt: Date

    init(key: String, desktopId: String, scope: String, confirmedAt: Date) {
        self.key = key
        self.desktopId = desktopId
        self.scope = scope
        self.confirmedAt = confirmedAt
    }
}

/// A command waiting for a socket: a prompt or a stop, never a permission answer.
/// One row per (desktop, clientId); `order` keeps the queue oldest first.
@Model
final class CachedOutbox {
    @Attribute(.unique) var key: String
    var desktopId: String
    var clientId: String
    var method: String
    var payload: Data
    var order: Int
    var createdAt: Date

    init(
        key: String, desktopId: String, clientId: String, method: String, payload: Data, order: Int,
        createdAt: Date
    ) {
        self.key = key
        self.desktopId = desktopId
        self.clientId = clientId
        self.method = method
        self.payload = payload
        self.order = order
        self.createdAt = createdAt
    }
}

/// The held-send ledger of one desktop (contracts 0.15.0), as one JSON blob the transport writes and
/// reads. One row per desktop; it lives in the same store file as the outbox, so it has the same file
/// protection and is left out of backups the same way.
@Model
final class CachedHeldLedger {
    @Attribute(.unique) var desktopId: String
    var payload: Data
    var updatedAt: Date

    init(desktopId: String, payload: Data, updatedAt: Date) {
        self.desktopId = desktopId
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

enum StoreSchema {
    static let models: [any PersistentModel.Type] = [
        CachedItem.self, CachedEvent.self, CachedCursor.self, CachedDesktop.self, CachedDraft.self,
        CachedFreshness.self, CachedOutbox.self, CachedHeldLedger.self,
    ]
}
