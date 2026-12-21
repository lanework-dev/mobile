import SwiftUI

/// One set of type and space numbers for every chat bubble, after Messages. Mine and the agent's
/// share all of them; only the colour differs. Sizes follow Dynamic Type: views scale
/// `bodyPointSize` with `@ScaledMetric(relativeTo: .body)`, or use `bodyFont`.
public enum ChatMetrics {
    // MARK: Type

    /// Text in a bubble. The `.body` text style, so it follows Dynamic Type.
    public static let bodyFont = Font.body
    /// `bodyFont` in points at the default Dynamic Type setting, for text that needs a number (markdown).
    public static let bodyPointSize: CGFloat = 17
    /// Notes, status lines and the typing row under or between bubbles.
    public static let secondaryFont = Font.subheadline
    /// Group time stamps and fine print.
    public static let captionFont = Font.caption
    /// Code in a bubble, one point under the body (`.callout` is 16pt), monospaced, scales with Dynamic Type.
    public static let codeFont = Font.callout.monospaced()
    /// Code size as a share of the body size (markdown sizes are relative).
    public static let codeSizeRatio: CGFloat = (bodyPointSize - 1) / bodyPointSize
    /// Extra space between two lines of one text block. Zero keeps the system's own leading (about
    /// 1.2x the font size), which is what Messages uses: no extra line-height is added.
    public static let lineSpacing: CGFloat = 0

    // MARK: Bubble

    /// Room inside a bubble, the same for a one-line and a many-line message.
    public static let bubblePaddingH: CGFloat = 12
    public static let bubblePaddingV: CGFloat = 8
    /// One corner radius for every bubble, whatever its height.
    public static let cornerRadius: CGFloat = 18
    /// A bubble takes at most this share of the row's width.
    public static let maxWidthFraction: CGFloat = 0.78

    // MARK: Between bubbles

    /// Two messages in a row from the same sender.
    public static let intraGroupSpacing: CGFloat = 2
    /// The sender changes, or a new group starts.
    public static let interGroupSpacing: CGFloat = 12

    // MARK: Markdown inside a bubble

    /// Between two blocks: paragraph to paragraph, to a list, a code block or a quote.
    public static let blockSpacing: CGFloat = 8
    /// Between two items of a list.
    public static let listItemSpacing: CGFloat = 4
    /// Under a heading, tighter than above it.
    public static let headingSpacingBelow: CGFloat = 4
    /// Room inside a code block.
    public static let codeBlockPadding: CGFloat = 8
}
