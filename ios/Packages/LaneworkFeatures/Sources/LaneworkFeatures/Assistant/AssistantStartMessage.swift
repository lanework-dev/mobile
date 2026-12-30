import Foundation
import LaneworkProtocol
import LaneworkTransport

/// The sentence under the Start Assistant button when `assistant.start` fails.
enum AssistantStartMessage {
    /// A timeout is not "unreachable": the Mac may have done it, and Retry replays the same answer.
    static func text(for error: any Error) -> String {
        if let body = error as? ErrorBody {
            switch body.code {
            case .unsupportedCapability, .unsupportedMethod:
                return "Update Lanework on your Mac to start the Assistant."
            case .gone: return "This project is not shared with your phone any more."
            case .forbiddenScope, .unauthorized: return UserMessage.notAllowed
            case .internal: return "Your Mac could not start the Assistant. Check its model."
            default: return SessionsMessage.text(for: body)
            }
        }
        if let transport = error as? TransportError, case .timeout = transport {
            return UserMessage.didNotAnswer
        }
        return SessionsMessage.text(for: error)
    }

    /// An older Mac: hide the button instead of offering a Retry that cannot work.
    static func isUnsupported(_ error: any Error) -> Bool {
        guard let body = error as? ErrorBody else { return false }
        return body.code == .unsupportedCapability || body.code == .unsupportedMethod
    }
}
