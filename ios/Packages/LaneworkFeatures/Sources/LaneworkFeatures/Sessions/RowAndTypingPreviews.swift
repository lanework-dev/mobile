#if DEBUG
    import Foundation
    import LaneworkDesign
    import LaneworkProtocol
    import SwiftUI

    private func previewRow(
        _ title: String, agent: String, status: String, managed: Bool = false
    ) -> SessionRow {
        let json = """
            {"conversation":"x","project":"p1","title":\(String(reflecting: title)),"agent":"\(agent)",\
            "model":"m","status":"\(status)","updatedAt":"\(Date.now.formatted(.iso8601))",\
            "managed":\(managed),"waitingCount":0}
            """
        // swiftlint:disable:next force_try
        let item = try! JSONDecoder().decode(SessionItem.self, from: Data(json.utf8))
        return SessionRow(item: item, projectName: "lanework")
    }

    private struct RowsPreview: View {
        var body: some View {
            List {
                SessionRowView(row: previewRow("Fix the sample parser", agent: "claude", status: "waiting"))
                SessionRowView(
                    row: previewRow(
                        #"<lanework-handoff from="claude">Sample</lanework-handoff>"#,
                        agent: "codex", status: "idle"))
                SessionRowView(
                    row: previewRow("Nightly run", agent: "opencode", status: "working", managed: true))
                SessionRowView(row: previewRow("Try the new model", agent: "antigravity", status: "failed"))
            }
            .listStyle(.plain)
        }
    }

    #Preview("Session rows, light") { RowsPreview().preferredColorScheme(.light) }
    #Preview("Session rows, dark") { RowsPreview().preferredColorScheme(.dark) }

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
