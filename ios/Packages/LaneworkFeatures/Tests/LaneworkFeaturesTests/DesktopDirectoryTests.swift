import Foundation
import LaneworkPairing
import Testing

@testable import LaneworkFeatures

private let pin = try! SPKIPin(bytes: Data(repeating: 7, count: 32))  // swiftlint:disable:this force_try

private func mac(_ id: String, _ name: String, port: UInt16 = 38842) -> PinnedDesktop {
    PinnedDesktop(
        desktopId: id, name: name, spkiPin: pin, host: "100.64.0.1", port: port,
        deviceId: "ZGV2aWNlZGV2aWNlZGV2aWM")
}

private let alpha = mac("AAAAAAAAAAAAAAAAAAAAAA", "Alpha Mac")
private let beta = mac("BBBBBBBBBBBBBBBBBBBBBB", "beta Mac")

@MainActor
private struct Rig {
    let directory: DesktopDirectory
    let pinned: InMemoryPinnedDesktopStore
    let selection: InMemoryDesktopSelection

    init(saved: [PinnedDesktop] = [alpha, beta], selected: String? = nil, freshness: Date? = nil) {
        pinned = InMemoryPinnedDesktopStore(saved)
        selection = InMemoryDesktopSelection(selected)
        directory = DesktopDirectory(
            pinned: pinned, freshness: FakeFreshness(date: freshness), selection: selection)
    }
}

@MainActor
@Suite("Desktop directory", .timeLimit(.minutes(3)))
struct DesktopDirectoryTests {
    @Test func loadSortsByNameIgnoringCaseAndOpensTheRememberedDesktop() async {
        let rig = Rig(saved: [beta, alpha], selected: beta.desktopId)
        let open = await rig.directory.load()
        #expect(rig.directory.desktops == [alpha, beta])
        #expect(open == beta)
        #expect(!rig.directory.hasRestored)
    }

    @Test func loadFallsBackToTheFirstDesktopWhenTheRememberedOneIsGone() async {
        let rig = Rig(selected: "gone")
        #expect(await rig.directory.load() == alpha)
        let empty = Rig(saved: [])
        #expect(await empty.directory.load() == nil)
    }

    @Test func selectingAndClearingMarkTheDirectoryAsRestored() async {
        let rig = Rig()
        rig.directory.markSelected(alpha)
        #expect(rig.directory.selected == alpha)
        #expect(rig.directory.hasRestored)
        rig.directory.clearSelection()
        #expect(rig.directory.selected == nil)
        #expect(rig.directory.hasRestored)
    }

    @Test func rememberWritesTheChoiceForTheNextLaunch() {
        let rig = Rig()
        rig.directory.remember(beta.desktopId)
        #expect(rig.selection.selectedId() == beta.desktopId)
        rig.directory.remember(nil)
        #expect(rig.selection.selectedId() == nil)
    }

    @Test func replaceKeepsTheSelectedCopyInStep() async {
        let rig = Rig()
        _ = await rig.directory.load()
        rig.directory.markSelected(alpha)
        rig.directory.replace(mac(alpha.desktopId, "Zed", port: 1))
        #expect(rig.directory.selected?.name == "Zed")
        #expect(rig.directory.desktops.map(\.name) == ["beta Mac", "Zed"])
    }

    @Test func renameTrimsSavesAndIgnoresEmptyNames() async throws {
        let rig = Rig()
        _ = await rig.directory.load()
        await rig.directory.rename(alpha, to: "   ")
        #expect(rig.directory.desktop(id: alpha.desktopId)?.name == "Alpha Mac")
        await rig.directory.rename(alpha, to: "  Office  ")
        #expect(rig.directory.desktop(id: alpha.desktopId)?.name == "Office")
        #expect(try await rig.pinned.desktop(id: alpha.desktopId)?.name == "Office")
    }

    @Test func anEndpointMoveAppliesOnlyToTheSelectedDesktop() async throws {
        let rig = Rig()
        _ = await rig.directory.load()
        rig.directory.markSelected(alpha)
        await rig.directory.moveEndpoint(of: beta.desktopId, toPort: 5)
        #expect(rig.directory.selected?.port == 38842)
        await rig.directory.moveEndpoint(of: alpha.desktopId, toPort: 5)
        #expect(rig.directory.selected?.port == 5)
        #expect(try await rig.pinned.desktop(id: alpha.desktopId)?.port == 5)
    }

    @Test func removeDropsTheDesktopAndItsLastSeen() async {
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        let rig = Rig(freshness: stamp)
        _ = await rig.directory.load()
        await rig.directory.refreshLastSeen()
        #expect(rig.directory.lastSeen[alpha.desktopId] == stamp)
        rig.directory.remove(id: alpha.desktopId)
        #expect(rig.directory.desktops == [beta])
        #expect(rig.directory.lastSeen[alpha.desktopId] == nil)
    }

    @Test func theSwitcherFlagFollowsTheSetter() {
        let rig = Rig()
        rig.directory.setAddingDesktop(true)
        #expect(rig.directory.isAddingDesktop)
        rig.directory.setAddingDesktop(false)
        #expect(!rig.directory.isAddingDesktop)
    }
}
