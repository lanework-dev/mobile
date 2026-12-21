import Foundation
import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import Observation

/// The root of the app: which screen shows, the live connection and unpairing.
///
/// ```text
/// launching -> unpaired <-> paired(desktop)      unpair() returns to unpaired
/// ```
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
    public let pairing: PairingModel
    /// The Sessions tab's model while a desktop is attached; nil when there is no cache to read.
    public private(set) var sessions: SessionsListModel?

    private let pinned: any PinnedDesktopStore
    private let wiper: any DesktopDataWiping
    private let freshness: any FreshnessReading
    private let cache: (any SessionsCaching)?
    private let revokeTimeout: Duration
    private let makeConnection: @Sendable (PinnedDesktop) -> any DesktopConnection
    private var client: (any DesktopConnection)?
    private var watchers: [Task<Void, Never>] = []
    private var approvalsRun: Task<Void, Never>?

    public init(
        pairing: PairingModel, pinned: any PinnedDesktopStore, wiper: any DesktopDataWiping,
        freshness: any FreshnessReading, cache: (any SessionsCaching)? = nil,
        revokeTimeout: Duration = .seconds(3),
        makeConnection: @escaping @Sendable (PinnedDesktop) -> any DesktopConnection
    ) {
        self.pairing = pairing
        self.pinned = pinned
        self.wiper = wiper
        self.freshness = freshness
        self.cache = cache
        self.revokeTimeout = revokeTimeout
        self.makeConnection = makeConnection
        pairing.onPaired = { [weak self] desktop in await self?.didPair(desktop) }
    }

    /// The banner's two states, kept apart.
    public var banner: ConnectionBannerState {
        ConnectionBannerState(
            transport: connection.health,
            freshness: lastConfirmed.map { .cached(asOf: $0) } ?? .unavailable)
    }

    /// Restores the paired desktop at launch and connects to it.
    public func restore() async {
        guard phase == .launching else { return }
        let saved = (try? await pinned.all()) ?? []
        if let desktop = saved.first {
            await attach(desktop)
        } else {
            phase = .unpaired
        }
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

    /// Forgets this desktop: the Store cache, the queued sends and the pin. The device key stays,
    /// so pairing again does not make a new key. Returns to the pairing screen. When the Mac is
    /// connected and lists `device.revoke`, the phone first asks it to remove this device too,
    /// within a short time; a failure or a timeout changes nothing here.
    public func unpair() async {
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
        pairing.reset()
        phase = .unpaired
    }

    /// Best effort: an older Mac, no connection, a refusal or a slow answer all just return.
    private func revokeOnTheMac() async {
        guard let client, await client.supportsDeviceRevoke() else { return }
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
        await attach(desktop)
    }

    private func attach(_ desktop: PinnedDesktop) async {
        await detach()
        let client = makeConnection(desktop)
        self.client = client
        if let backend = client as? any SessionsBackend, let cache {
            sessions = SessionsListModel(desktopId: desktop.desktopId, backend: backend, cache: cache)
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
        await client?.stop()
    }

    private func apply(_ state: ConnectionState) async {
        // Read freshness first so both indicators change together.
        if case .paired(let desktop) = phase {
            lastConfirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        }
        connection = state
    }

    private func apply(_ notice: TransportNotice, desktop: PinnedDesktop) async {
        guard case .endpointChanged(let port) = notice,
            case .paired(let current) = phase, current.desktopId == desktop.desktopId
        else { return }
        let moved = current.moved(toPort: port)
        try? await pinned.save(moved)
        phase = .paired(moved)
    }

    private func refreshFreshness() async {
        guard case .paired(let desktop) = phase else { return }
        lastConfirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
    }
}
