import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

/// Fake values only: nothing here is a real code, pin or key.
let validLink =
    "lanework://pair?v=1&id=ZGVmZ2hpamtsbW5vcHFycw&h=mac.example.ts.net&p=38842&n=Test%20Mac"
    + "#c=ABCDEFGHIJKLMNOPQRSTUVWXYZ&k=BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc&d=AAECAwQFBgcICQoLDA0ODw"
let linkDesktopId = "AAECAwQFBgcICQoLDA0ODw"
let helloNonce = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"

func decoded<T: Decodable>(_ type: T.Type, _ json: String) -> T {
    // swiftlint:disable:next force_try
    try! JSONDecoder().decode(T.self, from: Data(json.utf8))
}

func makeHello(desktopId: String = linkDesktopId, open: Bool = true) -> PublicHello {
    decoded(
        PublicHello.self,
        """
        {"protocol":1,"capabilities":["core"],"desktopId":"\(desktopId)",\
        "pairingOpen":\(open),"nonce":"\(helloNonce)"}
        """)
}

func makeResult(
    desktopId: String = linkDesktopId, deviceId: String = "ZGV2aWNlZGV2aWNlZGV2aWM"
) -> PairResult {
    decoded(
        PairResult.self,
        """
        {"device":{"id":"\(deviceId)","name":"iPhone","scopes":[],"projects":[],\
        "createdAt":"2026-12-16T10:00:00.000Z","lastSeenAt":null},\
        "desktop":{"id":"\(desktopId)","name":"Phuong's Mac","version":"1.0.0"},\
        "capabilities":["core"],"serverTime":"2026-12-16T10:00:00.000Z"}
        """)
}

/// A scripted pairing service. `pair` waits until the test calls `allow()` or `fail(_:)`.
final class FakePairingService: PairingService, Sendable {
    private struct State {
        var hellos: [Result<PublicHello, PairingHTTPError>] = []
        var helloHosts: [String] = []
        var request: PairRequest?
        var pairError: PairingHTTPError?
        var pairResult = makeResult()
    }

    private let state = Mutex(State())
    private let gate = AsyncStream.makeStream(of: Void.self)

    func script(hello results: [Result<PublicHello, PairingHTTPError>]) {
        state.withLock { $0.hellos = results }
    }

    var helloHosts: [String] { state.withLock { $0.helloHosts } }
    var lastRequest: PairRequest? { state.withLock { $0.request } }

    func allow(_ result: PairResult = makeResult()) {
        state.withLock { $0.pairResult = result }
        gate.continuation.yield(())
    }

    func refuse(_ error: PairingHTTPError) {
        state.withLock { $0.pairError = error }
        gate.continuation.yield(())
    }

    func hello(endpoint: Endpoint) async throws -> PublicHello {
        let next = state.withLock { state -> Result<PublicHello, PairingHTTPError> in
            state.helloHosts.append(endpoint.host)
            return state.hellos.isEmpty ? .success(makeHello()) : state.hellos.removeFirst()
        }
        return try next.get()
    }

    func pair(endpoint: Endpoint, request: PairRequest) async throws -> PairResult {
        state.withLock { $0.request = request }
        for await _ in gate.stream { break }
        try Task.checkCancellation()
        let (error, result) = state.withLock { ($0.pairError, $0.pairResult) }
        if let error { throw error }
        return result
    }
}

final class FakeLocalNetwork: LocalNetworkAuthorizing, Sendable {
    private let asked = Mutex<[String]>([])
    var hosts: [String] { asked.withLock { $0 } }
    func prepare(host: String, port: UInt16) async { asked.withLock { $0.append(host) } }
}

final class FakeClock: @unchecked Sendable {
    var value: Date
    init(_ value: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.value = value }
}

/// Waits for a condition on the main actor, giving other tasks time to run.
@MainActor
func until(_ what: String, _ condition: @MainActor () -> Bool) async {
    for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
    #expect(condition(), "timed out waiting for \(what)")
}

// MARK: - App model fakes

final class FakeConnection: DesktopConnection, Sendable {
    private struct State {
        var started = 0
        var stopped = 0
        var resumed = 0
        var outboxCleared = 0
        var revokeCalls = 0
        var supportsRevoke = false
        var revokeBehavior = RevokeBehavior.succeed
        var order: [String] = []
    }

    enum RevokeBehavior: Sendable {
        case succeed
        case fail
        /// Waits far longer than any test timeout, and honours cancellation.
        case hang
    }

    private struct RevokeRefused: Error {}

    private let state = Mutex(State())
    private let stateStream = AsyncStream.makeStream(of: ConnectionState.self)
    private let noticeStream = AsyncStream.makeStream(of: TransportNotice.self)

    var started: Int { state.withLock { $0.started } }
    var stopped: Int { state.withLock { $0.stopped } }
    var resumed: Int { state.withLock { $0.resumed } }
    var outboxCleared: Int { state.withLock { $0.outboxCleared } }
    var revokeCalls: Int { state.withLock { $0.revokeCalls } }
    /// The calls in the order they came: `revoke`, `stop`, `clearOutbox`.
    var order: [String] { state.withLock { $0.order } }

    func setRevoke(supported: Bool, _ behavior: RevokeBehavior = .succeed) {
        state.withLock {
            $0.supportsRevoke = supported
            $0.revokeBehavior = behavior
        }
    }

    func emit(_ value: ConnectionState) { stateStream.continuation.yield(value) }
    func emit(_ value: TransportNotice) { noticeStream.continuation.yield(value) }

    func states() async -> AsyncStream<ConnectionState> { stateStream.stream }
    func notices() async -> AsyncStream<TransportNotice> { noticeStream.stream }
    func start() async { state.withLock { $0.started += 1 } }
    func stop() async {
        state.withLock {
            $0.stopped += 1
            $0.order.append("stop")
        }
    }
    func resume() async { state.withLock { $0.resumed += 1 } }
    func appDidBecomeActive() async {}
    func clearOutbox() async {
        state.withLock {
            $0.outboxCleared += 1
            $0.order.append("clearOutbox")
        }
    }

    func supportsDeviceRevoke() async -> Bool { state.withLock { $0.supportsRevoke } }

    func revokeThisDevice() async throws {
        let behavior = state.withLock { state -> RevokeBehavior in
            state.revokeCalls += 1
            state.order.append("revoke")
            return state.revokeBehavior
        }
        switch behavior {
        case .succeed:
            // The Mac answers, then closes with 4403. The client turns that into idle.
            emit(.idle)
        case .fail: throw RevokeRefused()
        case .hang: try await Task.sleep(for: .seconds(3600))
        }
    }
}

final class FakeWiper: DesktopDataWiping, Sendable {
    private struct Failure: Error {}
    private let state = Mutex((wiped: [String](), failing: false))
    var wiped: [String] { state.withLock { $0.wiped } }
    func failNext() { state.withLock { $0.failing = true } }

    func wipe(desktopId: String) async throws {
        try state.withLock {
            if $0.failing {
                $0.failing = false
                throw Failure()
            }
            $0.wiped.append(desktopId)
        }
    }
}

struct FakeFreshness: FreshnessReading {
    var date: Date?
    func lastConfirmed(desktopId: String) async -> Date? { date }
}
