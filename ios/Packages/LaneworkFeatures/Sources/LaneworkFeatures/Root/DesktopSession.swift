import Foundation
import LaneworkPairing
import LaneworkTransport
import Observation

/// The live side of the selected desktop: its client, connection state, freshness and the models
/// built on the client (assistant, approvals).
///
/// One instance lives for the whole app and serves one desktop at a time. Every attach bumps a
/// generation; a watcher or a late state that carries an older number belongs to a connection
/// that was replaced and is ignored.
@MainActor
@Observable
final class DesktopSession {
    /// Transport health.
    private(set) var connection: ConnectionState = .idle
    /// Data freshness, separate from health.
    private(set) var lastConfirmed: Date?
    /// The Home (Assistant) model while a desktop is attached; nil when there is no cache to read.
    private(set) var assistant: AssistantModel?
    /// What waits on the user, followed for as long as a desktop is attached.
    private(set) var approvals: ApprovalsModel?
    private(set) var client: (any DesktopClient)?
    private var desktop: PinnedDesktop?

    /// Called when the Mac moved to another port: the desktop's id and the new port.
    var onEndpointMoved: (@MainActor (String, UInt16) async -> Void)?

    private let freshness: any FreshnessReading
    private let cache: (any SessionsCaching)?
    private let makeConnection: @Sendable (PinnedDesktop) -> any DesktopClient
    private var generation = 0
    private var watchers: [Task<Void, Never>] = []
    private var approvalsRun: Task<Void, Never>?

    init(
        freshness: any FreshnessReading, cache: (any SessionsCaching)?,
        makeConnection: @escaping @Sendable (PinnedDesktop) -> any DesktopClient
    ) {
        self.freshness = freshness
        self.cache = cache
        self.makeConnection = makeConnection
    }

    /// Connects `desktop`. Every await is followed by a check of the generation: a newer attach
    /// (which also stops this client through ``detach()``) leaves nothing of this one behind.
    /// `onAttaching` runs once the old desktop is gone; `onReady` runs when the models exist, just
    /// before the connection starts.
    func attach(
        _ desktop: PinnedDesktop, onAttaching: @MainActor () -> Void, onReady: @MainActor () -> Void
    ) async {
        generation += 1
        let token = generation
        await detach()
        guard token == generation else { return }
        onAttaching()
        // Nothing of the previous desktop stays: not its state, its freshness, its approvals or Assistant.
        connection = .idle
        let confirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        guard token == generation else { return }
        lastConfirmed = confirmed
        self.desktop = desktop
        let client = makeConnection(desktop)
        self.client = client
        if let cache {
            assistant = AssistantModel(
                desktopId: desktop.desktopId, backend: client, sessionsBackend: client, cache: cache)
        }
        let approvals = ApprovalsModel(backend: client)
        self.approvals = approvals
        // Followed for as long as the desktop is attached, not only while a screen shows.
        approvalsRun = Task { await approvals.run() }
        onReady()
        let states = await client.states()
        let notices = await client.notices()
        guard token == generation else { return }
        watchers = [
            Task { [weak self] in
                for await state in states {
                    await self?.apply(state, generation: token)
                }
            },
            Task { [weak self] in
                for await notice in notices {
                    await self?.apply(notice, generation: token)
                }
            },
        ]
        await client.start()
    }

    /// Makes every watcher and late state of the current connection stale, then stops it.
    func invalidate() async {
        generation += 1
        await detach()
    }

    /// Forgets the stopped desktop: its client, state and freshness.
    func reset() {
        client = nil
        desktop = nil
        connection = .idle
        lastConfirmed = nil
    }

    func appDidBecomeActive() async {
        await client?.appDidBecomeActive()
        await refreshFreshness()
        await approvals?.appDidBecomeActive()
    }

    /// Tries again after a stop the user dealt with (Face ID cancelled, kill switch off).
    func retry() async {
        await client?.resume()
    }

    /// A desktop just selected may still be connecting; a revoke needs its capabilities.
    func waitUntilConnected(for wait: Duration) async {
        let deadline = ContinuousClock.now + wait
        while ContinuousClock.now < deadline {
            switch connection {
            case .idle, .connecting: try? await Task.sleep(for: .milliseconds(25))
            case .connected, .waiting, .stopped: return
            }
        }
    }

    private func detach() async {
        for watcher in watchers { watcher.cancel() }
        watchers = []
        approvalsRun?.cancel()
        approvalsRun = nil
        approvals = nil
        assistant = nil
        await client?.stop()
    }

    private func refreshFreshness() async {
        guard let desktop else { return }
        lastConfirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
    }

    private func apply(_ state: ConnectionState, generation token: Int) async {
        // Read freshness first so both indicators change together.
        guard token == generation, let desktop else { return }
        let confirmed = await freshness.lastConfirmed(desktopId: desktop.desktopId)
        // A switch (or a re-attach of the same desktop) may have happened while reading:
        // that state belongs to the replaced connection.
        guard token == generation else { return }
        lastConfirmed = confirmed
        connection = state
    }

    private func apply(_ notice: TransportNotice, generation token: Int) async {
        guard token == generation, case .endpointChanged(let port) = notice, let desktop else { return }
        await onEndpointMoved?(desktop.desktopId, port)
    }
}
