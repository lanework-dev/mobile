import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// A permission prompt or question of this conversation as a card that floats just above the
/// composer. The answer, Face ID and the rules are the approvals model's own: this only draws them.
/// Conductor-managed prompts keep the tap-to-open row instead.
struct ApprovalToast: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    var open: (() -> Void)?

    var body: some View {
        Group {
            if let questions = card.questions, !questions.isEmpty {
                QuestionToastBody(model: model, card: card, questions: questions, open: open)
            } else {
                PermissionToastBody(model: model, card: card, open: open)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .laneworkGlass(in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// The first line of what the Mac sent, for the card; the whole text is in the sheet.
    nonisolated static func summary(_ preview: String) -> String {
        PreviewSanitizer.text(preview).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }
}

private struct PermissionToastBody: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    let open: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "hand.raised").foregroundStyle(Tone.warning.color)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.xs) {
                        Text("Needs you:")
                            .font(LaneworkFont.subheadlineEmphasis)
                            .lineLimit(1)
                        ToolNameLabel(
                            card.tool, font: LaneworkFont.subheadlineEmphasis, style: .subheadline)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityElement(children: .combine)
                    Text(ApprovalToast.summary(card.preview))
                        .font(LaneworkFont.codeFootnote)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(2)
                    if card.truncated {
                        Label("Cut short. Review before allowing.", systemImage: "exclamationmark.triangle")
                            .font(LaneworkFont.caption)
                            .foregroundStyle(.primary)
                            .labelStyle(WarningLabelStyle())
                    }
                }
            }
            ApprovalStatusLines(model: model, card: card, offlineOnly: true)
            HStack(spacing: Space.s) {
                Button(role: .destructive) {
                    Task { await model.answer(card, .deny) }
                } label: {
                    Text("Deny").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canAnswer(card))

                // Review opens the sheet, where Allow once asks for Face ID. Without a sheet to open
                // (no owner), the toast would answer itself, which a cut-short preview never allows.
                Button {
                    if let open {
                        open()
                    } else {
                        Task { await model.answer(card, .allowOnce) }
                    }
                } label: {
                    AnswerLabel(answering: model.answering.contains(card.id)) {
                        Text(open == nil ? "Allow once" : "Review")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    open == nil && (!model.canAnswer(card) || ApprovalGate.allowOnceBlocked(card)))
            }
            .controlSize(.large)
            .answerSettleGate(for: card)
        }
    }
}

private struct QuestionToastBody: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    let questions: [QuestionView]
    let open: (() -> Void)?

    private var summaryText: String {
        let preview = ApprovalToast.summary(card.preview)
        if !preview.isEmpty { return preview }
        return questions.first?.question ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "questionmark.circle").foregroundStyle(Tone.warning.color)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Needs you: Question")
                        .font(LaneworkFont.subheadlineEmphasis)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !summaryText.isEmpty {
                        Text(summaryText)
                            .font(LaneworkFont.footnote)
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(2)
                    }
                }
            }
            ApprovalStatusLines(model: model, card: card, offlineOnly: true)
            HStack(spacing: Space.s) {
                Button {
                    Task { await model.skip(card) }
                } label: {
                    Text("Skip").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canAnswer(card))

                Button {
                    open?()
                } label: {
                    Text("Answer").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(open == nil)
            }
            .controlSize(.large)
            .answerSettleGate(for: card)
        }
    }
}

/// The warning icon in the warning tone, the words in the primary colour: orange text is too
/// faint on the glass.
struct WarningLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            configuration.icon.foregroundStyle(Tone.warning.color)
            configuration.title
        }
    }
}

/// "Answered" or "Answered on your Mac": the prompt left. It goes by itself after a few seconds.
struct AnsweredToast: View {
    let model: ApprovalsModel

    var body: some View {
        if let notice = model.notice {
            Label(notice.message, systemImage: "checkmark.circle")
                .font(LaneworkFont.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .laneworkGlass(in: Capsule())
                .task(id: notice) {
                    Announcements.post(notice.message)
                    try? await Task.sleep(for: .seconds(3))
                    model.dismissNotice()
                }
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
            TypingBubble().chatBubbleWidth(.leading)
        }
        .padding()
        .background(Palette.canvas)
    }

    #Preview("Approval card, light") { toastPreview().preferredColorScheme(.light) }
    #Preview("Approval card, dark") { toastPreview().preferredColorScheme(.dark) }
#endif
