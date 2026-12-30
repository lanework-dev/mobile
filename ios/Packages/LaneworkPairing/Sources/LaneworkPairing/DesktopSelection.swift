import Foundation

/// Remembers which paired desktop the app works with, so a relaunch reopens on it. The id is not
/// a secret; it is the desktop's public id.
public protocol DesktopSelectionStore: Sendable {
    func selectedId() -> String?
    func setSelectedId(_ id: String?)
}

/// `UserDefaults`-backed selection.
public struct UserDefaultsDesktopSelection: DesktopSelectionStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "dev.lanework.mobile.selected-desktop") {
        self.defaults = defaults
        self.key = key
    }

    public func selectedId() -> String? { defaults.string(forKey: key) }

    public func setSelectedId(_ id: String?) {
        if let id { defaults.set(id, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

/// An in-memory fake for tests, previews and the UI test build.
public final class InMemoryDesktopSelection: DesktopSelectionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var id: String?

    public init(_ id: String? = nil) { self.id = id }

    public func selectedId() -> String? { lock.withLock { id } }
    public func setSelectedId(_ id: String?) { lock.withLock { self.id = id } }
}
