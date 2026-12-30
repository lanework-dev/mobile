import Foundation

/// Makes idempotency keys.
public enum MobileID {
    /// A new UUID string for a `clientId`.
    public static func make() -> String { UUID().uuidString }
}

/// Where a session stands (`SESSION_STATUSES`).
public enum SessionStatus: WireEnum {
    /// A turn is running.
    case working
    /// A tool approval or a question waits on the user.
    case waiting
    /// Nothing is running.
    case idle
    /// The last turn failed.
    case failed
    /// A terminal runs it; Lanework cannot send to it.
    case terminal
    /// A status this build does not know.
    case unknown(String)

    /// Every known status.
    public static var known: [SessionStatus] { [.working, .waiting, .idle, .failed, .terminal] }

    /// The status as it travels.
    public var wire: String {
        switch self {
        case .working: "working"
        case .waiting: "waiting"
        case .idle: "idle"
        case .failed: "failed"
        case .terminal: "terminal"
        case .unknown(let raw): raw
        }
    }
}

/// A project the device may see.
public struct ProjectItem: Codable, Hashable, Sendable, Identifiable {
    /// Opaque project id.
    public var id: String
    /// Display name.
    public var name: String
    /// Sessions in it that wait on the user.
    public var waitingCount: Int

    /// Creates a project item.
    public init(id: String, name: String, waitingCount: Int = 0) {
        self.id = id
        self.name = name
        self.waitingCount = waitingCount
    }
}

/// One row of the session list. A `managed` session is view only.
public struct SessionItem: Codable, Hashable, Sendable, Identifiable {
    /// The thread's head: the id every other method takes.
    public var conversation: String
    /// Project id.
    public var project: String
    /// Title.
    public var title: String
    /// The desktop's agent name (`claude`, `codex`, ...), any string.
    public var agent: String
    /// Model name.
    public var model: String
    /// Where the session stands.
    public var status: SessionStatus
    /// ISO-8601 instant.
    public var updatedAt: String
    /// A conductor runs it: never answerable or sendable.
    public var managed: Bool
    /// Cards that wait in it.
    public var waitingCount: Int

    /// The conversation id.
    public var id: String { conversation }

    /// Creates a session item.
    public init(
        conversation: String,
        project: String,
        title: String,
        agent: String,
        model: String,
        status: SessionStatus,
        updatedAt: String,
        managed: Bool,
        waitingCount: Int
    ) {
        self.conversation = conversation
        self.project = project
        self.title = title
        self.agent = agent
        self.model = model
        self.status = status
        self.updatedAt = updatedAt
        self.managed = managed
        self.waitingCount = waitingCount
    }
}

/// The engine's state words (`ENGINE_STATES`).
public enum EngineStateName: WireEnum {
    /// Idle.
    case idle
    /// Starting.
    case starting
    /// Running a turn.
    case running
    /// A terminal runs it.
    case terminal
    /// Failed.
    case error
    /// A state this build does not know.
    case unknown(String)

    /// Every known state.
    public static var known: [EngineStateName] { [.idle, .starting, .running, .terminal, .error] }

    /// The state as it travels.
    public var wire: String {
        switch self {
        case .idle: "idle"
        case .starting: "starting"
        case .running: "running"
        case .terminal: "terminal"
        case .error: "error"
        case .unknown(let raw): raw
        }
    }
}

/// What the phone sees of the engine: state, queued messages, held or not.
public struct EngineStateView: Codable, Hashable, Sendable {
    /// The state.
    public var state: EngineStateName
    /// Messages that wait.
    public var queued: Int
    /// Whether they are held.
    public var paused: Bool
}
