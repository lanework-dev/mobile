import Foundation
import Observation

/// The "Require Face ID to open" setting. On unless the person turned it off.
public struct AppLockSettings {
    public static let requireFaceIDKey = "dev.lanework.mobile.require-face-id"
    /// The value before the person changes it.
    public static let requireFaceIDDefault = true

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var requireFaceID: Bool {
        get { defaults.object(forKey: Self.requireFaceIDKey) as? Bool ?? Self.requireFaceIDDefault }
        nonmutating set { defaults.set(newValue, forKey: Self.requireFaceIDKey) }
    }
}

/// The app lock: with "Require Face ID to open" on, the app opens locked and locks again whenever
/// it goes to the background. Unlocking asks Face ID, Touch ID or the passcode.
///
/// When the scene becomes active the lock asks once by itself; a cancelled check is not asked
/// again by itself (the prompt makes the scene inactive and active again, which would loop), so
/// the person taps Unlock instead. Nothing behind the lock (the cached sessions, the connection)
/// should start before ``sceneDidBecomeActive()`` returns true.
@MainActor
@Observable
public final class AppLock {
    public private(set) var isLocked: Bool
    public private(set) var isAuthenticating = false
    /// The last unlock was cancelled or failed.
    public private(set) var unlockFailed = false

    @ObservationIgnored private let isRequired: () -> Bool
    @ObservationIgnored private let authenticate: () async -> Bool
    /// The lock asks by itself on the next activation (set on launch and on each background).
    @ObservationIgnored private var promptDue: Bool

    /// - Parameters:
    ///   - isRequired: reads the setting (``AppLockSettings/requireFaceID`` in the app).
    ///   - authenticate: shows the check; true when it passed.
    public init(isRequired: @escaping () -> Bool, authenticate: @escaping () async -> Bool) {
        self.isRequired = isRequired
        self.authenticate = authenticate
        let locked = isRequired()
        isLocked = locked
        promptDue = locked
    }

    /// A lock that is never required (previews and the UI test build).
    public static func disabled() -> AppLock {
        AppLock(isRequired: { false }, authenticate: { true })
    }

    /// The scene went to the background: lock when the setting is on.
    public func sceneDidEnterBackground() {
        guard isRequired() else { return }
        isLocked = true
        unlockFailed = false
        promptDue = true
    }

    /// The scene became active: asks once when a check is due. True when the app is open.
    @discardableResult
    public func sceneDidBecomeActive() async -> Bool {
        if isLocked, !isRequired() {
            // The setting went off while locked (it cannot be reached while locked, but be safe).
            isLocked = false
        }
        if isLocked, promptDue {
            promptDue = false
            await unlock()
        }
        return !isLocked
    }

    /// Asks for Face ID now (the Unlock button). Does nothing when open or a check is showing.
    public func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if await authenticate() {
            isLocked = false
            unlockFailed = false
        } else {
            unlockFailed = true
        }
    }
}
