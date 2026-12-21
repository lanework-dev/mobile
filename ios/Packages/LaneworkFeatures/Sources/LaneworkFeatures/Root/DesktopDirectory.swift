import Foundation
import LaneworkPairing
import Observation

/// The paired desktops and which one is selected: the list, the choice, its persistence and the
/// switcher's own state. It never connects; ``DesktopSession`` does.
@MainActor
@Observable
final class DesktopDirectory {
    /// Every paired desktop, by name.
    private(set) var desktops: [PinnedDesktop] = []
    /// The desktop the app works with, nil before one is paired.
    private(set) var selected: PinnedDesktop?
    /// False until the saved desktops were read and one was opened (or none exists).
    private(set) var hasRestored = false
    /// When each desktop's data was last confirmed live, for the switcher's second line.
    private(set) var lastSeen: [String: Date] = [:]
    /// The pairing flow is open from the switcher ("Add Desktop").
    private(set) var isAddingDesktop = false

    private let pinned: any PinnedDesktopStore
    private let freshness: any FreshnessReading
    private let selection: any DesktopSelectionStore

    init(
        pinned: any PinnedDesktopStore, freshness: any FreshnessReading, selection: any DesktopSelectionStore
    ) {
        self.pinned = pinned
        self.freshness = freshness
        self.selection = selection
    }

    func desktop(id: String) -> PinnedDesktop? {
        desktops.first { $0.desktopId == id }
    }

    /// Reads the saved desktops and returns the one to open: the last used, else the first.
    func load() async -> PinnedDesktop? {
        desktops = Self.sorted((try? await pinned.all()) ?? [])
        let wanted = selection.selectedId()
        return desktops.first { $0.desktopId == wanted } ?? desktops.first
    }

    /// Remembers the choice for the next launch.
    func remember(_ id: String?) {
        selection.setSelectedId(id)
    }

    func markSelected(_ desktop: PinnedDesktop) {
        selected = desktop
        hasRestored = true
    }

    /// No desktop is selected: the pairing screen shows.
    func clearSelection() {
        selected = nil
        hasRestored = true
    }

    /// Adds or updates a desktop; the selected copy follows.
    func replace(_ desktop: PinnedDesktop) {
        var all = desktops.filter { $0.desktopId != desktop.desktopId }
        all.append(desktop)
        desktops = Self.sorted(all)
        if selected?.desktopId == desktop.desktopId { selected = desktop }
    }

    func remove(id: String) {
        desktops.removeAll { $0.desktopId == id }
        lastSeen[id] = nil
    }

    /// The name a desktop is saved under: trimmed and capped at 60 characters. Empty means "no change".
    static func normalizedName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    /// Names a desktop on this phone only. An empty name changes nothing.
    func rename(_ desktop: PinnedDesktop, to name: String) async {
        let trimmed = Self.normalizedName(name)
        guard !trimmed.isEmpty, let current = self.desktop(id: desktop.desktopId), current.name != trimmed
        else { return }
        let renamed = current.renamed(to: trimmed)
        do { try await pinned.save(renamed) } catch { return }
        replace(renamed)
    }

    /// Saves the desktop's new port, when `id` is still the selected desktop.
    func moveEndpoint(of id: String, toPort port: UInt16) async {
        guard let current = selected, current.desktopId == id else { return }
        let moved = current.moved(toPort: port)
        try? await pinned.save(moved)
        replace(moved)
    }

    func setAddingDesktop(_ adding: Bool) {
        isAddingDesktop = adding
    }

    /// Reads when each desktop was last seen, for the switcher.
    func refreshLastSeen() async {
        var seen: [String: Date] = [:]
        for desktop in desktops {
            seen[desktop.desktopId] = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        }
        lastSeen = seen
    }

    private static func sorted(_ desktops: [PinnedDesktop]) -> [PinnedDesktop] {
        desktops.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.desktopId < $1.desktopId : order == .orderedAscending
        }
    }
}
