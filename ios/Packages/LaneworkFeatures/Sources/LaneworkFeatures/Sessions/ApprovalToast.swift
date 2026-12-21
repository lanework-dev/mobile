import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// A permission prompt of this conversation as a card that floats just above the composer, with
/// Allow once and Deny in it. The answer, Face ID and the rules are the approvals model's own: this
/// only draws them. Questions and conductor-managed prompts keep the tap-to-open row instead.
struct ApprovalToast: View {
    let model: ApprovalsModel
    let card: PermissionCardView

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "hand.raised").foregroundStyle(Tone.warning.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Needs you: \(card.tool)").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(ApprovalToast.summary(card.preview))
                        .font(.footnote.monospaced())
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(2)
                }
            }
            if let block = model.block(for: card), block == .offline {
                Label(block.message, systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            if let failure = model.failures[card.id] {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(Tone.warning.color)
            }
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
                        if model.answering.contains(card.id) { ProgressView() } else { Text("Allow once") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.regular)
            .disabled(!model.canAnswer(card))
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .laneworkGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// The first line of what the Mac sent, for the card; the whole text is in the detail screen.
    nonisolated static func summary(_ preview: String) -> String {
        preview.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }
}

/// "Answered on your Mac": the prompt left on its own. It goes by itself after a few seconds.
struct AnsweredToast: View {
    let model: ApprovalsModel

    var body: some View {
        Label(ApprovalNotice.answeredOnMac.message, systemImage: "checkmark.circle")
            .font(.subheadline)
            .foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .laneworkGlass(in: Capsule())
            .task {
                try? await Task.sleep(for: .seconds(3))
                model.dismissNotice()
            }
    }
}

#if DEBUG
    import LaneworkTransport

    private struct ToastBackend: ApprovalsBackend {
        func states() async -> AsyncStream<ConnectionState> { AsyncStream { _ in } }
        func approvalEvents() async -> AsyncStream<ApprovalEvent> { AsyncStream { _ in } }
        func pendingApprovals() async throws -> [PermissionCardView] { [] }
        func answer(_ params: PermissionAnswerRequest) async throws {}
    }

    @MainActor
    private func toastPreview() -> some View {
        let json = """
            {"requestId":"r1","project":"p1","conversation":"c1","tool":"Bash",\
            "preview":"swift test --filter SampleTests\\nin /Users/me/sample","truncated":false,\
            "askedAt":"2026-12-17T10:00:00.000Z","managed":false}
            """
        // swiftlint:disable:next force_try
        let card = try! JSONDecoder().decode(PermissionCardView.self, from: Data(json.utf8))
        let model = ApprovalsModel(backend: ToastBackend())
        model.connectionChanged(.connected(Endpoint(host: "mac.test", port: 38842)))
        return VStack(spacing: Space.m) {
            Spacer()
            ApprovalToast(model: model, card: card)
            TypingBubble().padding(.trailing, 120)
        }
        .padding()
        .background(Palette.canvas)
    }

    #Preview("Approval card, light") { toastPreview().preferredColorScheme(.light) }
    #Preview("Approval card, dark") { toastPreview().preferredColorScheme(.dark) }
#endif
