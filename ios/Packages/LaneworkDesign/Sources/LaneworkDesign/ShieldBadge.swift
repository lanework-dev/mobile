import SwiftUI

/// The approvals shield: a shield with a check and, when something waits, a count badge.
/// It is only the glyph and the badge; the caller gives it its round background and size.
public struct ShieldBadge: View {
    private let count: Int

    public init(count: Int = 0) { self.count = count }

    /// "Approvals, N waiting" when N > 0; otherwise "Approvals".
    public static func accessibilityLabel(count: Int) -> String {
        count > 0 ? "Approvals, \(count) waiting" : "Approvals"
    }

    public var body: some View {
        Image(systemName: "checkmark.shield")
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: Hit.minimum, height: Hit.minimum)
            .overlay(alignment: .topTrailing) {
                if let text = AvatarBadge.badgeText(count: count) {
                    Text(text)
                        .font(LaneworkFont.count)
                        .foregroundStyle(Palette.onStatus)
                        .padding(.horizontal, Space.xs + 1)
                        .frame(minWidth: Space.m)
                        .background(Palette.critical, in: Capsule())
                        .offset(x: Space.xs, y: -Space.xs)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.accessibilityLabel(count: count))
    }
}
