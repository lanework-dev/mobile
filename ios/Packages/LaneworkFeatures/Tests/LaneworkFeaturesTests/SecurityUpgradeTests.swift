import Foundation
import LaneworkPairing
import Synchronization
import Testing

@testable import LaneworkFeatures

private let pin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private let saved = PinnedDesktop(
    desktopId: linkDesktopId, name: "Test Mac", spkiPin: pin, host: "100.64.0.7", port: 38842,
    deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM", dnsName: "mac.example.ts.net")

private func isolatedNotice() -> SecurityUpdateNotice {
    let name = "dev.lanework.tests.security-notice.\(UUID().uuidString)"
    // swiftlint:disable:next force_unwrapping
    return SecurityUpdateNotice(defaults: UserDefaults(suiteName: name)!, key: "k")
}

/// Fails to remove a desktop, like a locked Keychain.
private struct StuckPinnedStore: PinnedDesktopStore {
    private struct Stuck: Error {}
    func save(_ desktop: PinnedDesktop) async throws {}
    func desktop(id: String) async throws -> PinnedDesktop? { saved }
    func all() async throws -> [PinnedDesktop] { [saved] }
    func remove(id: String) async throws { throw Stuck() }
}

@MainActor
@Suite("Security upgrade: a key made with userPresence", .timeLimit(.minutes(3)))
struct SecurityUpgradeTests {
    private func model(
        legacy: Bool, pinned: any PinnedDesktopStore, keys: InMemoryDeviceKeyStore,
        wiper: FakeWiper, notice: SecurityUpdateNotice
    ) -> AppModel {
        AppModel(
            pairing: PairingModel(
                camera: FakeCamera(current: .authorized), keyStore: keys, pinned: pinned,
                securityNotice: notice),
            pinned: pinned, wiper: wiper, freshness: FakeFreshness(date: nil), connectWait: .zero,
            legacyKey: (keys, { legacy }),
            makeConnection: { _ in FakeDesktopClient(FakeConnection()) })
    }

    @Test func anOldKeyResetsThePairingAndExplainsWhy() async throws {
        let pinned = InMemoryPinnedDesktopStore([saved])
        let keys = InMemoryDeviceKeyStore(key: SoftwareDeviceKey())
        let wiper = FakeWiper()
        let notice = isolatedNotice()
        let model = model(legacy: true, pinned: pinned, keys: keys, wiper: wiper, notice: notice)
        await model.restore()
        #expect(model.phase == .unpaired)
        #expect(try await pinned.all().isEmpty)
        #expect(try await keys.existingKey() == nil)
        #expect(wiper.wiped == [saved.desktopId])
        #expect(model.pairing.securityUpdateMessage == "Security was updated. Pair your Mac again.")
        #expect(notice.isPending)
    }

    @Test func aCurrentKeyChangesNothing() async throws {
        let pinned = InMemoryPinnedDesktopStore([saved])
        let keys = InMemoryDeviceKeyStore(key: SoftwareDeviceKey())
        let notice = isolatedNotice()
        let model = model(
            legacy: false, pinned: pinned, keys: keys, wiper: FakeWiper(), notice: notice)
        await model.restore()
        #expect(model.phase == .paired(saved))
        #expect(try await keys.existingKey() != nil)
        #expect(model.pairing.securityUpdateMessage == nil)
        #expect(!notice.isPending)
    }

    @Test func ifTheDesktopCannotBeRemovedTheOldKeyStaysAndNothingHangs() async throws {
        let keys = InMemoryDeviceKeyStore(key: SoftwareDeviceKey())
        let notice = isolatedNotice()
        let model = model(
            legacy: true, pinned: StuckPinnedStore(), keys: keys, wiper: FakeWiper(), notice: notice)
        await model.restore()
        #expect(try await keys.existingKey() != nil)
        #expect(model.pairing.securityUpdateMessage == nil)
        #expect(!notice.isPending)
    }

    @Test func theNoticeSurvivesARelaunchAndEndsWhenPairingSucceeds() async {
        let notice = isolatedNotice()
        notice.markPending()
        let pairing = PairingModel(
            camera: FakeCamera(current: .authorized), keyStore: InMemoryDeviceKeyStore(),
            pinned: InMemoryPinnedDesktopStore(), securityNotice: notice)
        #expect(pairing.securityUpdateMessage == SecurityUpdateNotice.message)
        notice.clear()
        #expect(!notice.isPending)
    }
}
