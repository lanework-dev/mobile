import SwiftUI

/// A tool's name as the phone draws it: Lanework's own with its mark and a short name
/// (`SessionStart`), any other tool as it is. The mark is 1em, slightly rounded, and follows Dynamic
/// Type with the text; VoiceOver skips it and reads the name.
public struct ToolNameLabel: View {
    private let tool: String
    private let fallback: String?
    private let font: Font
    @ScaledMetric private var mark: CGFloat

    /// `style` scales the mark with the text; pass the style `font` stands for.
    public init(
        _ tool: String, fallback: String? = nil, font: Font = LaneworkFont.body,
        style: Font.TextStyle = .body
    ) {
        self.tool = tool
        self.fallback = fallback
        self.font = font
        _mark = ScaledMetric(wrappedValue: Self.basePoints(style), relativeTo: style)
    }

    /// The text style's size at the default Dynamic Type setting.
    static func basePoints(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .caption2: 11
        case .caption: 12
        case .footnote: 13
        case .subheadline: 15
        case .callout: 16
        case .title3: 20
        default: 17
        }
    }

    public var body: some View {
        if let short = LaneworkToolName.short(tool) {
            HStack(spacing: mark * 0.3) {
                Image("lanework-logo", bundle: .module)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: mark, height: mark)
                    .clipShape(RoundedRectangle(cornerRadius: mark * 0.2, style: .continuous))
                    .accessibilityHidden(true)
                Text(short).font(font).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(fallback ?? tool).font(font).lineLimit(1)
        }
    }
}

#Preview("Tool names, light") {
    ToolNameLabelPreview().preferredColorScheme(.light)
}

#Preview("Tool names, dark") {
    ToolNameLabelPreview().preferredColorScheme(.dark)
}

private struct ToolNameLabelPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ToolNameLabel("mcp__lanework_control__browser_act")
            ToolNameLabel("mcp__lanework_control__sessions_start")
            ToolNameLabel("mcp__lanework-kit__find_files", font: LaneworkFont.footnote, style: .footnote)
            ToolNameLabel("mcp__github__create_issue")
            ToolNameLabel("Bash")
        }
        .padding()
    }
}
