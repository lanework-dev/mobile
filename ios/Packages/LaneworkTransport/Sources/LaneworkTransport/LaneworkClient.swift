import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore

/// Reads the desktop epoch from a hello. `LaneworkStore` is the real one.
public protocol EpochObserving: Sendable {
    func observeEpoch(desktopId: String, epoch: String, observedAt: Date) async throws -> EpochChange
}

extension LaneworkStore: EpochObserving {}

/// Builds the `Authorization` header value for `POST /v1/ticket` (`Lanework-Proof <JWS>`).
public typealias TicketAuthorizer = @Sendable () async throws -> String

/// Signs one command (`method`, `clientId`, `params`) into the compact JWS the
/// frame's `proof` carries. Called again on every send, so a replayed outbox
/// command gets a fresh proof (a proof is single use and expires).
public typealias CommandSigner = @Sendable (MobileMethod, String, JSONValue) async throws -> String

/// The phone's side of the desktop connection.
///
/// One actor owns the socket, the reconnects, the foreground probe, the 12 hour
/// cap and the outbox. Transport health is ``states()``; data freshness is not
/// here (it lives in `LaneworkStore`).
public actor LaneworkClient {
    enum Outcome {
        case stop(StopReason)
        /// Reconnect now, with a new ticket (reauth, the 12 hour cap, a failed probe).
        case immediate
        /// The Mac removed this phone because it asked to (`device.revoke`): end quietly.
        case finished
        /// Reconnect after a backoff; `connected` says the socket had been up, so the backoff restarts.
        case retry(connected: Bool)
    }

    enum SocketEnd: Sendable {
        case closed(code: Int?)
        case failed
    }

    struct Pending {
        let continuation: CheckedContinuation<ResponseFrame, any Error>
        let timer: Task<Void, Never>
    }

    let configuration: TransportConfiguration
    let connector: any SocketConnector
    let tickets: any TicketService
    let clock: any TransportClock
    let epochs: any EpochObserving
    let authorizer: TicketAuthorizer
    let signer: CommandSigner?
    let persistence: (any OutboxPersisting)?
    /// The signer of a live client, kept to tell whether Allow once asks for Face ID.
    nonisolated let launchSigner: LaunchSigner?

    let stateStream = Broadcaster<ConnectionState>()
    let eventStream = Broadcaster<MobileEvent>()
    let noticeStream = Broadcaster<TransportNotice>()

    var state: ConnectionState = .idle
    var runTask: Task<Void, Never>?
    var sleepTask: Task<Void, Never>?
    var drainTask: Task<Void, Never>?
    var socket: (any TransportSocket)?
    /// Bumped per socket so a late probe never closes the next one.
    var socketToken = 0
    var pending: [String: Pending] = [:]
    var outbox: [OutboxItem] = []
    var settled: [SettledOutboxItem] = []
    /// Held prompts and how they ended (contracts 0.15.0).
    var heldLedger = HeldSendLedger()
    let heldPersistence: (any HeldSendPersisting)?
    var heldRestore: Task<Void, Never>?
    var heldSave: Task<Void, Never>?
    var restoreTask: Task<Void, Never>?
    var requestCounter = 0
    var port: UInt16
    var lastGood: Endpoint?
    var closingReason: ClosingReason?
    /// What the desktop named in the last hello; empty before one.
    var desktopCapabilities: [String] = []
    /// The desktop answered `device.revoke` on this socket, so its 4403 is expected.
    var revokeAcknowledged = false
    /// The id of the `device.revoke` request in flight, so its answer is seen as it arrives:
    /// the close that follows may be read before the caller resumes.
    var revokeRequestId: String?
    var forceReconnect = false
    var probing = false

    public init(
        configuration: TransportConfiguration, connector: any SocketConnector, tickets: any TicketService,
        authorizer: @escaping TicketAuthorizer, signer: CommandSigner? = nil,
        epochs: any EpochObserving, persistence: (any OutboxPersisting)? = nil,
        heldPersistence: (any HeldSendPersisting)? = nil,
        clock: any TransportClock = SystemTransportClock(), launchSigner: LaunchSigner? = nil
    ) {
        self.launchSigner = launchSigner
        self.persistence = persistence
        self.heldPersistence = heldPersistence
        self.configuration = configuration
        self.connector = connector
        self.tickets = tickets
        self.authorizer = authorizer
        self.signer = signer
        self.epochs = epochs
        self.clock = clock
        port = configuration.port
    }

    /// The real client: URLSession transport pinned to `pin`. `launchSigner` signs the ticket
    /// proofs (asking for biometrics once per launch) and the outbox lives in `store`.
    public static func live(
        configuration: TransportConfiguration, pin: SPKIPin, launchSigner: LaunchSigner,
        commandSigner: CommandSigner?, store: LaneworkStore
    ) -> LaneworkClient {
        let transport = URLSessionTransport(pin: pin)
        return LaneworkClient(
            configuration: configuration, connector: transport, tickets: transport,
            authorizer: { try await launchSigner.ticketAuthorization() }, signer: commandSigner,
            epochs: store,
            persistence: StoreOutbox(store: store, desktopId: configuration.desktopId),
            heldPersistence: StoreHeldSends(store: store, desktopId: configuration.desktopId),
            launchSigner: launchSigner)
    }

    /// Whether Allow once asks for Face ID (or the passcode) right before it is signed.
    public nonisolated var allowOnceAsksFaceID: Bool { launchSigner?.stepsUpAllowOnce ?? false }

    // MARK: Streams

    /// Transport health. A new stream starts with the current state.
    public func states() -> AsyncStream<ConnectionState> { stateStream.stream(replayLast: true) }

    /// Events from the desktop (`transcript`, `permission`, `needs`, `closing`, ...), decoded once.
    /// Responses go to their caller and never appear here, and a frame that does not decode is dropped.
    public func events() -> AsyncStream<MobileEvent> { eventStream.stream(replayLast: false) }

    /// Snapshot needed, endpoint changed, outbox results.
    public func notices() -> AsyncStream<TransportNotice> { noticeStream.stream(replayLast: false) }

    public var currentState: ConnectionState { state }

    /// Commands waiting for a socket, oldest first.
    public var pendingOutbox: [OutboxItem] { outbox }

    /// Held or refused outbox commands answered since launch, oldest first. See ``SettledOutboxItem``.
    public var settledOutbox: [SettledOutboxItem] { settled }

    /// Held prompts of one conversation, oldest first, with how each ended when it did. An open one
    /// older than 24 hours reads as `unknown` (see ``HeldSendRecord/End``).
    public func heldSends(conversation: String) async -> [HeldSendRecord] {
        await restoreHeld()
        if heldLedger.expireOld(at: clock.now()) { heldChanged() }
        return heldLedger.records.filter { $0.conversation == conversation }
    }

    /// Notes a held prompt the answer of `sessions.send` named (`sendId`).
    public func recordHeld(sendId: String, params: SessionsSendParams) async {
        await restoreHeld()
        if heldLedger.record(sendId: sendId, params: params, at: clock.now()) { heldChanged() }
    }

    /// The person has seen how it ended (or removed it): drop the record, here and on disk.
    public func forgetHeld(clientId: String) async {
        await restoreHeld()
        heldLedger.forget(clientId: clientId)
        scheduleHeldSave()
    }

    /// Loads the ledger saved by an earlier launch, once. The supervisor does this before its first
    /// hello, so a replayed `send_state` meets its record. A missing or unreadable file is an empty ledger.
    public func restoreHeld() async {
        guard let heldPersistence else { return }
        if heldRestore == nil {
            heldRestore = Task {
                let data = try? await heldPersistence.load()
                await self.mergeSavedHeld(data)
            }
        }
        await heldRestore?.value
    }

    private func mergeSavedHeld(_ data: Data?) {
        heldLedger.merge(HeldSendLedger(saved: data))
        _ = heldLedger.expireOld(at: clock.now())
    }

    /// A record was made, ended or lost to a new run: tell the screens and keep it on disk.
    func heldChanged() {
        noticeStream.yield(.sendEnded)
        scheduleHeldSave()
    }

    /// Writes the ledger after the earlier writes, in order.
    func scheduleHeldSave() {
        guard let heldPersistence, let data = try? JSONEncoder().encode(heldLedger.snapshot) else { return }
        let previous = heldSave
        heldSave = Task {
            await previous?.value
            try? await heldPersistence.save(data)
        }
    }

    /// Forgets every held prompt, here and on disk. Call it when the phone is unpaired.
    public func clearHeld() async {
        heldLedger = HeldSendLedger()
        heldRestore = Task {}
        let previous = heldSave
        heldSave = nil
        await previous?.value
        try? await heldPersistence?.wipe()
    }

    /// Forgets one settled command once the person has seen it (or its turn arrived).
    public func forgetSettled(clientId: String) { settled.removeAll { $0.clientId == clientId } }

    // MARK: Lifecycle

    /// Starts the supervisor. Does nothing when it already runs.
    public func start() {
        guard runTask == nil else { return }
        runTask = Task { await self.run() }
    }

    /// Stops the supervisor and closes the socket. The outbox is kept (also on disk).
    public func stop() async {
        await halt()
        stateStream.finish()
        eventStream.finish()
        noticeStream.finish()
    }

    /// Stops the supervisor without ending the streams, so ``resume()`` keeps its consumers.
    private func halt() async {
        let task = runTask
        runTask = nil
        task?.cancel()
        sleepTask?.cancel()
        if let socket { await socket.close(code: 1000) }
        await task?.value
        failPending(TransportError.connectionLost)
        setState(.idle)
    }

    /// Starts again after a stop the user has dealt with (for example the kill switch is off).
    public func resume() async {
        await halt()
        start()
    }

    /// Call when the app becomes active. A live socket gets a `ping` and is
    /// replaced when it does not answer; a supervisor in backoff retries now.
    /// A stopped supervisor stays stopped.
    public func appDidBecomeActive() async {
        switch state {
        case .connected:
            guard let socket, !probing else { return }
            probing = true
            let token = socketToken
            do {
                _ = try await perform(
                    method: .ping, params: try encode(PingParams()).params, clientId: nil,
                    timeout: configuration.probeTimeout)
            } catch {
                if token == socketToken {
                    forceReconnect = true
                    await socket.close(code: 1000)
                }
            }
            probing = false
        case .waiting:
            sleepTask?.cancel()
        default:
            break
        }
    }

    // MARK: Commands

    /// Sends a command now and waits for its answer. Throws ``TransportError/notConnected``
    /// when there is no live socket: nothing is queued. This is the only way to send a
    /// permission answer.
    public func request<C: MobileCommand>(_ command: C) async throws -> C.Result {
        let (params, clientId) = try encode(command)
        let response = try await perform(
            method: C.method, params: params, clientId: clientId, timeout: configuration.requestTimeout)
        return try response.result(for: C.self)
    }

    /// Whether the desktop named `capability` in its last hello. False before a hello, so an
    /// older Mac and a phone that is not connected read the same: skip the call.
    public func desktopSupports(_ capability: String) -> Bool {
        guard case .connected = state else { return false }
        return Capability.hasCapability(capability, in: desktopCapabilities)
    }

    /// Asks the desktop to remove this phone's own device row (`device.revoke`). Call it only
    /// when ``desktopSupports(_:)`` says `device.revoke`. The desktop answers, then closes
    /// the socket with 4403; after a successful answer that close is expected: the state
    /// goes to ``ConnectionState/idle``, not to a stop, and nothing reconnects. Throws what
    /// ``request(_:)`` throws, and nothing is queued: the phone unpairs either way.
    public func revokeThisDevice() async throws {
        _ = try await request(DeviceRevokeParams())
    }
}
