/// One option of a question.
public struct QuestionOption: Codable, Hashable, Sendable {
    /// The label; also the answer.
    public var label: String
    /// A longer description.
    public var description: String
}

/// One question of an `AskUserQuestion` card. The answer is an option label
/// (joined by `, ` when `multiSelect`) or typed text.
public struct QuestionView: Codable, Hashable, Sendable {
    /// The question text; also the key of its answer.
    public var question: String
    /// A short header.
    public var header: String
    /// The options.
    public var options: [QuestionOption]
    /// Several options may be chosen.
    public var multiSelect: Bool
}

/// How a `git add` file changes.
public enum GitAddState: WireEnum {
    /// A tracked file with changes.
    case modified
    /// Untracked.
    case new
    /// Binary.
    case binary
    /// A named path with nothing to stage.
    case nothing
    /// A state this build does not know.
    case unknown(String)

    /// Every known state.
    public static var known: [GitAddState] { [.modified, .new, .binary, .nothing] }

    /// The state as it travels.
    public var wire: String {
        switch self {
        case .modified: "modified"
        case .new: "new"
        case .binary: "binary"
        case .nothing: "none"
        case .unknown(let raw): raw
        }
    }
}

/// One file a `git add` would stage.
public struct GitAddFile: Codable, Hashable, Sendable {
    /// Relative to the session's folder.
    public var path: String
    /// How it changes.
    public var state: GitAddState
    /// Added lines.
    public var additions: Int
    /// Removed lines.
    public var deletions: Int
}

/// What one `git add` step stages.
public struct GitAddPreview: Codable, Hashable, Sendable {
    /// Every change, not named files.
    public var all: Bool
    /// The files listed.
    public var files: [GitAddFile]
    /// More files than are listed.
    public var more: Int
}

/// What waits on the user. `preview` is the redacted text the desktop shows:
/// draw it as is. A card with `questions` is answered with `answers`, not
/// allow or deny. `managed` cards are view only.
public struct PermissionCardView: Codable, Hashable, Sendable, Identifiable {
    /// The id to answer by.
    public var requestId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// Tool name.
    public var tool: String
    /// Redacted text, cut at 2000 characters.
    public var preview: String
    /// The preview was cut.
    public var truncated: Bool
    /// Readable view of a Bash `git add`, one entry per step.
    public var gitAdd: [GitAddPreview]?
    /// Set on an `AskUserQuestion` card.
    public var questions: [QuestionView]?
    /// ISO-8601 instant.
    public var askedAt: String
    /// A conductor manages it: view only.
    public var managed: Bool

    /// The request id.
    public var id: String { requestId }
}

/// The only two decisions a phone has. There is no allow for the session.
public enum PermissionDecision: String, Codable, Hashable, Sendable {
    /// Allow this one call.
    case allowOnce = "allow_once"
    /// Refuse it.
    case deny
}

/// `permission.answer`'s params. The phone never sends a tool input, path,
/// folder, rule or mode: the desktop finds the card by `requestId`.
public struct PermissionAnswerRequest: Codable, Hashable, Sendable, MobileCommand {
    /// The method name.
    public static let method = MobileMethod.permissionAnswer
    /// The result.
    public typealias Result = EmptyResult

    /// Idempotency key.
    public var clientId: String
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// The card's id.
    public var requestId: String
    /// Allow once or deny.
    public var decision: PermissionDecision
    /// With `deny` only; at most 1000 characters.
    public var message: String?
    /// Question text to answer, on a question card only.
    public var answers: [String: String]?

    /// Creates an answer.
    public init(
        clientId: String = MobileID.make(), project: String, conversation: String, requestId: String,
        decision: PermissionDecision, message: String? = nil, answers: [String: String]? = nil
    ) {
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
        self.requestId = requestId
        self.decision = decision
        self.message = message
        self.answers = answers
    }
}
