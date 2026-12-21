import CryptoKit
import Foundation

/// Where a device key lives.
public enum DeviceKeyProtection: String, Equatable, Sendable {
    /// Secure Enclave, not exportable, `.userPresence` on each signature.
    case secureEnclave
    /// A software P-256 key in the Keychain (simulators and devices without the enclave).
    case keychain
}

/// The public half of the device key, as the desktop stores it.
public struct DevicePublicKey: Equatable, Sendable {
    /// The uncompressed X9.63 point: `0x04 || x || y`, 65 bytes.
    public let x963: Data

    public init(x963: Data) throws {
        guard (try? P256.Signing.PublicKey(x963Representation: x963)) != nil else {
            throw PairingError.keyUnavailable
        }
        self.x963 = x963
    }

    /// For points that CryptoKit itself produced, which are valid by construction.
    init(unverified x963: Data) { self.x963 = x963 }

    /// The 32-byte x coordinate.
    public var x: Data { x963.subdata(in: 1..<33) }
    /// The 32-byte y coordinate.
    public var y: Data { x963.subdata(in: 33..<65) }

    /// `x || y`: the X9.63 point without its leading `0x04`, 64 bytes. This is
    /// what the pairing proof and the SAS hash, never the 65-byte form.
    public var coordinates: Data { x + y }

    /// The key as a JWK (`kty`, `crv`, `x`, `y`), the form sent to `POST /v1/pair`
    /// as `devicePublicKey`.
    public var jwk: JWK {
        JWK(kty: "EC", crv: "P-256", x: Base64URL.encode(x), y: Base64URL.encode(y))
    }

    /// The RFC 7638 thumbprint (`jkt`): base64url of the SHA-256 of the JSON
    /// `{"crv":"P-256","kty":"EC","x":"...","y":"..."}`, members in exactly that
    /// order and no whitespace. 43 characters.
    public var thumbprint: String {
        let json = #"{"crv":"P-256","kty":"EC","x":"\#(Base64URL.encode(x))","y":"\#(Base64URL.encode(y))"}"#
        return Base64URL.encode(Data(SHA256.hash(data: Data(json.utf8))))
    }

    public struct JWK: Codable, Equatable, Sendable {
        public let kty: String
        public let crv: String
        public let x: String
        public let y: String
    }
}

/// A P-256 signing key. The private half never leaves the implementation.
public protocol DeviceSigningKey: Sendable {
    var protection: DeviceKeyProtection { get }
    var publicKey: DevicePublicKey { get }
    /// Signs with ES256. The result is the 64-byte `r || s` form a JWS uses.
    /// A key with `.userPresence` asks the user (Face ID, Touch ID or passcode).
    func sign(_ message: Data) async throws -> Data
    /// Ends the Face ID authorisation this key is bound to, so its next signature prompts (or fails
    /// when it cannot prompt). Nothing for a key that needs no authorisation.
    func invalidateAuthorization()
}

extension DeviceSigningKey {
    public func invalidateAuthorization() {}
}

/// Keeps the one device key of this install.
public protocol DeviceKeyStore: Sendable {
    /// The stored key, or nil when none was created yet.
    func existingKey() async throws -> (any DeviceSigningKey)?
    /// Creates a new key and replaces any stored one.
    func createKey() async throws -> any DeviceSigningKey
    func deleteKey() async throws
}

extension DeviceKeyStore {
    public func loadOrCreateKey() async throws -> any DeviceSigningKey {
        if let key = try await existingKey() { return key }
        return try await createKey()
    }
}

// MARK: - In-memory fake

/// A software key for tests and previews. Never persisted.
public struct SoftwareDeviceKey: DeviceSigningKey {
    private let privateKey: P256.Signing.PrivateKey

    public init() { privateKey = P256.Signing.PrivateKey() }

    init(privateKey: P256.Signing.PrivateKey) { self.privateKey = privateKey }

    public var protection: DeviceKeyProtection { .keychain }

    public var publicKey: DevicePublicKey {
        DevicePublicKey(unverified: privateKey.publicKey.x963Representation)
    }

    public func sign(_ message: Data) async throws -> Data {
        do {
            return try privateKey.signature(for: message).rawRepresentation
        } catch {
            throw PairingError.signingFailed
        }
    }
}

public actor InMemoryDeviceKeyStore: DeviceKeyStore {
    private var key: SoftwareDeviceKey?

    public init(key: SoftwareDeviceKey? = nil) { self.key = key }

    public func existingKey() async throws -> (any DeviceSigningKey)? { key }

    public func createKey() async throws -> any DeviceSigningKey {
        let created = SoftwareDeviceKey()
        key = created
        return created
    }

    public func deleteKey() async throws { key = nil }
}
