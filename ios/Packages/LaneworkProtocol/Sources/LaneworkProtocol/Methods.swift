/// A v1 method name (`MOBILE_METHODS`).
public enum MobileMethod: WireEnum {
    /// First message on a socket.
    case hello
    /// Clock check.
    case ping
    /// Projects shared with the device.
    case projectsList
    /// The session list.
    case sessionsList
    /// Subscribe to a conversation.
    case sessionsSubscribe
    /// Drop a subscription.
    case sessionsUnsubscribe
    /// Older turns.
    case sessionsEarlier
    /// Send a prompt.
    case sessionsSend
    /// Stop a turn.
    case sessionsStop
    /// Answer a permission or question card.
    case permissionAnswer
    /// What waits on the user.
    case needsList
    /// Open the Assistant's conversation.
    case assistantOpen
    /// Create the Assistant's conversation when the Mac has none (contracts 0.11.0).
    case assistantStart
    /// Start a fresh Assistant conversation (contracts 0.12.0).
    case assistantClear
    /// Write a handoff, then start fresh (contracts 0.12.0).
    case assistantWrapup
    /// The board.
    case boardView
    /// One card's detail.
    case boardCard
    /// The device unpairs itself: the Mac revokes the device on this socket.
    case deviceRevoke
    /// A method this build does not know.
    case unknown(String)

    /// Every known method.
    public static var known: [MobileMethod] {
        [
            .hello, .ping, .projectsList, .sessionsList, .sessionsSubscribe, .sessionsUnsubscribe,
            .sessionsEarlier, .sessionsSend, .sessionsStop, .permissionAnswer, .needsList,
            .assistantOpen, .assistantStart, .assistantClear, .assistantWrapup, .boardView, .boardCard,
            .deviceRevoke,
        ]
    }

    /// The method as it travels.
    public var wire: String {
        switch self {
        case .hello: "hello"
        case .ping: "ping"
        case .projectsList: "projects.list"
        case .sessionsList: "sessions.list"
        case .sessionsSubscribe: "sessions.subscribe"
        case .sessionsUnsubscribe: "sessions.unsubscribe"
        case .sessionsEarlier: "sessions.earlier"
        case .sessionsSend: "sessions.send"
        case .sessionsStop: "sessions.stop"
        case .permissionAnswer: "permission.answer"
        case .needsList: "needs.list"
        case .assistantOpen: "assistant.open"
        case .assistantStart: "assistant.start"
        case .assistantClear: "assistant.clear"
        case .assistantWrapup: "assistant.wrapup"
        case .boardView: "board.view"
        case .boardCard: "board.card"
        case .deviceRevoke: "device.revoke"
        case .unknown(let raw): raw
        }
    }

    /// The scope the device needs; nil for `hello`, `ping` and `device.revoke`.
    public var scope: Scope? {
        switch self {
        case .hello, .ping, .deviceRevoke, .unknown: nil
        case .projectsList, .sessionsList, .sessionsSubscribe, .sessionsUnsubscribe, .sessionsEarlier,
            .needsList:
            .sessionsRead
        case .sessionsSend, .sessionsStop: .sessionsWrite
        case .permissionAnswer: .permissionsAnswer
        case .assistantOpen, .assistantStart, .assistantClear, .assistantWrapup: .assistantChat
        case .boardView, .boardCard: .boardRead
        }
    }

    /// The capability the desktop must have named; nil for an unknown method.
    public var capability: String? {
        switch self {
        case .hello, .ping: Capability.core
        case .unknown: nil
        case .projectsList, .sessionsList, .sessionsSubscribe, .sessionsUnsubscribe, .sessionsEarlier:
            Capability.sessionsRead
        case .sessionsSend: Capability.sessionsSend
        case .sessionsStop: Capability.sessionsStop
        case .permissionAnswer: Capability.permissionsAnswer
        case .needsList: Capability.needs
        case .assistantOpen: Capability.assistant
        case .assistantStart: Capability.assistantStart
        case .assistantClear: Capability.assistantClear
        case .assistantWrapup: Capability.assistantWrapup
        case .boardView, .boardCard: Capability.boardRead
        case .deviceRevoke: Capability.deviceRevoke
        }
    }

    /// Whether the frame carries a `CommandProof` (a Secure Enclave signature).
    public var requiresProof: Bool {
        self == .sessionsSend || self == .sessionsStop || self == .permissionAnswer
            || self == .deviceRevoke || self == .assistantStart || self == .assistantClear
            || self == .assistantWrapup
    }
}

/// A request with a typed result. Every command carries a `clientId`.
public protocol MobileCommand: Encodable, Sendable {
    /// What the desktop answers.
    associatedtype Result: Decodable & Sendable
    /// The method this command calls.
    static var method: MobileMethod { get }
}

/// The result of a method that answers only that it worked. Fields are ignored.
public struct EmptyResult: Codable, Hashable, Sendable {
    /// Creates an empty result.
    public init() {}
}
