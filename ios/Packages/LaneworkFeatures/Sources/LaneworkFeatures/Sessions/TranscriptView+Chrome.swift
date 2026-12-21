import LaneworkDesign
import LaneworkProtocol
import SwiftUI

struct AssistantHomeChrome {
    let desktopName: String?
    let projects: [ProjectItem]
    let selectedProjectId: String?
    let needsYouCount: Int
    let onOpenMenu: (() -> Void)?
    let onOpenApprovals: (() -> Void)?
    let onSelectProject: ((String) -> Void)?

    var selectedProjectName: String {
        if let id = selectedProjectId, let match = projects.first(where: { $0.id == id }) {
            return match.name
        }
        return projects.first?.name ?? "Assistant"
    }
}

struct AssistantBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [
                    Color(red: 0.055, green: 0.055, blue: 0.068),
                    Color(red: 0.055, green: 0.070, blue: 0.125),
                    Color(red: 0.060, green: 0.115, blue: 0.250),
                ]
                : [
                    Palette.canvas,
                    Color(red: 0.945, green: 0.965, blue: 1.0),
                    Color(red: 0.895, green: 0.935, blue: 1.0),
                ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

struct AssistantBarChrome: ViewModifier {
    let chrome: AssistantHomeChrome

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let onOpenMenu = chrome.onOpenMenu {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onOpenMenu) {
                            Image(systemName: "line.3.horizontal")
                                .font(.body.weight(.semibold))
                        }
                        .accessibilityLabel("Menu")
                    }
                }
                ToolbarItem(placement: .principal) {
                    projectSwitcher
                }
                if let onOpenApprovals = chrome.onOpenApprovals {
                    ToolbarItem(placement: .topBarTrailing) {
                        avatarButton(action: onOpenApprovals)
                    }
                }
            }
    }

    @ViewBuilder private var projectSwitcher: some View {
        if chrome.projects.isEmpty {
            Text(chrome.selectedProjectName)
                .font(.headline)
                .foregroundStyle(.primary)
        } else {
            Menu {
                ForEach(chrome.projects) { project in
                    Button {
                        chrome.onSelectProject?(project.id)
                    } label: {
                        if project.id == chrome.selectedProjectId {
                            Label(project.name, systemImage: "checkmark")
                        } else {
                            Text(project.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(chrome.selectedProjectName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.s)
                .padding(.vertical, 4)
            }
            .accessibilityLabel("Project: \(chrome.selectedProjectName)")
        }
    }

    private func avatarButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let initial = HomeGreeting.avatarInitial(desktopName: chrome.desktopName) {
                    Text(initial)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 32, height: 32)
            .background(Color.accentColor, in: Circle())
            .overlay(alignment: .topTrailing) {
                if chrome.needsYouCount > 0 {
                    Text("\(chrome.needsYouCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .background(Tone.critical.color, in: Capsule())
                        .offset(x: 6, y: -4)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            chrome.needsYouCount > 0 ? "Approvals, \(chrome.needsYouCount) waiting" : "Approvals"
        )
    }
}

struct AssistantHomeEmptyView: View {
    let desktopName: String?
    let onPickSuggestion: (String) -> Void

    static let suggestions: [(title: String, symbol: String)] = [
        ("What is running now?", "waveform.path.ecg"),
        ("Summarize today's work", "text.alignleft"),
        ("Start a new task", "plus.circle"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Spacer(minLength: Space.l)

            VStack(alignment: .leading, spacing: Space.m) {
                Image(systemName: "sparkles")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.14), in: Circle())
                    .frame(maxWidth: .infinity, alignment: .center)

                Text(HomeGreeting.text(desktopName: desktopName))
                    .font(.title.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            VStack(spacing: Space.s) {
                ForEach(Self.suggestions, id: \.title) { item in
                    Button {
                        onPickSuggestion(item.title)
                    } label: {
                        HStack(spacing: Space.m) {
                            Image(systemName: item.symbol)
                                .font(.body)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 24)
                            Text(item.title)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .laneworkGlass(
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: Space.l)
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension TranscriptView {
    /// The agent's mark, in the bar at the height of the back and (i) buttons (44pt, the size of
    /// the bar's own round buttons, so its top lines up with theirs and it stays out of the status bar).
    var avatarView: some View {
        Button {
            showsDetails = true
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
            showsDetails = true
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

    /// The (i) button. On iOS 26 the bar already draws it as glass; before that it gets a material.
    var infoButton: some View {
        Button {
            showsDetails = true
        } label: {
            if #available(iOS 26, *) {
                Image(systemName: "info.circle")
            } else {
                Image(systemName: "info.circle").frame(width: 34, height: 34)
                    .laneworkGlass(in: Circle())
            }
        }
        .accessibilityLabel("Conversation details")
    }

    /// The details screen pushed from the (i) button and the pill.
    var detailsScreen: some View {
        TranscriptDetails(
            model: model, agentName: agentName, agentAsset: agentAsset, stateName: stateName,
            showsAllTasks: $showsAllTasks, showsAllContext: $showsAllContext)
    }

    var stateName: String {
        if model.row.isReadOnly { return "Read only" }
        if model.state.isWaitingOnYou { return "Needs you" }
        return model.state.isRunning ? "Working" : "Idle"
    }

    var agentName: String { AgentStyle(agent: model.row.item.agent).name }
    var agentAsset: String? { AgentStyle(agent: model.row.item.agent).asset }

    static let fieldShape = RoundedRectangle(
        cornerRadius: GlassTokens.composerRadius, style: .continuous)

    /// A tall capsule of frosted glass: the field in the middle, a round tinted button on the
    /// right that shows a bold arrow when there is something to send. There is nothing to attach
    /// yet, so there is no "+", and no microphone.
    var isEmptyAssistantHome: Bool {
        assistantChrome != nil && model.state.turns.isEmpty && model.outgoing.isEmpty
    }

    /// A tall capsule of frosted glass: the field in the middle, a round tinted button on the
    /// right that shows a bold arrow when there is something to send. There is nothing to attach
    /// yet, so there is no "+", and no microphone (except the "+" suggestions menu on empty Home).
    var composer: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            if isEmptyAssistantHome {
                Menu {
                    ForEach(AssistantHomeEmptyView.suggestions, id: \.title) { item in
                        Button {
                            model.draft = item.title
                            composing = true
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: GlassTokens.circle, height: GlassTokens.circle)
                }
                .padding(.bottom, 8)
                .accessibilityLabel("Suggestions")
            }
            TextField(
                isEmptyAssistantHome ? "Ask Assistant" : "Message",
                text: $model.draft,
                axis: .vertical
            )
            .focused($composing)
            .lineLimit(1...5)
            .tint(.accentColor)
            .padding(.leading, isEmptyAssistantHome ? 0 : Space.s)
            .padding(.vertical, 15)
            // Only when there is something to send and sending is possible.
            if model.canSend {
                Button {
                    Task { await model.send() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: GlassTokens.circle, height: GlassTokens.circle)
                        .background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
                .accessibilityLabel("Send")
                .transition(SendButtonMotion.transition(reduceMotion: reduceMotion))
            }
        }
        .animation(SendButtonMotion.animation(reduceMotion: reduceMotion), value: model.canSend)
        .padding(.leading, isEmptyAssistantHome ? 8 : Space.m)
        .padding(.trailing, model.canSend ? 8 : Space.m)
        .frame(minHeight: GlassTokens.composerMinHeight)
        .laneworkGlass(in: Self.fieldShape, heavy: true)
    }
}

struct TranscriptToolbarModifier<Avatar: View, Info: View, Pill: View>: ViewModifier {
    let isEmptyAssistantHome: Bool
    let assistantChrome: AssistantHomeChrome?
    let avatarView: Avatar
    let infoButton: Info
    let modelPill: Pill

    func body(content: Content) -> some View {
        if isEmptyAssistantHome, let assistantChrome {
            content.modifier(AssistantBarChrome(chrome: assistantChrome))
        } else {
            content
                .toolbar {
                    if let onOpenMenu = assistantChrome?.onOpenMenu {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(action: onOpenMenu) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.body.weight(.semibold))
                            }
                            .accessibilityLabel("Menu")
                        }
                    }
                    ToolbarItem(placement: .principal) { avatarView }
                    ToolbarItem(placement: .topBarTrailing) { infoButton }
                }
                .safeAreaInset(edge: .top, spacing: 0) { modelPill }
        }
    }
}
