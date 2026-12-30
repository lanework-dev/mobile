import SwiftUI

/// A rounded-square tile with a white glyph on a colour, the icon of a settings row.
public struct IconTile: View {
    private let systemImage: String
    private let tone: TileTone
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = SettingsMetrics.tileSide

    public init(_ systemImage: String, tone: TileTone) {
        self.systemImage = systemImage
        self.tone = tone
    }

    private var corner: CGFloat { side * SettingsMetrics.tileCornerRatio }

    public var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: side * SettingsMetrics.tileGlyphRatio, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: side, height: side)
            .background(tone.color, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A settings row: an icon tile, the title in the primary colour, an optional grey value or red
/// count and a chevron. Put it in a `NavigationLink` (which draws the chevron itself, so pass
/// `showsChevron: false`) or in a `Button`. Text is always `Color.primary`, never the accent: inside
/// a tinted `Button`, `.primary` as a style would resolve to the accent.
public struct SettingsRow: View {
    private let title: String
    private let systemImage: String
    private let tone: TileTone
    private let value: String?
    private let badge: Int
    private let showsChevron: Bool

    public init(
        _ title: String, systemImage: String, tone: TileTone, value: String? = nil, badge: Int = 0,
        showsChevron: Bool = true
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
        self.value = value
        self.badge = badge
        self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(spacing: Space.sm) {
            IconTile(systemImage, tone: tone)
            // The divider starts here, after the tile, however large the text is.
            Text(title).font(LaneworkFont.body).foregroundStyle(Color.primary)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: Space.s)
            if let value {
                Text(value).font(LaneworkFont.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            if badge > 0 {
                Text("\(badge)")
                    .font(LaneworkFont.badge)
                    .foregroundStyle(Palette.onStatus)
                    .padding(.horizontal, Space.s)
                    .background(Tone.critical.color, in: Capsule())
            }
            if showsChevron { SettingsChevron() }
        }
        .frame(minHeight: max(SettingsMetrics.rowHeight, Hit.minimum))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(badge > 0 ? "\(badge) waiting" : (value ?? ""))
    }
}

/// The chevron at the end of a row that opens something.
public struct SettingsChevron: View {
    public init() {}

    public var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Palette.secondaryText.opacity(0.6))
            .accessibilityHidden(true)
    }
}

extension View {
    /// The compact Settings list: 48pt rows, tight card spacing and a small gap under the bar.
    public func compactSettingsList() -> some View {
        environment(\.defaultMinListRowHeight, SettingsMetrics.rowHeight)
            .listSectionSpacing(SettingsMetrics.sectionSpacing)
            .contentMargins(.top, SettingsMetrics.topMargin, for: .scrollContent)
    }

    /// The row insets of a compact Settings card: 16pt at the sides, the height from the row itself.
    public func compactSettingsRows() -> some View {
        listRowInsets(
            EdgeInsets(
                top: 0, leading: SettingsMetrics.rowInset, bottom: 0, trailing: SettingsMetrics.rowInset))
    }
}

#Preview("Settings rows, light") {
    SettingsRowsPreview().preferredColorScheme(.light)
}

#Preview("Settings rows, dark") {
    SettingsRowsPreview().preferredColorScheme(.dark)
}

private struct SettingsRowsPreview: View {
    var body: some View {
        List {
            Section {
                Button {
                } label: {
                    SettingsRow("Sessions", systemImage: "terminal", tone: .blue)
                }
                Button {
                } label: {
                    SettingsRow("Approvals", systemImage: "checkmark.shield", tone: .orange, badge: 2)
                }
            }
            .compactSettingsRows()
            Section {
                SettingsRow("Connection", systemImage: "wifi", tone: .green, value: "Connected")
                SettingsRow("Security", systemImage: "lock.fill", tone: .gray, value: "On")
                SettingsRow("Unpair", systemImage: "link.badge.plus", tone: .red)
            }
            .compactSettingsRows()
        }
        .compactSettingsList()
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Palette.page)
    }
}
