import Foundation
import LaneworkProtocol
import Observation

/// Destinations pushed onto the root `NavigationStack` from Home's Settings screen and the screens after it.
/// A conversation is named by its id, so a route is plain data a deep link can build.
public enum ShellRoute: Hashable, Sendable {
    /// The pairing flow for another desktop, pushed once the Settings sheet is gone.
    case addDesktop
    /// What is known about the Assistant's conversation, pushed from its chat.
    case details(String)
}

/// The one router: every content screen is a `ShellRoute` pushed on the root stack, and the one
/// exception to "no sheets" is the approval sheet (a passkey-style dialog), held here and shown
/// once at the app root. Settings, Approvals and the project picker are the page sheets.
@MainActor
@Observable
public final class ShellModel {
    public var path: [ShellRoute] = []
    /// The card the approval sheet shows; nil when it is closed.
    public var approvalSheet: PermissionCardView?
    /// The Settings sheet is open over Home (`.sheet(isPresented:)`, `.large`, like Approvals). Home's
    /// composer watches it to put the keyboard away and to bring it back.
    public var isSettingsOpen = false
    /// Closing Settings by itself gives the keyboard back; leaving for another screen does not.
    public private(set) var restoresKeyboardOnClose = true
    /// What Settings was closed for. It runs once the sheet is gone, so the push or the next sheet
    /// never starts under a sheet that is still on its way down.
    private var afterSettings: ShellRoute?

    /// The Approvals sheet is open. It is a sheet, not a route: the one list of what waits on the
    /// user, over whatever screen they were on.
    public var isApprovalsOpen = false

    /// The project picker sheet is open over Home (a page sheet like Settings and Approvals).
    public var isProjectPickerOpen = false

    /// Something covers Home, so its composer gives up the keyboard.
    public var coversHome: Bool { isSettingsOpen || isApprovalsOpen || isProjectPickerOpen }

    public init() {}

    public func push(_ route: ShellRoute) {
        guard path.last != route else { return }
        path.append(route)
    }

    /// Opens the approval sheet for `card`. Face ID is asked by Allow once inside the sheet.
    public func openApproval(_ card: PermissionCardView) {
        approvalSheet = card
    }

    public func closeApproval() {
        approvalSheet = nil
    }

    /// Closes the sheet when its card is no longer waiting (answered here or on the Mac).
    public func reconcile(waiting ids: [String]) {
        if let card = approvalSheet, !ids.contains(card.id) { approvalSheet = nil }
    }

    /// Pops `route` and everything pushed after it. Nothing happens when it is not on the path.
    public func pop(through route: ShellRoute) {
        guard let index = path.lastIndex(of: route) else { return }
        path.removeSubrange(index...)
    }

    /// Opens Settings. Only Home (the root of the stack) has it.
    public func openSettings() {
        guard path.isEmpty, !isSettingsOpen else { return }
        restoresKeyboardOnClose = true
        afterSettings = nil
        isSettingsOpen = true
    }

    public func closeSettings() {
        afterSettings = nil
        isSettingsOpen = false
    }

    /// Closes Settings and pushes `route` once the sheet is gone (the pairing flow).
    public func leaveSettings(for route: ShellRoute) {
        guard isSettingsOpen else { return push(route) }
        restoresKeyboardOnClose = false
        afterSettings = route
        isSettingsOpen = false
    }

    /// The sheet's `onDismiss`: runs what Settings was closed for, however it was closed.
    func settingsDidDismiss() {
        defer { afterSettings = nil }
        if let route = afterSettings { push(route) }
    }

    /// Opens the Approvals sheet over the current screen.
    public func openApprovals() {
        guard !isApprovalsOpen else { return }
        restoresKeyboardOnClose = true
        isApprovalsOpen = true
    }

    public func closeApprovals() {
        isApprovalsOpen = false
    }

    /// Opens the project picker. Only Home (the root of the stack) has it, and never over another sheet.
    public func openProjectPicker() {
        guard path.isEmpty, !coversHome else { return }
        restoresKeyboardOnClose = true
        isProjectPickerOpen = true
    }

    public func closeProjectPicker() {
        isProjectPickerOpen = false
    }
}
