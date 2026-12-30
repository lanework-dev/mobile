import Foundation

/// `assistant.clear`'s params. Signed. A retry with the same `clientId` within ten minutes replays
/// the first answer.
public struct AssistantClearParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.assistantClear
    /// The result.
    public typealias Result = AssistantClearResult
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

/// `assistant.clear`'s result: the fresh conversation and the one it replaced.
public struct AssistantClearResult: Codable, Hashable, Sendable {
    /// The new conversation id.
    public var conversation: String
    /// The conversation it replaced.
    public var previous: String
}

/// `assistant.wrapup`'s params. Signed. The same `clientId` replays the current state.
public struct AssistantWrapupParams: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.assistantWrapup
    /// The result.
    public typealias Result = AssistantWrapupResult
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

/// `assistant.wrapup`'s answer: still writing the handoff, or done.
public enum AssistantWrapupResult: Codable, Hashable, Sendable {
    /// The Assistant is writing the handoff; `assistant_wrapped` follows.
    case running
    /// The handoff is written and the new conversation exists.
    case done(conversation: String, previous: String, summary: String)

    private enum Keys: String, CodingKey { case state, conversation, previous, summary }

    /// Decodes by `state`.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        switch try box.decode(String.self, forKey: .state) {
        case "running": self = .running
        case "done":
            self = .done(
                conversation: try box.decode(String.self, forKey: .conversation),
                previous: try box.decode(String.self, forKey: .previous),
                summary: try box.decode(String.self, forKey: .summary))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .state, in: box, debugDescription: "Unknown wrap-up state \(other)")
        }
    }

    /// Encodes with `state`.
    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Keys.self)
        switch self {
        case .running: try box.encode("running", forKey: .state)
        case .done(let conversation, let previous, let summary):
            try box.encode("done", forKey: .state)
            try box.encode(conversation, forKey: .conversation)
            try box.encode(previous, forKey: .previous)
            try box.encode(summary, forKey: .summary)
        }
    }
}
