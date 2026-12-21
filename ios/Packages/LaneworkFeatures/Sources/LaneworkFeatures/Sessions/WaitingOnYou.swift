import LaneworkProtocol

/// Whether a session waits on the user, as the list and the transcript both say it. A waiting
/// session has a running engine, so "running" alone must never read as "Working".
enum WaitingOnYou {
    /// With the live approvals (`live`), they decide. Without them, the snapshot's cards do, and
    /// until anything is known the list's status is the hint.
    static func isWaiting(
        hint: SessionStatus, snapshot: [PermissionCardView], live: [PermissionCardView]?,
        conversation: String
    ) -> Bool {
        if let live { return live.contains { $0.conversation == conversation } }
        return !snapshot.isEmpty || hint == .waiting
    }

    /// The prompt that can be answered in place: a plain permission of this conversation, not a
    /// question and not one a conductor manages. Those open the detail screen instead.
    static func toastCard(in cards: [PermissionCardView], conversation: String) -> PermissionCardView? {
        cards.first {
            $0.conversation == conversation && !$0.managed && ($0.questions?.isEmpty ?? true)
        }
    }

    /// The first prompt of this conversation, for opening it.
    static func firstCard(in cards: [PermissionCardView], conversation: String) -> PermissionCardView? {
        cards.first { $0.conversation == conversation }
    }
}
