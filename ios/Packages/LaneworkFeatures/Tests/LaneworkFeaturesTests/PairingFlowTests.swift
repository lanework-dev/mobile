import Foundation
import LaneworkPairing
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

@MainActor
private struct Rig {
    let model: PairingModel
    let service = FakePairingService()
    let keys = InMemoryDeviceKeyStore()
    let pinned = InMemoryPinnedDesktopStore()
    let localNetwork = FakeLocalNetwork()
    let clock = FakeClock()
    let slept = SleepLog()

    init(link: String = validLink) {
        let service = self.service
        let clock = self.clock
        let slept = self.slept
        model = PairingModel(
            camera: FakeCamera(current: .authorized), keyStore: keys, pinned: pinned,
            services: { _ in service }, localNetwork: localNetwork, deviceName: "Test iPhone",
            now: { clock.value }, sleep: { await slept.record($0) }, retryDelay: .seconds(3))
        model.pastedText = link
        model.submitPasted()
    }
}

final class SleepLog: Sendable {
    private let state = Mutex((count: 0, holding: false, onSleep: (@Sendable () -> Void)?.none))
    private let gate = AsyncStream.makeStream(of: Void.self)

    var count: Int { state.withLock { $0.count } }
    func hold() { state.withLock { $0.holding = true } }
    func release() { gate.continuation.yield(()) }
    func onSleep(_ action: @escaping @Sendable () -> Void) { state.withLock { $0.onSleep = action } }

    func record(_ duration: Duration) async {
        let (holding, action) = state.withLock { state -> (Bool, (@Sendable () -> Void)?) in
            state.count += 1
            return (state.holding, state.onSleep)
        }
        action?()
        if holding { for await _ in gate.stream { break } }
    }
}

@MainActor
@Suite("Pairing flow", .timeLimit(.minutes(3)))
struct PairingFlowTests {
    @Test func successShowsTheSASThenSavesAndReportsThePairing() async throws {
        let rig = Rig()
        var reported: PinnedDesktop?
        rig.model.onPaired = { reported = $0 }
        rig.model.connect()
        var sas = ""
        await until("waiting for allow") {
            if case .pairing(_, .waitingForAllow(let digits)) = rig.model.phase {
                sas = digits
                return true
            }
            return false
        }
        // The SAS is six digits in two groups, and it is the one the key and pin give.
        let key = try #require(try await rig.keys.existingKey())
        let link = try PairingLink(parsing: validLink)
        #expect(
            sas == ShortAuthString.display(code: link.code, devicePublicKey: key.publicKey, pin: link.pin))
        #expect(sas.count == 7 && sas.dropFirst(3).first == " ")
        #expect(rig.service.lastRequest?.deviceName == "Test iPhone")

        rig.service.allow()
        await until("paired") { reported != nil }
        let saved = try #require(try await rig.pinned.desktop(id: linkDesktopId))
        #expect(saved.name == "Phuong's Mac")
        #expect(saved.deviceId == "ZGV2aWNlZGV2aWNlZGV2aWM")
        #expect(saved.host == "mac.example.ts.net" && saved.port == 38842)
        #expect(saved.spkiPin == link.pin)
        #expect(rig.model.phase == .paired(saved))
    }

    @Test func theMacDenyingStopsWithDenied() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.service.refuse(.denied)
        await until("failed") { rig.model.phase == .failed(.denied) }
        #expect(await rig.pinned.all().isEmpty)
    }

    @Test func aCodeTheMacClosedIsReported() async {
        let rig = Rig()
        rig.service.script(hello: [.success(makeHello(open: false))])
        await rig.model.connectAndWait()
        #expect(rig.model.phase == .failed(.codeClosed))
    }

    @Test func aCodeTheMacRefusesAtPairingIsReported() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.service.refuse(.closed)
        await until("failed") { rig.model.phase == .failed(.codeClosed) }
    }

    @Test func aCodeOlderThanFifteenMinutesExpiresBeforeAnythingIsSent() async {
        let rig = Rig()
        rig.clock.value = rig.clock.value.addingTimeInterval(15 * 60)
        await rig.model.connectAndWait()
        #expect(rig.model.phase == .failed(.expiredLink))
        #expect(rig.service.helloHosts.isEmpty)
    }

    @Test func aWrongServerKeyIsAHardStopWithoutSendingTheCode() async {
        let rig = Rig()
        rig.service.script(hello: [.failure(.pinMismatch)])
        await rig.model.connectAndWait()
        #expect(rig.model.phase == .failed(.pinMismatch))
        #expect(rig.service.lastRequest == nil)
        // The hard stop does not retry and Connect is not offered again.
        rig.model.connect()
        #expect(rig.model.phase == .failed(.pinMismatch))
        #expect(rig.service.helloHosts.count == 1)
    }

    @Test func anotherDesktopIdIsAlsoNotYourMac() async {
        let rig = Rig()
        rig.service.script(hello: [.success(makeHello(desktopId: "BBBBBBBBBBBBBBBBBBBBBB"))])
        await rig.model.connectAndWait()
        #expect(rig.model.phase == .failed(.pinMismatch))
        #expect(rig.service.lastRequest == nil)
    }

    @Test func aPairResultForAnotherDesktopIsRejectedAndNothingIsSaved() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.service.allow(makeResult(desktopId: "BBBBBBBBBBBBBBBBBBBBBB"))
        await until("failed") { rig.model.phase == .failed(.pinMismatch) }
        #expect(await rig.pinned.all().isEmpty)
    }

    @Test func anUnreachableMacWaitsForTheNetworkThenGoesOn() async {
        let rig = Rig()
        rig.service.script(hello: [
            .failure(.network), .failure(.network), .failure(.network), .success(makeHello()),
        ])
        rig.slept.hold()
        rig.model.connect()
        await until("waiting for the network") {
            if case .pairing(_, .waitingForNetwork) = rig.model.phase { true } else { false }
        }
        rig.slept.release()
        await until("waiting for allow") { isWaitingForAllow(rig.model.phase) }
        #expect(rig.slept.count == 1)
        // The link's name is tried first, then the address, on each round.
        #expect(
            rig.service.helloHosts == ["Test Mac", "mac.example.ts.net", "Test Mac", "mac.example.ts.net"])
        rig.model.reset()
    }

    @Test func whileUnreachableTheCodeEventuallyExpires() async {
        let rig = Rig()
        rig.service.script(hello: Array(repeating: .failure(.network), count: 50))
        let clock = rig.clock
        rig.slept.onSleep { clock.value = clock.value.addingTimeInterval(400) }
        await rig.model.connectAndWait()
        #expect(rig.model.phase == .failed(.expiredLink))
    }

    @Test func aDroppedConnectionWhileWaitingForAllowIsReported() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.service.refuse(.network)
        await until("failed") { rig.model.phase == .failed(.connectionLost) }
    }

    @Test func theMacNotAnsweringInTimeIsReported() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.service.refuse(.timedOut)
        await until("failed") { rig.model.phase == .failed(.timedOut) }
    }

    @Test func cancelStopsTheFlowAndReturnsToStart() async {
        let rig = Rig()
        rig.model.connect()
        await until("waiting") { isWaitingForAllow(rig.model.phase) }
        rig.model.reset()
        #expect(rig.model.phase == .idle)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(rig.model.phase == .idle)
        #expect(await rig.pinned.all().isEmpty)
    }

    @Test func aLanAddressAsksForLocalNetworkAccessFirstButTailscaleDoesNot() async {
        let lan = Rig(link: validLink.replacingOccurrences(of: "mac.example.ts.net", with: "192.168.1.20"))
        lan.model.connect()
        await until("waiting") { isWaitingForAllow(lan.model.phase) }
        #expect(lan.localNetwork.hosts == ["192.168.1.20"])
        lan.model.reset()

        let tailscale = Rig()
        tailscale.model.connect()
        await until("waiting") { isWaitingForAllow(tailscale.model.phase) }
        #expect(tailscale.localNetwork.hosts.isEmpty)
        tailscale.model.reset()
    }

    @Test func localAddressRules() {
        #expect(LocalAddress.needsLocalNetwork("192.168.0.4"))
        #expect(LocalAddress.needsLocalNetwork("10.1.2.3"))
        #expect(LocalAddress.needsLocalNetwork("172.20.0.1"))
        #expect(LocalAddress.needsLocalNetwork("mac.local"))
        #expect(LocalAddress.needsLocalNetwork("fe80::1"))
        #expect(!LocalAddress.needsLocalNetwork("100.64.0.7"))
        #expect(!LocalAddress.needsLocalNetwork("172.32.0.1"))
        #expect(!LocalAddress.needsLocalNetwork("mac.tail1234.ts.net"))
    }

    @Test func noMessageEverCarriesTheCodeOrThePin() {
        let all: [PairingFailure] = [
            .expiredLink, .codeClosed, .denied, .timedOut, .pinMismatch, .deviceLimit, .rateLimited,
            .connectionLost, .authenticationCancelled, .keyUnavailable, .saveFailed,
            .savedDesktopsUnreadable, .unexpectedAnswer,
        ]
        for failure in all {
            #expect(!failure.message.contains("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
            #expect(!failure.message.contains(" · "))
        }
    }
}

@MainActor
@Suite("Pairing again with a known desktop", .timeLimit(.minutes(3)))
struct RePairTests {
    private static func saved(pin: SPKIPin? = nil, host: String? = nil) throws -> PinnedDesktop {
        let link = try PairingLink(parsing: validLink)
        return PinnedDesktop(
            desktopId: link.desktopId, name: "Office Mac", spkiPin: pin ?? link.pin,
            host: host ?? link.host, port: link.port, deviceId: "b2xkZGV2aWNlb2xkZGV2aWM", dnsName: link.name)
    }

    // swiftlint:disable:next force_try
    private static let otherPin = try! SPKIPin(bytes: Data(repeating: 9, count: 32))

    @Test func anotherPinForAKnownDesktopStopsBeforeAnythingIsSent() async throws {
        let rig = Rig()
        let old = try Self.saved(pin: Self.otherPin)
        await rig.pinned.save(old)
        await rig.model.connectAndWait()
        guard case .replacing(_, let saved, let change) = rig.model.phase else {
            Issue.record("expected the replacement warning, got \(rig.model.phase)")
            return
        }
        #expect(saved == old && change == .securityKey)
        // Nothing reached the network, and the saved record is untouched.
        #expect(rig.service.helloHosts.isEmpty && rig.service.lastRequest == nil)
        #expect(await rig.pinned.desktop(id: linkDesktopId) == old)
        // Connect again does not slip past the warning.
        rig.model.connect()
        #expect(rig.service.helloHosts.isEmpty)
    }

    @Test func confirmingTheWarningPairsAndReplacesThePin() async throws {
        let rig = Rig()
        await rig.pinned.save(try Self.saved(pin: Self.otherPin))
        await rig.model.connectAndWait()
        rig.model.confirmReplacement()
        await until("waiting for allow") { isWaitingForAllow(rig.model.phase) }
        rig.service.allow()
        await until("paired") { if case .paired = rig.model.phase { true } else { false } }
        let link = try PairingLink(parsing: validLink)
        #expect(await rig.pinned.desktop(id: linkDesktopId)?.spkiPin == link.pin)
    }

    @Test func cancellingTheWarningKeepsTheSavedDesktop() async throws {
        let rig = Rig()
        let old = try Self.saved(pin: Self.otherPin)
        await rig.pinned.save(old)
        await rig.model.connectAndWait()
        rig.model.reset()
        #expect(rig.model.phase == .idle)
        #expect(await rig.pinned.desktop(id: linkDesktopId) == old)
        #expect(rig.service.helloHosts.isEmpty)
    }

    @Test func anotherAddressWithTheSamePinAlsoAsks() async throws {
        let rig = Rig()
        await rig.pinned.save(try Self.saved(host: "192.168.1.20"))
        await rig.model.connectAndWait()
        guard case .replacing(_, _, let change) = rig.model.phase else {
            Issue.record("expected the replacement warning, got \(rig.model.phase)")
            return
        }
        #expect(change == .address)
        #expect(rig.service.helloHosts.isEmpty)
    }

    @Test func theSamePinAndAddressIsAPlainRePair() async throws {
        let rig = Rig()
        await rig.pinned.save(try Self.saved())
        rig.model.connect()
        await until("waiting for allow") { isWaitingForAllow(rig.model.phase) }
        rig.model.reset()
    }

    @Test func theWarningExpiresWithTheCode() async throws {
        let rig = Rig()
        await rig.pinned.save(try Self.saved(pin: Self.otherPin))
        await rig.model.connectAndWait()
        rig.clock.value = rig.clock.value.addingTimeInterval(15 * 60)
        rig.model.refreshExpiry()
        #expect(rig.model.phase == .failed(.expiredLink))
        rig.model.confirmReplacement()
        #expect(rig.model.phase == .failed(.expiredLink))
    }
}

private func isWaitingForAllow(_ phase: PairingModel.Phase) -> Bool {
    if case .pairing(_, .waitingForAllow) = phase { true } else { false }
}
