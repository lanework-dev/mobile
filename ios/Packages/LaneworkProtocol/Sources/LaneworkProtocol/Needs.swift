/// A message in the Assistant's conversation: an ordinary turn.
public typealias AssistantMessage = TurnView

/// One thing that waits on the user (only two kinds in v1).
public enum NeedsItem: Sendable, Hashable, Codable {
    /// A card to allow once, deny, or answer.
    case permission(PermissionCardView)
    /// A session that waits on the user without a card.
    case sessionWaiting(project: String, conversation: String, title: String, since: String)
    /// A kind this build does not know; skip it.
    case unknown(kind: String)

    private enum Key: String, CodingKey { case kind, card, project, conversation, title, since }

    /// Decodes an item by its `kind`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "permission":
            self = .permission(try container.decode(PermissionCardView.self, forKey: .card))
        case "session_waiting":
            self = .sessionWaiting(
                project: try container.decode(String.self, forKey: .project),
                conversation: try container.decode(String.self, forKey: .conversation),
                title: try container.decode(String.self, forKey: .title),
                since: try container.decode(String.self, forKey: .since))
        default:
            self = .unknown(kind: kind)
        }
    }

    /// Encodes an item with its `kind`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .permission(let card):
            try container.encode("permission", forKey: .kind)
            try container.encode(card, forKey: .card)
        case .sessionWaiting(let project, let conversation, let title, let since):
            try container.encode("session_waiting", forKey: .kind)
            try container.encode(project, forKey: .project)
            try container.encode(conversation, forKey: .conversation)
            try container.encode(title, forKey: .title)
            try container.encode(since, forKey: .since)
        case .unknown(let kind):
            try container.encode(kind, forKey: .kind)
        }
    }
}
