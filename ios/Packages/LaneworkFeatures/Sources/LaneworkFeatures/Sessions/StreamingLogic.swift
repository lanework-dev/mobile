import CoreGraphics
import Foundation

/// How fast streamed text is shown. Text arrives in bursts; showing a burst at once looks jumpy.
/// Each frame reveals a share of what is still hidden, so a long backlog catches up quickly and a
/// trickle shows a character at a time. Pure.
enum StreamPacer {
    /// Characters shown after `elapsed` seconds, given `shown` now and `target` available.
    static func next(shown: Int, target: Int, elapsed: TimeInterval) -> Int {
        guard shown < target else { return target }
        let backlog = target - shown
        let step = max(1, Int((Double(backlog) * min(1, max(0, elapsed) * 6)).rounded(.up)))
        return min(target, shown + step)
    }
}

/// When the list follows new content and when it offers a way back down. Pure.
enum StickToBottom {
    /// Within this far of the newest message, new content pulls the list down.
    static let followDistance: CGFloat = 120
    /// Farther than this from the newest message, the "go to bottom" button shows.
    static let jumpDistance: CGFloat = 240

    static func distance(contentHeight: CGFloat, visibleMaxY: CGFloat) -> CGFloat {
        max(0, contentHeight - visibleMaxY)
    }

    static func follows(contentHeight: CGFloat, visibleMaxY: CGFloat) -> Bool {
        distance(contentHeight: contentHeight, visibleMaxY: visibleMaxY) < followDistance
    }

    static func showsJump(contentHeight: CGFloat, visibleMaxY: CGFloat) -> Bool {
        distance(contentHeight: contentHeight, visibleMaxY: visibleMaxY) > jumpDistance
    }
}

/// The text of the turn that is streaming, kept apart from the transcript state so a token does
/// not redraw the whole transcript: only the one bubble that shows it reads this.
@MainActor
final class StreamBuffer {
    private(set) var turnID: String?
    private(set) var text = ""

    func update(turnID: String, text: String) {
        self.turnID = turnID
        self.text = text
    }

    func reset() {
        turnID = nil
        text = ""
    }
}
