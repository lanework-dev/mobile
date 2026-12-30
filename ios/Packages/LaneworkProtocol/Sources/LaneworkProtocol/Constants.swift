/// A capability a desktop may name in `HelloResult.capabilities`. The list on
/// the wire is any string, so the models keep `[String]`; use these constants
/// and ``hasCapability(_:in:)`` to test it.
public enum Capability {
    /// hello, ping and the frame rules. Always present.
    public static let core = "core"
    /// Projects, the session list, transcripts, earlier turns.
    public static let sessionsRead = "sessions.read"
    /// Send a prompt.
    public static let sessionsSend = "sessions.send"
    /// Send state: `send_state` tells how a held prompt ended (0.15.0). Older desktops do not list it.
    public static let sessionsSendState = "sessions.send_state"
    /// Stop a turn.
    public static let sessionsStop = "sessions.stop"
    /// Answer a permission or question card.
    public static let permissionsAnswer = "permissions.answer"
    /// What waits on the user, with its counter and card events.
    public static let needs = "needs"
    /// Open the Assistant's conversation.
    public static let assistant = "assistant"
    /// Create the Assistant's conversation. Older desktops do not list it: keep `assistant.open` only.
    public static let assistantStart = "assistant.start"
    /// Clear the Assistant: a fresh conversation. Older desktops do not list it.
    public static let assistantClear = "assistant.clear"
    /// Wrap up the Assistant: a handoff, then a fresh conversation. Also names `assistant_wrapped`.
    public static let assistantWrapup = "assistant.wrapup"
    /// The board, read only.
    public static let boardRead = "board.read"
    /// The device unpairs itself. Older desktops do not list it: skip the call.
    public static let deviceRevoke = "device.revoke"

    /// What this phone names in `hello`. The desktop sends an event only when the phone named its
    /// capability (`MOBILE_EVENTS` in the contracts): `transcript` needs `sessions.read`, and
    /// `permission`, `permission_done` and `needs` need `needs`, and `assistant_wrapped` needs
    /// `assistant.wrapup`, `send_state` needs `sessions.send_state`. Name only what the app uses:
    /// `board.read` stays out until the phone has a board screen (least privilege).
    public static let phone: [String] = [
        core, sessionsRead, sessionsSend, sessionsStop, permissionsAnswer, needs,
        assistantWrapup, sessionsSendState,
    ]

    /// Whether `capabilities` names `capability`. Unknown names are not errors.
    public static func hasCapability(_ capability: String, in capabilities: [String]) -> Bool {
        capabilities.contains(capability)
    }
}

/// What a device may do, checked by the desktop on every call.
public enum Scope: WireEnum {
    /// List, snapshot, subscribe, the needs counter.
    case sessionsRead
    /// Send, stop.
    case sessionsWrite
    /// Allow once, deny, question answers.
    case permissionsAnswer
    /// Open the Assistant's conversation.
    case assistantChat
    /// The board view and a card's detail.
    case boardRead
    /// A scope this build does not know.
    case unknown(String)

    /// Every known scope.
    public static var known: [Scope] {
        [.sessionsRead, .sessionsWrite, .permissionsAnswer, .assistantChat, .boardRead]
    }

    /// The scope as it travels.
    public var wire: String {
        switch self {
        case .sessionsRead: "sessions:read"
        case .sessionsWrite: "sessions:write"
        case .permissionsAnswer: "permissions:answer"
        case .assistantChat: "assistant:chat"
        case .boardRead: "board:read"
        case .unknown(let raw): raw
        }
    }
}

/// The caps both sides hold (`MOBILE_LIMITS`). The desktop sends the live ones
/// in ``HelloLimits``.
public enum MobileLimits {
    /// Largest frame a phone may send, in bytes.
    public static let requestBytes = 64 * 1024
    /// Largest frame the desktop sends, in bytes.
    public static let frameBytes = 1024 * 1024
    /// Subscriptions one socket holds.
    public static let subscriptions = 8
    /// Turns in a snapshot.
    public static let snapshotTurns = 200
    /// Characters of one turn's text on the wire.
    public static let turnTextChars = 32 * 1024
    /// Cards in one board page.
    public static let boardCards = 50
    /// Most answers one reply carries.
    public static let answers = 8
    /// Longest one answer, in characters.
    public static let answerChars = 2000
    /// Longest `sessions.send` text, in characters.
    public static let sendTextChars = 16_000
    /// Longest `message` of a denial, in characters.
    public static let denyMessageChars = 1000
}

/// WebSocket close codes, as `MOBILE_CLOSE_CODES` in contracts `src/mobile/events.ts`
/// maps them from the `closing` reasons. The code always arrives; the
/// `closing` event may be lost, so act on the code and read the reason when
/// there is one.
public enum CloseCode: WireEnum {
    /// 1001: the desktop is going away or moved (`shutdown`, `restart`,
    /// `address_changed`). Reconnect with backoff.
    case goingAway
    /// 4401: the session ended (`reauth`). Mint a new ticket and reconnect at once.
    case reauth
    /// 4403: revoked or turned off (`revoked`, `kill_switch`). Do not retry on
    /// your own; one `POST /v1/ticket` tells the two apart.
    case disabledOrRevoked
    /// 4409: a newer socket of the same device took over (`replaced`). Stay quiet.
    case replaced
    /// A code this build does not know, as text.
    case unknown(String)

    /// Every known close code.
    public static var known: [CloseCode] { [.goingAway, .reauth, .disabledOrRevoked, .replaced] }

    /// The numeric code as text.
    public var wire: String {
        switch self {
        case .goingAway: "1001"
        case .reauth: "4401"
        case .disabledOrRevoked: "4403"
        case .replaced: "4409"
        case .unknown(let raw): raw
        }
    }

    /// Maps a numeric close code to a case.
    public init(code: Int) { self.init(wire: String(code)) }

    /// The code the desktop uses for a `closing` reason (`MOBILE_CLOSE_CODES`),
    /// or nil for a reason this build does not know.
    public init?(reason: ClosingReason) {
        switch reason {
        case .shutdown, .restart, .addressChanged: self = .goingAway
        case .reauth: self = .reauth
        case .revoked, .killSwitch: self = .disabledOrRevoked
        case .replaced: self = .replaced
        case .unknown: return nil
        }
    }
}
