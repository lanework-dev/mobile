import Foundation
import LaneworkPairing
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

private let pin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private func mac(_ id: String, _ name: String, host: String) -> PinnedDesktop {
    PinnedDesktop(
        desktopId: id, name: name, spkiPin: pin, host: host, port: 38842, deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM")
}

private let alpha = mac("AAAAAAAAAAAAAAAAAAAAAA", "Alpha Mac", host: "100.64.0.1")
private let beta = mac("BBBBBBBBBBBBBBBBBBBBBB", "Beta Mac", host: "100.64.0.2")
private let gamma = mac("CCCCCCCCCCCCCCCCCCCCCC", "Gamma Mac", host: "100.64.0.3")

/// Freshness per desktop, so a test can tell which desktop's data a screen shows.
private struct PerDesktopFreshness: FreshnessReading {
    var dates: [String: Date]
    func lastConfirmed(desktopId: String) async -> Date? { dates[desktopId] }
}

/// One fake connection per desktop, made on demand like the real client.
private final class Connections: Sendable {
    private let made = Mutex<[String: [FakeConnection]]>([:])

    func make(_ desktop: PinnedDesktop) -> FakeConnection {
        let connection = FakeConnection()
        made.withLock { $0[desktop.desktopId, default: []].append(connection) }
        return connection
    }

    func latest(_ desktop: PinnedDesktop) -> FakeConnection? {
        made.withLock { $0[desktop.desktopId]?.last }
    }
}

@MainActor
private struct Rig {
    let model: AppModel
    let pinned: InMemoryPinnedDesktopStore
    let selection: InMemoryDesktopSelection
    let wiper = FakeWiper()
    let connections = Connections()

    init(
        saved: [PinnedDesktop] = [alpha, beta], selected: String? = nil, dates: [String: Date] = [:],
        cache: (any SessionsCaching)? = nil
    ) {
        pinned = InMemoryPinnedDesktopStore(saved)
        selection = InMemoryDesktopSelection(selected)
        let connections = self.connections
        model = AppModel(
            pairing: PairingModel(
                camera: FakeCamera(current: .authorized), keyStore: InMemoryDeviceKeyStore(), pinned: pinned),
            pinned: pinned, wiper: wiper, freshness: PerDesktopFreshness(dates: dates), cache: cache,
            revokeTimeout: .milliseconds(200), connectWait: .milliseconds(200), selection: selection,
            makeConnection: { FakeDesktopClient(connections.make($0)) })
    }
}

@MainActor
@Suite("Multiple desktops", .timeLimit(.minutes(3)))
struct MultiDesktopTests {
    @Test func aPhonePairedBeforeTheSwitcherKeepsItsDesktopAsTheOnlyEntry() async {
        let rig = Rig(saved: [alpha])
        await rig.model.restore()
        #expect(rig.model.desktops == [alpha])
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.selection.selectedId() == alpha.desktopId)
    }

    @Test func launchOpensTheLastUsedDesktopNotTheFirst() async {
        let rig = Rig(selected: beta.desktopId)
        await rig.model.restore()
        #expect(rig.model.phase == .paired(beta))
        #expect(rig.connections.latest(beta)?.started == 1)
        #expect(rig.connections.latest(alpha) == nil)
    }

    @Test func aForgottenSelectionFallsBackToTheFirstDesktop() async {
        let rig = Rig(selected: "ZZZZZZZZZZZZZZZZZZZZZZ")
        await rig.model.restore()
        #expect(rig.model.phase == .paired(alpha))
    }

    @Test func switchingStopsTheOldConnectionStartsTheNewOneAndRemembersIt() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        await rig.model.select(beta)
        #expect(rig.model.phase == .paired(beta))
        #expect(rig.connections.latest(alpha)?.stopped == 1)
        #expect(rig.connections.latest(beta)?.started == 1)
        #expect(rig.selection.selectedId() == beta.desktopId)
        // Only the selected desktop is connected: the old one was not started again.
        #expect(rig.connections.latest(alpha)?.started == 1)
    }

    @Test func switchingToTheSelectedOrAnUnknownDesktopDoesNothing() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        await rig.model.select(alpha)
        await rig.model.select(mac("CCCCCCCCCCCCCCCCCCCCCC", "Ghost", host: "100.64.0.9"))
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.connections.latest(alpha)?.started == 1)
        #expect(rig.connections.latest(alpha)?.stopped == 0)
    }

    @Test func switchingDropsTheOldStateAndShowsTheNewDesktopsSavedData() async {
        let old = Date(timeIntervalSince1970: 1_800_000_000)
        let newer = Date(timeIntervalSince1970: 1_800_005_000)
        let rig = Rig(selected: alpha.desktopId, dates: [alpha.desktopId: old, beta.desktopId: newer])
        await rig.model.restore()
        let first = rig.connections.latest(alpha)
        first?.emit(.stopped(.pinMismatch))
        await until("alpha stopped") { rig.model.connection == .stopped(.pinMismatch) }
        await rig.model.select(beta)
        // No stop reason or time of the old desktop, and the saved copy of the new one is there at once.
        #expect(rig.model.connection == .idle)
        #expect(rig.model.lastConfirmed == newer)
        #expect(rig.model.banner.freshness == .cached(asOf: newer))
        // A late state from the old connection is not applied to the new desktop.
        first?.emit(.connected(Endpoint(host: "100.64.0.1", port: 38842)))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rig.model.connection == .idle)
    }

    @Test func twoQuickSelectionsLeaveOnlyTheLastDesktopConnected() async {
        let rig = Rig(saved: [alpha, beta, gamma], selected: alpha.desktopId)
        await rig.model.restore()
        // Both taps arrive before either switch has finished.
        let first = Task { await rig.model.select(beta) }
        let second = Task { await rig.model.select(gamma) }
        await finish(first, "first")
        await finish(second, "second")
        #expect(rig.model.phase == .paired(gamma))
        #expect(rig.selection.selectedId() == gamma.desktopId)
        #expect(rig.connections.latest(gamma)?.started == 1)
        #expect(rig.connections.latest(gamma)?.stopped == 0)
        #expect(rig.connections.latest(alpha)?.stopped == 1)
        // Whatever was started of the middle one was stopped again.
        #expect(rig.connections.latest(beta)?.started == rig.connections.latest(beta)?.stopped)
        // A late state from a replaced connection paints nothing.
        rig.connections.latest(beta)?.emit(.stopped(.pinMismatch))
        rig.connections.latest(alpha)?.emit(.stopped(.pinMismatch))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rig.model.connection == .idle)
    }

    @Test func selectingTheSameDesktopTwiceConnectsItOnce() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        let first = Task { await rig.model.select(beta) }
        let second = Task { await rig.model.select(beta) }
        await finish(first, "first")
        await finish(second, "second")
        #expect(rig.connections.latest(beta)?.started == 1)
        #expect(rig.connections.latest(beta)?.stopped == 0)
    }

    @Test func pairingTheSelectedDesktopAgainKeepsItSelectedWithNewModels() async {
        let rig = Rig(saved: [alpha], selected: alpha.desktopId, cache: FakeSessionsCache())
        await rig.model.restore()
        let oldApprovals = rig.model.approvals
        let oldAssistant = rig.model.assistant
        #expect(oldApprovals != nil && oldAssistant != nil)
        let oldConnection = rig.connections.latest(alpha)
        await rig.model.pairing.onPaired?(alpha)
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.selection.selectedId() == alpha.desktopId)
        #expect(rig.model.desktops == [alpha])
        // The old connection stopped and a new one runs, with models that are new objects:
        // the Assistant screen keys its run tasks on that identity.
        #expect(oldConnection?.stopped == 1)
        #expect(rig.connections.latest(alpha) !== oldConnection)
        #expect(rig.connections.latest(alpha)?.started == 1)
        #expect(rig.model.approvals != nil && rig.model.approvals !== oldApprovals)
        #expect(rig.model.assistant != nil && rig.model.assistant !== oldAssistant)
    }

    @Test func removingTheSelectedDesktopWipesOnlyItAndSelectsTheOther() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        await rig.model.remove(alpha)
        #expect(rig.wiper.wiped == [alpha.desktopId])
        #expect(rig.connections.latest(alpha)?.outboxCleared == 1)
        #expect(rig.connections.latest(beta)?.outboxCleared == 0)
        #expect(await rig.pinned.all() == [beta])
        #expect(rig.model.desktops == [beta])
        #expect(rig.model.phase == .paired(beta))
        #expect(rig.selection.selectedId() == beta.desktopId)
    }

    @Test func removingAnotherDesktopRevokesOnItThenReturnsToTheCurrentOne() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        // The Mac being removed is started when it is selected for the removal, then answers.
        let removal = Task { await rig.model.remove(beta) }
        await until("beta started") { rig.connections.latest(beta)?.started == 1 }
        let connection = rig.connections.latest(beta)
        connection?.setRevoke(supported: true)
        connection?.emit(.connected(Endpoint(host: "100.64.0.2", port: 38842)))
        await finish(removal, "removal")
        #expect(connection?.revokeCalls == 1)
        #expect(rig.wiper.wiped == [beta.desktopId])
        #expect(await rig.pinned.all() == [alpha])
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.connections.latest(alpha)?.outboxCleared == 0)
    }

    @Test func removingTheLastDesktopShowsPairing() async {
        let rig = Rig(saved: [alpha])
        await rig.model.restore()
        await rig.model.remove(alpha)
        #expect(rig.model.phase == .unpaired)
        #expect(rig.model.desktops.isEmpty)
        #expect(rig.selection.selectedId() == nil)
    }

    @Test func aFailedWipeKeepsTheDesktopAndTheOthers() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        rig.wiper.failNext()
        await rig.model.remove(alpha)
        #expect(rig.model.unpairFailed)
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.model.desktops == [alpha, beta])
        #expect(await rig.pinned.all().count == 2)
    }

    @Test func renamingKeepsTheNameOnThisPhoneAndKeepsTheSelection() async throws {
        let rig = Rig(selected: beta.desktopId)
        await rig.model.restore()
        await rig.model.rename(beta, to: "  Studio Mac  ")
        let renamed = beta.renamed(to: "Studio Mac")
        #expect(rig.model.phase == .paired(renamed))
        #expect(try await rig.pinned.desktop(id: beta.desktopId)?.name == "Studio Mac")
        // The list stays sorted by name.
        #expect(rig.model.desktops.map(\.name) == ["Alpha Mac", "Studio Mac"])
        // Renaming reconnects nothing.
        #expect(rig.connections.latest(beta)?.started == 1)
        #expect(rig.connections.latest(beta)?.stopped == 0)
    }

    @Test func anEmptyOrUnchangedNameIsIgnored() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        await rig.model.rename(alpha, to: "   ")
        await rig.model.rename(alpha, to: "Alpha Mac")
        #expect(rig.model.desktops == [alpha, beta])
        let long = String(repeating: "x", count: 100)
        await rig.model.rename(alpha, to: long)
        #expect(rig.model.desktops.first { $0.desktopId == alpha.desktopId }?.name.count == 60)
    }

    @Test func aNewPairingJoinsTheListAndBecomesTheSelectedDesktop() async {
        let rig = Rig(saved: [alpha])
        await rig.model.restore()
        rig.model.beginAddingDesktop()
        #expect(rig.model.isAddingDesktop)
        await rig.model.pairing.onPaired?(beta)
        #expect(!rig.model.isAddingDesktop)
        #expect(rig.model.desktops == [alpha, beta])
        #expect(rig.model.phase == .paired(beta))
        #expect(rig.connections.latest(alpha)?.stopped == 1)
        #expect(rig.selection.selectedId() == beta.desktopId)
    }

    @Test func cancellingAddDesktopLeavesTheCurrentDesktopAlone() async {
        let rig = Rig(saved: [alpha])
        await rig.model.restore()
        rig.model.beginAddingDesktop()
        rig.model.cancelAddingDesktop()
        #expect(!rig.model.isAddingDesktop)
        #expect(rig.model.phase == .paired(alpha))
        #expect(rig.connections.latest(alpha)?.stopped == 0)
    }

    @Test func anEndpointChangeUpdatesTheListToo() async {
        let rig = Rig(selected: alpha.desktopId)
        await rig.model.restore()
        rig.connections.latest(alpha)?.emit(.endpointChanged(port: 38852))
        await until("moved") { rig.model.desktops.first?.port == 38852 }
        #expect(rig.model.phase == .paired(alpha.moved(toPort: 38852)))
    }

    @Test func theSwitcherRowsShowTheAddressOrWhenAnotherDesktopWasSeen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(
            DesktopRowText.subtitle(for: alpha, lastSeen: nil, isSelected: true, now: now) == "100.64.0.1")
        #expect(
            DesktopRowText.subtitle(
                for: alpha, lastSeen: now.addingTimeInterval(-7200), isSelected: true, now: now)
                == "100.64.0.1")
        #expect(
            DesktopRowText.subtitle(for: beta, lastSeen: nil, isSelected: false, now: now) == "100.64.0.2")
        let text = DesktopRowText.subtitle(
            for: beta, lastSeen: now.addingTimeInterval(-7200), isSelected: false, now: now)
        #expect(text == "100.64.0.2, seen 2 hours ago")
        #expect(!text.contains(" · "))
    }

    @Test func theSelectionIsKeptBetweenLaunchesInUserDefaults() throws {
        let suite = "lanework.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsDesktopSelection(defaults: defaults)
        #expect(store.selectedId() == nil)
        store.setSelectedId(beta.desktopId)
        #expect(UserDefaultsDesktopSelection(defaults: defaults).selectedId() == beta.desktopId)
        store.setSelectedId(nil)
        #expect(store.selectedId() == nil)
    }
}
