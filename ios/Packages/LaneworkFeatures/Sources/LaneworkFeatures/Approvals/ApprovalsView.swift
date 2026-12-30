import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The prompts that wait on the user. A row opens the app's one approval sheet through the router.
/// Shown by `ApprovalsSheet`, which brings the stack, the title bar and Close.
public struct ApprovalsView: View {
    private let model: ApprovalsModel
    @Environment(ShellModel.self) private var shell: ShellModel?

    public init(model: ApprovalsModel) {
        self.model = model
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Approvals")
            .navigationBarTitleDisplayMode(.inline)
            .pageChrome()
    }

    private var phase: ScreenPhase {
        var failure: String?
        if case .failed(let message) = model.phase { failure = message }
        return .resolve(
            hasContent: !model.cards.isEmpty, isLoading: model.phase == .loading, failure: failure)
    }

    private var content: some View {
        StatefulScreen(
            phase: phase,
            empty: EmptyContent(
                systemImage: "checkmark.shield", title: "Nothing to approve",
                message: "Requests from your Mac show up here."),
            errorTitle: "Could not load approvals",
            link: ConnectionBannerState(isLive: model.isConnected, asOf: model.confirmedAt),
            // No reload of its own: the sheet's top bar has the one Reload.
            reload: nil,
            content: { list }
        )
    }

    private var list: some View {
        List {
            if model.notice != nil { Section { NoticeBar(model: model) } }
            Section {
                ForEach(model.cards) { card in
                    Button {
                        shell?.openApproval(card)
                    } label: {
                        ApprovalRowView(card: card)
                    }
                    .buttonStyle(.plain)
                    .answerSettleGate(for: card)
                    .accessibilityActions { rowActions(for: card) }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// Deny without opening the sheet. Allow once is never offered here: it asks Face ID in the
    /// sheet, after the user has read the whole request.
    @ViewBuilder private func rowActions(for card: PermissionCardView) -> some View {
        if !card.isQuestion, model.canAnswer(card) {
            Button("Deny") { Task { await model.answer(card, .deny) } }
        }
        if card.isQuestion, model.canAnswer(card) {
            Button("Skip") { Task { await model.skip(card) } }
        }
    }
}

struct ApprovalRowView: View {
    let card: PermissionCardView

    var body: some View {
        if card.isQuestion {
            ListRow("Question", subtitle: subtitle) { badge }
        } else {
            ListRow(tool: card.tool, subtitle: subtitle) { badge }
        }
    }

    @ViewBuilder private var badge: some View {
        if card.managed {
            StatusBadge("Read only", tone: .neutral)
        } else {
            StatusBadge("Needs you", systemImage: "hand.raised", tone: .warning)
        }
    }

    private var subtitle: String {
        let firstLine = ApprovalToast.summary(card.preview)
        if !firstLine.isEmpty { return firstLine }
        return card.questions?.first?.question ?? ""
    }
}

/// "Answered on your Mac", with a way to close it.
struct NoticeBar: View {
    let model: ApprovalsModel

    var body: some View {
        if let notice = model.notice {
            HStack(spacing: Space.s) {
                Image(systemName: "checkmark.circle").foregroundStyle(Tone.success.color)
                    .accessibilityHidden(true)
                Text(notice.message).font(LaneworkFont.secondary)
                Spacer(minLength: Space.s)
                Button("Dismiss", systemImage: "xmark") { model.dismissNotice() }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .foregroundStyle(Palette.secondaryText)
                    .minimumHitTarget()
            }
            .padding(Space.m)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// The Approvals list as a page sheet: its own stack with the title, a Close (X) and Reload. A row opens the
/// approval sheet from here; Face ID for Allow once stays in that sheet.
struct ApprovalsSheet: View {
    let model: ApprovalsModel
    @Environment(ShellModel.self) private var shell: ShellModel?

    var body: some View {
        NavigationStack {
            ApprovalsView(model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { shell?.closeApprovals() }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("approvals.close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ReloadButton { await model.refresh() }
                    }
                }
        }
    }
}

extension View {
    /// One colour for the page and its navigation bar, so no band shows between them in light or dark.
    @ViewBuilder
    func pageChrome() -> some View {
        let page = background(Palette.page.ignoresSafeArea())
            .toolbarBackground(Palette.page, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        if #available(iOS 26, *) {
            // The scroll edge blur would tint the bar on scroll; keep it the page colour.
            page.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            page
        }
    }
}
