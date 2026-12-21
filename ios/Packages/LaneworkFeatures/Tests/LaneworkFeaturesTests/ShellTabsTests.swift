import Testing

@testable import LaneworkFeatures

@Suite("Shell tabs")
struct ShellTabsTests {
    /// Assistant and Board are placeholders until FE-05; this release shows Sessions and Settings.
    @Test func unfinishedTabsAreHidden() {
        #expect(AppShell.showUnfinishedTabs == false)
    }
}
