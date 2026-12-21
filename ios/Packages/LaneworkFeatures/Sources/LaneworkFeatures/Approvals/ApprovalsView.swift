import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The prompts that wait on the user, and a modal sheet for the one you open. Pushed onto a
/// navigation stack (from the Sessions toolbar); it has no stack of its own.
public struct ApprovalsView: View {
    private let model: ApprovalsModel
    @State private var activeCard: PermissionCardView?

    public init(model: ApprovalsModel) {
        self.model = model
    }

    public var body: some View {
        content
            .navigationTitle("Approvals")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $activeCard) { card in
                ApprovalSheetView(model: model, card: card)
            }
    }

    @ViewBuilder private var content: some View {
        if model.cards.isEmpty {
            VStack(spacing: 0) {
                NoticeBar(model: model)
                EmptyState(
                    systemImage: "checkmark.shield", title: "Nothing to approve",
                    message: "When your Mac asks for permission, it shows up here.")
            }
        } else {
            List {
                if model.notice != nil { Section { NoticeBar(model: model) } }
                Section {
                    ForEach(model.cards) { card in
                        Button {
                            activeCard = card
                        } label: {
                            ApprovalRowView(card: card)
                        }
                        .buttonStyle(.plain)
                        .answerSettleGate(for: card)
                    }
                } footer: {
                    if !model.isConnected { Text("You are offline. Connect to your Mac to answer.") }
                }
            }
        }
    }
}

struct ApprovalRowView: View {
    let card: PermissionCardView

    var body: some View {
        ListRow(card.isQuestion ? "Question" : card.tool, subtitle: subtitle) {
            if card.managed {
                StatusBadge("Read only", tone: .neutral)
            } else {
                StatusBadge("Needs you", systemImage: "hand.raised", tone: .warning)
            }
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
            }
            .padding(Space.m)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// The toolbar entry that opens the approvals (the owner pushes `ApprovalsView`). Shows how many wait.
public struct ApprovalsButton: View {
    private let model: ApprovalsModel
    private let action: () -> Void

    public init(model: ApprovalsModel, action: @escaping () -> Void) {
        self.model = model
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: model.cards.isEmpty ? "checkmark.shield" : "exclamationmark.shield.fill")
                .overlay(alignment: .topTrailing) {
                    if !model.cards.isEmpty {
                        Text("\(model.count)")
                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, Space.xs)
                            .background(Tone.critical.color, in: Capsule())
                            .offset(x: Space.s, y: -Space.s)
                    }
                }
        }
        .accessibilityLabel(model.cards.isEmpty ? "Approvals" : "Approvals, \(model.count) waiting")
    }
}
