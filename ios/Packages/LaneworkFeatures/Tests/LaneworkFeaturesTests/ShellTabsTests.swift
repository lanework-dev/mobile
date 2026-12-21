import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Shell menu and approvals routing")
struct ShellTabsTests {
    @Test func menuAndApprovalsPushOntoRootPath() {
        let shell = ShellModel()
        #expect(shell.path.isEmpty)

        shell.openMenu()
        #expect(shell.path == [.menu])

        // Tapping menu again while already on menu does not push a duplicate.
        shell.openMenu()
        #expect(shell.path == [.menu])

        shell.navigate(to: .sessions)
        #expect(shell.path == [.menu, .sessions])

        shell.path.removeAll()
        shell.openApprovals()
        #expect(shell.path == [.approvals])
        shell.openApprovals()
        #expect(shell.path == [.approvals])
    }

    @Test func needsYouBadgeCountTracksApprovals() async {
        let backend = FakeApprovalsBackend()
        let approvals = ApprovalsModel(backend: backend)
        let shell = ShellModel()
        #expect(shell.needsYouCount(approvals: nil) == 0)
        #expect(shell.needsYouCount(approvals: approvals) == 0)

        approvals.apply(.asked(card("r1")))
        approvals.apply(.asked(card("r2")))
        #expect(shell.needsYouCount(approvals: approvals) == 2)
    }

    @Test func greetingUsesOwnerNameWhenPresentWithoutInventingData() {
        #expect(HomeGreeting.text(desktopName: "Phuong's Mac") == "What's the vibe, Phuong?")
        #expect(HomeGreeting.text(desktopName: "fuongz-m1.local") == "What's the vibe?")
        #expect(HomeGreeting.text(desktopName: nil) == "What's the vibe?")
        #expect(HomeGreeting.avatarInitial(desktopName: "Phuong's Mac") == "P")
        #expect(HomeGreeting.avatarInitial(desktopName: "123") == nil)
    }
}
