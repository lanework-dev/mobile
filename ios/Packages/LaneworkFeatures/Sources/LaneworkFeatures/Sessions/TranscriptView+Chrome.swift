import LaneworkDesign
import LaneworkProtocol
import SwiftUI

extension TranscriptView {
    /// The agent's mark, in the bar at the height of the back and (i) buttons (44pt, the size of
    /// the bar's own round buttons, so its top lines up with theirs and it stays out of the status bar).
    var avatarView: some View {
        Button {
            openDetails()
        } label: {
            if isAssistant {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: Self.avatarSize, height: Self.avatarSize)
                    .background(Palette.agentBubble, in: Circle())
            } else {
                AgentIcon(asset: agentAsset, size: Self.avatarSize) {
                    Text(String(agentName.prefix(1))).font(.title3.weight(.semibold))
                        .frame(width: Self.avatarSize, height: Self.avatarSize)
                        .background(Palette.agentBubble, in: Circle())
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(headerLabel)
        .accessibilityHint("Shows the conversation's details")
    }

    /// The glass pill right under the avatar: the model (short, bold) with a chevron, and the
    /// project in grey. A compact two lines.
    var modelPill: some View {
        Button {
            openDetails()
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text(ModelName.short(model.row.item.model) ?? agentName)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.secondaryText)
                }
                if let project = model.row.projectName {
                    Text(project).font(.caption2).foregroundStyle(Palette.secondaryText)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, Space.m).padding(.vertical, 3)
            .frame(maxWidth: 220)
            .laneworkGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .accessibilityLabel(headerLabel)
        .accessibilityHint("Shows the conversation's details")
    }

    private var headerLabel: String {
        [ModelName.short(model.row.item.model) ?? agentName, model.row.projectName]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The "…" menu: every secondary action of the header in one place. Its slot has a fixed
    /// width, so the centred title never shifts sideways.
    var moreMenu: some View {
        Menu {
            Button {
                openDetails()
            } label: {
                Label("Conversation details", systemImage: "info.circle")
            }
            Toggle(isOn: $model.showsAllTasks) { Label("Show all tasks", systemImage: "checklist") }
            Toggle(isOn: $model.showsAllContext) {
                Label("Show all context", systemImage: "text.book.closed")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: Self.avatarSize, height: Self.avatarSize)
        }
        .accessibilityLabel("More")
    }

    var agentName: String { model.agentName }
    var agentAsset: String? { model.agentAsset }

    /// Centres the 44pt round button in the capsule's minimum height.
    static let buttonInset = (GlassTokens.composerMinHeight - Hit.minimum) / 2

    static let fieldShape = RoundedRectangle(
        cornerRadius: GlassTokens.composerRadius, style: .continuous)

    /// The Assistant's Home before its first message: the greeting and "+".
    var isEmptyAssistantHome: Bool {
        assistantChrome != nil && model.state.turns.isEmpty && model.outgoing.isEmpty
    }

    /// The Assistant gets its tall capsule; every other chat keeps the frosted one.
    @ViewBuilder var composer: some View {
        if let chrome = assistantChrome {
            AssistantComposerBar(
                draft: $model.draft,
                canSend: model.canSend,
                isSending: model.isSending,
                canStop: offersStop,
                focus: $composing,
                suggestions: isEmptyAssistantHome
                    ? AssistantGreeting.suggestions(projectName: chrome.suggestionProjectName) : [],
                onSend: { sendOrRunCommand(chrome) },
                onStop: { confirmingStop = true }
            )
        } else {
            chatComposer
        }
    }

    /// A tall capsule of frosted glass: the field in the middle, a round tinted button on the
    /// right that shows a bold arrow when there is something to send. There is nothing to attach
    /// yet, so there is no "+", and no microphone.
    private var chatComposer: some View {
        // The capsule is the glass, its content stays sharp on top (see `AssistantComposerBar`).
        chatComposerRow
            .animation(
                SendButtonMotion.animation(reduceMotion: reduceMotion), value: model.canSend || offersStop)
    }

    private var chatComposerRow: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            TextField("Message", text: $model.draft, axis: .vertical)
                .focused($composing)
                .lineLimit(1...5)
                .tint(.accentColor)
                .padding(.leading, Space.s)
                .padding(.vertical, 15)
            // Only when there is something to send and sending is possible.
            if model.canSend {
                Button {
                    Task { await model.send() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Hit.minimum, height: Hit.minimum)
                        .background(Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, Self.buttonInset)
                .accessibilityLabel("Send")
                .transition(SendButtonMotion.transition(reduceMotion: reduceMotion))
            } else if offersStop {
                Button {
                    confirmingStop = true
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Hit.minimum, height: Hit.minimum)
                        .background(Tone.critical.color, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, Self.buttonInset)
                .accessibilityLabel("Stop")
                .accessibilityIdentifier("chat.stop")
                .transition(SendButtonMotion.transition(reduceMotion: reduceMotion))
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, model.canSend || offersStop ? Self.buttonInset : Space.m)
        .frame(minHeight: GlassTokens.composerMinHeight)
        .laneGlass(in: Self.fieldShape, fallback: AnyShapeStyle(.thinMaterial))
    }
}

extension TranscriptView {
    /// A draft that is exactly a command the Mac has runs it; anything else is a message.
    func sendOrRunCommand(_ chrome: AssistantHomeChrome) {
        if let commands = chrome.commands,
            let command = AssistantSlashCommand.exact(model.draft, among: commands.available) {
            model.draft = ""
            Task { await commands.choose(command) }
        } else {
            Task { await model.send() }
        }
    }

    /// The commands the draft is typing toward; none unless it starts with "/".
    var slashMatches: [AssistantSlashCommand] {
        guard let commands = assistantChrome?.commands else { return [] }
        return AssistantSlashCommand.matching(model.draft, among: commands.available)
    }
}

extension TranscriptView {
    /// The "/" list and the last command's notice, above the field.
    @ViewBuilder var commandsArea: some View {
        if let commands = assistantChrome?.commands {
            if !slashMatches.isEmpty {
                AssistantSlashList(commands: slashMatches) { command in
                    model.draft = ""
                    Task { await commands.choose(command) }
                }
            }
            if let notice = commands.notice {
                HStack(spacing: Space.s) {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(LaneworkFont.secondary)
                        .foregroundStyle(Tone.critical.color)
                    if commands.retryable != nil {
                        Button("Retry") { Task { await commands.retry() } }
                            .font(LaneworkFont.secondary)
                    }
                }
            }
        }
    }

    /// Shown in the list while the Assistant writes the handoff.
    var wrappingRow: some View {
        Label {
            Text("Wrapping up\u{2026}")
        } icon: {
            ProgressView().controlSize(.small)
        }
        .font(ChatMetrics.secondaryFont)
        .foregroundStyle(Palette.secondaryText)
        .padding(.top, typingGap)
    }
}

/// Asks before `/clear` and `/wrap up`. Cancel (or a tap outside) sends nothing.
struct CommandConfirmations: ViewModifier {
    let commands: AssistantCommands?

    func body(content: Content) -> some View {
        content
            .alert(
                "Clear this conversation?",
                isPresented: Binding(
                    get: { commands?.confirmingClear ?? false },
                    set: { commands?.confirmingClear = $0 })
            ) {
                Button("Clear", role: .destructive) { Task { await commands?.confirmClear() } }
                    .accessibilityIdentifier("assistant.confirm.clear")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Starts a new conversation. The current one stays on your Mac.")
            }
            .alert(
                "Wrap up this conversation?",
                isPresented: Binding(
                    get: { commands?.confirmingWrapup ?? false },
                    set: { commands?.confirmingWrapup = $0 })
            ) {
                Button("Wrap up") { Task { await commands?.confirmWrapup() } }
                    .accessibilityIdentifier("assistant.confirm.wrapup")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Wrap up uses one Assistant turn and starts a new conversation")
            }
    }
}
