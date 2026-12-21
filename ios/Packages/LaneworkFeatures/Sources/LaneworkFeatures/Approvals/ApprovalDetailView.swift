import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// One prompt: the exact text the Mac sent, and Allow once or Deny.
struct ApprovalDetailView: View {
    let model: ApprovalsModel
    let requestId: String

    var body: some View {
        if let card = model.cards.first(where: { $0.id == requestId }) {
            ApprovalCardBody(model: model, card: card)
                .navigationTitle(card.tool)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            VStack(spacing: 0) {
                NoticeBar(model: model)
                EmptyState(
                    systemImage: "checkmark.circle", title: "No longer waiting",
                    message: "This prompt is no longer waiting on you.")
            }
        }
    }
}

struct ApprovalCardBody: View {
    let model: ApprovalsModel
    let card: PermissionCardView

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                // The Mac's redacted text, drawn as it is.
                Text(card.preview)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.m)
                    .background(Palette.groupedBackground, in: RoundedRectangle(cornerRadius: Radius.m))
                if card.truncated {
                    Text("This text was cut short on your Mac.")
                        .font(LaneworkFont.caption).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(Space.m)
        }
        .safeAreaInset(edge: .bottom) { actions }
    }

    private var actions: some View {
        VStack(spacing: Space.s) {
            if let block = model.block(for: card) {
                Label(block.message, systemImage: block == .offline ? "wifi.slash" : "lock")
                    .font(LaneworkFont.secondary).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let failure = model.failures[card.id] {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(LaneworkFont.secondary).foregroundStyle(Tone.warning.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !card.managed, card.questions?.isEmpty != false {
                HStack(spacing: Space.s) {
                    Button(role: .destructive) {
                        Task { await model.answer(card, .deny) }
                    } label: {
                        Text("Deny").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        Task { await model.answer(card, .allowOnce) }
                    } label: {
                        Group {
                            if model.answering.contains(card.id) {
                                ProgressView()
                            } else {
                                Text("Allow once")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .disabled(!model.canAnswer(card))
            }
        }
        .padding(Space.m)
        .background(.bar)
    }
}
