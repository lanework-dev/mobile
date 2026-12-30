import Foundation
import LaneworkProtocol
import LaneworkTransport

/// A command typed after "/" in the Assistant's composer.
enum AssistantSlashCommand: String, CaseIterable, Identifiable, Sendable {
    case clear
    case wrapup

    var id: String { rawValue }

    /// What the reader types and sees.
    var title: String {
        switch self {
        case .clear: "/clear"
        case .wrapup: "/wrap up"
        }
    }

    var detail: String {
        switch self {
        case .clear: "Start a fresh conversation"
        case .wrapup: "Write a handoff, then start fresh"
        }
    }

    var symbol: String {
        switch self {
        case .clear: "sparkles"
        case .wrapup: "doc.text"
        }
    }

    /// The capability the desktop must have named for the command to exist.
    var capability: String {
        switch self {
        case .clear: Capability.assistantClear
        case .wrapup: Capability.assistantWrapup
        }
    }

    /// Commands whose title starts with what was typed, ignoring case and a space. "/" lists all.
    static func matching(
        _ draft: String, among available: [AssistantSlashCommand]
    ) -> [AssistantSlashCommand] {
        guard draft.hasPrefix("/") else { return [] }
        let typed = draft.lowercased().replacingOccurrences(of: " ", with: "")
        return available.filter { $0.title.replacingOccurrences(of: " ", with: "").hasPrefix(typed) }
    }

    /// The command a draft names exactly, if the desktop has it.
    static func exact(
        _ draft: String, among available: [AssistantSlashCommand]
    ) -> AssistantSlashCommand? {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return available.first { $0.title == typed }
    }
}

/// The sentences for a clear or wrap-up that did not work.
enum AssistantCommandMessage {
    static let answering = "Assistant is still answering. Try again when it finishes."
    static let rateLimited = "You can clear or wrap up 3 times an hour. Try again later."
    static let generic = "Could not do that. Try again."

    /// `internal` carries the desktop's own sentence.
    static func text(for error: any Error) -> String {
        if let body = error as? ErrorBody {
            switch body.code {
            case .busy: return answering
            case .rateLimited: return rateLimited
            case .internal: return body.message.isEmpty ? generic : body.message
            case .gone: return "There is nothing to clear, or the project is not shared any more."
            case .unsupportedCapability, .unsupportedMethod:
                return "Update Lanework on your Mac to use this command."
            case .forbiddenScope, .unauthorized: return UserMessage.notAllowed
            case .unknown: return body.retryable ? generic : body.message
            default: return SessionsMessage.text(for: body)
            }
        }
        if let transport = error as? TransportError, case .timeout = transport {
            return UserMessage.didNotAnswer
        }
        return SessionsMessage.text(for: error)
    }

    /// Whether Retry makes sense: a failed wrap-up with a handoff error is final, `busy` is not looped.
    static func canRetry(_ error: any Error) -> Bool {
        guard let body = error as? ErrorBody else { return true }
        switch body.code {
        case .internal: return true
        case .busy, .rateLimited, .gone, .unsupportedCapability, .unsupportedMethod,
            .forbiddenScope, .unauthorized:
            return false
        default: return body.retryable
        }
    }
}
