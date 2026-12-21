import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// Owns the model of the conversation that is open, and runs it while the screen shows.
struct TranscriptScreen: View {
    @State private var model: TranscriptModel
    private let approvals: ApprovalsModel?

    init(model: TranscriptModel, approvals: ApprovalsModel? = nil) {
        _model = State(initialValue: model)
        self.approvals = approvals
    }

    var body: some View {
        TranscriptView(model: model, approvals: approvals)
            .task { await model.run() }
    }
}

/// A live transcript with a composer. Messages and collapsed tool calls only.
///
/// Built like Gemini: the user's words are a grey pill, the agent's text flows on the canvas, the
/// composer floats as a frosted capsule. The list sits on its bottom edge and the composer is a
/// plain row under it (not an inset over it, which the keyboard would adjust for a second time);
/// a soft fade at the list's bottom edge stands in for a bar. The keyboard goes away as the list
/// is dragged or tapped.
struct TranscriptView: View {
    @Bindable var model: TranscriptModel
    var approvals: ApprovalsModel?
    var isAssistant = false
    var assistantChrome: AssistantHomeChrome?
    @State private var activeCard: PermissionCardView?
    @State private var position = ScrollPosition(edge: .bottom)
    /// The reader is at the newest message: a new one pulls the list down, otherwise it waits.
    @State private var nearBottom = true
    /// The reader has scrolled up far enough to be offered the way back down.
    @State private var showsJump = false
    /// The reader is at the top edge of a transcript that is longer than the screen.
    @State private var nearTop = false
    /// The reader has dragged the list at least once, so the first layout never loads by itself.
    @State private var hasScrolled = false
    /// Tasks and context the reader opened from a message's menu.
    @State private var revealed: Set<String> = []
    /// The details sheet shows tasks and Lanework context for every message at once.
    @State var showsAllTasks = false
    @State var showsAllContext = false
    @State var showsDetails = false
    static let avatarSize: CGFloat = 44
    @FocusState var composing: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if isEmptyAssistantHome, let chrome = assistantChrome {
                AssistantHomeEmptyView(desktopName: chrome.desktopName) { suggestion in
                    model.draft = suggestion
                    composing = true
                }
                .onTapGesture { composing = false }
            } else {
                list
            }
            footer
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .modifier(
            TranscriptToolbarModifier(
                isEmptyAssistantHome: isEmptyAssistantHome,
                assistantChrome: assistantChrome,
                avatarView: avatarView,
                infoButton: infoButton,
                modelPill: modelPill
            )
        )
        .navigationDestination(isPresented: $showsDetails) { detailsScreen }
        // Links in agent text open only for http(s), after the reader sees the host.
        .safeLinks()
        .laneworkFloatingBars()
        .background {
            if isEmptyAssistantHome {
                AssistantBackground()
            } else {
                Palette.canvas.ignoresSafeArea()
            }
        }
        .sheet(item: $activeCard) { card in
            if let approvals {
                ApprovalSheetView(model: approvals, card: card)
            }
        }
    }

    /// The reader's opened messages, plus all of them when the menu says so.
    private func shown(_ rows: [ChatRow]) -> Set<String> {
        var keys = revealed
        for row in rows {
            if showsAllTasks, let tasks = row.tasksID { keys.insert(tasks) }
            if showsAllContext { keys.insert(ChatLayout.contextKey(row)) }
        }
        return keys
    }

    /// The session waits on an approval. The live approvals decide once they are read.
    private var waitingOnYou: Bool {
        let live = approvals?.phase == .loaded ? approvals?.cards : nil
        let hint = model.state.cursor == nil ? model.row.item.status : .unknown("")
        return WaitingOnYou.isWaiting(
            hint: hint, snapshot: model.state.cards, live: live, conversation: model.conversation)
    }

    /// The prompt shown as a card above the composer, once the live approvals are read.
    var toastCard: PermissionCardView? {
        guard let approvals, approvals.phase == .loaded else { return nil }
        return WaitingOnYou.toastCard(in: approvals.cards, conversation: model.conversation)
    }

    private var cardToOpen: PermissionCardView? {
        WaitingOnYou.firstCard(in: approvals?.cards ?? [], conversation: model.conversation)
    }

    /// Close under the agent's own bubble, further from the user's.
    private var typingGap: CGFloat {
        model.outgoing.isEmpty && model.state.turns.last?.role == .assistant
            ? ChatSpacing.sameSender : ChatSpacing.newSender
    }

    /// Words are arriving: the text itself shows the agent is working.
    private var isStreamingText: Bool {
        guard let last = model.state.turns.last else { return false }
        return model.stream.turnID == last.id && last.role == .assistant
    }

    private var list: some View {
        ScrollViewReader { proxy in
            scroller(proxy)
        }
    }

    private func scroller(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            content(proxy)
                // No scrollTargetLayout and no containerRelativeFrame here: with a scroll position
                // either one leaves the list scrolled 16pt sideways (see docs/architecture.md).
                .padding(.horizontal, Space.m)
                .padding(.top, Space.s)
        }
        // A few points under the last bubble, nothing more. A content margin is part of the scroll
        // extent, so scrolling to the bottom and following a stream stop at it too.
        .contentMargins(.bottom, ChatInset.bottom, for: .scrollContent)
        // The model pill floats over the top; the first message starts under it.
        .contentMargins(.top, 44, for: .scrollContent)
        // At the bottom edge, also while the content grows: no scrolling to work out per update.
        .defaultScrollAnchor(ChatScroll.anchor)
        .scrollPosition($position)
        .scrollDismissesKeyboard(.interactively)
        // Beside the children's own taps, so bubbles and buttons keep theirs.
        .simultaneousGesture(TapGesture().onEnded { composing = false })
        .onScrollGeometryChange(for: Bool.self) { geometry in
            StickToBottom.follows(
                contentHeight: geometry.contentSize.height, visibleMaxY: geometry.visibleRect.maxY)
        } action: { _, near in
            nearBottom = near
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            StickToBottom.showsJump(
                contentHeight: geometry.contentSize.height, visibleMaxY: geometry.visibleRect.maxY)
        } action: { _, show in
            withAnimation(.snappy(duration: 0.2)) { showsJump = show }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.minY < 80 && geometry.contentSize.height > geometry.visibleRect.height * 1.5
        } action: { _, near in
            nearTop = near
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { hasScrolled = true }
        }
        // Scrolling up to the top reads the next 50 older turns, once the reader has dragged the list.
        .onChange(of: nearTop) { if nearTop, hasScrolled { loadEarlier(proxy) } }
        // Only a new row moves the list, and without animation; text growing in place is held by
        // the anchor. Your own message always comes into view.
        .onChange(of: model.outgoing.count) { position.scrollTo(edge: .bottom) }
        .onChange(of: model.state.turns.count) { if nearBottom { position.scrollTo(edge: .bottom) } }
        .overlay(alignment: .bottom) { fade }
        .overlay(alignment: .bottom) { jumpButton }
    }

    private func content(_ proxy: ScrollViewProxy) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if model.state.hasEarlier {
                EarlierMessagesRow(
                    isLive: model.isLive, isLoading: model.isLoadingEarlier, load: { loadEarlier(proxy) }
                )
                .padding(.bottom, Space.m)
            }
            let rows = ChatLayout.rows(turns: model.state.turns, outgoing: model.outgoing)
            let open = shown(rows)
            ForEach(ChatLayout.visible(rows, revealed: open)) { row in
                // Every row takes the list's width inside the margins, leading aligned: a
                // row that cannot fit is clipped on the right and never shifts the margin.
                ChatRowView(
                    row: row, revealed: open, stream: model.stream,
                    toggle: { key in
                        if !revealed.insert(key).inserted { revealed.remove(key) }
                    },
                    retry: { message in Task { await model.retry(message) } },
                    dismiss: { message in model.dismiss(message) }
                )
                .modifier(ChatRowWidth())
            }
            if waitingOnYou, toastCard == nil {
                NeedsYouIndicator(open: approvals == nil ? nil : { activeCard = cardToOpen })
                    .padding(.top, Space.m)
            } else if model.state.isRunning, !isStreamingText {
                TypingBubble()
                    .padding(.trailing, 120)
                    .padding(.top, typingGap)
                    .transition(.opacity)
            }
        }
    }

    /// Content fades out under the composer instead of ending at a bar.
    private var fade: some View {
        // Content fades out under the composer instead of ending at a bar.
        LinearGradient(
            colors: [Palette.canvas.opacity(0), Palette.canvas], startPoint: .top, endPoint: .bottom
        )
        .frame(height: ChatInset.fade)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var jumpButton: some View {
        if showsJump {
            Button {
                withAnimation(.snappy) { position.scrollTo(edge: .bottom) }
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .laneworkGlass(in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, Space.m)
            .accessibilityLabel("Go to latest message")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    /// Reads older turns, then puts the reader back on the message they were on.
    private func loadEarlier(_ proxy: ScrollViewProxy) {
        let anchor = ChatLayout.rows(turns: model.state.turns, outgoing: []).first?.id
        Task {
            await model.loadEarlier()
            if let anchor { proxy.scrollTo(anchor, anchor: .top) }
        }
    }

    /// The notice and the field, under the list.
    private var footer: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let approvals, let card = toastCard {
                ApprovalToast(model: approvals, card: card, open: { activeCard = card })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let approvals, approvals.notice != nil {
                AnsweredToast(model: approvals)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let notice = model.notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Tone.critical.color)
            }
            if model.row.isReadOnly {
                Label(readOnlyText, systemImage: "lock")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                composer
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(
            SendButtonMotion.animation(reduceMotion: reduceMotion),
            value: (toastCard?.id ?? "") + String(approvals?.notice != nil))
    }

    private var readOnlyText: String {
        model.row.item.managed
            ? "A conductor runs this session. You can read it here."
            : "A terminal runs this session. Lanework cannot send to it."
    }

    var hasText: Bool {
        !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The top of the list when the Mac holds older turns: a button while it can be read, a note offline.
struct EarlierMessagesRow: View {
    let isLive: Bool
    let isLoading: Bool
    let load: () -> Void

    var body: some View {
        Group {
            if isLoading {
                ProgressView().controlSize(.small)
            } else if isLive {
                Button("Show earlier messages", action: load).font(LaneworkFont.caption)
            } else {
                Text("Earlier messages are on your Mac.")
                    .font(LaneworkFont.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Where a chat list rests: the bottom, and the left edge. `UnitPoint.bottom` would also centre the
/// content sideways, so a row briefly wider than the screen shifted the whole list left.
enum ChatScroll {
    static let anchor = UnitPoint.bottomLeading

}
