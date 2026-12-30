import Foundation
import LaneworkProtocol

/// One conversation as the chat and its details screen know it: the desktop's session item and the
/// name of its project.
public struct SessionRow: Hashable, Identifiable, Sendable {
    public let item: SessionItem
    public let projectName: String?
    public var id: String { item.id }

    /// Read only: a conductor runs it, or a terminal does. Neither accepts a send or a stop.
    public var isReadOnly: Bool { item.managed || item.status == .terminal }
}

/// Words for what can go wrong with a session. The sentences live in `UserMessage`.
public enum SessionsMessage {
    public static func text(for error: any Error) -> String {
        UserMessage.text(for: error, subject: .session)
    }

    public static func text(for body: ErrorBody) -> String {
        UserMessage.text(for: body, subject: .session)
    }
}
