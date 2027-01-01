import Foundation
import LaneworkPairing
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

private let pin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private let alpha = PinnedDesktop(
    desktopId: "AAAAAAAAAAAAAAAAAAAAAA", name: "Alpha", spkiPin: pin, host: "100.64.0.1", port: 38842,
    deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM")

@MainActor
private struct Rig {
    let removal: DesktopRemoval
    let session: DesktopSession
    let pinned: InMemoryPinnedDesktopStore
    let wiper = FakeWiper()
    let connection = FakeConnection()

    init(revokeTimeout: Duration = .seconds(3)) {
        pinned = InMemoryPinnedDesktopStore([alpha])
        removal = DesktopRemoval(
            pinned: pinned, wiper: wiper, revokeTimeout: revokeTimeout, connectWait: .zero)
        let connection = self.connection
        session = DesktopSession(
            freshness: FakeFreshness(date: nil), cache: nil,
            makeConnection: { _ in FakeDesktopClient(connection) })
    }

    func attach() async {
        await session.attach(alpha, onAttaching: {}, onReady: {})
    }
}

@MainActor
@Suite("Desktop removal", .timeLimit(.minutes(3)))
struct DesktopRemovalTests {
    @Test func removalRevokesFirstThenStopsClearsAndWipes() async {
        let rig = Rig()
        rig.connection.setRevoke(supported: true)
        await rig.attach()
        let done = await rig.removal.removeData(of: alpha, session: rig.session)
        #expect(done)
        #expect(!rig.removal.failed)
        #expect(rig.connection.order.first == "revoke")
        #expect(rig.connection.order.contains("stop"))
        #expect(rig.connection.outboxCleared == 1)
        #expect(rig.wiper.wiped == [alpha.desktopId])
        #expect(await rig.pinned.all().isEmpty)
    }

    @Test func aMacWithoutTheCapabilityIsNotAsked() async {
        let rig = Rig()
        rig.connection.setRevoke(supported: false)
        await rig.attach()
        #expect(await rig.removal.removeData(of: alpha, session: rig.session))
        #expect(rig.connection.revokeCalls == 0)
    }

    @Test func aRefusedOrHungRevokeStillRemoves() async {
        let refused = Rig()
        refused.connection.setRevoke(supported: true, .fail)
        await refused.attach()
        #expect(await refused.removal.removeData(of: alpha, session: refused.session))
        #expect(refused.connection.revokeCalls == 1)

        let hung = Rig(revokeTimeout: .milliseconds(50))
        hung.connection.setRevoke(supported: true, .hang)
        await hung.attach()
        #expect(await hung.removal.removeData(of: alpha, session: hung.session))
        #expect(hung.connection.revokeCalls == 1)
        #expect(hung.wiper.wiped == [alpha.desktopId])
    }

    @Test func turningFaceIDDownKeepsTheDesktopPaired() async {
        let rig = Rig()
        rig.connection.setRevoke(supported: true, .cancelled)
        await rig.attach()
        let done = await rig.removal.removeData(of: alpha, session: rig.session)
        #expect(!done)
        #expect(!rig.removal.failed)
        #expect(rig.connection.revokeCalls == 1)
        #expect(!rig.connection.order.contains("stop"))
        #expect(rig.wiper.wiped.isEmpty)
        #expect(await rig.pinned.all().count == 1)
    }

    @Test func aFailedWipeKeepsThePinAndSetsFailedUntilCleared() async {
        let rig = Rig()
        await rig.attach()
        rig.wiper.failNext()
        let done = await rig.removal.removeData(of: alpha, session: rig.session)
        #expect(!done)
        #expect(rig.removal.failed)
        #expect(await rig.pinned.all().count == 1)
        rig.removal.clearFailure()
        #expect(!rig.removal.failed)
    }

    @Test func aNewRemovalStartsWithoutTheOldFailure() async {
        let rig = Rig()
        await rig.attach()
        rig.wiper.failNext()
        _ = await rig.removal.removeData(of: alpha, session: rig.session)
        #expect(await rig.removal.removeData(of: alpha, session: rig.session))
        #expect(!rig.removal.failed)
    }
}
