import CryptoKit
import Foundation
import Security

/// The real device key store: a Secure Enclave P-256 key where the device has an enclave,
/// otherwise a software key in the Keychain.
///
/// The enclave key is not exportable and `ThisDeviceOnly`, usable while the phone is unlocked, and
/// it needs **no** Face ID, Touch ID or passcode to sign: connecting must not prompt. Face ID is
/// the app's own check before an Allow once (see `LaunchSigner.StepUp`).
///
/// Storage: one Keychain item. The first byte tells the kind, the rest is the
/// CryptoKit representation (for the enclave this is an opaque blob that only
/// this device can use, not the key itself).
public struct KeychainDeviceKeyStore: DeviceKeyStore {
    private static let account = "device-key"
    /// An enclave key made with `.userPresence` by an earlier build: every signature prompts.
    private static let legacyEnclaveTag: UInt8 = 0x01
    private static let softwareTag: UInt8 = 0x02
    /// An enclave key that signs without a prompt.
    private static let enclaveTag: UInt8 = 0x03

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
            case Self.enclaveTag, Self.legacyEnclaveTag:
                // A legacy key still loads, and the system then asks Face ID on each signature.
                // The app replaces it at launch (``hasLegacyKey()``); this keeps it working if
                // that did not succeed.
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

    /// Whether the stored key is an enclave key from before the prompt-free key (made with
    /// `.userPresence`): it cannot sign without Face ID, so the app replaces it and the phone pairs again.
    public func hasLegacyKey() -> Bool {
        guard let stored = try? items.get(account: Self.account) else { return false }
        return stored.first == Self.legacyEnclaveTag
    }

    /// Where the stored key lives, without loading it or prompting. Nil when there is none.
    public func storedProtection() -> DeviceKeyProtection? {
        guard let stored = try? items.get(account: Self.account), let tag = stored.first else {
            return nil
        }
        switch tag {
        case Self.enclaveTag, Self.legacyEnclaveTag: return .secureEnclave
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
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.privateKeyUsage], &error)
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
