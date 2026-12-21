import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// System-style modal sheet (passkey / Sign in with Apple aesthetic) for answering a pending
/// permission or `AskUserQuestion` card. Driven by `.sheet(item:)` from the Approvals list or
/// chat composer toast.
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
        VStack(spacing: 0) {
            headerBar
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let questions = currentCard.questions, !questions.isEmpty {
                        ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                            QuestionSheetGroup(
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
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(28)
        .onChange(of: isWaiting) { _, waiting in
            if !waiting { dismiss() }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: Space.s) {
            Text(currentCard.isQuestion ? "Question" : currentCard.tool)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.quaternary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Space.m)
        .padding(.bottom, Space.s)
    }

    private var bottomActions: some View {
        VStack(spacing: Space.s) {
            if let block = model.block(for: currentCard) {
                Label(block.message, systemImage: block == .offline ? "wifi.slash" : "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let failure = model.failures[currentCard.id] {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Tone.warning.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                Group {
                    if model.answering.contains(currentCard.id) {
                        ProgressView()
                    } else {
                        Text("Continue")
                    }
                }
                .frame(maxWidth: .infinity)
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
                    "Part of this request is hidden, so you can only deny it here. Review it on your Mac.",
                    systemImage: "eye.slash"
                )
                .font(.footnote)
                .foregroundStyle(Tone.warning.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await model.answer(currentCard, .allowOnce) }
            } label: {
                Group {
                    if model.answering.contains(currentCard.id) {
                        ProgressView()
                    } else if model.allowOnceAsksFaceID {
                        // This tap shows a Face ID check before the answer is signed.
                        Label("Allow once", systemImage: "faceid")
                    } else {
                        Text("Allow once")
                    }
                }
                .frame(maxWidth: .infinity)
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

private struct QuestionSheetGroup: View {
    let question: QuestionView
    let entry: QuestionDraft.Entry
    let onToggleOption: (String) -> Void
    let onChangeCustomText: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if !question.header.isEmpty {
                    Text(question.header)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(question.question)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }

            VStack(spacing: 0) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                    let selected = entry.selectedOptions.contains(option.label)
                    Button {
                        onToggleOption(option.label)
                    } label: {
                        HStack(spacing: Space.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                if !option.description.isEmpty {
                                    Text(option.description)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: Space.s)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(
                                    selected ? Color.accentColor : Color(uiColor: .tertiaryLabel)
                                )
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])

                    Divider().padding(.leading, Space.m)
                }

                HStack(spacing: Space.s) {
                    TextField(
                        "Something else...",
                        text: Binding(
                            get: { entry.customText },
                            set: { onChangeCustomText($0) }
                        )
                    )
                    .font(.body)
                    .foregroundStyle(.primary)
                    if entry.usesCustomText {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.vertical, 12)
            }
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
    }
}

private struct PermissionSheetContent: View {
    let card: PermissionCardView

    private var shown: PreviewSanitizer.Result { PreviewSanitizer.sanitize(card.preview) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Approve this tool call on your Mac.")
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
                Text("This text was cut short on your Mac. Allow once is off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
