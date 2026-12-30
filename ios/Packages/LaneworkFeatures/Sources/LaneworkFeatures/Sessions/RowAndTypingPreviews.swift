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
    /// The chat metrics at a glance: short, long and markdown messages, mine and the agent's taking
    /// turns, with runs from one sender close together.
    private struct ChatMetricsPreview: View {
        private func row(_ id: String, _ role: String, _ text: String, grouped: Bool) -> ChatRow {
            let data = (try? JSONEncoder().encode(text)) ?? Data()
            let encoded = String(bytes: data, encoding: .utf8) ?? "\"\""
            let json = #"{"id":"\#(id)","role":"\#(role)","text":\#(encoded),"truncated":false,"tools":[]}"#
            // swiftlint:disable:next force_try
            let turn = try! JSONDecoder().decode(TurnView.self, from: Data(json.utf8))
            return ChatRow(id: id, kind: .turn(turn), grouped: grouped)
        }

        private var rows: [ChatRow] {
            let long = "I read the parser first, then added a check for the missing host. The port stays "
                + "optional, and a link with an empty host is rejected before anything is stored."
            let markdown = "Here is what changed.\n\n- Rejects an empty host\n- Keeps the port optional\n\n"
                + "A second paragraph with `inline code`.\n\n```swift\nthrow PairingError.missingHost\n```"
            return [
                row("a", "user", "Hi", grouped: false),
                row("b", "user", "Can you make the link parser stricter?", grouped: true),
                row("c", "assistant", "Sure.", grouped: false),
                row("d", "assistant", long, grouped: true),
                row("e", "user", "Show me the change", grouped: false),
                row("f", "assistant", markdown, grouped: false),
                row("g", "user", long, grouped: false),
            ]
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { item in
                        ChatRowView(row: item, retry: { _ in }, dismiss: { _ in }).modifier(ChatRowWidth())
                    }
                    TypingBubble().chatBubbleWidth(.leading).padding(.top, ChatMetrics.interGroupSpacing)
                }
                .padding(.horizontal, Space.m)
            }
            .background(Palette.canvas)
        }
    }

    #Preview("Chat metrics, light") { ChatMetricsPreview().preferredColorScheme(.light) }
    #Preview("Chat metrics, dark") { ChatMetricsPreview().preferredColorScheme(.dark) }
    #Preview("Chat metrics, large type") {
        ChatMetricsPreview().preferredColorScheme(.light).dynamicTypeSize(.accessibility2)
    }
#endif
