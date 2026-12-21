import Foundation

/// What an item row holds.
public enum ItemKind: String, Sendable, CaseIterable {
    case session
    case card
    /// A project of the desktop, kept for its name while offline.
    case project
    /// The resolved Assistant conversation binding for a desktop.
    case assistant
}

/// A payload to cache: an id plus the JSON body as the desktop sent it.
public struct CacheEntry: Sendable, Equatable {
    public let id: String
    public let payload: Data

    public init(id: String, payload: Data) {
        self.id = id
        self.payload = payload
    }

    public init(id: String, encoding value: some Encodable) throws {
        self.init(id: id, payload: try JSONEncoder().encode(value))
    }
}

/// A cached item as read back.
public struct StoredRecord: Sendable, Equatable {
    public let id: String
    public let scope: String
    public let payload: Data
    /// When this payload was observed live.
    public let observedAt: Date

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: payload)
    }
}

/// One transcript event to store.
public struct EventEntry: Sendable, Equatable {
    public let seq: Int
    public let kind: String
    public let payload: Data

    public init(seq: Int, kind: String, payload: Data) {
        self.seq = seq
        self.kind = kind
        self.payload = payload
    }
}

/// A transcript event as read back.
public struct StoredEvent: Sendable, Equatable {
    public let seq: Int
    public let kind: String
    public let payload: Data
}

/// The resume point of a conversation. Use `seq` as `subscribe(after:)`.
public struct Cursor: Sendable, Equatable {
    public let epoch: String
    public let seq: Int
    public let confirmedAt: Date
}

/// What a desktop epoch observation did.
public enum EpochChange: Sendable, Equatable {
    /// First epoch seen for this desktop.
    case first
    case unchanged
    /// The desktop restarted: its cursors and cached events were dropped, refetch.
    case changed(previous: String)
    /// The observation was older than the stored one and was ignored.
    case ignoredStale
}

/// The result of one write under the merge rule.
public struct MergeResult: Sendable, Equatable {
    public var applied = 0
    /// Rows skipped because the stored row was newer.
    public var ignored = 0
}

/// A named thing whose freshness is tracked.
public struct FreshnessScope: Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func list(_ kind: ItemKind, scope: String) -> FreshnessScope {
        FreshnessScope(rawValue: "list/\(kind.rawValue)/\(scope)")
    }

    public static func transcript(conversationId: String) -> FreshnessScope {
        FreshnessScope(rawValue: "transcript/\(conversationId)")
    }
}

/// A stored draft.
public struct Draft: Sendable, Equatable {
    public let text: String
    public let updatedAt: Date
}

/// A transcript snapshot: the epoch it was taken in, its seq, and the events it carries.
public struct TranscriptSnapshot: Sendable, Equatable {
    public let epoch: String
    public let seq: Int
    public let events: [EventEntry]

    public init(epoch: String, seq: Int, events: [EventEntry]) {
        self.epoch = epoch
        self.seq = seq
        self.events = events
    }
}

/// A queued command as stored: the method name and the params JSON, which already
/// hold the `clientId` (the idempotency key). Proofs are never stored: they are
/// signed again at every send.
public struct OutboxEntry: Sendable, Equatable {
    public let clientId: String
    public let method: String
    public let payload: Data
    public let createdAt: Date

    public init(clientId: String, method: String, payload: Data, createdAt: Date) {
        self.clientId = clientId
        self.method = method
        self.payload = payload
        self.createdAt = createdAt
    }
}

public enum OutboxError: Error, Equatable, Sendable {
    /// Only prompts and stops may wait in the outbox. A permission answer never does.
    case notQueueable(method: String)
}

public enum OutboxPolicy {
    /// The methods that may be stored (`sessions.send`, `sessions.stop`).
    public static let queueableMethods: Set<String> = ["sessions.send", "sessions.stop"]
}
