/// What a lane does (`COLUMN_ROLES`).
public enum ColumnRole: WireEnum {
    /// Intake.
    case intake
    /// Start.
    case start
    /// Active.
    case active
    /// Waits for a human.
    case review
    /// Done.
    case done
    /// Archive.
    case archive
    /// A role this build does not know.
    case unknown(String)

    /// Every known role.
    public static var known: [ColumnRole] { [.intake, .start, .active, .review, .done, .archive] }

    /// The role as it travels.
    public var wire: String {
        switch self {
        case .intake: "intake"
        case .start: "start"
        case .active: "active"
        case .review: "review"
        case .done: "done"
        case .archive: "archive"
        case .unknown(let raw): raw
        }
    }
}

/// A card's priority (`PRIORITIES`).
public enum CardPriority: WireEnum {
    /// Low.
    case low
    /// Medium.
    case medium
    /// High.
    case high
    /// A priority this build does not know.
    case unknown(String)

    /// Every known priority.
    public static var known: [CardPriority] { [.low, .medium, .high] }

    /// The priority as it travels.
    public var wire: String {
        switch self {
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        case .unknown(let raw): raw
        }
    }
}

/// A checklist section (`CHECKLIST_SECTIONS`).
public enum ChecklistSection: WireEnum {
    /// Decisions.
    case decisions
    /// Verify.
    case verify
    /// A section this build does not know.
    case unknown(String)

    /// Every known section.
    public static var known: [ChecklistSection] { [.decisions, .verify] }

    /// The section as it travels.
    public var wire: String {
        switch self {
        case .decisions: "decisions"
        case .verify: "verify"
        case .unknown(let raw): raw
        }
    }
}

/// A lane, in board order.
public struct LaneView: Codable, Hashable, Sendable, Identifiable {
    /// The lane key.
    public var key: String
    /// Display name.
    public var name: String
    /// What the lane does, or nil.
    public var role: ColumnRole?
    /// Cards in it.
    public var count: Int

    /// The lane key.
    public var id: String { key }
}

/// Checklist progress.
public struct CardProgress: Codable, Hashable, Sendable {
    /// Ticked items.
    public var done: Int
    /// All items.
    public var total: Int
}

/// A card in a list.
public struct CardView: Codable, Hashable, Sendable, Identifiable {
    /// Card id.
    public var id: String
    /// The short code (`BE-05`), when it has one.
    public var taskId: String?
    /// Title.
    public var title: String
    /// A lane's key.
    public var lane: String
    /// Category, or nil.
    public var category: String?
    /// Priority, or nil.
    public var priority: CardPriority?
    /// Checklist progress.
    public var progress: CardProgress
    /// ISO-8601 instant, or nil.
    public var updatedAt: String?
}

/// One page of the board.
public struct BoardView: Codable, Hashable, Sendable {
    /// Project id.
    public var project: String
    /// The lanes, in order.
    public var lanes: [LaneView]
    /// The cards of the lane asked for, or of all.
    public var cards: [CardView]
    /// Pass back as `cursor` for the next page; nil on the last.
    public var nextCursor: String?
}

/// A checklist line of a card.
public struct ChecklistLineView: Codable, Hashable, Sendable {
    /// The section.
    public var section: ChecklistSection
    /// The text.
    public var text: String
    /// Ticked.
    public var checked: Bool
}

/// The newest checkpoint of a card.
public struct CheckpointView: Codable, Hashable, Sendable {
    /// ISO-8601 instant.
    public var time: String
    /// The checkpoint text.
    public var text: String

    private enum CodingKeys: String, CodingKey {
        case time = "at"
        case text
    }
}

/// A card with what a phone shows on its page. The contracts' `CardDetailView`
/// extends `CardView` flat, so the fields repeat here.
public struct CardDetailView: Codable, Hashable, Sendable, Identifiable {
    /// Card id.
    public var id: String
    /// The short code, when it has one.
    public var taskId: String?
    /// Title.
    public var title: String
    /// A lane's key.
    public var lane: String
    /// Category, or nil.
    public var category: String?
    /// Priority, or nil.
    public var priority: CardPriority?
    /// Checklist progress.
    public var progress: CardProgress
    /// ISO-8601 instant, or nil.
    public var updatedAt: String?
    /// The card body.
    public var body: String
    /// The checklist.
    public var checklist: [ChecklistLineView]
    /// The newest checkpoint, when there is one.
    public var latestCheckpoint: CheckpointView?
}
