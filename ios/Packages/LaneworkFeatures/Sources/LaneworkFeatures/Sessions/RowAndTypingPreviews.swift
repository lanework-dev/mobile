#if DEBUG
    import Foundation
    import LaneworkDesign
    import LaneworkProtocol
    import SwiftUI

    #Preview("Typing bubble, light") {
        TypingBubble().padding().background(Palette.canvas).preferredColorScheme(.light)
    }
    #Preview("Typing bubble, dark") {
        TypingBubble().padding().background(Palette.canvas).preferredColorScheme(.dark)
    }

    /// The narrowest phone (iPhone SE, 320 wide) with a warning line and an unbroken word.
    private struct NarrowChatPreview: View {
        private func row(_ id: String, _ role: String, _ text: String) -> ChatRow {
            let json = #"{"id":"\#(id)","role":"\#(role)","text":"\#(text)","truncated":false,"tools":[]}"#
            // swiftlint:disable:next force_try
            let turn = try! JSONDecoder().decode(TurnView.self, from: Data(json.utf8))
            return ChatRow(id: id, kind: .turn(turn), grouped: false)
        }

        var body: some View {
            let long = "Averyveryveryveryveryveryveryverylongunbrokenwordwithnospaces1234567890"
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach([
                        row("a", "user", "Check my usage"),
                        row("b", "assistant", "⚠️ Individual usage limit reached. Resets at 3pm."),
                        row("c", "assistant", long),
                        row("d", "user", long),
                    ]) { item in
                        ChatRowView(row: item, retry: { _ in }, dismiss: { _ in }).modifier(ChatRowWidth())
                    }
                }
                .padding(.horizontal, Space.m)
            }
            .background(Palette.canvas)
        }
    }

    #Preview("Narrow chat, light", traits: .fixedLayout(width: 320, height: 568)) {
        NarrowChatPreview().preferredColorScheme(.light)
    }
    #Preview("Narrow chat, dark", traits: .fixedLayout(width: 320, height: 568)) {
        NarrowChatPreview().preferredColorScheme(.dark)
    }
#endif
