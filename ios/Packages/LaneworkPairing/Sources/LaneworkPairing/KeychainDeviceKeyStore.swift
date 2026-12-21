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
    /// later signature in this launch goes without another prompt. A software key needs none.
    /// Throws the `LAError` when the user cancels. Nil when no key was created yet.
    public func authorizedKey(reason: String) async throws -> (any DeviceSigningKey)? {
        guard let stored = try items.get(account: Self.account), let tag = stored.first else {
            return nil
        }
        guard tag == Self.enclaveTag else { return try await existingKey() }
        let context = LAContext()
        _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        do {
            return EnclaveDeviceKey(
                privateKey: try SecureEnclave.P256.Signing.PrivateKey(
                    dataRepresentation: stored.dropFirst(), authenticationContext: context))
        } catch {
            throw PairingError.keyUnavailable
        }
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
}
