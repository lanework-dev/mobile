import SwiftUI

/// Spacing scale in points. Use these instead of literals in views.
public enum Space {
    /// A hairline gap between two lines of one text block.
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    /// Between `s` and `m`: the gap inside a compact row.
    public static let sm: CGFloat = 12  // swiftlint:disable:this identifier_name
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 48
}

/// Corner radius scale in points.
public enum Radius {
    public static let s: CGFloat = 6
    public static let m: CGFloat = 10
    public static let l: CGFloat = 14
    public static let xl: CGFloat = 20
    /// Floating cards, such as the approval card above the composer.
    public static let card: CGFloat = 22
}

/// The compact look of Settings pages (Telegram-like): one place for the numbers.
public enum SettingsMetrics {
    /// A row's minimum height. Above `Hit.minimum`, so a row stays easy to hit.
    public static let rowHeight: CGFloat = 48
    /// The icon tile at the default Dynamic Type setting.
    public static let tileSide: CGFloat = 30
    /// The tile corner as a share of its side (about 8pt at 30pt).
    public static let tileCornerRatio: CGFloat = 0.27
    /// The glyph inside the tile as a share of its side.
    public static let tileGlyphRatio: CGFloat = 0.55
    /// The leading and trailing inset of a row inside its card.
    public static let rowInset: CGFloat = Space.m
    /// The gap between two cards.
    public static let sectionSpacing: CGFloat = 20
    /// The gap between the navigation bar and the first card.
    public static let topMargin: CGFloat = Space.sm
    /// The Mac card's row height and its icon circle.
    public static let profileHeight: CGFloat = 68
    public static let profileIcon: CGFloat = 44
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
    public static let largeTitle = Font.largeTitle
    public static let headline = Font.headline
    public static let subheadline = Font.subheadline
    public static let footnote = Font.footnote
    public static let caption2 = Font.caption2
    public static let captionEmphasis = Font.caption2.weight(.bold)
    public static let subheadlineEmphasis = Font.subheadline.weight(.semibold)
    /// Commands and paths in an approval.
    public static let codeFootnote = Font.footnote.monospaced()
    /// Monospaced digits for counts, so a changing number does not shift the layout.
    public static let count = Font.caption.weight(.semibold).monospacedDigit()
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

/// The fill behind the glyph of a settings row's icon tile. System colours, so light, dark and
/// increased contrast keep working; the glyph on top is always white.
public enum TileTone: Sendable, Equatable, CaseIterable {
    case blue, green, orange, red, purple, indigo, teal, gray

    public var color: Color {
        switch self {
        case .blue: Color(uiColor: .systemBlue)
        case .green: Color(uiColor: .systemGreen)
        case .orange: Color(uiColor: .systemOrange)
        case .red: Color(uiColor: .systemRed)
        case .purple: Color(uiColor: .systemPurple)
        case .indigo: Color(uiColor: .systemIndigo)
        case .teal: Color(uiColor: .systemTeal)
        case .gray: Color(uiColor: .systemGray)
        }
    }
}

/// Colour roles for surfaces and text.
public enum Palette {
    public static let secondaryText = Color.secondary
    public static let background = Color(uiColor: .systemBackground)
    /// The page behind grouped lists: the system's grouped grey. Navigation bars on such pages use
    /// it too, so the bar and the page are one colour.
    ///
    /// Always the base-level grey: in a sheet the system hands UIKit bars the elevated level, which
    /// would resolve this colour to a different tone than the page and the sheet background.
    public static let page = Color(
        uiColor: UIColor { traits in
            UIColor.systemGroupedBackground.resolvedColor(
                with: traits.modifyingTraits { $0.userInterfaceLevel = .base })
        })
    public static let groupedBackground = Color(uiColor: .secondarySystemGroupedBackground)
    /// A raised surface for strips and cards. Adapts to light, dark and increased contrast.
    public static let secondarySurface = Color(uiColor: .secondarySystemBackground)
    /// A hairline divider that follows the system separator colour.
    public static let separator = Color(uiColor: .separator)
    /// Semantic status colours. System colours adapt to light, dark and increased contrast.
    public static let success = Tone.success.color
    public static let warning = Tone.warning.color
    public static let critical = Tone.critical.color
    /// The text on a solid status fill.
    public static let onStatus = Color.white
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
