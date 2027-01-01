import Foundation
import LaneworkDesign
import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@Suite("Handoff tags, list preview and streaming rules", .timeLimit(.minutes(3)))
struct HandoffAndPreviewTests {
    private func turn(_ id: String, _ text: String, tools: [(String, String)]) -> TurnView {
        decoded(TurnView.self, turnJSON(id, "assistant", text, tools: tools))
    }

    private func handoff(_ text: String) -> LaneworkCard? {
        LaneworkEnvelope.parse(text).cards.first { $0.kind == .handoff }
    }

    // MARK: Tag names

    @Test func aHyphenatedHandoffIsACard() {
        let envelope = LaneworkEnvelope.parse(
            #"<lanework-handoff from="claude">Continue the sample task.</lanework-handoff>"#)
        #expect(envelope.body.isEmpty)
        #expect(envelope.cards.first?.title == "Handoff")
        #expect(envelope.cards.first?.subtitle == "From Claude")
        #expect(envelope.cards.first?.detail == "Continue the sample task.")
    }

    @Test func anUnderscoredHandoffIsACard() {
        let card = handoff("<lanework_handoff>Sample body</lanework_handoff>")
        #expect(card?.title == "Handoff")
        #expect(card?.subtitle == "Sample body")
    }

    @Test func anyLaneworkFamilyTagIsKnownInBothSpellings() {
        let hyphen = LaneworkEnvelope.parse("<lanework-summary>Short title</lanework-summary>")
        let underscore = LaneworkEnvelope.parse("<lanework_summary>Short title</lanework_summary>")
        #expect(hyphen == underscore)
        let wrapper = LaneworkEnvelope.parse(
            "<lanework-other>note<user_request>Hello there</user_request></lanework-other>")
        #expect(wrapper.body == "Hello there")
    }

    @Test func handoffsNestInsideAWrapperAndKeepTheText() {
        let text = """
            <lanework-conductor><lanework-handoff from="codex">Sample</lanework-handoff>\
            <user_request>Do the thing</user_request></lanework-conductor>
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "Do the thing")
        #expect(envelope.cards.contains { $0.kind == .handoff || $0.kind == .context })
    }

    @Test func anUnclosedHandoffStaysRawText() {
        let text = #"<lanework-handoff from="claude">Never closed"#
        #expect(LaneworkEnvelope.parse(text) == LaneworkEnvelope(blocks: [.text(text)]))
    }

    @Test func aHandoffInsideACodeFenceIsNotParsed() {
        let text = "Example:\n\n```\n<lanework-handoff>Sample</lanework-handoff>\n```"
        #expect(LaneworkEnvelope.parse(text).cards.isEmpty)
    }

    // MARK: Preview text

    @Test func previewShowsTheHumansWords() {
        let wrapped = "<lanework_conductor><user_request>Fix the sample</user_request></lanework_conductor>"
        #expect(SessionPreview.text(wrapped) == "Fix the sample")
        #expect(SessionPreview.text("Plain   words\nhere") == "Plain words here")
    }

    @Test func previewNamesAMachineBlock() {
        let tagged = #"<lanework-handoff from="claude">Sample</lanework-handoff>"#
        #expect(SessionPreview.text(tagged) == "Handoff")
        #expect(SessionPreview.text("<lanework_summary>Sample</lanework_summary>") == "Handoff")
    }

    @Test func previewNeverShowsRawMarkup() {
        // A title the desktop shortened in the middle of a tag.
        #expect(SessionPreview.text(#"<lanework-handoff from="claud"#) == "Handoff")
        #expect(SessionPreview.text(#"<lanework_x>Hello"#) == "Hello")
        #expect(SessionPreview.text("<a><b>") == "Message")
    }

    // MARK: Details

    @Test func agentsGetDistinctLetters() {
        let agents = ["claude", "codex", "opencode", "antigravity", "other"]
        let names = agents.map { AgentStyle(agent: $0).letter }
        #expect(names == ["C", "X", "O", "A", "O"])
        #expect(AgentStyle(agent: "pi").name == "Pi")
    }

    @Test func managedAndTerminalRowsAreReadOnly() {
        #expect(row(session("a", managed: true)).isReadOnly)
        #expect(row(session("b", status: "terminal")).isReadOnly)
        #expect(!row(session("c", status: "working")).isReadOnly)
    }

    // MARK: Streaming and scrolling

    @Test func pacerCatchesUpAndNeverOvershoots() {
        #expect(StreamPacer.next(shown: 0, target: 1, elapsed: 0.033) == 1)
        let step = StreamPacer.next(shown: 0, target: 100, elapsed: 0.033)
        #expect(step > 1 && step < 100)
        #expect(StreamPacer.next(shown: 100, target: 100, elapsed: 0.033) == 100)
        #expect(StreamPacer.next(shown: 50, target: 10, elapsed: 0.033) == 10)
        var shown = 0
        for _ in 0..<200 { shown = StreamPacer.next(shown: shown, target: 500, elapsed: 0.033) }
        #expect(shown == 500)
    }

    @Test func stickToBottomRules() {
        #expect(StickToBottom.follows(contentHeight: 1000, visibleMaxY: 950))
        #expect(!StickToBottom.follows(contentHeight: 1000, visibleMaxY: 800))
        #expect(StickToBottom.follows(contentHeight: 300, visibleMaxY: 600))
        #expect(StickToBottom.showsJump(contentHeight: 1000, visibleMaxY: 500))
        #expect(!StickToBottom.showsJump(contentHeight: 1000, visibleMaxY: 900))
    }

    // MARK: Menus

    @Test func tasksStayClosedUntilTheirMessageOpensThem() throws {
        let turns = [turn("a", "Done", tools: [("Read", "a file")])]
        let rows = ChatLayout.rows(turns: turns, outgoing: [])
        try #require(rows.count == 2)
        #expect(rows[0].tasksID == "k-a")
        #expect(ChatLayout.visible(rows, revealed: []).count == 1)
        #expect(ChatLayout.visible(rows, revealed: ["k-a"]).count == 2)
    }

    @Test func tasksWithNoMessageAboveThemStayVisible() {
        let turns = [turn("a", "", tools: [("Read", "a file")])]
        #expect(ChatLayout.visible(ChatLayout.rows(turns: turns, outgoing: []), revealed: []).count == 1)
    }
}

@Suite("Chat scroll anchor", .timeLimit(.minutes(3)))
struct ChatScrollTests {
    @Test func theListRestsAtTheBottomLeftNeverCentred() {
        #expect(ChatScroll.anchor.x == 0)
        #expect(ChatScroll.anchor.y == 1)
    }

    @Test func aNewTurnPullsTheListDownOnlyForAReaderAtTheNewest() {
        #expect(ChatScroll.followsNewTurn(nearBottom: true))
        #expect(!ChatScroll.followsNewTurn(nearBottom: false))
    }

    @Test func theScrollTargetIsNeverTheIdOfARow() {
        let turns = [
            decoded(TurnView.self, turnJSON("a", "user", "hello")),
            decoded(TurnView.self, turnJSON("b", "assistant", "world")),
        ]
        let ids = ChatLayout.rows(turns: turns, outgoing: []).map(\.id)
        #expect(!ids.contains(ChatScroll.bottomID))
    }
}

@Suite("Composer chrome", .timeLimit(.minutes(3)))
struct ComposerChromeTests {
    @Test func onlyAFewPointsSitUnderTheLastBubble() {
        #expect(ChatInset.bottom >= 6 && ChatInset.bottom <= 8)
        #expect(ChatInset.fade <= ChatInset.bottom + 4)
    }

    @Test func bubblesGroupTightlyAndSeparateWhenTheSenderChanges() {
        #expect(ChatMetrics.intraGroupSpacing >= 2 && ChatMetrics.intraGroupSpacing <= 4)
        #expect(ChatMetrics.interGroupSpacing >= 10 && ChatMetrics.interGroupSpacing <= 12)
    }

    @Test func theSendButtonZoomsFromHalfSizeInUnderAQuarterSecondAndSoon() {
        #expect(SendButtonMotion.scale == 0.5)
        #expect(SendButtonMotion.duration <= 0.25)
    }
}
