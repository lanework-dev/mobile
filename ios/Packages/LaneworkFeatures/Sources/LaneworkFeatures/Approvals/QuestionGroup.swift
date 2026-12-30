import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// One question with its options and a "Something else..." row, as the approval sheet draws it.
struct QuestionGroup: View {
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
