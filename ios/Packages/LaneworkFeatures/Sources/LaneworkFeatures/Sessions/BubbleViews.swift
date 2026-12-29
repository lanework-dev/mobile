import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// What the list shows, in order, with how close each row sits to the one above.
struct ChatRow: Identifiable {
    enum Kind {
        case turn(TurnView)
        /// The tool calls of a turn, or of several turns in a row that said nothing, in one group.
        case tasks([ToolRow])
        case outgoing(OutgoingMessage, showStatus: Bool)
    }

    let id: String
    let kind: Kind
    /// Same sender as the row above: the two sit close together.
    let grouped: Bool
    /// For a turn: the id of the "Tasks" row right under it, which its menu can show.
    var tasksID: String?
}

enum ChatLayout {
    /// Turns first, then the messages the Mac has not shown back yet (always the user's).
    /// A turn's tool calls are one "Tasks" row under its bubble; a turn that only ran tools joins
    /// the "Tasks" row above it. A tool row ends its group, so the gap after it is the normal one.
    static func rows(turns: [TurnView], outgoing: [OutgoingMessage]) -> [ChatRow] {
        var rows: [ChatRow] = []
        var lastSender: TurnRole?
        var lastHadTools = false
        for turn in turns {
            let hasText = !turn.text.isEmpty || turn.truncated
            if hasText || turn.tools.isEmpty {
                rows.append(
                    ChatRow(
                        id: "t-" + turn.id, kind: .turn(turn),
                        grouped: lastSender == turn.role && !lastHadTools))
            }
            if !turn.tools.isEmpty {
                if !hasText, let last = rows.last, case .tasks(let earlier) = last.kind {
                    rows[rows.count - 1] = ChatRow(
                        id: last.id, kind: .tasks(earlier + turn.tools), grouped: last.grouped)
                } else {
                    rows.append(ChatRow(id: "k-" + turn.id, kind: .tasks(turn.tools), grouped: hasText))
                }
            }
            lastSender = turn.role
            lastHadTools = !turn.tools.isEmpty
        }
        for (index, message) in outgoing.enumerated() {
            // One status under the last message of the run; a failed one always says so.
            let showStatus = index == outgoing.count - 1 || message.isFailed || message.phase == .unknown
            rows.append(
                ChatRow(
                    id: "o-" + message.clientId, kind: .outgoing(message, showStatus: showStatus),
                    grouped: lastSender == .user && !lastHadTools))
            lastSender = .user
            lastHadTools = false
        }
        for index in rows.indices.dropLast() {
            if case .turn = rows[index].kind, case .tasks = rows[index + 1].kind {
                rows[index].tasksID = rows[index + 1].id
            }
        }
        return rows
    }

    /// The rows to draw: a "Tasks" row under a message stays closed until its menu opens it. A
    /// "Tasks" row with no message above it has no menu to open it, so it always shows.
    static func visible(_ rows: [ChatRow], revealed: Set<String>) -> [ChatRow] {
        var result: [ChatRow] = []
        for (index, row) in rows.enumerated() {
            let isClosedTasks: Bool
            if case .tasks = row.kind {
                isClosedTasks = index > 0 && rows[index - 1].tasksID == row.id && !revealed.contains(row.id)
            } else {
                isClosedTasks = false
            }
            if !isClosedTasks { result.append(row) }
        }
        return result
    }

    /// What a message's menu toggles for its Lanework context card.
    static func contextKey(_ row: ChatRow) -> String { "c-" + row.id }
}

struct ChatRowView: View {
    let row: ChatRow
    var revealed: Set<String> = []
    var stream: StreamBuffer?
    var toggle: (String) -> Void = { _ in }
    let retry: (OutgoingMessage) -> Void
    let dismiss: (OutgoingMessage) -> Void

    var body: some View {
        Group {
            switch row.kind {
            case .turn(let turn):
                if turn.role == .assistant, let stream, stream.turnID == turn.id {
                    StreamingTurnRow(turn: turn, buffer: stream)
                } else {
                    TurnRow(turn: turn, row: row, revealed: revealed, toggle: toggle)
                }
            case .tasks(let tools):
                TasksGroup(tools: tools)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .outgoing(let message, let showStatus):
                OutgoingRow(
                    message: message, showStatus: showStatus,
                    retry: { retry(message) }, dismiss: { dismiss(message) })
            }
        }
        .padding(.top, row.grouped ? ChatMetrics.intraGroupSpacing : ChatMetrics.interGroupSpacing)
    }
}

/// The user's message: a blue rounded bubble with white text, on the right, as in iMessage.
struct MyBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(ChatMetrics.bodyFont)
            .lineSpacing(ChatMetrics.lineSpacing)
            .foregroundStyle(Palette.onUserBubble)
            .padding(.horizontal, ChatMetrics.bubblePaddingH)
            .padding(.vertical, ChatMetrics.bubblePaddingV)
            .background(
                Palette.userBubble,
                in: RoundedRectangle(cornerRadius: ChatMetrics.cornerRadius, style: .continuous))
    }
}

/// The agent's text: a soft grey bubble on the left with the markdown inside.
struct AgentText: View {
    let text: String

    var body: some View {
        AssistantMarkdown(text: text)
            .padding(.horizontal, ChatMetrics.bubblePaddingH)
            .padding(.vertical, ChatMetrics.bubblePaddingV)
            .background(
                Palette.agentBubble,
                in: RoundedRectangle(cornerRadius: ChatMetrics.cornerRadius, style: .continuous))
    }
}

private struct TurnRow: View {
    let turn: TurnView
    let row: ChatRow
    let revealed: Set<String>
    let toggle: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let role: LaneworkEnvelope.Role = turn.role == .user ? .user : .assistant
        let envelope = LaneworkEnvelope.parse(turn.text, role: role)
        let contextKey = ChatLayout.contextKey(row)
        let hasContext = envelope.cards.contains { $0.kind == .context }
        let content = VStack(
            alignment: turn.role == .user ? .trailing : .leading, spacing: ChatMetrics.intraGroupSpacing
        ) {
            EnvelopeBlocks(envelope: envelope, role: role, showsContext: revealed.contains(contextKey))
            notes
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") {
                SafePasteboard.copy(envelope.body.isEmpty ? turn.text : envelope.body)
            }
            if let tasks = row.tasksID {
                Button(
                    revealed.contains(tasks) ? "Hide tasks" : "Show tasks", systemImage: "checklist"
                ) { Motion.perform(.snappy, reduceMotion: reduceMotion) { toggle(tasks) } }
            }
            if hasContext {
                Button(
                    revealed.contains(contextKey) ? "Hide Lanework context" : "Show Lanework context",
                    systemImage: "info.circle"
                ) { Motion.perform(.snappy, reduceMotion: reduceMotion) { toggle(contextKey) } }
            }
        }
        content.chatBubbleWidth(turn.role == .user ? .trailing : .leading)
    }

    @ViewBuilder private var notes: some View {
        if turn.truncated {
            Text("Shortened on your Mac.")
                .font(ChatMetrics.captionFont).foregroundStyle(Palette.secondaryText)
        }
    }
}

/// The assistant turn that is streaming. Only this view reads the stream, so a token redraws one
/// bubble. A short loop shows what has arrived at a steady pace (`StreamPacer`).
private struct StreamingTurnRow: View {
    let turn: TurnView
    let buffer: StreamBuffer
    @State private var shown: Int

    init(turn: TurnView, buffer: StreamBuffer) {
        self.turn = turn
        self.buffer = buffer
        _shown = State(initialValue: turn.text.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatMetrics.intraGroupSpacing) {
            if shown > 0 { AgentText(text: String(buffer.text.prefix(shown))) }
        }
        .chatBubbleWidth(.leading)
        .transaction { $0.animation = nil }
        .task {
            let frame = Duration.milliseconds(33)
            while !Task.isCancelled {
                try? await Task.sleep(for: frame)
                let next = StreamPacer.next(shown: shown, target: buffer.text.count, elapsed: 0.033)
                if next != shown { shown = next }
            }
        }
    }
}

/// The agent is working: three dots in a soft grey bubble on the left, as in Messages: the first
/// small, the other two larger, pulsing one after the other. It sits where the agent's next bubble
/// will appear. With Reduce Motion the dots stand still.
struct TypingBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let sizes: [CGFloat] = [6, 9, 9]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                // One line of body text sets the height, so the dots sit in a bubble as tall as a
                // one-line message.
                Text(" ").font(ChatMetrics.bodyFont).hidden()
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        let wave = reduceMotion ? 0.5 : (sin(time * 4.2 - Double(index) * 0.9) + 1) / 2
                        Circle()
                            .fill(Palette.secondaryText)
                            .frame(width: sizes[index], height: sizes[index])
                            .opacity(0.35 + 0.45 * wave)
                            .scaleEffect(0.85 + 0.2 * wave)
                            .frame(width: 10, height: 10)
                    }
                }
            }
        }
        .padding(.horizontal, ChatMetrics.bubblePaddingH)
        .padding(.vertical, ChatMetrics.bubblePaddingV)
        .background(
            Palette.agentBubble,
            in: RoundedRectangle(cornerRadius: ChatMetrics.cornerRadius, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Working")
    }
}

/// The session waits on the user: "Needs you", as in the list. Tapping it opens the prompt when
/// the approvals are at hand.
struct NeedsYouIndicator: View {
    let open: (() -> Void)?

    var body: some View {
        let label = Label("Needs you", systemImage: "hand.raised")
            .font(LaneworkFont.secondary.weight(.medium))
            .foregroundStyle(Tone.warning.color)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let open {
            Button(action: open) { label }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the prompt")
        } else {
            label
        }
    }
}

/// All tool calls of a turn in one closed row. Each call inside opens on its own.
struct TasksGroup: View {
    let tools: [ToolRow]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(tools.enumerated()), id: \.offset) { _, tool in
                    ToolCallRow(tool: tool)
                }
            }
        } label: {
            HStack {
                Label("Tasks", systemImage: "checklist")
                Spacer()
                Text(tools.count.formatted()).monospacedDigit()
            }
            .font(Font.footnote)
            .foregroundStyle(Palette.secondaryText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Tasks, \(tools.count)")
        }
        .font(Font.footnote)
        .tint(Palette.secondaryText)
        .padding(.leading, Space.xs)
    }
}

/// A tool call, closed and quiet: not a bubble. Tap for the one-line summary.
private struct ToolCallRow: View {
    let tool: ToolRow
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Text(LaneworkToolName.mask(tool.summary))
                .font(Font.footnote.monospaced())
                .foregroundStyle(Palette.secondaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Group {
                if LaneworkToolName.short(tool.tool) != nil {
                    // Ours: the Lanework mark stands where the wrench would.
                    ToolNameLabel(tool.tool, font: Font.footnote, style: .footnote)
                } else {
                    Label(tool.tool, systemImage: "wrench.and.screwdriver")
                }
            }
            .font(Font.footnote)
            .foregroundStyle(Palette.secondaryText)
        }
        .font(Font.footnote)
        .tint(Palette.secondaryText)
        .padding(.vertical, Space.xs)
    }
}

/// A message the user sent that the Mac has not shown back yet, with where it is.
struct OutgoingRow: View {
    let message: OutgoingMessage
    let showStatus: Bool
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: ChatMetrics.intraGroupSpacing) {
            HStack(spacing: Space.s) {
                if message.isFailed {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Tone.critical.color)
                } else if message.phase == .unknown {
                    Image(systemName: "questionmark.circle.fill").foregroundStyle(Palette.secondaryText)
                }
                MyBubble(text: message.text)
                    .opacity(message.phase == .sent ? 1 : 0.7)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(message.statusText)
            .accessibilityHint(message.isFailed ? "Double tap to retry" : "")
            .contentShape(Rectangle())
            .onTapGesture { if message.isFailed { retry() } }
            .contextMenu {
                if message.isFailed { Button("Retry", systemImage: "arrow.clockwise", action: retry) }
                if message.isFailed || message.phase == .held || message.phase == .unknown {
                    Button("Remove", systemImage: "trash", role: .destructive, action: dismiss)
                }
            }
            if showStatus { statusView }
        }
        .chatBubbleWidth(.trailing)
    }

    @ViewBuilder private var statusView: some View {
        if let reason = message.failureReason {
            VStack(alignment: .trailing, spacing: ChatMetrics.intraGroupSpacing) {
                Text(message.statusText).foregroundStyle(Tone.critical.color)
                Text(reason).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.trailing)
                HStack(spacing: Space.m) {
                    Button("Retry", action: retry)
                    Button("Remove", action: dismiss)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
            .font(ChatMetrics.captionFont)
            .padding(.trailing, Space.xs)
        } else {
            Text(message.statusText)
                .font(ChatMetrics.captionFont)
                .foregroundStyle(Palette.secondaryText)
                .padding(.trailing, Space.xs)
        }
    }
}
