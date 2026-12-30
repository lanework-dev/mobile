import Foundation
import LaneworkPairing
import LaneworkTransport
import Observation

/// The root of the app: a thin coordinator. Which screen shows comes from the desktop list
/// (``DesktopDirectory``), the live connection from ``DesktopSession`` and unpairing from
/// ``DesktopRemoval``; this type only orders their steps and keeps the view-facing API in one place.
///
/// ```text
/// launching -> unpaired <-> paired(selected desktop)   removing the last desktop returns to unpaired
/// ```
///
/// The phone can pair with several desktops (``desktops``) but only the selected one is connected:
/// ``select(_:)`` stops the old connection, drops everything the old desktop showed (assistant,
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

    public let pairing: PairingModel

    private let directory: DesktopDirectory
    private let session: DesktopSession
    private let removal: DesktopRemoval
    private let securityUpgrade: SecurityUpgrade?
    /// The end of the queue of select, remove and pair: they run one after another, never overlapping.
    private var queueTail: Task<Void, Never>?

    public init(
        pairing: PairingModel, pinned: any PinnedDesktopStore, wiper: any DesktopDataWiping,
        freshness: any FreshnessReading, cache: (any SessionsCaching)? = nil,
        revokeTimeout: Duration = .seconds(3), connectWait: Duration = .seconds(4),
        selection: any DesktopSelectionStore = InMemoryDesktopSelection(),
        legacyKey: (keys: any DeviceKeyStore, exists: @Sendable () -> Bool)? = nil,
        makeConnection: @escaping @Sendable (PinnedDesktop) -> any DesktopClient
    ) {
        self.pairing = pairing
        securityUpgrade = legacyKey.map {
            SecurityUpgrade(keys: $0.keys, pinned: pinned, wiper: wiper, hasLegacyKey: $0.exists)
        }
        directory = DesktopDirectory(pinned: pinned, freshness: freshness, selection: selection)
        session = DesktopSession(freshness: freshness, cache: cache, makeConnection: makeConnection)
        removal = DesktopRemoval(
            pinned: pinned, wiper: wiper, revokeTimeout: revokeTimeout, connectWait: connectWait)
        session.onEndpointMoved = { [directory] id, port in
            await directory.moveEndpoint(of: id, toPort: port)
        }
        pairing.onPaired = { [weak self] desktop in await self?.didPair(desktop) }
    }

    public var phase: Phase {
        if let selected = directory.selected { return .paired(selected) }
        return directory.hasRestored ? .unpaired : .launching
    }

    /// Transport health.
    public var connection: ConnectionState { session.connection }
    /// Data freshness, separate from health.
    public var lastConfirmed: Date? { session.lastConfirmed }
    public var unpairFailed: Bool { removal.failed }
    /// Every paired desktop, by name. The selected one is in ``phase``.
    public var desktops: [PinnedDesktop] { directory.desktops }
    /// When each desktop's data was last confirmed live, for the switcher's second line.
    public var lastSeen: [String: Date] { directory.lastSeen }
    /// The pairing flow is open from the switcher ("Add Desktop").
    public var isAddingDesktop: Bool { directory.isAddingDesktop }
    /// What waits on the user while a desktop is attached.
    public var approvals: ApprovalsModel? { session.approvals }
    /// The Home (Assistant) model while a desktop is attached; nil when there is no cache to read.
    public var assistant: AssistantModel? { session.assistant }

    /// The model of the Assistant's open conversation, for the screen a route names.
    func transcript(conversation: String) -> TranscriptModel? {
        guard let home = assistant?.transcript, home.conversation == conversation else { return nil }
        return home
    }

    /// The banner's two states, kept apart.
    public var banner: ConnectionBannerState {
        ConnectionBannerState(
            transport: connection.health,
            freshness: lastConfirmed.map { .cached(asOf: $0) } ?? .unavailable)
    }

    /// The desktop the app works with, nil before one is paired.
    public var selectedDesktop: PinnedDesktop? { directory.selected }

    /// Restores the paired desktops at launch and connects to the last used one. A phone paired
    /// before the switcher existed has one saved desktop, which simply becomes the first entry.
    public func restore() async {
        await serialized { await self.restoreNow() }
    }

    private func restoreNow() async {
        guard !directory.hasRestored else { return }
        if await securityUpgrade?.runIfNeeded() == true { pairing.noteSecurityUpdate() }
        if let desktop = await directory.load() {
            await attach(desktop)
        } else {
            directory.clearSelection()
        }
    }

    /// Switches to another paired desktop: the old one disconnects, the new one connects.
    public func select(_ desktop: PinnedDesktop) async {
        await serialized { await self.selectNow(desktop) }
    }

    private func selectNow(_ desktop: PinnedDesktop) async {
        guard let current = directory.selected, current.desktopId != desktop.desktopId,
            let target = directory.desktop(id: desktop.desktopId)
        else { return }
        removal.clearFailure()
        await attach(target)
    }

    /// Forgets the selected desktop (see ``remove(_:)``).
    public func unpair() async {
        guard let desktop = directory.selected else { return }
        await remove(desktop)
    }

    /// Forgets a desktop: asks the Mac to remove this phone, then deletes that desktop's saved data,
    /// queued sends and pin. Other desktops stay paired and untouched. The device key stays, so
    /// pairing again does not make a new key. The Mac can only be asked over its own connection, so
    /// a desktop that is not selected is selected first and the phone returns to the one it was on.
    /// When the Mac is connected and lists `device.revoke` it removes this device too, within a short
    /// time; a failure or a timeout changes nothing here. With no desktop left the pairing screen shows.
    public func remove(_ desktop: PinnedDesktop) async {
        await serialized { await self.removeNow(desktop) }
    }

    private func removeNow(_ desktop: PinnedDesktop) async {
        guard let current = directory.selected, let target = directory.desktop(id: desktop.desktopId)
        else { return }
        let returnTo = current.desktopId == target.desktopId ? nil : current
        if returnTo != nil { await selectNow(target) }
        await unpairSelected(returnTo: returnTo)
    }

    private func unpairSelected(returnTo: PinnedDesktop?) async {
        guard let desktop = directory.selected else { return }
        guard await removal.removeData(of: desktop, session: session) else {
            // Reconnect so the phone is not left half unpaired.
            await attach(desktop)
            return
        }
        session.reset()
        directory.remove(id: desktop.desktopId)
        let next = directory.desktop(id: returnTo?.desktopId ?? "") ?? directory.desktops.first
        if let next {
            await attach(next)
        } else {
            directory.remember(nil)
            pairing.reset()
            directory.clearSelection()
        }
    }

    private func didPair(_ desktop: PinnedDesktop) async {
        await serialized {
            self.directory.replace(desktop)
            self.directory.setAddingDesktop(false)
            await self.attach(desktop)
        }
    }

    /// Runs `operation` after every earlier one finished, so two quick taps (or a pairing that ends
    /// while a switch runs) never interleave their awaits. The operation is not cancelled with the caller:
    /// half a switch would leave the phone between two desktops.
    private func serialized(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = queueTail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        queueTail = task
        await task.value
    }

    private func attach(_ desktop: PinnedDesktop) async {
        await session.attach(
            desktop,
            onAttaching: { directory.remember(desktop.desktopId) },
            onReady: { directory.markSelected(desktop) })
    }
}

extension AppModel {
    /// Names a desktop on this phone only. An empty name changes nothing.
    public func rename(_ desktop: PinnedDesktop, to name: String) async {
        await directory.rename(desktop, to: name)
    }

    /// Opens and closes the pairing flow from the switcher.
    public func beginAddingDesktop() {
        pairing.reset()
        directory.setAddingDesktop(true)
    }

    public func cancelAddingDesktop() {
        pairing.reset()
        directory.setAddingDesktop(false)
    }

    /// Reads when each desktop was last seen, for the switcher.
    public func refreshDesktopDetails() async {
        await directory.refreshLastSeen()
    }

    public func appDidBecomeActive() async {
        await session.appDidBecomeActive()
    }

    /// Tries again after a stop the user dealt with (Face ID cancelled, kill switch off).
    public func retryConnection() async {
        await session.retry()
    }
}
