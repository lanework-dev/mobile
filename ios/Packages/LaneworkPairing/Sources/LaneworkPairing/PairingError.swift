import Foundation

/// Errors from this module. Cases carry field names and codes, never values:
/// a code, a pin or a key must not end up in a message.
public enum PairingError: Error, Equatable, Sendable {
    /// The text is not a `lanework://pair` link.
    case notAPairingLink
    /// The link uses a protocol version this build cannot speak.
    case unsupportedVersion(Int)
    case missingField(PairingLink.Field)
    case invalidField(PairingLink.Field)
    case duplicateField(PairingLink.Field)
    /// The code is older than its 15 minute window.
    case expiredCode
    /// The server key does not match the pinned one. A hard stop.
    case pinMismatch
    /// The device key could not be created, found or used.
    case keyUnavailable
    case signingFailed
    /// A Keychain call failed with this status.
    case keychain(Int32)
    /// Stored data could not be decoded.
    case corruptRecord
}

extension PairingError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAPairingLink: "This is not a Lanework pairing link."
        case .unsupportedVersion: "This pairing link needs a newer version of the app."
        case .missingField: "The pairing link is incomplete."
        case .invalidField, .duplicateField: "The pairing link is damaged."
        case .expiredCode: "The pairing code has expired. Make a new one on your Mac."
        case .pinMismatch: "This is not your Mac."
        case .keyUnavailable: "The device key is not available."
        case .signingFailed: "Signing failed."
        case .keychain: "The Keychain could not be used."
        case .corruptRecord: "A saved pairing record is damaged."
        }
    }
}
