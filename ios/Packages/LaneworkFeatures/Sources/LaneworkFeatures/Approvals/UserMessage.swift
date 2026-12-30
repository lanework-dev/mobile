import Foundation
import LaneworkProtocol
import LaneworkTransport

/// Every sentence the app says about something that went wrong, in one table. `SessionsMessage`
/// and `ApprovalsMessage` only pick the subject. Words for what can go wrong: short, calm, never
/// the desktop's own text, never a secret.
enum UserMessage {
    /// What the failed action was about; only the "read only" sentence differs.
    enum Subject {
        case session
        case prompt
    }

    static let faceIDCancelled = "Face ID was cancelled. Nothing was sent."
    static let proofFailed = "This phone could not confirm it is you. Nothing was sent."
    static let unreachable = "Your Mac is not reachable."
    static let unreachableNotSent = "Your Mac is not reachable. Nothing was sent."
    static let didNotAnswer = "Your Mac did not answer. Try again."
    static let notAllowed = "This phone is not allowed to do that."
    static let rateLimited = "Too many requests. Try again in a moment."
    static let notReady = "Your Mac is not ready yet. Try again in a moment."
    static let revoked = "Your Mac removed this phone. Pair again to continue."
    static let generic = "Something went wrong. Try again."
    static let sessionManaged = "A conductor runs this session, so it is read only."
    static let promptManaged = "A conductor manages this prompt, so it is read only."
    static let terminal = "A terminal runs this session, so Lanework cannot send to it."
    static let gone = "This session is no longer on your Mac."
    static let tooLarge = "That message is too long."

    static func text(for error: any Error, subject: Subject) -> String {
        if let body = error as? ErrorBody { return text(for: body, subject: subject) }
        switch error as? TransportError {
        case .authenticationCancelled: return faceIDCancelled
        case .proofFailed: return proofFailed
        case .notConnected: return subject == .prompt ? unreachableNotSent : unreachable
        case .connectionLost, .network, .timeout: return subject == .prompt ? didNotAnswer : unreachable
        default: return generic
        }
    }

    static func text(for body: ErrorBody, subject: Subject) -> String {
        switch body.code {
        case .managed: subject == .prompt ? promptManaged : sessionManaged
        case .terminal: terminal
        case .forbiddenScope, .unauthorized: notAllowed
        case .gone: gone
        case .rateLimited: rateLimited
        case .notReady: notReady
        case .tooLarge: tooLarge
        case .revoked: revoked
        default: generic
        }
    }
}

/// A wire timestamp (ISO 8601, with or without fractional seconds) as a `Date`.
enum WireDate {
    nonisolated static func instant(_ iso: String) -> Date {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? fractional.parse(iso)) ?? (try? Date.ISO8601FormatStyle().parse(iso))
            ?? .distantPast
    }
}
