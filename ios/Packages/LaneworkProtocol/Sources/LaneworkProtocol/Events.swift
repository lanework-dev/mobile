/// A card appeared (`permission` event).
public struct PermissionEvent: Codable, Hashable, Sendable {
    /// The card.
    public var card: PermissionCardView
}

/// A card was answered, here or on the Mac, or its turn ended (`permission_done`).
public struct PermissionDoneEvent: Codable, Hashable, Sendable {
    /// Project id.
    public var project: String
    /// Conversation id.
    public var conversation: String
    /// The card's id.
    public var requestId: String
}

/// How many things wait on the user across shared projects (`needs`).
public struct NeedsEvent: Codable, Hashable, Sendable {
    /// The count.
    public var count: Int
}

/// The desktop's port changed; the host is the same (`endpoint_changed`).
public struct EndpointChangedEvent: Codable, Hashable, Sendable {
    /// The new port.
    public var port: Int
}

/// Why the desktop is about to close the socket (`CLOSING_REASONS`).
public enum ClosingReason: WireEnum {
    /// The desktop is shutting down.
    case shutdown
    /// The desktop restarts.
    case restart
    /// The address changed: mint a new ticket.
    case addressChanged
    /// The device was revoked: do not retry.
    case revoked
    /// The kill switch is on: do not retry.
    case killSwitch
    /// The 12 hour session ended: mint a new ticket.
    case reauth
    /// A newer socket from this device replaced this one.
    case replaced
    /// A reason this build does not know.
    case unknown(String)

    /// Every known reason.
    public static var known: [ClosingReason] {
        [.shutdown, .restart, .addressChanged, .revoked, .killSwitch, .reauth, .replaced]
    }

    /// The reason as it travels.
    public var wire: String {
        switch self {
        case .shutdown: "shutdown"
        case .restart: "restart"
        case .addressChanged: "address_changed"
        case .revoked: "revoked"
        case .killSwitch: "kill_switch"
        case .reauth: "reauth"
        case .replaced: "replaced"
        case .unknown(let raw): raw
        }
    }

    /// Whether the phone should stop reconnecting.
    public var isFinal: Bool { self == .revoked || self == .killSwitch }
}

/// The desktop is about to close the socket (`closing`).
public struct ClosingEvent: Codable, Hashable, Sendable {
    /// Why.
    public var reason: ClosingReason
}

/// How a wrap-up ended (`assistant_wrapped`), sent once to the device that asked.
public struct AssistantWrappedEvent: Codable, Hashable, Sendable {
    /// The wrap-up's idempotency key.
    public var clientId: String
    /// The new conversation, on success.
    public var conversation: String?
    /// The conversation it replaced, on success.
    public var previous: String?
    /// The handoff, on success.
    public var summary: String?
    /// Why it ended without a handoff; the old conversation stays.
    public var error: ErrorBody?
}

/// A typed view of an ``EventFrame``.
public enum MobileEvent: Sendable, Hashable {
    /// `transcript`, with the frame's subscription and cursor.
    case transcript(TranscriptEvent, sub: String?, seq: Int?)
    /// `permission`.
    case permission(PermissionEvent)
    /// `permission_done`.
    case permissionDone(PermissionDoneEvent)
    /// `needs`.
    case needs(NeedsEvent)
    /// `endpoint_changed`.
    case endpointChanged(EndpointChangedEvent)
    /// `closing`.
    case closing(ClosingEvent)
    /// `assistant_wrapped`.
    case assistantWrapped(AssistantWrappedEvent)
    /// An event name this build does not know: ignore it.
    case unknown(name: String)

    /// Decodes a frame's `data` by its `event` name.
    public init(_ frame: EventFrame) throws {
        switch frame.event {
        case "transcript":
            self = .transcript(try frame.data.decoded(), sub: frame.sub, seq: frame.seq)
        case "permission": self = .permission(try frame.data.decoded())
        case "permission_done": self = .permissionDone(try frame.data.decoded())
        case "needs": self = .needs(try frame.data.decoded())
        case "endpoint_changed": self = .endpointChanged(try frame.data.decoded())
        case "closing": self = .closing(try frame.data.decoded())
        case "assistant_wrapped": self = .assistantWrapped(try frame.data.decoded())
        default: self = .unknown(name: frame.event)
        }
    }
}
