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

/// Waits for a condition on the main actor. It polls with a short sleep, not a bare `Task.yield()`:
/// tests run in parallel, and a loop that only yields keeps the main actor busy, so on a small CI
/// machine the tests starved each other (and the work they waited for) until they timed out. The
/// limit is wall-clock, so a broken test still ends. A cancelled task stops waiting at once: a sleep
/// in it throws without suspending, which would turn this loop into a tight one.
@MainActor
func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition(), ContinuousClock.now < deadline {
        do { try await Task.sleep(for: .milliseconds(2)) } catch { break }
    }
    return condition()
}

/// Waits for a task to end, with the same limit as `until`. A bare `await task.value` waits for ever
/// when the task is blocked (a held reply never released, a stream that never ends), and a test that
/// got there after a failed `until` would hang the whole run instead of failing.
@MainActor
func finish<T: Sendable>(_ task: Task<T, Never>, _ what: String) async {
    let ended = Mutex(false)
    Task { _ = await task.value; ended.withLock { $0 = true } }
    await until("\(what) to end") { ended.withLock { $0 } }
}

/// Waits for a condition on the main actor, giving other tasks time to run.
@MainActor
func until(_ what: String, _ condition: @MainActor () -> Bool) async {
    let met = await waitUntil(condition)
    #expect(met, "timed out waiting for \(what)")
}

#if canImport(UIKit)
    import UIKit

    /// Runs one pass of the main run loop, so layout, commits and timers that are due get their turn.
    @MainActor
    func pumpRunLoop() { RunLoop.main.run(mode: .default, before: Date()) }

    private func viewCount(_ view: UIView) -> Int { view.subviews.reduce(1) { $0 + viewCount($1) } }

    /// Lays the window out again and again until the view tree stops changing for a few passes.
    @MainActor
    func layOutUntilStable(_ window: UIWindow, passes: Int = 5) async {
        var last = -1
        var steady = 0
        let deadline = ContinuousClock.now + .seconds(10)
        while steady < passes, ContinuousClock.now < deadline {
            pumpRunLoop()
            window.layoutIfNeeded()
            let count = viewCount(window)
            steady = count == last ? steady + 1 : 0
            last = count
            await Task.yield()
        }
    }
#endif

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
        /// The person turned Face ID down: nothing was sent.
        case cancelled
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
        case .cancelled: throw TransportError.authenticationCancelled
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

// swiftlint:disable opening_brace
// swift-format wraps long signatures with the brace on its own line.
/// An in-memory cache with the same read-back rules as the Store.
final class FakeSessionsCache: SessionsCaching, Sendable {
    private struct State {
        var sessions: [SessionItem] = []
        var sessionsConfirmed: Date?
        var projects: [ProjectItem] = []
        var assistant: [String: CachedAssistantConversation] = [:]
        var transcripts: [String: CachedTranscript] = [:]
        var drafts: [String: String] = [:]
        var appended: [AppliedEvent] = []
        var snapshots = 0
    }

    private let state = Mutex(State())

    func seed(sessions: [SessionItem], confirmed: Date?) {
        state.withLock {
            $0.sessions = sessions
            $0.sessionsConfirmed = confirmed
        }
    }
    func seed(transcript: CachedTranscript, conversation: String) {
        state.withLock { $0.transcripts[conversation] = transcript }
    }
    func seed(draft: String, conversation: String) { state.withLock { $0.drafts[conversation] = draft } }

    var savedSessions: [SessionItem] { state.withLock { $0.sessions } }
    var appended: [AppliedEvent] { state.withLock { $0.appended } }
    var snapshots: Int { state.withLock { $0.snapshots } }
    func savedDraft(_ conversation: String) -> String? { state.withLock { $0.drafts[conversation] } }

    func replaceSessions(desktopId: String, _ items: [SessionItem], at date: Date) async throws {
        state.withLock {
            $0.sessions = items
            $0.sessionsConfirmed = date
        }
    }
    func sessions(desktopId: String) async throws -> [SessionItem] { state.withLock { $0.sessions } }
    func replaceProjects(desktopId: String, _ items: [ProjectItem], at date: Date) async throws {
        state.withLock { $0.projects = items }
    }
    func projects(desktopId: String) async throws -> [ProjectItem] { state.withLock { $0.projects } }
    func seed(projects: [ProjectItem]) { state.withLock { $0.projects = projects } }
    var savedProjects: [ProjectItem] { state.withLock { $0.projects } }
    func saveAssistantConversation(
        desktopId: String, project: String, conversation: String, at date: Date
    ) async throws {
        state.withLock {
            $0.assistant[desktopId] = CachedAssistantConversation(
                project: project, conversation: conversation)
        }
    }
    func assistantConversation(desktopId: String) async throws -> CachedAssistantConversation? {
        state.withLock { $0.assistant[desktopId] }
    }
    func clearAssistantConversation(desktopId: String, at date: Date) async throws {
        state.withLock { $0.assistant[desktopId] = nil }
    }
    func seed(assistant: CachedAssistantConversation, desktopId: String) {
        state.withLock { $0.assistant[desktopId] = assistant }
    }
    func sessionsConfirmed(desktopId: String) async -> Date? { state.withLock { $0.sessionsConfirmed } }

    func storeSnapshot(desktopId: String, conversation: String, snapshot: WireSnapshot, at date: Date)
        async throws
    {
        state.withLock {
            $0.snapshots += 1
            $0.transcripts[conversation] = CachedTranscript(
                state: TranscriptState(snapshot: snapshot), confirmedAt: date)
        }
    }

    func appendEvents(
        desktopId: String, conversation: String, epoch: String, events: [AppliedEvent], at date: Date
    ) async throws {
        state.withLock {
            $0.appended += events
            var cached = $0.transcripts[conversation] ?? CachedTranscript()
            for event in events {
                cached.state.apply(event: event.event)
                cached.state.advance(to: event.seq)
            }
            cached.confirmedAt = date
            $0.transcripts[conversation] = cached
        }
    }

    func transcript(desktopId: String, conversation: String) async throws -> CachedTranscript {
        state.withLock { $0.transcripts[conversation] ?? CachedTranscript() }
    }

    func confirm(desktopId: String, conversation: String, at date: Date) async throws {
        state.withLock { $0.transcripts[conversation]?.confirmedAt = date }
    }

    func saveDraft(desktopId: String, conversation: String, text: String, at date: Date) async throws {
        state.withLock { $0.drafts[conversation] = text.isEmpty ? nil : text }
    }

    func draft(desktopId: String, conversation: String) async throws -> String? {
        state.withLock { $0.drafts[conversation] }
    }
}
// swiftlint:enable opening_brace
