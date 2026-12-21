import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The prompts that wait on the user, and a detail screen for the one you open.
public struct ApprovalsView: View {
    private let model: ApprovalsModel

    public init(model: ApprovalsModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle("Approvals")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: String.self) { id in
                    ApprovalDetailView(model: model, requestId: id)
                }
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
                        NavigationLink(value: card.id) { ApprovalRowView(card: card) }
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
        ListRow(card.tool, subtitle: firstLine) {
            if card.managed {
                StatusBadge("Read only", tone: .neutral)
            } else {
                StatusBadge("Needs you", systemImage: "hand.raised", tone: .warning)
            }
        }
    }

    private var firstLine: String {
        card.preview.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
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

/// The toolbar entry that opens the approvals. Shows how many wait.
public struct ApprovalsButton: View {
    private let model: ApprovalsModel
    @State private var isPresented = false

    public init(model: ApprovalsModel) {
        self.model = model
    }

    public var body: some View {
        Button {
            isPresented = true
        } label: {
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
        .sheet(isPresented: $isPresented) {
            ApprovalsView(model: model)
        }
    }
}
