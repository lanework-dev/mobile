import SwiftUI

/// A round avatar with the name's initials and, when something waits, a count badge.
public struct AvatarBadge: View {
    private let name: String
    private let count: Int
    private let size: CGFloat

    public init(name: String, count: Int = 0, size: CGFloat = 32) {
        self.name = name
        self.count = count
        self.size = size
    }

    /// Up to two initials: first letters of the first and last word. Empty names give "?".
    public static func initials(for name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard let first = words.first?.first else { return "?" }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }

    /// The badge text: the count, capped at "99+". Nil when nothing waits.
    public static func badgeText(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    /// "Approvals, N waiting" when N > 0; otherwise the plain name.
    public static func accessibilityLabel(name: String, count: Int) -> String {
        count > 0 ? "Approvals, \(count) waiting" : name
    }

    public var body: some View {
        Text(Self.initials(for: name))
            .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
            .foregroundStyle(Palette.secondaryText)
            .frame(width: size, height: size)
            .background(Palette.secondarySurface, in: Circle())
            .overlay(alignment: .topTrailing) {
                if let text = Self.badgeText(count: count) {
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
            .accessibilityLabel(Self.accessibilityLabel(name: name, count: count))
    }
}

#Preview("Avatar badge, light") {
    AvatarBadgePreview().preferredColorScheme(.light)
}

#Preview("Avatar badge, dark") {
    AvatarBadgePreview().preferredColorScheme(.dark)
}

private struct AvatarBadgePreview: View {
    var body: some View {
        HStack(spacing: Space.l) {
            AvatarBadge(name: "Phuong Phung")
            AvatarBadge(name: "Phuong Phung", count: 3)
            AvatarBadge(name: "lanework", count: 120)
        }
        .padding(Space.l)
    }
}
