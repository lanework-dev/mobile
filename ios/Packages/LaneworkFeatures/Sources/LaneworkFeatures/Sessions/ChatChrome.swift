import LaneworkDesign
import SwiftUI

/// The space under the last message. The list ends right above the composer; a soft fade covers
/// its last `fade` points, and `gap` more keeps the last bubble clear of it.
enum ChatInset {
    /// The soft fade at the list's bottom edge.
    static let fade: CGFloat = 10
    /// Beyond the composer, and the only space under the last bubble.
    static let bottom: CGFloat = 8
}

/// Puts a row's content on one side and caps it at `ChatMetrics.maxWidthFraction` of the row's
/// width, so a bubble is never wider than that, on any screen or Dynamic Type size. It takes the
/// whole row width itself, so the rows above and below line up.
struct ChatBubbleWidth: Layout {
    let side: HorizontalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        guard let width = proposal.width else { return subview.sizeThatFits(proposal) }
        let child = subview.sizeThatFits(.init(width: width * ChatMetrics.maxWidthFraction, height: nil))
        return CGSize(width: width, height: child.height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let cap = bounds.width * ChatMetrics.maxWidthFraction
        let child = subview.sizeThatFits(.init(width: cap, height: nil))
        let width = min(child.width, cap)
        let originX = side == .trailing ? bounds.maxX - width : bounds.minX
        subview.place(
            at: CGPoint(x: originX, y: bounds.minY), anchor: .topLeading,
            proposal: .init(width: width, height: child.height))
    }
}

extension View {
    /// Keeps a bubble to its share of the row, on the right for mine, on the left for the agent's.
    func chatBubbleWidth(_ side: HorizontalAlignment) -> some View {
        ChatBubbleWidth(side: side) { self }
    }
}

/// How the send button comes and goes: a short spring zoom, or a plain fade with Reduce Motion.
enum SendButtonMotion {
    static let scale: CGFloat = 0.5
    static let duration = 0.25

    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .scale(scale: scale).combined(with: .opacity)
    }

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: duration, bounce: 0.2)
    }
}

/// A row takes the list's width (inside the 16pt margins), leading aligned and clipped: whatever
/// a row asks for, it cannot push the left margin off the screen.
struct ChatRowWidth: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
    }
}
