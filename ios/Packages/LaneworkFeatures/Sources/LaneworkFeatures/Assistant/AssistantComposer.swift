import LaneworkDesign
import SwiftUI

/// The sizes of the Assistant's input capsule.
enum AssistantComposerMetrics {
    /// One line of text: a tall capsule, fully round.
    static let minHeight: CGFloat = 64
    /// Half the one-line height, kept as the field grows, so its ends stay round.
    static let cornerRadius: CGFloat = minHeight / 2
    /// The field grows up to this many lines, then scrolls.
    static let maxLines = 5
    static let lineLimit = 1...maxLines
    /// Every button inside is a full touch target.
    static let button: CGFloat = Hit.minimum
    /// Centres a button on the first line and keeps it there as the field grows.
    static let buttonInset: CGFloat = (minHeight - button) / 2
}

/// What the round button at the right end shows.
enum AssistantSendState: Equatable {
    /// Nothing to send: a quiet circle that cannot be pressed.
    case idle
    case ready
    case sending

    init(canSend: Bool, isSending: Bool) {
        if isSending {
            self = .sending
        } else {
            self = canSend ? .ready : .idle
        }
    }

    var isEnabled: Bool { self == .ready }

    var accessibilityHint: String {
        switch self {
        case .idle: "Type a message first"
        case .ready: ""
        case .sending: "Sending"
        }
    }
}

/// The Assistant's input: a capsule of the app's own glass with "+" (the suggestions, on an empty
/// Home only), the field, and a round send button. There is no voice input yet, so there is no microphone.
struct AssistantComposerBar: View {
    @Binding var draft: String
    let canSend: Bool
    let isSending: Bool
    /// The agent is running and there is nothing to send: the round button stops it instead.
    var canStop = false
    var focus: FocusState<Bool>.Binding
    /// The suggestions behind "+"; empty hides the button.
    var suggestions: [AssistantGreeting.Suggestion] = []
    let onSend: () -> Void
    var onStop: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var minHeight = AssistantComposerMetrics.minHeight

    private var state: AssistantSendState { AssistantSendState(canSend: canSend, isSending: isSending) }

    private static let shape = RoundedRectangle(
        cornerRadius: AssistantComposerMetrics.cornerRadius, style: .continuous)

    var body: some View {
        // The capsule is the glass and the field and buttons are its content: glass drawn behind the
        // text, never over it. The buttons are solid, so no glass sits inside the glass.
        row
            .animation(SendButtonMotion.animation(reduceMotion: reduceMotion), value: state)
            .animation(SendButtonMotion.animation(reduceMotion: reduceMotion), value: canStop)
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: Space.xs) {
            if !suggestions.isEmpty {
                plusMenu
            }
            TextField(
                "Ask Lanework", text: $draft,
                prompt: Text("Ask Lanework").foregroundStyle(Palette.secondaryText),
                axis: .vertical
            )
            .font(.title3)
            .focused(focus)
            .lineLimit(AssistantComposerMetrics.lineLimit)
            .tint(.accentColor)
            .padding(.leading, suggestions.isEmpty ? Space.s : 0)
            .frame(minHeight: minHeight)
            if canStop, state == .idle, let onStop {
                stopButton(onStop)
            } else {
                sendButton
            }
        }
        .padding(.horizontal, Space.s)
        .frame(minHeight: minHeight)
        .laneGlass(in: Self.shape, fallback: AnyShapeStyle(.thinMaterial))
    }

    private var plusMenu: some View {
        Menu {
            ForEach(suggestions, id: \.title) { item in
                Button {
                    draft = item.title
                    focus.wrappedValue = true
                } label: {
                    Label(item.title, systemImage: item.symbol)
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.primary)
                .frame(width: AssistantComposerMetrics.button, height: AssistantComposerMetrics.button)
                .contentShape(Circle())
        }
        .padding(.bottom, buttonInset)
        .accessibilityLabel("Suggestions")
    }

    private var sendButton: some View {
        Button(action: onSend) {
            ZStack {
                if state == .sending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(state.isEnabled ? Color.white : Palette.secondaryText)
                }
            }
            .frame(width: AssistantComposerMetrics.button, height: AssistantComposerMetrics.button)
            // Solid and sharp: the accent when there is something to send, a quiet grey when not.
            .background(state.isEnabled ? Color.accentColor : Palette.secondarySurface, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!state.isEnabled)
        .padding(.bottom, buttonInset)
        .accessibilityLabel("Send")
        .accessibilityHint(state.accessibilityHint)
    }

    private func stopButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "stop.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: AssistantComposerMetrics.button, height: AssistantComposerMetrics.button)
                .background(Tone.critical.color, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, buttonInset)
        .accessibilityLabel("Stop")
        .accessibilityIdentifier("chat.stop")
    }

    /// Keeps the buttons centred on the first line when Dynamic Type makes the capsule taller.
    private var buttonInset: CGFloat {
        max(0, (minHeight - AssistantComposerMetrics.button) / 2)
    }
}

#if DEBUG
    private struct AssistantComposerPreview: View {
        @State var draft: String
        @FocusState private var focused: Bool

        var body: some View {
            VStack {
                Spacer()
                AssistantComposerBar(
                    draft: $draft, canSend: !draft.isEmpty, isSending: false, focus: $focused,
                    suggestions: AssistantGreeting.suggestions(projectName: "Lanework"), onSend: {}
                )
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.s)
            }
            .background { AssistantBackground() }
        }
    }

    #Preview("Assistant input, dark") {
        AssistantComposerPreview(draft: "").preferredColorScheme(.dark)
    }

    #Preview("Assistant input, light") {
        AssistantComposerPreview(draft: "").preferredColorScheme(.light)
    }

    #Preview("Assistant input with text, light") {
        AssistantComposerPreview(draft: "Summarize today's work and list what still needs me")
            .preferredColorScheme(.light)
    }

    #Preview("Assistant input with long text, light") {
        AssistantComposerPreview(
            draft:
                "Summarize today's work, list what needs me, and draft the reply to Alex"
        )
        .preferredColorScheme(.light)
    }

    #Preview("Assistant input with long text, dark") {
        AssistantComposerPreview(
            draft:
                "Summarize today's work, list what needs me, and draft the reply to Alex"
        )
        .preferredColorScheme(.dark)
    }

    #Preview("Assistant input with text, dark") {
        AssistantComposerPreview(draft: "Summarize today's work and list what still needs me")
            .preferredColorScheme(.dark)
    }
#endif
