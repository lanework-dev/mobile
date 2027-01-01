import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Shell Settings and approvals routing", .timeLimit(.minutes(3)))
struct ShellTabsTests {
    @Test func settingsAndApprovalsAreSheets() {
        let shell = ShellModel()
        #expect(shell.path.isEmpty)

        shell.openSettings()
        #expect(shell.isSettingsOpen)
        #expect(shell.path.isEmpty)
        #expect(shell.restoresKeyboardOnClose)

        // Closing Settings by itself gives the keyboard back.
        shell.closeSettings()
        #expect(!shell.isSettingsOpen)
        #expect(shell.restoresKeyboardOnClose)

        // A pushed screen has no Settings.
        shell.push(.details("c1"))
        shell.openSettings()
        #expect(!shell.isSettingsOpen)

        // Approvals is its own sheet from Home's shield, never reached through Settings.
        shell.path.removeAll()
        shell.openApprovals()
        #expect(shell.isApprovalsOpen)
        #expect(shell.coversHome)
        shell.closeApprovals()
        #expect(!shell.coversHome)
    }

    @Test func pushDoesNotDuplicateTheTopRoute() {
        let shell = ShellModel()
        shell.push(.details("c1"))
        shell.push(.details("c1"))
        #expect(shell.path == [.details("c1")])
    }

    @Test func projectFilterIgnoresCaseAndDiacritics() {
        let projects = [
            ProjectItem(id: "1", name: "Lanework", waitingCount: 0),
            ProjectItem(id: "2", name: "Đình Mobile", waitingCount: 0),
            ProjectItem(id: "3", name: "Café", waitingCount: 0),
        ]
        #expect(ProjectFilter.filter(projects, query: "  ").map(\.id) == ["1", "2", "3"])
        #expect(ProjectFilter.filter(projects, query: "LANE").map(\.id) == ["1"])
        #expect(ProjectFilter.filter(projects, query: "dinh").map(\.id) == ["2"])
        #expect(ProjectFilter.filter(projects, query: "cafe").map(\.id) == ["3"])
        #expect(ProjectFilter.filter(projects, query: "zzz").isEmpty)
    }

    @Test func projectPickerOpensOnlyOnHomeAndNotOverASheet() {
        let shell = ShellModel()
        shell.openProjectPicker()
        #expect(shell.isProjectPickerOpen && shell.coversHome)
        shell.closeProjectPicker()
        #expect(!shell.coversHome)

        shell.openApprovals()
        shell.openProjectPicker()
        #expect(!shell.isProjectPickerOpen)
        shell.closeApprovals()

        shell.push(.details("c"))
        shell.openProjectPicker()
        #expect(!shell.isProjectPickerOpen)
    }

    @Test func openingAndClosingTheApprovalSheet() {
        let shell = ShellModel()
        #expect(shell.approvalSheet == nil)
        shell.openApproval(card("a"))
        #expect(shell.approvalSheet?.id == "a")
        shell.closeApproval()
        #expect(shell.approvalSheet == nil)
    }

    @Test func theSheetClosesWhenItsCardIsAnsweredOnTheMac() {
        let shell = ShellModel()
        shell.openApproval(card("a"))
        shell.reconcile(waiting: ["a", "b"])
        #expect(shell.approvalSheet?.id == "a")
        shell.reconcile(waiting: ["b"])
        #expect(shell.approvalSheet == nil)
    }

    @Test func detailsIsARoute() {
        let shell = ShellModel()
        shell.openSettings()
        shell.closeSettings()
        #expect(shell.path.isEmpty)
        #expect(!shell.isSettingsOpen)

        // The details screen is a route on the stack over Home, so back returns to the chat.
        shell.path.removeAll()
        shell.push(.details("c1"))
        #expect(shell.path == [.details("c1")])
        shell.pop(through: .details("c1"))
        #expect(shell.path.isEmpty)
    }
}
