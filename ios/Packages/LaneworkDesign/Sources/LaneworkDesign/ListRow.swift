import SwiftUI

/// A list row: optional leading icon, title, optional subtitle and a trailing
/// accessory such as a status badge.
public struct ListRow<Trailing: View>: View {
    private let title: String
    private let subtitle: String?
    private let systemImage: String?
    private let trailing: Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Space.m) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(LaneworkFont.title)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: Space.l)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(LaneworkFont.body).lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(LaneworkFont.secondary)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Space.s)
            trailing
        }
        .padding(.vertical, Space.xs)
        .frame(minHeight: Hit.minimum)
        .accessibilityElement(children: .combine)
    }
}

extension ListRow where Trailing == EmptyView {
    public init(_ title: String, subtitle: String? = nil, systemImage: String? = nil) {
        self.init(title, subtitle: subtitle, systemImage: systemImage) { EmptyView() }
    }
}

#Preview("List row, light") {
    ListRowPreview().preferredColorScheme(.light)
}

#Preview("List row, dark") {
    ListRowPreview().preferredColorScheme(.dark)
}

private struct ListRowPreview: View {
    var body: some View {
        List {
            ListRow("Fix pairing link parsing", subtitle: "lanework/mobile", systemImage: "terminal") {
                StatusBadge("Running", systemImage: "play.fill", tone: .info)
            }
            ListRow("Review the protocol docs", subtitle: "Waiting for approval", systemImage: "doc.text") {
                StatusBadge("Needs approval", tone: .warning)
            }
            ListRow("Settings")
        }
    }
}
