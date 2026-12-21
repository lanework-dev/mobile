import SwiftUI

/// A small label with a tinted background, for states such as running or failed.
public struct StatusBadge: View {
    private let title: String
    private let systemImage: String?
    private let tone: Tone

    public init(_ title: String, systemImage: String? = nil, tone: Tone = .neutral) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: Space.xs) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            }
            Text(title)
        }
        .font(LaneworkFont.badge)
        .foregroundStyle(tone.color)
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs)
        .background(tone.color.opacity(0.12), in: Capsule())
    }
}

#Preview("Status badge, light") {
    StatusBadgePreview().preferredColorScheme(.light)
}

#Preview("Status badge, dark") {
    StatusBadgePreview().preferredColorScheme(.dark)
}

private struct StatusBadgePreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            StatusBadge("Idle")
            StatusBadge("Running", systemImage: "play.fill", tone: .info)
            StatusBadge("Done", systemImage: "checkmark", tone: .success)
            StatusBadge("Needs approval", systemImage: "hand.raised", tone: .warning)
            StatusBadge("Failed", systemImage: "xmark", tone: .critical)
        }
        .padding(Space.m)
    }
}
