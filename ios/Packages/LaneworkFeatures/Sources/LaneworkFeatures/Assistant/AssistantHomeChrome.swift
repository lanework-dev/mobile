import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// What the fixed Home header and the empty state need from the Assistant screen.
struct AssistantHomeChrome {
    let desktopName: String?
    let projects: [ProjectItem]
    let selectedProjectId: String?
    let needsYouCount: Int
    var isSwitchingProject = false
    /// Opens the conversation's details (a pushed screen); nil where there is no conversation yet.
    var onOpenDetails: (() -> Void)?
    var onReload: (() async -> Void)?
    /// The "/" commands; nil where the chat is not the Assistant's.
    var commands: AssistantCommands?

    var selectedProjectName: String {
        if let id = selectedProjectId, let match = projects.first(where: { $0.id == id }) {
            return match.name
        }
        return projects.first?.name ?? "Assistant"
    }

    /// The project named in the suggestions; nil until one is known.
    var suggestionProjectName: String? {
        projects.isEmpty ? nil : selectedProjectName
    }
}

/// The Home greeting, the avatar's name and the suggestions, all from what the Mac reports.
enum AssistantGreeting {
    /// The owner in a Mac name like "Phuong's Mac"; nil for names that carry no person.
    static func ownerName(desktopName: String?) -> String? {
        guard let raw = desktopName?.trimmingCharacters(in: .whitespacesAndNewlines),
            let range = raw.range(of: "'s ", options: .caseInsensitive) ?? raw.range(of: "\u{2019}s ")
        else { return nil }
        let owner = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        return owner.isEmpty ? nil : owner
    }

    static func firstName(desktopName: String?) -> String? {
        ownerName(desktopName: desktopName)?.split(whereSeparator: \.isWhitespace).first.map(String.init)
    }

    static func text(desktopName: String?) -> String {
        if let first = firstName(desktopName: desktopName) { return "Hi, \(first)" }
        return "Hi there"
    }

    /// The name the avatar takes its initials from.
    static func avatarName(desktopName: String?) -> String {
        ownerName(desktopName: desktopName)
            ?? desktopName?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
    }

    struct Suggestion: Equatable {
        let title: String
        let symbol: String
    }

    /// Three starting points, worded for the selected project when there is one.
    static func suggestions(projectName: String?) -> [Suggestion] {
        let scope = projectName.map { " in \($0)" } ?? ""
        return [
            Suggestion(title: "What is running now\(scope)?", symbol: "waveform.path.ecg"),
            Suggestion(title: "Summarize today's work\(scope)", symbol: "text.alignleft"),
            Suggestion(title: "Start a new task\(scope)", symbol: "plus.circle"),
        ]
    }
}

extension View {
    /// A square `Hit.minimum` slot clipped to a circle on glass, so a side button never stretches into
    /// a pill. Both side slots are this wide, so the title stays in the middle.
    func roundSlot() -> some View {
        frame(width: Hit.minimum, height: Hit.minimum)
            .laneGlass(in: Circle(), interactive: true)
            .contentShape(Circle())
    }
}

/// The one background of the Assistant screen.
struct AssistantBackground: View {
    var body: some View { Palette.canvas.ignoresSafeArea() }
}

/// The fixed Home header: menu on the left, project switcher in the middle, approvals on the right.
/// The two side slots push `ShellRoute`s through the shell from the environment; the switcher's
/// menu also holds "Conversation details", so that screen keeps an entry without a seventh control.
struct AssistantBarChrome: ViewModifier {
    let chrome: AssistantHomeChrome
    @Environment(ShellModel.self) private var shell: ShellModel?

    func body(content: Content) -> some View {
        content
            .toolbar {
                roundItem(.topBarLeading) {
                    Button {
                        shell?.openSettings()
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .roundSlot()
                    }
                    .buttonStyle(.plain)
                    .disabled(shell == nil)
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .principal) {
                    projectSwitcher
                }
                if let onReload = chrome.onReload {
                    roundItem(.topBarTrailing) { ReloadButton(action: onReload, round: true) }
                }
                roundItem(.topBarTrailing) {
                    Button {
                        shell?.openApprovals()
                    } label: {
                        ShieldBadge(count: chrome.needsYouCount)
                            .roundSlot()
                    }
                    .buttonStyle(.plain)
                    .disabled(shell == nil)
                    .accessibilityLabel(ShieldBadge.accessibilityLabel(count: chrome.needsYouCount))
                }
            }
    }

    /// A side button. The system's own toolbar background hugs the content and turns a button into a
    /// pill, so on iOS 26 it is hidden and `roundSlot()` draws the exact circle instead.
    @ToolbarContentBuilder
    private func roundItem<Content: View>(
        _ placement: ToolbarItemPlacement, @ViewBuilder content: () -> Content
    ) -> some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: placement, content: content).sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement, content: content)
        }
    }

    @ViewBuilder private var projectSwitcher: some View {
        if !chrome.projects.isEmpty {
            // Tap opens the project sheet; a long press offers the details.
            if let onOpenDetails = chrome.onOpenDetails {
                Menu {
                    Button(action: onOpenDetails) {
                        Label("Conversation details", systemImage: "info.circle")
                    }
                } label: {
                    switcherLabel
                } primaryAction: {
                    shell?.openProjectPicker()
                }
                .accessibilityIdentifier("project.switcher")
                .accessibilityLabel("Project: \(chrome.selectedProjectName)")
                .accessibilityValue(chrome.isSwitchingProject ? "Switching" : "")
            } else {
                Button {
                    shell?.openProjectPicker()
                } label: {
                    switcherLabel
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("project.switcher")
                .accessibilityLabel("Project: \(chrome.selectedProjectName)")
                .accessibilityValue(chrome.isSwitchingProject ? "Switching" : "")
            }
        } else if let onOpenDetails = chrome.onOpenDetails {
            Menu {
                Button(action: onOpenDetails) {
                    Label("Conversation details", systemImage: "info.circle")
                }
            } label: {
                Text(chrome.selectedProjectName).font(LaneworkFont.title).foregroundStyle(.primary)
            }
        } else {
            Text(chrome.selectedProjectName)
                .font(LaneworkFont.title)
                .foregroundStyle(.primary)
        }
    }

    private var switcherLabel: some View {
        HStack(spacing: Space.xs) {
            Text(chrome.selectedProjectName)
                .font(LaneworkFont.title)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if chrome.isSwitchingProject {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "chevron.down")
                    .font(LaneworkFont.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs)
    }
}

/// Gemini-style empty Home: a greeting and three suggestions, centred.
struct AssistantHomeEmptyView: View {
    let desktopName: String?
    let projectName: String?
    let onPickSuggestion: (String) -> Void

    var body: some View {
        VStack(spacing: Space.l) {
            Spacer(minLength: Space.l)

            Text(AssistantGreeting.text(desktopName: desktopName))
                .font(LaneworkFont.largeTitle.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            VStack(spacing: Space.s) {
                ForEach(AssistantGreeting.suggestions(projectName: projectName), id: \.title) { item in
                    Button {
                        onPickSuggestion(item.title)
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .font(LaneworkFont.body)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, Space.sm)
                            .frame(maxWidth: .infinity)
                            .laneworkGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: Space.l)
            Spacer(minLength: Space.l)
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TranscriptToolbarModifier<Avatar: View, Menu: View, Pill: View>: ViewModifier {
    let assistantChrome: AssistantHomeChrome?
    let avatarView: Avatar
    let moreMenu: Menu
    let modelPill: Pill
    let onOpenDetails: () -> Void

    private var homeChrome: AssistantHomeChrome? {
        guard var chrome = assistantChrome else { return nil }
        chrome.onOpenDetails = onOpenDetails
        return chrome
    }

    func body(content: Content) -> some View {
        if let homeChrome {
            // Home keeps one header, empty or not.
            content.modifier(AssistantBarChrome(chrome: homeChrome))
        } else {
            content
                .toolbar {
                    ToolbarItem(placement: .principal) { avatarView }
                    ToolbarItem(placement: .topBarTrailing) { moreMenu }
                }
                .safeAreaInset(edge: .top, spacing: 0) { modelPill }
        }
    }
}
