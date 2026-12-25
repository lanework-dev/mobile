import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkStore
import Synchronization
import Testing

@testable import LaneworkTransport

let nameEndpoint = Endpoint(host: "mac.tail1234.ts.net", port: 38842)
let addressEndpoint = Endpoint(host: "100.64.0.7", port: 38842)

// MARK: - Clock

/// A clock that only moves when the test says so.
final class FakeClock: TransportClock, Sendable {
    typealias Waiting = CheckedContinuation<Void, any Error>

    private struct Waiter {
        let id: UUID
        let deadline: Double
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var elapsed = 0.0
        var waiters: [Waiter] = []
        var cancelled: Set<UUID> = []
    }

    private let state = Mutex(State())

    func now() -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + state.withLock { $0.elapsed })
    }

    var sleeperCount: Int { state.withLock { $0.waiters.count } }

    func sleep(for duration: Duration) async throws {
        let id = UUID()
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: Waiting) in
                let early = state.withLock { state -> Bool in
                    if state.cancelled.remove(id) != nil { return true }
                    state.waiters.append(
                        Waiter(id: id, deadline: state.elapsed + seconds, continuation: continuation))
                    return false
                }
                if early { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let waiter = state.withLock { state -> Waiter? in
                if let index = state.waiters.firstIndex(where: { $0.id == id }) {
                    return state.waiters.remove(at: index)
                }
                state.cancelled.insert(id)
                return nil
            }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward and wakes every sleeper that is due.
    func advance(by duration: Duration) {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        let due = state.withLock { state -> [Waiter] in
            state.elapsed += seconds
            let due = state.waiters.filter { $0.deadline <= state.elapsed }
            state.waiters.removeAll { waiter in due.contains { $0.id == waiter.id } }
            return due
        }
        for waiter in due { waiter.continuation.resume() }
    }
}

// MARK: - Socket

/// What the fake desktop does with a request.
enum Reply: Sendable {
    case result(JSONValue)
    /// Answers, then closes the socket at once, as the Mac does after `device.revoke`.
    case resultThenClose(JSONValue, code: Int)
    case failure(ErrorBody)
    case silent
}

func helloResult(
    epoch: String = "epoch-1", capabilities: [String] = ["core", "sessions.send"]
) -> JSONValue {
    let list = capabilities.map { "\"\($0)\"" }.joined(separator: ",")
    let json = """
        {"protocol":1,"epoch":"\(epoch)","serverTime":"2026-12-16T09:30:00.000Z",
        "desktop":{"id":"AAECAwQFBgcICQoLDA0ODw","name":"Mac","version":"0.14.2"},
        "capabilities":[\(list)],
        "device":{"id":"ZGVmZ2hpamtsbW5vcHFycw","name":"Phone","scopes":["sessions:read"],
        "projects":[],"createdAt":"2026-12-16T09:30:00.000Z"},
        "limits":{"requestBytes":65536,"frameBytes":1048576,"subscriptions":8,
        "snapshotTurns":200,"turnTextChars":32768,"boardCards":50}}
        """
    // swiftlint:disable:next force_try
    return try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
}

/// A fake desktop end of one socket. It answers `hello` and `ping` by itself; `behavior`
/// decides the rest.
actor FakeSocket: TransportSocket {
    typealias Behavior = @Sendable (RequestFrame) -> Reply

    private(set) var received: [RequestFrame] = []
    private var buffer: [Result<String, any Error>] = []
    private var waiter: CheckedContinuation<String, any Error>?
    private var ended = false
    private var behavior: Behavior
    private let epoch: String
    private let capabilities: [String]

    init(
        epoch: String = "epoch-1", capabilities: [String] = ["core", "sessions.send"],
        behavior: @escaping Behavior = { _ in .result(.object([:])) }
    ) {
        self.epoch = epoch
        self.capabilities = capabilities
        self.behavior = behavior
    }

    func setBehavior(_ behavior: @escaping Behavior) { self.behavior = behavior }

    var closed: Bool { ended }

    func requests(method: String) -> [RequestFrame] { received.filter { $0.method == method } }

    func send(_ text: String) async throws {
        guard !ended else { throw SocketClosure(code: nil) }
        guard
            case .request(let frame)? = try? JSONDecoder().decode(MobileEnvelope.self, from: Data(text.utf8))
        else { return }
        received.append(frame)
        let reply: Reply
        switch frame.method {
        case "hello": reply = .result(helloResult(epoch: epoch, capabilities: capabilities))
        case "ping":
            let isoNow = "2026-12-16T09:30:00.000Z"
            reply = behavior(frame).isSilent ? .silent : .result(.object(["serverTime": .string(isoNow)]))
        default: reply = behavior(frame)
        }
        switch reply {
        case .silent: return
        case .result(let value): push(.response(ResponseFrame(id: frame.id, outcome: .success(value))))
        case .resultThenClose(let value, let code):
            push(.response(ResponseFrame(id: frame.id, outcome: .success(value))))
            finish(with: SocketClosure(code: code))
        case .failure(let error): push(.response(ResponseFrame(id: frame.id, outcome: .failure(error))))
        }
    }

    func receive() async throws -> String {
        if !buffer.isEmpty { return try buffer.removeFirst().get() }
        if ended { throw SocketClosure(code: nil) }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func close(code: Int) async {
        finish(with: SocketClosure(code: code))
    }

    // MARK: Test controls

    /// The desktop closes the socket with `code`.
    func serverClose(code: Int) { finish(with: SocketClosure(code: code)) }

    /// The desktop pushes an event.
    func serverEvent(_ name: String, data: JSONValue) {
        push(.event(EventFrame(event: name, data: data)))
    }

    private func push(_ envelope: MobileEnvelope) {
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        let text = (String(bytes: data, encoding: .utf8) ?? "")
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: text)
        } else {
            buffer.append(.success(text))
        }
    }

    private func finish(with error: SocketClosure) {
        guard !ended else { return }
        ended = true
        if let waiter {
            self.waiter = nil
            waiter.resume(throwing: error)
        } else {
            buffer.append(.failure(error))
        }
    }
}

extension Reply {
    var isSilent: Bool {
        if case .silent = self { return true }
        return false
    }
}

// MARK: - Connector and tickets

/// Hands out scripted sockets and records every attempt.
final class FakeConnector: SocketConnector, Sendable {
    enum Step: Sendable {
        case socket(FakeSocket)
        case fail(TransportError)
    }

    struct Attempt: Equatable, Sendable {
        let endpoint: Endpoint
        let subprotocols: [String]
    }

    private struct State {
        var steps: [Step] = []
        var attempts: [Attempt] = []
    }

    private let state = Mutex(State())

    func script(_ steps: Step...) { state.withLock { $0.steps.append(contentsOf: steps) } }
    var attempts: [Attempt] { state.withLock { $0.attempts } }

    func open(endpoint: Endpoint, subprotocols: [String]) async throws -> any TransportSocket {
        let step = state.withLock { state -> Step? in
            state.attempts.append(Attempt(endpoint: endpoint, subprotocols: subprotocols))
            return state.steps.isEmpty ? nil : state.steps.removeFirst()
        }
        switch step {
        case .socket(let socket): return socket
        case .fail(let error): throw error
        case nil: throw TransportError.network
        }
    }
}

final class FakeTickets: TicketService, Sendable {
    private struct State {
        var minted = 0
        var failures: [TransportError] = []
        var authorizations: [String] = []
    }

    private let state = Mutex(State())

    func failNext(_ error: TransportError) { state.withLock { $0.failures.append(error) } }
    var minted: Int { state.withLock { $0.minted } }
    var authorizations: [String] { state.withLock { $0.authorizations } }

    func mintTicket(endpoint: Endpoint, authorization: String) async throws -> String {
        try state.withLock { state in
            state.authorizations.append(authorization)
            if !state.failures.isEmpty { throw state.failures.removeFirst() }
            state.minted += 1
            return "tkt-\(state.minted)"
        }
    }
}

final class FakeEpochs: EpochObserving, Sendable {
    private let results = Mutex([EpochChange]())

    func script(_ changes: EpochChange...) { results.withLock { $0.append(contentsOf: changes) } }

    func observeEpoch(desktopId: String, epoch: String, observedAt: Date) async throws -> EpochChange {
        results.withLock { $0.isEmpty ? .unchanged : $0.removeFirst() }
    }
}

// MARK: - Harness

/// Counts calls to the command signer.
final class SignCounter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func bump() { count.withLock { $0 += 1 } }
}

struct Harness {
    let clock = FakeClock()
    let connector = FakeConnector()
    let tickets = FakeTickets()
    let epochs = FakeEpochs()
    let signs = SignCounter()
    let client: LaneworkClient

    /// Waits until something sleeps on the fake clock (the backoff or the 12 hour cap), then
    /// advances it. Advancing before the sleeper registers would lose the wake-up.
    func advanceOnceSleeping(by duration: Duration) async {
        await until("a sleeper on the clock") { clock.sleeperCount >= 1 }
        // A request timer that was just cancelled can still be counted; let it leave.
        await quiesce()
        clock.advance(by: duration)
    }

    static let hosts = ["mac.tail1234.ts.net", "100.64.0.7"]

    init(
        hosts: [String] = Harness.hosts, epochs observer: (any EpochObserving)? = nil,
        authorizer: TicketAuthorizer? = nil, persistence: (any OutboxPersisting)? = nil,
        heldPersistence: (any HeldSendPersisting)? = nil, signer: CommandSigner? = nil
    ) {
        var configuration = TransportConfiguration(
            desktopId: "AAECAwQFBgcICQoLDA0ODw", deviceId: "ZGVmZ2hpamtsbW5vcHFycw", hosts: hosts,
            client: ClientInfo(app: "Lanework", build: "1"), capabilities: ["core"])
        // No jitter: attempt n waits base * 2^(n-1), so the tests know the delay.
        configuration.backoff = Backoff(jitter: { 1 })
        let signs = self.signs
        client = LaneworkClient(
            configuration: configuration, connector: connector, tickets: tickets,
            authorizer: authorizer ?? { "Lanework-Proof test" },
            signer: signer ?? { _, _, _ in
                signs.bump()
                return "proof-\(signs.value)"
            },
            epochs: observer ?? epochs, persistence: persistence, heldPersistence: heldPersistence,
            clock: clock)
    }
}

/// Lets every task that is ready run, without wall-clock time: for "nothing more happens" checks,
/// after the work that could have made it happen is already done. A fixed number of scheduler turns,
/// so it never makes a test slower or flakier on a busy machine.
func quiesce() async {
    for _ in 0..<200 { await Task.yield() }
}

/// Polls until `condition` holds, one scheduler turn at a time (no wall-clock sleep); records an
/// issue after a bounded number of turns.
func until(
    _ description: String = "condition", sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: @Sendable () async -> Bool
) async {
    for _ in 0..<200_000 {
        if await condition() { return }
        await Task.yield()
    }
    Issue.record("Timed out waiting for \(description)", sourceLocation: sourceLocation)
}

func send(text: String, project: String = "p", clientId: String = MobileID.make()) -> SessionsSendParams {
    SessionsSendParams(clientId: clientId, project: project, conversation: "c", text: text)
}

// MARK: - Persistence and signing fakes

/// An outbox kept in memory, standing in for the Store between "launches".
actor FakeOutbox: OutboxPersisting {
    private(set) var entries: [OutboxEntry] = []
    private(set) var wipes = 0
    var failAdd = false

    func setFailAdd(_ value: Bool) { failAdd = value }
    func seed(_ entry: OutboxEntry) { entries.append(entry) }

    func add(_ entry: OutboxEntry) throws {
        if failAdd { throw TransportError.network }
        if !entries.contains(where: { $0.clientId == entry.clientId }) { entries.append(entry) }
    }

    func remove(clientId: String) { entries.removeAll { $0.clientId == clientId } }
    func list() -> [OutboxEntry] { entries }

    func wipe() {
        entries = []
        wipes += 1
    }
}

/// Counts how often the biometric prompt (the key provider) is asked, and can refuse.
final class PromptCounter: Sendable {
    private struct State {
        var prompts = 0
        var refusals = 0
    }

    private let state = Mutex(State())

    var prompts: Int { state.withLock { $0.prompts } }
    func refuseNext() { state.withLock { $0.refusals += 1 } }

    func ask() throws -> any DeviceSigningKey {
        try state.withLock { state in
            state.prompts += 1
            if state.refusals > 0 {
                state.refusals -= 1
                throw TransportError.authenticationCancelled
            }
            return SoftwareDeviceKey()
        }
    }
}
