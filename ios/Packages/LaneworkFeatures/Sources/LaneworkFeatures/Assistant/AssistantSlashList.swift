import LaneworkDesign
import SwiftUI

/// The suggestions that open above the Assistant's field when the draft starts with "/".
struct AssistantSlashList: View {
    let commands: [AssistantSlashCommand]
    let choose: (AssistantSlashCommand) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(commands) { command in
                Button {
                    choose(command)
                } label: {
                    HStack(alignment: .top, spacing: Space.s) {
                        Image(systemName: command.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: Hit.minimum / 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(command.title).font(LaneworkFont.body).foregroundStyle(.primary)
                            Text(command.detail)
                                .font(LaneworkFont.footnote)
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .frame(minHeight: Hit.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("assistant.slash.\(command.id)")
            }
        }
        .laneGlass(
            in: RoundedRectangle(cornerRadius: GlassTokens.composerRadius, style: .continuous),
            fallback: AnyShapeStyle(.thinMaterial))
    }
}

/// The handoff the Assistant wrote, kept above the new conversation until the reader closes it.
struct AssistantHandoffCard: View {
    let summary: String
    let dismiss: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Label("Handoff from the last conversation", systemImage: "doc.text")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                Spacer(minLength: 0)
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .frame(width: Hit.minimum, height: Hit.minimum)
            }
            Text(summary)
                .font(LaneworkFont.body)
                .lineLimit(expanded ? nil : 4)
                .onTapGesture { expanded.toggle() }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.xs)
        .background(Palette.secondarySurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("assistant.handoff")
    }
}
