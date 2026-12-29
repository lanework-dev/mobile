import Testing

@testable import LaneworkDesign

@Suite("Lanework tool names")
struct LaneworkToolNameTests {
    @Test(arguments: [
        ("mcp__lanework__list_boards", "ListBoards"),
        ("mcp__lanework_control__browser_act", "BrowserAct"),
        ("mcp__lanework_control__sessions_start", "SessionStart"),
        ("mcp__lanework_kit__find_files", "FindFiles"),
        ("mcp__lanework-kit__search_text", "SearchText"),
    ])
    func eachServerGetsAShortName(tool: String, short: String) {
        #expect(LaneworkToolName.short(tool) == short)
        #expect(LaneworkToolName.display(tool) == short)
    }

    @Test(arguments: [
        ("mcp__lanework_control__sessions_answer", "SessionAnswer"),
        ("mcp__lanework__conversations_list", "ConversationList"),
        ("mcp__lanework__boards_x", "BoardX"),
        // One word is kept as it is: only a first word of several is made singular.
        ("mcp__lanework__sessions", "Sessions"),
    ])
    func theFirstWordIsReadAsOneThing(tool: String, short: String) {
        #expect(LaneworkToolName.short(tool) == short)
    }

    @Test(arguments: [
        "mcp__github__create_issue", "mcp__lanework_control", "mcp__lanework__", "Bash", "Read", "",
        // Starts like ours, is not ours.
        "mcp__laneworkx__list_boards", "mcp__lanework_other__tool", "xmcp__lanework__list_boards",
        "mcp__lanework__list-boards", "mcp__lanework__list_boards now", " mcp__lanework__list_boards",
    ])
    func anyOtherNameIsNotOurs(tool: String) {
        #expect(LaneworkToolName.short(tool) == nil)
        #expect(LaneworkToolName.display(tool) == tool)
    }

    @Test func namesInsideATextAreMasked() {
        #expect(
            LaneworkToolName.mask("Run mcp__lanework_control__browser_act, then mcp__lanework__list_boards.")
                == "Run BrowserAct, then ListBoards.")
        #expect(LaneworkToolName.mask("no tools here") == "no tools here")
        #expect(LaneworkToolName.mask("") == "")
    }

    @Test func otherServersInsideATextStayAsTheyAre() {
        let text = "mcp__github__create_issue and Bash and mcp__lanework_other__tool"
        #expect(LaneworkToolName.mask(text) == text)
    }

    @Test func aNameThatStartsLikeOursIsLeftInsideATextToo() {
        #expect(LaneworkToolName.mask("a_mcp__lanework__list_boards") == "a_mcp__lanework__list_boards")
    }
}
