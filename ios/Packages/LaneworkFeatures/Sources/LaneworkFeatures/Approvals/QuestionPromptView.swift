import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// One `Section` in a grouped `Form` for a single `QuestionView`: header, options with
/// descriptions as native checkmark rows, and a native `TextField` row for "Something else...".
struct QuestionSection: View {
    let question: QuestionView
    let entry: QuestionDraft.Entry
    let onToggleOption: (String) -> Void
    let onChangeCustomText: (String) -> Void

    var body: some View {
        Section {
            ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                let selected = entry.selectedOptions.contains(option.label)
                Button {
                    onToggleOption(option.label)
                } label: {
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label)
                                .foregroundStyle(.primary)
                            if !option.description.isEmpty {
                                Text(option.description)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

            HStack(spacing: Space.s) {
                TextField(
                    "Something else...",
                    text: Binding(
                        get: { entry.customText },
                        set: { onChangeCustomText($0) }
                    )
                )
                if entry.usesCustomText {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if !question.header.isEmpty {
                    Text(question.header)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(question.question)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .textCase(nil)
            .padding(.bottom, Space.xs)
        }
    }
}

/// Skip and Continue buttons for a question card, plus offline / failure messages.
struct QuestionActionsBar: View {
    let model: ApprovalsModel
    let card: PermissionCardView
    let questions: [QuestionView]
    let draft: QuestionDraft

    private var answers: [String: String]? {
        draft.answers(for: questions)
    }

    var body: some View {
        VStack(spacing: Space.s) {
            if let block = model.block(for: card) {
                Label(block.message, systemImage: block == .offline ? "wifi.slash" : "lock")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let failure = model.failures[card.id] {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Tone.warning.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !card.managed {
                HStack(spacing: Space.s) {
                    Button {
                        Task { await model.skip(card) }
                    } label: {
                        Text("Skip").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.canAnswer(card))

                    Button {
                        guard let answers else { return }
                        Task { await model.answer(card, answers: answers) }
                    } label: {
                        Group {
                            if model.answering.contains(card.id) {
                                ProgressView()
                            } else {
                                Text("Continue")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canAnswer(card) || answers == nil)
                }
                .controlSize(.large)
            }
        }
    }
}
