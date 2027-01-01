import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

/// No row may ask for more width than the screen gives it (iPhone SE is 320 wide).
@MainActor
@Suite("Row widths", .timeLimit(.minutes(3)))
struct RowWidthTests {
    static let available: CGFloat = 320 - 32

    private func width(of view: some View) -> CGFloat {
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: Self.available, height: 4000)).width
    }

    private static let unbroken = "Averyveryveryveryveryveryveryverylongunbrokenwordwithnospaces1234567890"

    static let samples: [String] = [
        "⚠️ Individual usage limit reached for your subscription. Resets Dec 18 at 3pm.",
        unbroken,
        "https://example.com/a/very/long/path/that/never/ends/and/has/no/spaces/at/all/1234567890/abcdef",
        "`\(unbroken)`",
        "```\nlet sample = \"a very long line of code that goes on past the edge of the screen\"\n```",
        "| a | b | c |\n|---|---|---|\n| one very long cell of sample text here | two | three |",
        "- ⚠️ item one with a fairly long sample line that needs to wrap around the edge\n- two",
    ]

    @Test func agentAndUserBubblesWrapWithinTheScreen() {
        for text in Self.samples {
            #expect(width(of: AgentText(text: text)) <= Self.available, "\(text.prefix(30))")
            #expect(width(of: MyBubble(text: text)) <= Self.available, "\(text.prefix(30))")
        }
    }

    @Test func bothBubblesSetOneLineOfTextAtTheSameHeight() {
        let agent = UIHostingController(rootView: AgentText(text: "Hello there"))
        let mine = UIHostingController(rootView: MyBubble(text: "Hello there"))
        let size = CGSize(width: Self.available, height: 4000)
        let difference = abs(agent.sizeThatFits(in: size).height - mine.sizeThatFits(in: size).height)
        #expect(difference <= 2)
    }

    @Test func cardsWrapWithinTheScreenOpenOrClosed() {
        for text in Self.samples {
            let card = LaneworkCard(
                kind: .session, title: "Session update", subtitle: text, detail: text, raw: nil)
            for open in [false, true] {
                let view = LaneworkCardView(card: card, alignment: .leading, startsOpen: open)
                #expect(width(of: view) <= Self.available, "\(text.prefix(30))")
            }
        }
    }

    @Test func wholeRowsWrapWithinTheScreen() {
        let wrapped =
            Self.samples
            + Self.samples.map {
                "<lanework_conductor><lanework_summary>\($0.replacing("\n", with: " "))"
                    + "</lanework_summary></lanework_conductor>"
            }
        for role in ["assistant", "user"] {
            for (index, text) in wrapped.enumerated() {
                let escaped = text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
                    .replacing("\n", with: "\\n")
                let turn: TurnView = decoded(TurnView.self, turnJSON("t\(index)", role, escaped))
                let row = ChatRow(id: "t-\(index)", kind: .turn(turn), grouped: false)
                let view = ChatRowView(
                    row: row, revealed: ["c-t-\(index)"], retry: { _ in }, dismiss: { _ in })
                #expect(width(of: view) <= Self.available, "\(role) \(text.prefix(30))")
            }
        }
    }
}

/// The real list: a lazy stack in a scroll view in a window, with each bubble's width read back.
@MainActor
@Suite("Row widths in the lazy list", .timeLimit(.minutes(3)))
struct LazyListWidthTests {
    final class Box { var widths: [CGFloat] = [] }

    @Test func bubblesStayInsideTheListWhenLaidOutInAScrollView() async {
        let box = Box()
        let list = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(RowWidthTests.samples.enumerated()), id: \.offset) { _, text in
                    AgentText(text: text)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            box.widths.append($0)
                        }
                        .padding(.trailing, 32)
                        .modifier(ChatRowWidth())
                }
            }
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in width - 32 }
            .padding(.horizontal, 16)
        }
        .defaultScrollAnchor(ChatScroll.anchor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.rootViewController = UIHostingController(rootView: list)
        window.makeKeyAndVisible()
        await until("a width was measured") { !box.widths.isEmpty }
        await layOutUntilStable(window)
        #expect(!box.widths.isEmpty)
        #expect(box.widths.allSatisfy { $0 <= 320 - 32 - 32 + 0.5 }, "\(box.widths)")
    }
}
