import Foundation
import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

private let spkiPin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private func desktop(port: UInt16 = 38842) -> PinnedDesktop {
    PinnedDesktop(
        desktopId: linkDesktopId, name: "Test Mac", spkiPin: spkiPin, host: "100.64.0.7", port: port,
        deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM", dnsName: "mac.example.ts.net")
}

@MainActor
private struct Rig {
    let model: AppModel
    let pinned: InMemoryPinnedDesktopStore
    let keys = InMemoryDeviceKeyStore()
    let wiper = FakeWiper()
    let connection = FakeConnection()

    init(saved: [PinnedDesktop] = [], freshness: Date? = nil, revokeTimeout: Duration = .seconds(3)) {
        pinned = InMemoryPinnedDesktopStore(saved)
        let connection = self.connection
        model = AppModel(
            pairing: PairingModel(
                camera: FakeCamera(current: .authorized), keyStore: keys, pinned: pinned),
            pinned: pinned, wiper: wiper, freshness: FakeFreshness(date: freshness),
            revokeTimeout: revokeTimeout, connectWait: .zero,
            makeConnection: { _ in FakeDesktopClient(connection) })
    }
}

@MainActor
@Suite("App model", .timeLimit(.minutes(3)))
struct AppModelTests {
    @Test func launchWithoutAPairingShowsThePairingScreen() async {
        let rig = Rig()
        await rig.model.restore()
        #expect(rig.model.phase == .unpaired)
        #expect(rig.connection.started == 0)
    }

    @Test func launchRestoresThePairedDesktopAndConnects() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        #expect(rig.model.phase == .paired(desktop()))
        #expect(rig.connection.started == 1)
    }

    @Test func aFinishedPairingSwitchesToTheTabsAndConnects() async {
        let rig = Rig()
        await rig.model.restore()
        await rig.model.pairing.onPaired?(desktop())
        #expect(rig.model.phase == .paired(desktop()))
        #expect(rig.connection.started == 1)
    }

    @Test func transportHealthAndDataFreshnessAreSeparate() async {
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        let rig = Rig(saved: [desktop()], freshness: stamp)
        await rig.model.restore()
        rig.connection.emit(.waiting(attempt: 1, delay: .seconds(2)))
        await until("reconnecting") { rig.model.connection == .waiting(attempt: 1, delay: .seconds(2)) }
        #expect(
            rig.model.banner
                == ConnectionBannerState(transport: .reconnecting, freshness: .cached(asOf: stamp)))
        rig.connection.emit(.connected(Endpoint(host: "100.64.0.7", port: 38842)))
        await until("connected") { rig.model.banner.transport == .connected }
        #expect(rig.model.banner.freshness == .cached(asOf: stamp))
    }

    @Test func noDataYetReadsAsUnavailableNotAsADeadLink() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.connection.emit(.connected(Endpoint(host: "100.64.0.7", port: 38842)))
        await until("connected") { rig.model.banner.transport == .connected }
        #expect(rig.model.banner.freshness == .unavailable)
    }

    @Test func aHardStopShowsAsOfflineWithItsReason() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.connection.emit(.stopped(.pinMismatch))
        await until("stopped") { rig.model.connection == .stopped(.pinMismatch) }
        #expect(rig.model.banner.transport == .offline)
        #expect(!StopReason.pinMismatch.canRetry)
        #expect(StopReason.authenticationCancelled.canRetry)
        await rig.model.retryConnection()
        #expect(rig.connection.resumed == 1)
    }

    @Test func aRemovedPhoneSaysSoAndOffersOnlyPairingAgain() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.connection.emit(.stopped(.revokedOrDisabled))
        await until("stopped") { rig.model.connection == .stopped(.revokedOrDisabled) }
        #expect(StopReason.revokedOrDisabled.isRemoval)
        #expect(StopReason.revoked.isRemoval)
        #expect(StopReason.removedTitle == "Removed by your Mac")
        #expect(!StopReason.revokedOrDisabled.canRetry)
        #expect(!StopReason.revoked.canRetry)
        #expect(
            StopReason.revokedOrDisabled.message
                == "Your Mac removed this phone or turned mobile access off. Pair again to reconnect.")
        #expect(!StopReason.revoked.message.contains(" · "))
        #expect(!StopReason.revokedOrDisabled.message.contains(" · "))
        #expect(!StopReason.pinMismatch.isRemoval)
        #expect(!StopReason.disabled.isRemoval)
        #expect(StopReason.disabled.canRetry)
    }

    @Test func pairingAgainFromARemovalUnpairsAndShowsPairing() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.connection.emit(.stopped(.revoked))
        await until("stopped") { rig.model.connection == .stopped(.revoked) }
        await rig.model.unpair()
        #expect(rig.model.phase == .unpaired)
        #expect(rig.model.connection == .idle)
    }

    @Test func anEndpointChangeIsSavedWithThePairing() async throws {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.connection.emit(.endpointChanged(port: 38852))
        await until("moved") { rig.model.phase == .paired(desktop(port: 38852)) }
        #expect(try await rig.pinned.desktop(id: linkDesktopId)?.port == 38852)
    }

    @Test func unpairWipesEverythingAndReturnsToPairing() async throws {
        let rig = Rig(saved: [desktop()])
        _ = try await rig.keys.createKey()
        await rig.model.restore()
        await rig.model.unpair()
        #expect(rig.wiper.wiped == [linkDesktopId])
        #expect(rig.connection.outboxCleared == 1)
        #expect(rig.connection.stopped >= 1)
        #expect(await rig.pinned.all().isEmpty)
        #expect(rig.model.phase == .unpaired)
        #expect(rig.model.pairing.phase == .idle)
        // The device key stays, so pairing again makes no new key.
        #expect(try await rig.keys.existingKey() != nil)
    }

    @Test func aFailedWipeKeepsThePairingAndReconnects() async {
        let rig = Rig(saved: [desktop()])
        await rig.model.restore()
        rig.wiper.failNext()
        await rig.model.unpair()
        #expect(rig.model.unpairFailed)
        #expect(rig.model.phase == .paired(desktop()))
        #expect(await rig.pinned.all().count == 1)
        #expect(rig.connection.started == 2)
    }

    @Test func unpairAsksAMacThatListsTheCapabilityToRevokeFirstThenWipes() async {
        let rig = Rig(saved: [desktop()])
        rig.connection.setRevoke(supported: true)
        await rig.model.restore()
        await rig.model.unpair()
        #expect(rig.connection.revokeCalls == 1)
        #expect(rig.connection.order.first == "revoke")
        #expect(rig.connection.order.contains("stop"))
        #expect(rig.wiper.wiped == [linkDesktopId])
        #expect(await rig.pinned.all().isEmpty)
        #expect(rig.model.phase == .unpaired)
        #expect(!rig.model.unpairFailed)
    }

    @Test func unpairSkipsTheRevokeWhenTheMacDoesNotListTheCapability() async {
        let rig = Rig(saved: [desktop()])
        rig.connection.setRevoke(supported: false)
        await rig.model.restore()
        await rig.model.unpair()
        #expect(rig.connection.revokeCalls == 0)
        #expect(rig.wiper.wiped == [linkDesktopId])
        #expect(rig.model.phase == .unpaired)
    }

    @Test func unpairStillCompletesWhenTheRevokeFails() async {
        let rig = Rig(saved: [desktop()])
        rig.connection.setRevoke(supported: true, .fail)
        await rig.model.restore()
        await rig.model.unpair()
        #expect(rig.connection.revokeCalls == 1)
        #expect(rig.wiper.wiped == [linkDesktopId])
        #expect(rig.model.phase == .unpaired)
        #expect(!rig.model.unpairFailed)
    }

    @Test func unpairStillCompletesWhenTheRevokeTimesOut() async {
        let rig = Rig(saved: [desktop()], revokeTimeout: .milliseconds(50))
        rig.connection.setRevoke(supported: true, .hang)
        await rig.model.restore()
        await rig.model.unpair()
        #expect(rig.connection.revokeCalls == 1)
        #expect(rig.wiper.wiped == [linkDesktopId])
        #expect(rig.model.phase == .unpaired)
        #expect(!rig.model.unpairFailed)
    }

    @Test func theCloseAfterARevokeLeavesNoErrorState() async {
        let rig = Rig(saved: [desktop()])
        rig.connection.setRevoke(supported: true)
        await rig.model.restore()
        await rig.model.unpair()
        // The client reports the expected 4403 as idle, never as a stop with a reason.
        #expect(rig.model.connection == .idle)
        #expect(rig.model.banner.transport != .offline)
        #expect(!rig.model.unpairFailed)
        #expect(rig.model.phase == .unpaired)
    }

    @Test func aFailedWipeAfterARevokeStillReportsTheFailure() async {
        let rig = Rig(saved: [desktop()])
        rig.connection.setRevoke(supported: true)
        await rig.model.restore()
        rig.wiper.failNext()
        await rig.model.unpair()
        #expect(rig.model.unpairFailed)
        #expect(rig.model.phase == .paired(desktop()))
    }

    @Test func pinnedDesktopsTryTheNameBeforeTheAddress() {
        #expect(desktop().hosts == ["mac.example.ts.net", "100.64.0.7"])
    }
}

@Suite("Connection banner state", .timeLimit(.minutes(3)))
struct ConnectionBannerStateTests {
    @Test func theBannerHidesOnlyWhenHealthyAndLive() {
        let state = ConnectionBannerState(transport: .connected, freshness: .live)
        #expect(!state.isVisible)
        #expect(ConnectionBannerState(transport: .offline, freshness: .live).isVisible)
        #expect(ConnectionBannerState(transport: .connected, freshness: .cached(asOf: .now)).isVisible)
    }

    @Test func eachStateHasItsToneAndAText() {
        #expect(TransportHealth.connected.tone == .success)
        #expect(DataFreshness.cached(asOf: .now).tone == .warning)
        #expect(TransportHealth.offline.tone == .critical)
        let titles = [
            TransportHealth.connected.title, TransportHealth.connecting.title,
            TransportHealth.reconnecting.title, TransportHealth.offline.title,
            DataFreshness.live.title, DataFreshness.cached(asOf: .now).title, DataFreshness.unavailable.title,
        ]
        #expect(titles.allSatisfy { !$0.contains(" · ") })
    }
}
