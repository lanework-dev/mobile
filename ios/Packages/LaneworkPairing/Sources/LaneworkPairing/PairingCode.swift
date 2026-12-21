import Foundation

/// The single-use pairing code from the link fragment.
///
/// 128 random bits as RFC 4648 base32 without padding: 26 characters of A-Z
/// and 2-7. It is upper case on the wire and in every signed byte. The desktop
/// refuses lower case, so this type upper-cases typed or pasted input itself.
/// Spec: `src/mobile/pairing.ts` (`PAIRING_SECRET_PATTERN`) in the contracts repo.
public struct PairingCode: Equatable, Hashable, Sendable {
    public static let length = 26

    /// The canonical (upper case) text. It is the secret: do not print it.
    public let rawValue: String

    public init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // ASCII only, so upper-casing cannot change the length (for example "ß").
        guard trimmed.allSatisfy(\.isASCII) else { throw PairingError.invalidField(.code) }
        let canonical = trimmed.uppercased()
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        guard canonical.count == Self.length, canonical.allSatisfy({ alphabet.contains($0) }) else {
            throw PairingError.invalidField(.code)
        }
        rawValue = canonical
    }
}

extension PairingCode: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "PairingCode(redacted)" }
    public var debugDescription: String { description }
}

/// The SHA-256 of the desktop's SubjectPublicKeyInfo, pinned at pairing.
///
/// The link carries it as `k`: unpadded base64url of the SHA-256 of the
/// certificate's SubjectPublicKeyInfo DER, 43 characters (`src/mobile/pairing.ts`).
public struct SPKIPin: Equatable, Hashable, Sendable, Codable {
    public static let byteCount = 32

    public let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == Self.byteCount else { throw PairingError.invalidField(.pin) }
        self.bytes = bytes
    }

    public init(encoded text: String) throws {
        guard let data = Base64URL.decode(text) else { throw PairingError.invalidField(.pin) }
        try self.init(bytes: data)
    }

    public var encoded: String { Base64URL.encode(bytes) }

    /// Compares the hash of the key the server presented. A mismatch is a hard stop.
    public func verify(serverSPKIHash hash: Data) throws {
        guard hash == bytes else { throw PairingError.pinMismatch }
    }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(encoded: text)
        } catch {
            throw PairingError.corruptRecord
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(encoded)
    }
}

extension SPKIPin: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "SPKIPin(redacted)" }
    public var debugDescription: String { description }
}

/// How long a code lives, counted from when the phone scanned or pasted it.
///
/// The link has no expiry field, and the desktop starts its
/// 15 minutes before the phone sees the code (`src/mobile/pairing.ts`). The phone window is therefore a
/// conservative local cut-off for a stale QR. The desktop stays the authority
/// and answers `closed` for a wrong or expired code.
public struct PairingAttempt: Equatable, Sendable {
    public static let codeLifetime: TimeInterval = 15 * 60

    public let link: PairingLink
    public let openedAt: Date

    public init(link: PairingLink, openedAt: Date) {
        self.link = link
        self.openedAt = openedAt
    }

    public func isExpired(at now: Date) -> Bool {
        now.timeIntervalSince(openedAt) >= Self.codeLifetime
    }

    public func checkNotExpired(at now: Date) throws {
        if isExpired(at: now) { throw PairingError.expiredCode }
    }
}
