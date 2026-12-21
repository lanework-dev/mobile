import Foundation
import Observation

/// Destinations pushed onto the root `NavigationStack` from Home's menu or approvals avatar.
public enum ShellRoute: Hashable, Sendable {
    case menu
    case sessions
    case approvals
    case desktops
    case settings
}

/// Coordinates push navigation from Assistant Home.
@MainActor
@Observable
public final class ShellModel {
    public var path: [ShellRoute] = []

    public init() {}

    public func openMenu() {
        guard path.last != .menu else { return }
        path.append(.menu)
    }

    public func openApprovals() {
        guard path.last != .approvals else { return }
        path.append(.approvals)
    }

    public func navigate(to destination: ShellRoute) {
        path.append(destination)
    }

    public func needsYouCount(approvals: ApprovalsModel?) -> Int {
        approvals?.count ?? 0
    }
}

/// Derives a friendly greeting from the paired Mac's name without inventing personal data.
enum HomeGreeting {
    static func text(desktopName: String?) -> String {
        guard let raw = desktopName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
        else {
            return "What's the vibe?"
        }
        // e.g. "Phuong's Mac" -> "Phuong"
        if let range = raw.range(of: "'s ", options: .caseInsensitive) {
            let owner = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !owner.isEmpty { return "What's the vibe, \(owner)?" }
        }
        return "What's the vibe?"
    }

    static func avatarInitial(desktopName: String?) -> String? {
        guard let raw = desktopName?.trimmingCharacters(in: .whitespacesAndNewlines),
            let first = raw.first, first.isLetter
        else {
            return nil
        }
        return String(first).uppercased()
    }
}
