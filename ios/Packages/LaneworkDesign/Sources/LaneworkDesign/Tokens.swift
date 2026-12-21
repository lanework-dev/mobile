import SwiftUI

/// Spacing scale in points. Use these instead of literals in views.
public enum Space {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 32
}

/// Corner radius scale in points.
public enum Radius {
    public static let s: CGFloat = 6
    public static let m: CGFloat = 10
    public static let l: CGFloat = 14
}

/// Type roles. They map to Dynamic Type text styles so sizes follow settings.
public enum LaneworkFont {
    public static let title = Font.headline
    public static let body = Font.body
    public static let secondary = Font.subheadline
    public static let caption = Font.caption
    /// The conversation's text size in points at the default Dynamic Type setting. Views scale it
    /// with `@ScaledMetric(relativeTo: .body)`.
    public static let chatSize: CGFloat = 18
    public static let badge = Font.caption.weight(.medium)
}

/// The meaning of a colour. Each tone resolves to a system colour, so light,
/// dark and contrast settings keep working without extra code.
public enum Tone: Sendable, Equatable, CaseIterable {
    case neutral
    case info
    case success
    case warning
    case critical

    public var color: Color {
        switch self {
        case .neutral: .secondary
        case .info: .blue
        case .success: .green
        case .warning: .orange
        case .critical: .red
        }
    }
}

/// Colour roles for surfaces and text.
public enum Palette {
    public static let secondaryText = Color.secondary
    public static let background = Color(uiColor: .systemBackground)
    public static let groupedBackground = Color(uiColor: .secondarySystemGroupedBackground)
    /// The chat canvas: a calm off-white in light, near-black in dark.
    public static let canvas = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.055, green: 0.055, blue: 0.063, alpha: 1)
                : UIColor(red: 0.980, green: 0.977, blue: 0.968, alpha: 1)
        })
    /// The user's message bubble: iMessage blue, with white text. System blue adapts to dark mode
    /// and increased contrast; it does not follow the app's accent colour on purpose.
    public static let userBubble = Color(uiColor: .systemBlue)
    /// The text on `userBubble`.
    public static let onUserBubble = Color.white
    /// The agent's bubble: a softer, lighter grey than the user's pill, so the two read apart.
    public static let agentBubble = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.125, green: 0.125, blue: 0.137, alpha: 1)
                : UIColor(red: 0.940, green: 0.938, blue: 0.930, alpha: 1)
        })
    /// The hairline around frosted controls.
    public static let glassStroke = Color.primary.opacity(0.08)
}
