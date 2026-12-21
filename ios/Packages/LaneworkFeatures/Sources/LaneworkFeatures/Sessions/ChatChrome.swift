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

/// Gaps between bubbles and the room inside them, as in Messages.
enum ChatSpacing {
    static let sameSender: CGFloat = 3
    static let newSender: CGFloat = 11
    static let bubbleH: CGFloat = 18
    static let bubbleV: CGFloat = 13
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
