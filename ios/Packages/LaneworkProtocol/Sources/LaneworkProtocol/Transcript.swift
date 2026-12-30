/// A tool call as a row: its name and a one-line summary. Never its input or output.
public struct ToolRow: Codable, Hashable, Sendable {
    /// Tool name.
    public var tool: String
    /// One-line summary.
    public var summary: String
}

/// Who wrote a turn.
public enum TurnRole: WireEnum {
    /// The user.
    case user
    /// The assistant.
    case assistant
    /// A role this build does not know.
    case unknown(String)

    /// Every known role.
    public static var known: [TurnRole] { [.user, .assistant] }

    /// The role as it travels.
    public var wire: String {
        switch self {
        case .user: "user"
        case .assistant: "assistant"
        case .unknown(let raw): raw
        }
    }
}

/// One turn of the transcript. `text` is cut at 32 Ki characters with `truncated` set.
public struct TurnView: Codable, Hashable, Sendable, Identifiable {
    /// Turn id; a `turn` event replaces by it.
    public var id: String
    /// Who wrote it.
    public var role: TurnRole
    /// The text.
    public var text: String
    /// The text was cut.
    public var truncated: Bool
    /// Tool rows between.
    public var tools: [ToolRow]
    /// ISO-8601 instant, or nil.
    public var time: String?

    private enum CodingKeys: String, CodingKey {
        case id, role, text, truncated, tools
        case time = "at"
    }
}

/// The tail of a thread. `seq` is the cursor the snapshot already contains.
public struct TranscriptSnapshot: Codable, Hashable, Sendable {
    /// The desktop run this cursor belongs to.
    public var epoch: String
    /// The last event the snapshot contains.
    public var seq: Int
    /// The newest turns, oldest first.
    public var turns: [TurnView]
    /// How many turns come before `turns[0]`.
    public var windowStart: Int
    /// Whether older turns exist.
    public var earlier: Bool
    /// The engine's state.
    public var engine: EngineStateView
    /// Cards that wait here, oldest first.
    public var cards: [PermissionCardView]
}

/// What changed in a conversation; the frame's `seq` says where.
public enum TranscriptEvent: Sendable, Hashable, Codable {
    /// A turn landed; replace by id.
    case turn(TurnView)
    /// Text appended to the open assistant turn's last text block.
    case delta(String)
    /// The engine's new state.
    case state(EngineStateView)
    /// Read the transcript again (also sent when deltas were dropped).
    case moved
    /// A kind this build does not know; ignore it, or treat it like `moved`.
    case unknown(kind: String)

    private enum Key: String, CodingKey { case kind, turn, text, engine }

    /// Decodes an event by its `kind`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "turn": self = .turn(try container.decode(TurnView.self, forKey: .turn))
        case "delta": self = .delta(try container.decode(String.self, forKey: .text))
        case "state": self = .state(try container.decode(EngineStateView.self, forKey: .engine))
        case "moved": self = .moved
        default: self = .unknown(kind: kind)
        }
    }

    /// Encodes an event with its `kind`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .turn(let turn):
            try container.encode("turn", forKey: .kind)
            try container.encode(turn, forKey: .turn)
        case .delta(let text):
            try container.encode("delta", forKey: .kind)
            try container.encode(text, forKey: .text)
        case .state(let engine):
            try container.encode("state", forKey: .kind)
            try container.encode(engine, forKey: .engine)
        case .moved:
            try container.encode("moved", forKey: .kind)
        case .unknown(let kind):
            try container.encode(kind, forKey: .kind)
        }
    }
}

/// An event with its cursor, as `sessions.subscribe` replays it.
public struct SequencedEvent: Codable, Hashable, Sendable {
    /// The event's cursor.
    public var seq: Int
    /// The event.
    public var event: TranscriptEvent
}

/// A phone's position in one conversation: the desktop run (`epoch`) and the
/// last `seq` applied. Rules from the contracts' `transcript.ts`.
public struct ConversationCursor: Hashable, Sendable {
    /// What to do with an incoming event.
    public enum Verdict: Hashable, Sendable {
        /// The next event: apply it, then call ``advance(to:)``.
        case apply
        /// At or below the last applied `seq`: drop it.
        case drop
        /// Events are missing: subscribe again with `after` = ``seq``.
        case gap
        /// A new epoch: drop the cursor and take a snapshot.
        case newEpoch
    }

    /// The desktop run the cursor belongs to.
    public private(set) var epoch: String
    /// The last `seq` applied.
    public private(set) var seq: Int

    /// Starts at a snapshot or a subscribe result.
    public init(epoch: String, seq: Int) {
        self.epoch = epoch
        self.seq = seq
    }

    /// Judges an incoming event without changing the cursor.
    public func verdict(epoch: String, seq: Int) -> Verdict {
        if epoch != self.epoch { return .newEpoch }
        if seq <= self.seq { return .drop }
        return seq == self.seq + 1 ? .apply : .gap
    }

    /// Records that `seq` was applied.
    public mutating func advance(to seq: Int) { self.seq = max(self.seq, seq) }
}
