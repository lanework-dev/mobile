import Foundation
import Security

/// A thin wrapper over generic-password Keychain items under one service.
/// Items are `ThisDeviceOnly` and readable only while the device is unlocked.
struct KeychainItems: Sendable {
    let service: String

    private func base(account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    func set(_ data: Data, account: String) throws {
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(base(account: account) as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = base(account: account)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw PairingError.keychain(added) }
        default:
            throw PairingError.keychain(status)
        }
    }

    func get(account: String) throws -> Data? {
        var query = base(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw PairingError.keychain(status)
        }
    }

    func getAll() throws -> [Data] {
        var query = base()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? [Data] ?? []
        case errSecItemNotFound: return []
        default: throw PairingError.keychain(status)
        }
    }

    func remove(account: String) throws {
        let status = SecItemDelete(base(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PairingError.keychain(status)
        }
    }

    /// Deletes every item under the service.
    func removeAll() throws {
        let status = SecItemDelete(base() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PairingError.keychain(status)
        }
    }
}
