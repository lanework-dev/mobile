import MarkdownUI
import Testing

@testable import LaneworkFeatures

@Suite("Markdown in the transcript", .timeLimit(.minutes(3)))
struct MarkdownTests {
    /// The library parses the same GitHub-flavoured markdown the Mac's assistant writes. Writing a
    /// parsed document back out keeps every block kind, so the structure survived the parse.
    @Test func headingsListsCodeAndTablesAreRecognised() {
        let source = """
            ## Title

            Some **bold**, *italic*, `code` and [a link](https://example.com).

            - one
            - two

            1. first
            2. second

            ```swift
            let value = 1
            ```

            | A | B |
            | --- | --- |
            | 1 | 2 |
            """
        let written = MarkdownContent(source).renderMarkdown()
        #expect(written.contains("## Title"))
        #expect(written.contains("**bold**"))
        #expect(written.contains("*italic*"))
        #expect(written.contains("`code`"))
        #expect(written.contains("[a link](https://example.com)"))
        #expect(written.contains("- one") && written.contains("- two"))
        #expect(written.contains("1.  first") && written.contains("2.  second"))
        #expect(written.contains("``` swift") && written.contains("let value = 1"))
        #expect(written.contains("|A|B|") && written.contains("| --- | --- |"))
    }

    @Test func plainTextHasNoMarkup() {
        let text = MarkdownContent("# Hi\n\nA **bold** word and `code`.").renderPlainText()
        #expect(text.contains("Hi"))
        #expect(text.contains("A bold word and code."))
        #expect(!text.contains("**") && !text.contains("`"))
    }
}
