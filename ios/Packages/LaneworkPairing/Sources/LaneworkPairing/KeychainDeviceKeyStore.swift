import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The real device key store: a Secure Enclave P-256 key with `.userPresence`
/// where the device has an enclave, otherwise a software key in the Keychain.
///
/// Storage: one Keychain item. The first byte tells the kind, the rest is the
/// CryptoKit representation (for the enclave this is an opaque blob that only
/// this device can use, not the key itself).
public struct KeychainDeviceKeyStore: DeviceKeyStore {
    private static let account = "device-key"
    private static let enclaveTag: UInt8 = 0x01
    private static let softwareTag: UInt8 = 0x02

    private let items: KeychainItems
    private let useSecureEnclave: Bool

    /// - Parameter useSecureEnclave: pass false to force the Keychain fallback.
    public init(service: String = "dev.lanework.mobile.device-key", useSecureEnclave: Bool = true) {
        items = KeychainItems(service: service)
        self.useSecureEnclave = useSecureEnclave
    }

    public func existingKey() async throws -> (any DeviceSigningKey)? {
        guard let stored = try items.get(account: Self.account), let tag = stored.first else {
            return nil
        }
        let body = stored.dropFirst()
        do {
            switch tag {
            case Self.enclaveTag:
                return EnclaveDeviceKey(
                    privateKey: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: body))
            case Self.softwareTag:
                return SoftwareDeviceKey(
                    privateKey: try P256.Signing.PrivateKey(rawRepresentation: body))
            default:
                throw PairingError.corruptRecord
            }
        } catch let error as PairingError {
            throw error
        } catch {
            throw PairingError.keyUnavailable
        }
    }

    /// The stored key, bound to one successful Face ID, Touch ID or passcode check, so every
    /// later signature goes without another prompt until the key's authorisation is invalidated
    /// (``DeviceSigningKey/invalidateAuthorization()``). A software key needs none.
    ///
    /// - Parameter context: a context to use instead of a new one. One that was already evaluated
    ///   (the app lock's unlock) is not asked again, so unlocking and connecting is one prompt.
    /// Throws the `LAError` when the user cancels. Nil when no key was created yet.
    public func authorizedKey(
        reason: String, context: LAContext? = nil
    ) async throws -> (any DeviceSigningKey)? {
        guard let stored = try items.get(account: Self.account), let tag = stored.first else {
            return nil
        }
        guard tag == Self.enclaveTag else { return try await existingKey() }
        let context = context ?? LAContext()
        _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        do {
            return EnclaveDeviceKey(
                privateKey: try SecureEnclave.P256.Signing.PrivateKey(
                    dataRepresentation: stored.dropFirst(), authenticationContext: context),
                authorization: AuthorizationContext(context))
        } catch {
            throw PairingError.keyUnavailable
        }
    }

    /// Where the stored key lives, without loading it or prompting. Nil when there is none.
    public func storedProtection() -> DeviceKeyProtection? {
        guard let stored = try? items.get(account: Self.account), let tag = stored.first else {
            return nil
        }
        switch tag {
        case Self.enclaveTag: return .secureEnclave
        case Self.softwareTag: return .keychain
        default: return nil
        }
    }

    /// Deletes the device key, whatever its kind (the first launch after an install).
    public func removeAll() throws {
        try items.removeAll()
    }

    public func createKey() async throws -> any DeviceSigningKey {
        try items.remove(account: Self.account)
        if useSecureEnclave && SecureEnclave.isAvailable {
            return try createEnclaveKey()
        }
        let key = P256.Signing.PrivateKey()
        try items.set(Data([Self.softwareTag]) + key.rawRepresentation, account: Self.account)
        return SoftwareDeviceKey(privateKey: key)
    }

    public func deleteKey() async throws {
        try items.remove(account: Self.account)
    }

    private func createEnclaveKey() throws -> EnclaveDeviceKey {
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                [.privateKeyUsage, .userPresence], &error)
        else { throw PairingError.keyUnavailable }
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
            try items.set(Data([Self.enclaveTag]) + key.dataRepresentation, account: Self.account)
            return EnclaveDeviceKey(privateKey: key)
        } catch let error as PairingError {
            throw error
        } catch {
            throw PairingError.keyUnavailable
        }
    }
}

struct EnclaveDeviceKey: DeviceSigningKey {
    let privateKey: SecureEnclave.P256.Signing.PrivateKey
    /// The check this key is bound to; nil for a key that asks on each signature.
    var authorization: AuthorizationContext?

    var protection: DeviceKeyProtection { .secureEnclave }

    var publicKey: DevicePublicKey {
        DevicePublicKey(unverified: privateKey.publicKey.x963Representation)
    }

    func sign(_ message: Data) async throws -> Data {
        do {
            return try privateKey.signature(for: message).rawRepresentation
        } catch {
            throw PairingError.signingFailed
        }
    }

    func invalidateAuthorization() {
        authorization?.invalidate()
    }
}

/// An `LAContext` that can be handed between actors. `LAContext` is not `Sendable`, but
/// `invalidate()` may be called from any thread, and nothing else is done with it here.
public final class AuthorizationContext: @unchecked Sendable {
    public let context: LAContext

    public init(_ context: LAContext) { self.context = context }

    public func invalidate() { context.invalidate() }
}

/// Hands the app lock's passed check to the next key load, so unlocking and connecting is one
/// prompt. Taken once; ``clear()`` invalidates one that was never taken.
public final class AuthorizationHandoff: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: AuthorizationContext?

    public init() {}

    public func put(_ context: AuthorizationContext) {
        let old = lock.withLock {
            defer { pending = context }
            return pending
        }
        old?.invalidate()
    }

    public func take() -> AuthorizationContext? {
        lock.withLock {
            defer { pending = nil }
            return pending
        }
    }

    public func clear() { take()?.invalidate() }
}
