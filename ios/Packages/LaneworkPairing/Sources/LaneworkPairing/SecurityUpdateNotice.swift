import Foundation

/// Remembers that the device key was replaced, so the pairing screen says why the phone must pair
/// again, even after the app was closed before the person did. Cleared when pairing succeeds.
public struct SecurityUpdateNotice: @unchecked Sendable {
    public static let defaultKey = "dev.lanework.mobile.security-update-notice"

    /// What the pairing screen says.
    public static let message = "Security was updated. Pair your Mac again."

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = Self.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public var isPending: Bool { defaults.bool(forKey: key) }

    public func markPending() { defaults.set(true, forKey: key) }

    public func clear() { defaults.removeObject(forKey: key) }
}
