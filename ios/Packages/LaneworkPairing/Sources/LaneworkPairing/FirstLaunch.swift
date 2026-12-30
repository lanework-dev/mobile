import Foundation

/// Deletes the device key and the pinned desktops on the first launch after an install.
///
/// iOS keeps Keychain items after the app is deleted, so a reinstall would find the old pairing and
/// reconnect, while the person believes deleting the app removed it. The app's sandbox (its
/// `UserDefaults` and files) is deleted with the app, which is how a new install is told apart.
///
/// A normal upgrade must never wipe. A build from before this flag existed has no flag either,
/// so a missing flag alone is not enough: the reset runs only when the sandbox also shows no sign of
/// an earlier launch (`hasEarlierData`, the caller checks the store files and the saved selection).
/// The flag is written on the first launch, and on every launch that finds it missing.
public struct FirstLaunchReset {
    /// What the flag says.
    public enum State: String, Sendable {
        /// The Keychain was dealt with on this install: never wipe again.
        case done
        /// A new install whose wipe failed (the Keychain was locked, for example): try again.
        case resetPending = "reset-pending"
    }

    /// What ``run(wipe:)`` did.
    public enum Outcome: Equatable, Sendable {
        /// The flag was already there.
        case alreadyDone
        /// No flag, but the sandbox holds earlier data: an upgrade. Flag written, nothing deleted.
        case upgradeKept
        /// A new install: the Keychain items were deleted.
        case wiped
        /// A new install whose wipe failed; the next launch tries again.
        case wipeFailed
    }

    public static let defaultKey = "dev.lanework.mobile.install-state"

    private let defaults: UserDefaults
    private let key: String
    private let hasEarlierData: () -> Bool

    /// - Parameter hasEarlierData: true when the sandbox holds anything an earlier launch wrote.
    ///   Asked only when the flag is missing.
    public init(
        defaults: UserDefaults = .standard, key: String = Self.defaultKey,
        hasEarlierData: @escaping () -> Bool
    ) {
        self.defaults = defaults
        self.key = key
        self.hasEarlierData = hasEarlierData
    }

    /// The flag now, nil when missing.
    public var state: State? { defaults.string(forKey: key).flatMap(State.init(rawValue:)) }

    /// Runs once at launch, before anything reads the Keychain or creates files.
    @discardableResult
    public func run(wipe: () throws -> Void) -> Outcome {
        switch state {
        case .done:
            return .alreadyDone
        case .resetPending:
            return attemptWipe(wipe)
        case nil:
            // An unknown value is treated as missing, and so is decided again.
            if hasEarlierData() {
                defaults.set(State.done.rawValue, forKey: key)
                return .upgradeKept
            }
            return attemptWipe(wipe)
        }
    }

    private func attemptWipe(_ wipe: () throws -> Void) -> Outcome {
        do {
            try wipe()
            defaults.set(State.done.rawValue, forKey: key)
            return .wiped
        } catch {
            defaults.set(State.resetPending.rawValue, forKey: key)
            return .wipeFailed
        }
    }
}

extension FirstLaunchReset {
    /// Whether the sandbox shows an earlier launch: a saved desktop selection, or anything in
    /// Application Support (every launch so far creates the SwiftData store there).
    public static func sandboxHasEarlierData(
        defaults: UserDefaults = .standard,
        selectionKey: String = "dev.lanework.mobile.selected-desktop",
        fileManager: FileManager = .default
    ) -> Bool {
        if defaults.object(forKey: selectionKey) != nil { return true }
        guard
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            let contents = try? fileManager.contentsOfDirectory(atPath: support.path)
        else { return false }
        return !contents.isEmpty
    }
}
