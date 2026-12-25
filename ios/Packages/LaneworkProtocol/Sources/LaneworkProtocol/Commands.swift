import Foundation

/// `ping`'s params: only the idempotency key.
public struct PingParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.ping
    /// The result.
    public typealias Result = PingResult
    /// Idempotency key.
    public var clientId: String
    /// Creates params.
    public init(clientId: String = MobileID.make()) { self.clientId = clientId }
}

/// `projects.list`'s params: only the idempotency key.
public struct ProjectsListParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.projectsList
    /// The result.
    public typealias Result = ProjectsListResult
    /// Idempotency key.
    public var clientId: String
    /// Creates params.
    public init(clientId: String = MobileID.make()) { self.clientId = clientId }
}

/// `projects.list`'s result.
public struct ProjectsListResult: Codable, Hashable, Sendable {
    /// Projects shared with the device.
    public var projects: [ProjectItem]
}

/// `sessions.list`'s params.
public struct SessionsListParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsList
    /// The result.
    public typealias Result = SessionsListResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// From the last page's `nextCursor`.
    public var cursor: String?
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String, cursor: String? = nil) {
        self.clientId = clientId
        self.project = project
        self.cursor = cursor
    }
}

/// `sessions.list`'s result.
public struct SessionsListResult: Codable, Hashable, Sendable {
    /// The rows.
    public var items: [SessionItem]
    /// Pass back as `cursor`; nil on the last page.
    public var nextCursor: String?
}

/// `sessions.subscribe`'s params. `after` is the last `seq` applied in the same epoch.
public struct SessionsSubscribeParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsSubscribe
    /// The result.
    public typealias Result = SessionsSubscribeResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// The last `seq` applied; nil for no cursor.
    public var after: Int?
    /// Creates params.
    public init(
        clientId: String = MobileID.make(), project: String, conversation: String, after: Int? = nil
    ) {
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
        self.after = after
    }
}

/// `sessions.subscribe`'s result: the events after the cursor, or a snapshot.
public struct SessionsSubscribeResult: Decodable, Hashable, Sendable {
    /// Either the missed events or a snapshot that replaces what the phone has.
    public enum Payload: Hashable, Sendable {
        /// The events after the cursor, oldest first.
        case events([SequencedEvent])
        /// Replace the local transcript.
        case snapshot(TranscriptSnapshot)
    }

    /// The subscription id.
    public var subscription: String
    /// The desktop run.
    public var epoch: String
    /// The conversation's current cursor.
    public var seq: Int
    /// What came back.
    public var payload: Payload

    private enum Key: String, CodingKey { case subscription, epoch, seq, events, snapshot }

    /// Decodes the result. The contracts make it a union: `events` with a null
    /// `snapshot`, or a snapshot with null `events`. Both null or both set throws;
    /// the caller subscribes again without `after`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        subscription = try container.decode(String.self, forKey: .subscription)
        epoch = try container.decode(String.self, forKey: .epoch)
        seq = try container.decode(Int.self, forKey: .seq)
        let events = try container.decodeIfPresent([SequencedEvent].self, forKey: .events)
        let snapshot = try container.decodeIfPresent(TranscriptSnapshot.self, forKey: .snapshot)
        switch (events, snapshot) {
        case (let events?, nil): payload = .events(events)
        case (nil, let snapshot?): payload = .snapshot(snapshot)
        default:
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: container.codingPath,
                    debugDescription: "Exactly one of events and snapshot is set"))
        }
    }
}

/// `sessions.unsubscribe`'s params.
public struct SessionsUnsubscribeParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsUnsubscribe
    /// The result.
    public typealias Result = EmptyResult
    /// Idempotency key.
    public var clientId: String
    /// The subscription id.
    public var subscription: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), subscription: String) {
        self.clientId = clientId
        self.subscription = subscription
    }
}

/// `sessions.earlier`'s params.
public struct SessionsEarlierParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsEarlier
    /// The result.
    public typealias Result = SessionsEarlierResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// The id of the oldest turn the phone holds.
    public var before: String
    /// How many turns, 1 to 50.
    public var limit: Int
    /// Creates params.
    public init(
        clientId: String = MobileID.make(), project: String, conversation: String, before: String,
        limit: Int = 50
    ) {
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
        self.before = before
        self.limit = limit
    }
}

/// `sessions.earlier`'s result.
public struct SessionsEarlierResult: Codable, Hashable, Sendable {
    /// Older turns, oldest first, ending just before `before`.
    public var turns: [TurnView]
    /// Whether still older turns exist.
    public var earlier: Bool
}

/// `sessions.send`'s params: a prompt of 1 to 16,000 characters.
public struct SessionsSendParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsSend
    /// The result.
    public typealias Result = SessionsSendResult
    /// Idempotency key: reuse it when retrying the same send.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// The prompt.
    public var text: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String, conversation: String, text: String) {
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
        self.text = text
    }
}

/// `sessions.send`'s result. `held` is true when the device's "sending requires
/// approval on the Mac" switch holds the prompt: the Mac must approve it first.
public struct SessionsSendResult: Codable, Hashable, Sendable {
    /// The engine's state.
    public var engine: EngineStateView
    /// The prompt is held, not sent yet.
    public var held: Bool
    /// Names the held prompt: the `send_state` event carries it (0.15.0). Present only when `held`
    /// is true and the phone named `sessions.send_state`; nil otherwise, and no event follows.
    public var sendId: String?
}

/// `sessions.stop`'s params.
public struct SessionsStopParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.sessionsStop
    /// The result.
    public typealias Result = EmptyResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String, conversation: String) {
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
    }
}

/// `needs.list`'s params: only the idempotency key.
public struct NeedsListParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.needsList
    /// The result.
    public typealias Result = NeedsListResult
    /// Idempotency key.
    public var clientId: String
    /// Creates params.
    public init(clientId: String = MobileID.make()) { self.clientId = clientId }
}

/// `needs.list`'s result.
public struct NeedsListResult: Codable, Hashable, Sendable {
    /// What waits on the user.
    public var items: [NeedsItem]
}

/// `assistant.open`'s params. Answers `gone` when the Assistant was never opened on the Mac.
public struct AssistantOpenParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.assistantOpen
    /// The result.
    public typealias Result = AssistantOpenResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String) {
        self.clientId = clientId
        self.project = project
    }
}

/// `assistant.open`'s result: the Assistant is an ordinary conversation.
public struct AssistantOpenResult: Codable, Hashable, Sendable {
    /// The conversation id; use it with `sessions.subscribe` and `sessions.send`.
    public var conversation: String
}

/// `assistant.start`'s params. Signed (`CommandProof`). A retry with the same `clientId` within ten
/// minutes replays the first answer, so a lost ack never makes a second conversation.
public struct AssistantStartParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.assistantStart
    /// The result.
    public typealias Result = AssistantStartResult
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String) {
        self.clientId = clientId
        self.project = project
    }
}

/// `assistant.start`'s result: the conversation id, and whether this call created it.
public struct AssistantStartResult: Codable, Hashable, Sendable {
    /// The conversation id; use it with `sessions.subscribe` and `sessions.send`.
    public var conversation: String
    /// True when this call made the conversation, false when the Mac already had it.
    public var created: Bool
}

/// `board.view`'s params.
public struct BoardViewParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.boardView
    /// The result.
    public typealias Result = BoardView
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// A lane's key: only its cards.
    public var lane: String?
    /// From the last page's `nextCursor`.
    public var cursor: String?
    /// Creates params.
    public init(
        clientId: String = MobileID.make(), project: String, lane: String? = nil, cursor: String? = nil
    ) {
        self.clientId = clientId
        self.project = project
        self.lane = lane
        self.cursor = cursor
    }
}

/// `board.card`'s params.
public struct BoardCardParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.boardCard
    /// The result.
    public typealias Result = CardDetailView
    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Card id.
    public var card: String
    /// Creates params.
    public init(clientId: String = MobileID.make(), project: String, card: String) {
        self.clientId = clientId
        self.project = project
        self.card = card
    }
}

/// `device.revoke`'s params: only the idempotency key. There is no device id: the desktop
/// revokes the device on the socket, and any other field is refused as `invalid`. The
/// desktop answers, then closes the socket with 4403 (`revoked`).
public struct DeviceRevokeParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.deviceRevoke
    /// The result.
    public typealias Result = EmptyResult
    /// Idempotency key.
    public var clientId: String
    /// Creates params.
    public init(clientId: String = MobileID.make()) { self.clientId = clientId }
}
