import Foundation
import LaneworkPairing
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

private let pin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private let alpha = PinnedDesktop(
    desktopId: "AAAAAAAAAAAAAAAAAAAAAA", name: "Alpha", spkiPin: pin, host: "100.64.0.1", port: 38842,
    deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM")
private let beta = PinnedDesktop(
    desktopId: "BBBBBBBBBBBBBBBBBBBBBB", name: "Beta", spkiPin: pin, host: "100.64.0.2", port: 38842,
    deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM")

private final class Log<Value: Sendable>: Sendable {
    private let state: Mutex<Value>
    init(_ value: Value) { state = Mutex(value) }
    func withLock<R: Sendable>(_ body: (inout Value) -> R) -> R { state.withLock { body(&$0) } }
    var value: Value { state.withLock { $0 } }
}

@MainActor
private struct Rig {
    let session: DesktopSession
    let first = FakeConnection()
    let second = FakeConnection()

    init(freshness: Date? = nil) {
        let (first, second) = (self.first, self.second)
        let counter = Log(0)
        session = DesktopSession(
            freshness: FakeFreshness(date: freshness), cache: nil,
            makeConnection: { _ in
                let made = counter.withLock { count -> Int in
                    count += 1
                    return count
                }
                return FakeDesktopClient(made == 1 ? first : second)
            })
    }

    func attach(_ desktop: PinnedDesktop, events: Log<[String]> = Log([])) async {
        await session.attach(
            desktop, onAttaching: { events.withLock { $0.append("attaching") } },
            onReady: { events.withLock { $0.append("ready") } })
    }
}

@MainActor
@Suite("Desktop session", .timeLimit(.minutes(3)))
struct DesktopSessionTests {
    @Test func attachingReportsItsStepsInOrderThenStartsTheClient() async {
        let rig = Rig()
        let events = Log<[String]>([])
        await rig.attach(alpha, events: events)
        #expect(events.value == ["attaching", "ready"])
        #expect(rig.first.started == 1)
        #expect(rig.session.client != nil)
    }

    @Test func stateAndFreshnessChangeTogether() async {
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        let rig = Rig(freshness: stamp)
        await rig.attach(alpha)
        #expect(rig.session.lastConfirmed == stamp)
        rig.first.emit(.connected(Endpoint(host: "100.64.0.1", port: 38842)))
        await until("connected") { rig.session.connection.health == .connected }
    }

    @Test func aReplacedConnectionIsStoppedAndItsLateStateIgnored() async {
        let rig = Rig()
        await rig.attach(alpha)
        await rig.attach(beta)
        #expect(rig.first.stopped >= 1)
        #expect(rig.second.started == 1)
        rig.first.emit(.stopped(.pinMismatch))
        rig.second.emit(.connected(Endpoint(host: "100.64.0.2", port: 38842)))
        await until("second connected") { rig.session.connection.health == .connected }
        #expect(rig.session.connection == .connected(Endpoint(host: "100.64.0.2", port: 38842)))
    }

    @Test func anEndpointNoticeIsReportedWithTheDesktopId() async {
        let rig = Rig()
        let seen = Log<[String]>([])
        rig.session.onEndpointMoved = { id, port in seen.withLock { $0.append("\(id):\(port)") } }
        await rig.attach(alpha)
        rig.first.emit(.endpointChanged(port: 9))
        await until("notice") { !seen.withLock { $0.isEmpty } }
        #expect(seen.value == ["\(alpha.desktopId):9"])
    }

    @Test func invalidateStopsTheClientAndMakesLateNoticesStale() async {
        let rig = Rig()
        let seen = Log<[String]>([])
        rig.session.onEndpointMoved = { id, _ in seen.withLock { $0.append(id) } }
        await rig.attach(alpha)
        await rig.session.invalidate()
        #expect(rig.first.stopped >= 1)
        rig.first.emit(.endpointChanged(port: 9))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(seen.withLock { $0.isEmpty })
    }

    @Test func resetForgetsTheClientStateAndFreshness() async {
        let rig = Rig(freshness: .now)
        await rig.attach(alpha)
        rig.session.reset()
        #expect(rig.session.client == nil)
        #expect(rig.session.connection == .idle)
        #expect(rig.session.lastConfirmed == nil)
    }

    @Test func retryResumesTheClient() async {
        let rig = Rig()
        await rig.attach(alpha)
        await rig.session.retry()
        #expect(rig.first.resumed == 1)
    }

    @Test func waitingForAConnectionReturnsAtOnceWhenOneIsDecidedAndAtTheDeadlineOtherwise() async {
        let rig = Rig()
        await rig.attach(alpha)
        let start = ContinuousClock.now
        await rig.session.waitUntilConnected(for: .milliseconds(80))
        #expect(ContinuousClock.now - start >= .milliseconds(70))
        rig.first.emit(.stopped(.pinMismatch))
        await until("stopped") { rig.session.connection == .stopped(.pinMismatch) }
        let again = ContinuousClock.now
        await rig.session.waitUntilConnected(for: .seconds(5))
        #expect(ContinuousClock.now - again < .seconds(1))
    }
}
