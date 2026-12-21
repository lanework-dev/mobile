import Foundation
import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import Observation

/// The root of the app: which screen shows, the paired desktops, the live connection and unpairing.
///
/// ```text
/// launching -> unpaired <-> paired(selected desktop)   removing the last desktop returns to unpaired
/// ```
///
/// The phone can pair with several desktops (``desktops``) but only the selected one is connected:
/// ``select(_:)`` stops the old connection, drops everything the old desktop showed (sessions,
/// approvals, transcripts, connection state) and connects the new one, whose saved data shows at once.
/// The choice is remembered, so a relaunch opens on the last used desktop.
@MainActor
@Observable
public final class AppModel {
    public enum Phase: Equatable {
        case launching
        case unpaired
        case paired(PinnedDesktop)
    }

    public private(set) var phase: Phase = .launching
    /// Transport health.
    public private(set) var connection: ConnectionState = .idle
    /// Data freshness, separate from health.
    public private(set) var lastConfirmed: Date?
    public private(set) var unpairFailed = false
    /// Every paired desktop, by name. The selected one is in ``phase``.
    public private(set) var desktops: [PinnedDesktop] = []
    /// When each desktop's data was last confirmed live, for the switcher's second line.
    public private(set) var lastSeen: [String: Date] = [:]
    /// The pairing flow is open from the switcher ("Add Desktop").
    public private(set) var isAddingDesktop = false
    public let pairing: PairingModel
    /// The Sessions tab's model while a desktop is attached; nil when there is no cache to read.
    public private(set) var sessions: SessionsListModel?
    /// The Assistant tab's model while a desktop is attached; nil when there is no cache to read.
    public private(set) var assistant: AssistantModel?

    private let pinned: any PinnedDesktopStore
    private let wiper: any DesktopDataWiping
    private let freshness: any FreshnessReading
    private let cache: (any SessionsCaching)?
    private let revokeTimeout: Duration
    private let connectWait: Duration
    private let selection: any DesktopSelectionStore
    private let makeConnection: @Sendable (PinnedDesktop) -> any DesktopConnection
    private var client: (any DesktopConnection)?
    private var watchers: [Task<Void, Never>] = []
    private var approvalsRun: Task<Void, Never>?

    public init(
        pairing: PairingModel, pinned: any PinnedDesktopStore, wiper: any DesktopDataWiping,
        freshness: any FreshnessReading, cache: (any SessionsCaching)? = nil,
        revokeTimeout: Duration = .seconds(3), connectWait: Duration = .seconds(4),
        selection: any DesktopSelectionStore = InMemoryDesktopSelection(),
        makeConnection: @escaping @Sendable (PinnedDesktop) -> any DesktopConnection
    ) {
        self.pairing = pairing
        self.pinned = pinned
        self.wiper = wiper
        self.freshness = freshness
        self.cache = cache
        self.revokeTimeout = revokeTimeout
        self.connectWait = connectWait
        self.selection = selection
        self.makeConnection = makeConnection
        pairing.onPaired = { [weak self] desktop in await self?.didPair(desktop) }
    }

    /// The banner's two states, kept apart.
    public var banner: ConnectionBannerState {
        ConnectionBannerState(
            transport: connection.health,
            freshness: lastConfirmed.map { .cached(asOf: $0) } ?? .unavailable)
    }

    /// The desktop the app works with, nil before one is paired.
    public var selectedDesktop: PinnedDesktop? {
        if case .paired(let desktop) = phase { desktop } else { nil }
    }

    /// Restores the paired desktops at launch and connects to the last used one. A phone paired
    /// before the switcher existed has one saved desktop, which simply becomes the first entry.
    public func restore() async {
        guard phase == .launching else { return }
        let saved = (try? await pinned.all()) ?? []
        desktops = Self.sorted(saved)
        let wanted = selection.selectedId()
        if let desktop = desktops.first(where: { $0.desktopId == wanted }) ?? desktops.first {
            await attach(desktop)
        } else {
            phase = .unpaired
        }
    }

    /// Switches to another paired desktop: the old one disconnects, the new one connects.
    public func select(_ desktop: PinnedDesktop) async {
        guard case .paired(let current) = phase, current.desktopId != desktop.desktopId,
            let target = desktops.first(where: { $0.desktopId == desktop.desktopId })
        else { return }
        unpairFailed = false
        await attach(target)
    }

    /// Forgets the selected desktop (see ``remove(_:)``).
    public func unpair() async {
        guard case .paired(let desktop) = phase else { return }
        await remove(desktop)
    }

    /// Forgets a desktop: asks the Mac to remove this phone, then deletes that desktop's saved data,
    /// queued sends and pin. Other desktops stay paired and untouched. The device key stays, so
    /// pairing again does not make a new key. The Mac can only be asked over its own connection, so
    /// a desktop that is not selected is selected first and the phone returns to the one it was on.
    /// When the Mac is connected and lists `device.revoke` it removes this device too, within a short
    /// time; a failure or a timeout changes nothing here. With no desktop left the pairing screen shows.
    public func remove(_ desktop: PinnedDesktop) async {
        guard case .paired(let current) = phase,
            let target = desktops.first(where: { $0.desktopId == desktop.desktopId })
        else { return }
        let returnTo = current.desktopId == target.desktopId ? nil : current
        if returnTo != nil { await select(target) }
        await unpairSelected(returnTo: returnTo)
    }

    private func unpairSelected(returnTo: PinnedDesktop?) async {
        guard case .paired(let desktop) = phase else { return }
        unpairFailed = false
        await revokeOnTheMac()
        await detach()
        await client?.clearOutbox()
        do {
            try await wiper.wipe(desktopId: desktop.desktopId)
            try await pinned.remove(id: desktop.desktopId)
        } catch {
            // Reconnect so the phone is not left half unpaired.
            unpairFailed = true
            await attach(desktop)
            return
        }
        client = nil
        connection = .idle
        lastConfirmed = nil
        desktops.removeAll { $0.desktopId == desktop.desktopId }
        lastSeen[desktop.desktopId] = nil
        let next = desktops.first(where: { $0.desktopId == returnTo?.desktopId }) ?? desktops.first
        if let next {
            await attach(next)
        } else {
            selection.setSelectedId(nil)
            pairing.reset()
            phase = .unpaired
        }
    }

    /// Best effort: an older Mac, no connection, a refusal or a slow answer all just return.
    private func revokeOnTheMac() async {
        guard let client else { return }
        await waitUntilConnected()
        guard await client.supportsDeviceRevoke() else { return }
        // Not a task group: a call that ignores cancellation must not hold the unpair back.
        let (outcomes, finish) = AsyncStream.makeStream(of: Void.self)
        let call = Task {
            try? await client.revokeThisDevice()
            finish.yield()
        }
        let timer = Task { [revokeTimeout] in
            try? await Task.sleep(for: revokeTimeout)
            finish.yield()
        }
        for await _ in outcomes { break }
        call.cancel()
        timer.cancel()
    }

    private func didPair(_ desktop: PinnedDesktop) async {
        replace(desktop)
        isAddingDesktop = false
        await attach(desktop)
    }

    private func attach(_ desktop: PinnedDesktop) async {
        await detach()
        selection.setSelectedId(desktop.desktopId)
        // Nothing of the previous desktop stays: not its state, its freshness, its approvals or sessions.
        connection = .idle
        lastConfirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        let client = makeConnection(desktop)
        self.client = client
        if let backend = client as? any SessionsBackend, let cache {
            sessions = SessionsListModel(desktopId: desktop.desktopId, backend: backend, cache: cache)
            if let assistantBackend = client as? any AssistantBackend {
                assistant = AssistantModel(
                    desktopId: desktop.desktopId, backend: assistantBackend,
                    sessionsBackend: backend, cache: cache)
            }
        }
        if let backend = client as? any ApprovalsBackend {
            let approvals = ApprovalsModel(backend: backend)
            // A card that came or went changes a row's "Needs you": read the list again.
            let list = sessions
            approvals.didChange = { [weak list] in
                guard let list, list.isLive else { return }
                Task { await list.refresh(quiet: true) }
            }
            list?.approvals = approvals
            // Followed for as long as the desktop is attached, not only while a screen shows.
            approvalsRun = Task { await approvals.run() }
        }
        phase = .paired(desktop)
        let states = await client.states()
        let notices = await client.notices()
        watchers = [
            Task { [weak self] in
                for await state in states {
                    await self?.apply(state)
                }
            },
            Task { [weak self] in
                for await notice in notices {
                    await self?.apply(notice, desktop: desktop)
                }
            },
        ]
        await client.start()
    }

    private func detach() async {
        watchers.forEach { $0.cancel() }
        watchers = []
        approvalsRun?.cancel()
        approvalsRun = nil
        sessions = nil
        assistant = nil
        await client?.stop()
    }

    private func apply(_ state: ConnectionState) async {
        // Read freshness first so both indicators change together.
        guard case .paired(let desktop) = phase else { return }
        let confirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        // A switch may have happened while reading: that state belongs to the old desktop.
        guard case .paired(let now) = phase, now.desktopId == desktop.desktopId else { return }
        lastConfirmed = confirmed
        connection = state
    }

    private func apply(_ notice: TransportNotice, desktop: PinnedDesktop) async {
        guard case .endpointChanged(let port) = notice,
            case .paired(let current) = phase, current.desktopId == desktop.desktopId
        else { return }
        let moved = current.moved(toPort: port)
        try? await pinned.save(moved)
        replace(moved)
    }

    private func refreshFreshness() async {
        guard case .paired(let desktop) = phase else { return }
        lastConfirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
    }
}

extension AppModel {
    /// Names a desktop on this phone only. An empty name changes nothing.
    public func rename(_ desktop: PinnedDesktop, to name: String) async {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty,
            let current = desktops.first(where: { $0.desktopId == desktop.desktopId }),
            current.name != trimmed
        else { return }
        let renamed = current.renamed(to: trimmed)
        do { try await pinned.save(renamed) } catch { return }
        replace(renamed)
    }

    /// Opens and closes the pairing flow from the switcher.
    public func beginAddingDesktop() {
        pairing.reset()
        isAddingDesktop = true
    }

    public func cancelAddingDesktop() {
        pairing.reset()
        isAddingDesktop = false
    }

    /// Reads when each desktop was last seen, for the switcher.
    public func refreshDesktopDetails() async {
        var seen: [String: Date] = [:]
        for desktop in desktops {
            seen[desktop.desktopId] = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        }
        lastSeen = seen
    }

    public func appDidBecomeActive() async {
        await client?.appDidBecomeActive()
        await refreshFreshness()
        await sessions?.approvals?.appDidBecomeActive()
    }

    /// Tries again after a stop the user dealt with (Face ID cancelled, kill switch off).
    public func retryConnection() async {
        await client?.resume()
    }

    /// A desktop just selected may still be connecting; the revoke needs its capabilities.
    private func waitUntilConnected() async {
        let deadline = ContinuousClock.now + connectWait
        while ContinuousClock.now < deadline {
            switch connection {
            case .idle, .connecting: try? await Task.sleep(for: .milliseconds(25))
            case .connected, .waiting, .stopped: return
            }
        }
    }

    private func replace(_ desktop: PinnedDesktop) {
        var all = desktops.filter { $0.desktopId != desktop.desktopId }
        all.append(desktop)
        desktops = Self.sorted(all)
        if case .paired(let current) = phase, current.desktopId == desktop.desktopId {
            phase = .paired(desktop)
        }
    }

    private static func sorted(_ desktops: [PinnedDesktop]) -> [PinnedDesktop] {
        desktops.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.desktopId < $1.desktopId : order == .orderedAscending
        }
    }
}
