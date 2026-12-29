import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// System-style modal sheet (passkey aesthetic) for answering a pending permission or
/// `AskUserQuestion` card. The app's one sheet: `AppShell` presents it from `ShellModel`.
struct ApprovalSheetView: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    @Environment(\.dismiss) private var dismiss
    @State private var draft = QuestionDraft()

    private var liveCard: PermissionCardView? {
        model.cards.first(where: { $0.id == card.id })
    }

    private var currentCard: PermissionCardView {
        liveCard ?? card
    }

    private var isWaiting: Bool {
        liveCard != nil
    }

    var body: some View {
        NavigationStack {
            sheetBody
                // The accessible title is the short name; the bar shows it with the mark.
                .navigationTitle(
                    currentCard.isQuestion ? "Question" : LaneworkToolName.display(currentCard.tool)
                )
                .navigationBarTitleDisplayMode(.inline)
                .pageChrome()
                .toolbar {
                    if !currentCard.isQuestion, LaneworkToolName.short(currentCard.tool) != nil {
                        ToolbarItem(placement: .principal) {
                            ToolNameLabel(currentCard.tool, font: LaneworkFont.headline, style: .headline)
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: isWaiting) { _, waiting in
            if !waiting { dismiss() }
        }
    }

    private var sheetBody: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let questions = currentCard.questions, !questions.isEmpty {
                        ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                            QuestionGroup(
                                question: question,
                                entry: draft.entry(at: index),
                                onToggleOption: { label in
                                    draft.toggleOption(
                                        label, at: index, multiSelect: question.multiSelect)
                                },
                                onChangeCustomText: { text in
                                    draft.setCustomText(
                                        text, at: index, multiSelect: question.multiSelect)
                                }
                            )
                        }
                    } else {
                        PermissionSheetContent(card: currentCard)
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.top, Space.s)
                .padding(.bottom, Space.m)
            }
            .scrollDismissesKeyboard(.interactively)

            bottomActions
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var bottomActions: some View {
        VStack(spacing: Space.s) {
            ApprovalStatusLines(model: model, card: currentCard, offlineOnly: false)
            if !currentCard.managed {
                // Only after a Face ID check was really shown for this card, never as a promise.
                if model.confirmedWithFaceID.contains(currentCard.id) {
                    Label("Confirmed with Face ID", systemImage: "faceid")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let questions = currentCard.questions, !questions.isEmpty {
                    questionButtons(questions: questions)
                } else {
                    permissionButtons
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Space.s)
        .padding(.bottom, Space.m)
        .background(.bar)
    }

    private func questionButtons(questions: [QuestionView]) -> some View {
        let answers = draft.answers(for: questions)
        return VStack(spacing: Space.s) {
            Button {
                guard let answers else { return }
                Task { await model.answer(currentCard, answers: answers) }
            } label: {
                AnswerLabel(answering: model.answering.contains(currentCard.id)) {
                    Text("Continue")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canAnswer(currentCard) || answers == nil)

            Button {
                Task { await model.skip(currentCard) }
            } label: {
                Text("Skip").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(!model.canAnswer(currentCard))
        }
    }

    private var permissionButtons: some View {
        VStack(spacing: Space.s) {
            if ApprovalGate.allowOnceBlocked(currentCard) {
                Label(
                    "Part of this request is hidden. You can only deny it here.",
                    systemImage: "eye.slash"
                )
                .font(.footnote)
                .foregroundStyle(Tone.warning.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await model.answer(currentCard, .allowOnce) }
            } label: {
                AnswerLabel(answering: model.answering.contains(currentCard.id)) {
                    if model.allowOnceAsksFaceID {
                        // This tap shows a Face ID check before the answer is signed.
                        Label("Allow once", systemImage: "faceid")
                    } else {
                        Text("Allow once")
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canAnswer(currentCard) || ApprovalGate.allowOnceBlocked(currentCard))
            .accessibilityHint(
                ApprovalGate.allowOnceBlocked(currentCard)
                    ? "Unavailable: the text is cut short"
                    : (model.allowOnceAsksFaceID ? "Asks for Face ID" : ""))

            Button(role: .destructive) {
                Task { await model.answer(currentCard, .deny) }
            } label: {
                Text("Deny").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(!model.canAnswer(currentCard))
        }
    }
}

private struct PermissionSheetContent: View {
    let card: PermissionCardView

    private var shown: PreviewSanitizer.Result { PreviewSanitizer.sanitize(card.preview) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Your Mac wants to run this.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text(shown.text)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.m)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )

            if shown.altered {
                Text("Hidden or look-alike characters are shown as ⟨U+XXXX⟩.")
                    .font(.caption)
                    .foregroundStyle(Tone.warning.color)
            }
            if card.truncated {
                Text("Cut short, so Allow once is off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
