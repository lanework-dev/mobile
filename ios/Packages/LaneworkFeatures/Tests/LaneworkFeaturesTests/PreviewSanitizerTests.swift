import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

@Suite("Preview sanitizer and answer gating", .timeLimit(.minutes(3)))
struct PreviewSanitizerTests {
    private func truncatedCard(
        _ truncated: Bool, preview: String = "ls", questions: Bool = false
    ) -> PermissionCardView {
        let extra =
            questions
            ? #","questions":[{"question":"Q?","header":"H","options":[],"multiSelect":false}]"# : ""
        return decoded(
            PermissionCardView.self,
            """
            {"requestId":"r1","project":"p1","conversation":"c1","tool":"Bash","preview":"\(preview)",\
            "truncated":\(truncated),"askedAt":"2026-12-17T10:00:00.000Z","managed":false\(extra)}
            """)
    }

    @Test func plainTextIsUntouched() {
        let result = PreviewSanitizer.sanitize("swift test --filter A\n\tin /tmp")
        #expect(result.text == "swift test --filter A\n\tin /tmp")
        #expect(!result.altered)
    }

    @Test func bidiOverrideBecomesVisible() {
        let result = PreviewSanitizer.sanitize("echo \u{202E}hs.x\u{202C}")
        #expect(result.text == "echo ⟨U+202E⟩hs.x⟨U+202C⟩")
        #expect(result.altered)
        #expect(PreviewSanitizer.sanitize("a\u{2066}b\u{2069}").text == "a⟨U+2066⟩b⟨U+2069⟩")
    }

    @Test func invisiblesAndControlsBecomeVisible() {
        #expect(PreviewSanitizer.text("rm\u{200B}-rf") == "rm⟨U+200B⟩-rf")
        #expect(PreviewSanitizer.text("a\u{FEFF}b") == "a⟨U+FEFF⟩b")
        #expect(PreviewSanitizer.text("a\u{1B}[2Kb") == "a⟨U+001B⟩[2Kb")
        #expect(PreviewSanitizer.text("a\rb") == "a⟨U+000D⟩b")
        #expect(PreviewSanitizer.text("a\u{0}b") == "a⟨U+0000⟩b")
    }

    @Test func trickySpacesAreEscaped() {
        #expect(PreviewSanitizer.text("a\u{00A0}b") == "a⟨U+00A0⟩b")
        #expect(PreviewSanitizer.text("a\u{3000}b") == "a⟨U+3000⟩b")
        #expect(PreviewSanitizer.text("a\u{2028}b") == "a⟨U+2028⟩b")
    }

    @Test func lookalikesAreEscapedOnlyInsideLatinWords() {
        // Cyrillic "о" inside a Latin word.
        #expect(PreviewSanitizer.text("curl g\u{043E}ogle.com") == "curl g⟨U+043E⟩ogle.com")
        // A fully Cyrillic word is plain text, not a spoof of a Latin one.
        #expect(!PreviewSanitizer.sanitize("привет мир").altered)
        // Full-width ASCII.
        #expect(PreviewSanitizer.text("\u{FF53}h") == "⟨U+FF53⟩h")
        // Real non-Latin text stays.
        #expect(!PreviewSanitizer.sanitize("xin chào bạn").altered)
    }

    @Test func toastSummaryIsSanitized() {
        #expect(ApprovalToast.summary("\n  echo \u{202E}x\nsecond") == "echo ⟨U+202E⟩x")
    }

    @Test func truncatedPermissionBlocksAllowOnce() {
        #expect(ApprovalGate.allowOnceBlocked(truncatedCard(true)))
        #expect(!ApprovalGate.allowOnceBlocked(truncatedCard(false)))
        #expect(!ApprovalGate.allowOnceBlocked(truncatedCard(true, questions: true)))
    }

    @Test func settleKeyChangesWithCardOrContent() {
        let base = truncatedCard(false, preview: "ls")
        #expect(ApprovalGate.settleKey(base) == ApprovalGate.settleKey(truncatedCard(false, preview: "ls")))
        #expect(ApprovalGate.settleKey(base) != ApprovalGate.settleKey(truncatedCard(false, preview: "rm")))
        #expect(ApprovalGate.settleKey(base) != ApprovalGate.settleKey(truncatedCard(true, preview: "ls")))
    }

    @Test func settledOnlyAfterTheDelay() {
        let start = ContinuousClock.now
        #expect(!ApprovalGate.isSettled(since: start, now: start))
        #expect(!ApprovalGate.isSettled(since: start, now: start + .milliseconds(499)))
        #expect(ApprovalGate.isSettled(since: start, now: start + ApprovalGate.settleDelay))
    }
}
