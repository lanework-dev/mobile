import Testing

@testable import LaneworkFeatures

@Suite("Lanework envelope, look-alikes and code", .timeLimit(.minutes(3)))
struct LaneworkEnvelopeCodeTests {
    private func raw(_ text: String) -> LaneworkEnvelope {
        LaneworkEnvelope(blocks: [.text(text)])
    }

    private func context(_ envelope: LaneworkEnvelope) -> String? {
        envelope.cards.first { $0.kind == .context }?.detail
    }

    // MARK: Look-alikes and code

    @Test func comparisonsAndGenericsAreNotTags() {
        for text in [
            "if a < b && c > d", "Array<Int> and <T> and x<y", "1 <2", "<>",
            "< user_request>no</user_request>",
        ] {
            #expect(LaneworkEnvelope.parse(text) == raw(text))
        }
    }

    @Test func aFencedCodeBlockShowingXMLIsNotParsed() {
        let text = """
            Use this shape:

            ```xml
            <lanework_conductor><user_request>Hi</user_request></lanework_conductor>
            ```
            """
        #expect(LaneworkEnvelope.parse(text) == raw(text))
        #expect(LaneworkEnvelope.parse(text, role: .assistant) == raw(text))
    }

    @Test func aTildeFenceAndInlineCodeAreNotParsedEither() {
        let tilde = "~~~\n<lanework_summary>x</lanework_summary>\n~~~"
        #expect(LaneworkEnvelope.parse(tilde) == raw(tilde))
        let inline = "Write `<lanework_proposal>plan</lanework_proposal>` last."
        #expect(LaneworkEnvelope.parse(inline, role: .assistant) == raw(inline))
        let double = "Write ``a ` <lanework_summary>x</lanework_summary>`` here."
        #expect(LaneworkEnvelope.parse(double) == raw(double))
    }

    @Test func realBlocksAroundACodeBlockStillParse() {
        let text = """
            <lanework_summary>Real</lanework_summary>
            ```
            <lanework_summary>Fake</lanework_summary>
            ```
            <lanework_proposal>Plan</lanework_proposal>
            """
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.cards.map(\.subtitle) == ["Real", "Plan"])
        #expect(envelope.body.contains("<lanework_summary>Fake</lanework_summary>"))
    }

    @Test func anEndTagInsideCodeDoesNotCloseARequest() {
        let text =
            "<lanework_conductor><user_request>Use `</user_request>` like so</user_request>"
            + "</lanework_conductor>"
        #expect(LaneworkEnvelope.parse(text).blocks == [.text("Use `</user_request>` like so")])
    }

    @Test func anUnclosedFenceDoesNotHideARealEndTag() {
        let text = "<lanework_conductor><user_request>Open ``` fence</user_request></lanework_conductor>"
        #expect(LaneworkEnvelope.parse(text).blocks == [.text("Open ``` fence")])
    }

    // MARK: Size

    @Test func aLargeBodyIsParsedInOnePass() {
        let big = String(repeating: "line <not a tag> & more\n", count: 20_000)
        let text = "<lanework_conductor>\(big)<user_request>Short</user_request></lanework_conductor>"
        let envelope = LaneworkEnvelope.parse(text)
        #expect(envelope.body == "Short")
        #expect(context(envelope) == big.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func aLargeCodeHeavyTextIsParsedInOnePass() {
        let big = String(repeating: "`a < b` and <x> text\n", count: 20_000)
        #expect(LaneworkEnvelope.parse(big) == raw(big))
    }
}
