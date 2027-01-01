import Testing

@testable import LaneworkFeatures

@Suite("Lanework envelope", .timeLimit(.minutes(3)))
struct LaneworkEnvelopeTests {
    private func context(_ envelope: LaneworkEnvelope) -> String? {
        envelope.cards.first { $0.kind == .context }?.detail
    }

    private func raw(_ text: String) -> LaneworkEnvelope {
        LaneworkEnvelope(blocks: [.text(text)])
    }

    // MARK: Conductor and user_request

    @Test func aWellFormedConductorBlockShowsTheRequestAndKeepsTheRest() {
        let text = """
            <lanework_conductor id="c1" lead="assistant" context="x">
            <assistant>Hello there</assistant>
            <user_request>Fix the build</user_request>
            </lanework_conductor>
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "Fix the build")
        #expect(context(envelope) == "<assistant>Hello there</assistant>")
    }

    @Test func plainTextHasNoCards() {
        let text = "Just a message with a < b and <b>bold</b>"
        #expect(LaneworkEnvelope.parse(text) == raw(text))
    }

    @Test func emptyTextHasNoBlocks() {
        #expect(LaneworkEnvelope.parse("").blocks.isEmpty)
    }

    @Test func aMissingCloseTagFallsBackToTheRawText() {
        let text = "<lanework_conductor id=\"c1\"><user_request>Hi</user_request>"
        #expect(LaneworkEnvelope.parse(text) == raw(text))
    }

    @Test func aMissingRequestCloseFallsBackToTheRawText() {
        let text = "<lanework_conductor><user_request>Hi</lanework_conductor>"
        #expect(LaneworkEnvelope.parse(text) == raw(text))
    }

    @Test func anOpenTagThatNeverEndsFallsBackToTheRawText() {
        let text = "Hello <lanework_sessions id=\"x"
        #expect(LaneworkEnvelope.parse(text) == raw(text))
    }

    @Test func anUnknownTagStaysVisibleText() {
        let text = "<foo>bar</foo> and <lanework_other>x</lanework_other>"
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "<foo>bar</foo> and")
        #expect(context(envelope) == "x")
        #expect(LaneworkEnvelope.parse("<foo>bar</foo>") == raw("<foo>bar</foo>"))
    }

    @Test func aRequestOutsideAnyWrapperIsUnwrapped() {
        let envelope = LaneworkEnvelope.parse("<user_request>Do it</user_request>")
        #expect(envelope.blocks == [.text("Do it")])
    }

    @Test func nestedBlocksOfTheSameNameCloseAtTheRightTag() {
        let text = """
            <lanework_conductor>
            <lanework_conductor>inner</lanework_conductor>
            <user_request>Ask</user_request>
            </lanework_conductor>
            after
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "Ask\n\nafter")
        #expect(context(envelope) == "<lanework_conductor>inner</lanework_conductor>")
    }

    @Test func textBeforeAndAfterBelongsToTheBody() {
        let text =
            "Before\n<lanework_conductor><user_request>Middle</user_request></lanework_conductor>\nAfter"
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.blocks == [.text("Before\n\nMiddle\n\nAfter")])
    }

    @Test func severalRequestsInOneBlockAreOneBubble() {
        let text =
            "<lanework_conductor><user_request>A</user_request>x<user_request>B</user_request>"
            + "</lanework_conductor>"
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "A\n\nB")
        #expect(context(envelope) == "x")
    }

    @Test func attributesMayHoldAngleBracketsAndQuotes() {
        let text =
            #"<lanework_conductor note="a > b" other='<x>'>"#
            + "<user_request>Hi</user_request></lanework_conductor>"
        #expect(LaneworkEnvelope.parse(text).blocks == [.text("Hi")])
    }

    @Test func wrapperWithoutAnyRequestIsAllContext() {
        let envelope = LaneworkEnvelope.parse("<lanework_conductor>just notes</lanework_conductor>")
        #expect(envelope.body.isEmpty)
        #expect(context(envelope) == "just notes")
    }

    // MARK: Cards

    @Test func aSummaryIsAHandoffRowAndTheTaskStaysABubble() {
        let text = "<lanework_summary>Fix the invented widget</lanework_summary>\n\nWork on W-1.\nMore."
        let envelope = LaneworkEnvelope.parse(text)
        let card = LaneworkCard(
            kind: .handoff, title: "Handoff", subtitle: "Fix the invented widget", detail: nil, raw: nil)
        #expect(envelope.blocks == [.card(card), .text("Work on W-1.\nMore.")])
    }

    @Test func aLongSummaryOpensToItsFullText() {
        let title = String(repeating: "word ", count: 30)
        let envelope = LaneworkEnvelope.parse("<lanework_summary>\(title)</lanework_summary>")
        #expect(envelope.cards.first?.detail == title.trimmingCharacters(in: .whitespaces))
    }

    @Test func aFinishedSessionIsOneRowWithItsReply() throws {
        let text = """
            <lanework_sessions>
            Lanework adds this note: the user did not write it. A session you started has stopped:
            - 11111111-2222-3333-4444-555555555555 "Tidy the widget": finished its turn
              Its last reply:
            <session_reply>
            The widget is tidy.
            </session_reply>
            Review the result, then tell the user.
            </lanework_sessions>
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body.isEmpty)
        try #require(envelope.cards.count == 1)
        let card = envelope.cards[0]
        #expect(card.kind == .session)
        #expect(card.title == "Session finished")
        #expect(card.subtitle == "Tidy the widget")
        #expect(card.detail == "The widget is tidy.")
        #expect(card.raw?.contains("Review the result") == true)
    }

    @Test func aSessionWaitingOnAPermissionHasNoReplyAndShowsItsStatus() {
        let text = """
            <lanework_sessions>
            Note. A session you started waits on you:
            - abc "Run the build": waits on a permission request (Bash)
            Read what each asks.
            </lanework_sessions>
            """
        let card = LaneworkEnvelope.parse(text).cards[0]
        #expect(card.title == "Session needs a permission")
        #expect(card.subtitle == "Run the build")
        #expect(card.detail == "waits on a permission request (Bash)")
    }

    @Test func severalSessionsGetOneRowEachWithTheirOwnReply() {
        let text = """
            <lanework_sessions>
            - a "One": finished its turn
            - b "Two": finished its turn
            <session_reply>reply one</session_reply>
            <session_reply>reply two</session_reply>
            </lanework_sessions>
            """
        let cards = LaneworkEnvelope.parse(text).cards
        #expect(cards.map(\.subtitle) == ["One", "Two"])
        #expect(cards.map(\.detail) == ["reply one", "reply two"])
    }

    @Test func aSessionsBlockOfAnUnknownShapeIsOneRowWithTheWholeNote() {
        let text = "<lanework_sessions>Something new happened.</lanework_sessions>"
        let card = LaneworkEnvelope.parse(text).cards[0]
        #expect(card.title == "Session update")
        #expect(card.detail == "Something new happened.")
    }

    @Test func aLoneReplyIsARow() {
        let card = LaneworkEnvelope.parse("<session_reply>It passed</session_reply>").cards[0]
        #expect(card.kind == .session)
        #expect(card.title == "Session reply")
        #expect(card.detail == "It passed")
    }

    @Test func aProposalShowsItsFirstLineOrJSONTitle() {
        let plain = LaneworkEnvelope.parse(
            "<lanework_proposal>\n## Split the work\nstep 1\n</lanework_proposal>")
        #expect(plain.cards[0].kind == .proposal)
        #expect(plain.cards[0].subtitle == "Split the work")
        let json = LaneworkEnvelope.parse(
            #"<lanework_proposal>{"title":"Ship it","tasks":[]}</lanework_proposal>"#)
        #expect(json.cards[0].subtitle == "Ship it")
    }

    @Test func aProposalInsideAConductorIsInstructionTextNotACard() {
        let text = """
            <lanework_conductor>End with <lanework_proposal>...</lanework_proposal> only.
            <user_request>Plan it</user_request></lanework_conductor>
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.cards.map(\.kind) == [.context])
        #expect(context(envelope)?.contains("<lanework_proposal>...</lanework_proposal>") == true)
    }

    @Test func aTaskNotificationIsARowWithItsResult() {
        let text = """
            <task-notification>
            <task-id>t1</task-id>
            <status>completed</status>
            <summary>Agent "Check" finished</summary>
            <result>All good.</result>
            </task-notification>
            """
        let card = LaneworkEnvelope.parse(text).cards[0]
        #expect(card.kind == .backgroundTask)
        #expect(card.title == "Background task completed")
        #expect(card.subtitle == "Agent \"Check\" finished")
        #expect(card.detail == "All good.")
        #expect(card.raw?.contains("<task-id>t1</task-id>") == true)
    }

    @Test func aSystemReminderIsContext() {
        let envelope = LaneworkEnvelope.parse("Hello\n<system-reminder>Be brief.</system-reminder>")
        #expect(envelope.body == "Hello")
        #expect(context(envelope) == "Be brief.")
    }

    @Test func cardsKeepTheirOrderAndContextComesLast() {
        let text = """
            <lanework_summary>Title</lanework_summary>
            <lanework_conductor>note<user_request>Go</user_request></lanework_conductor>
            <lanework_proposal>Plan</lanework_proposal>
            """
        let kinds = LaneworkEnvelope.parse(text).blocks.map { block -> String in
            switch block {
            case .text: "text"
            case .card(let card): "\(card.kind)"
            }
        }
        #expect(kinds == ["handoff", "text", "proposal", "context"])
    }

    // MARK: Assistant turns

    @Test func anAssistantTurnOnlyReadsProposals() {
        let text =
            "Here is the plan.\n<lanework_proposal>Do A then B</lanework_proposal>\n"
            + "<user_request>x</user_request>"
        let envelope = LaneworkEnvelope.parse(text, role: .assistant)
        #expect(envelope.cards.map(\.kind) == [.proposal])
        #expect(envelope.body == "Here is the plan.\n\n<user_request>x</user_request>")
    }

    @Test func anAssistantTurnWithAnUnclosedProposalStaysRaw() {
        let text = "Plan:\n<lanework_proposal>half"
        #expect(LaneworkEnvelope.parse(text, role: .assistant) == raw(text))
    }
}
