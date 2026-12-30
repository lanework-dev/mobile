import Foundation
import LaneworkProtocol

/// A message the user sent, shown at once and kept until the Mac's own turn replaces it.
public struct OutgoingMessage: Equatable, Identifiable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The request is on its way to the Mac (this includes the Face ID prompt).
        case sending
        /// Waiting in the outbox for a socket. It is sent when the Mac is reachable.
        case queued
        /// The Mac holds it until the prompt is approved there. It is not sent yet.
        case held
        /// The Mac accepted it. It shows as a turn as soon as the Mac says so.
        case sent
        /// It was held and the phone cannot tell how it ended: the Mac started again, or a day passed.
        /// Never shown as sent. Only Remove is offered: sending it again could send it twice.
        case unknown
        /// Nothing was sent, or the Mac refused it. `Retry` reuses the same `clientId`.
        case failed(String)
    }

    public let clientId: String
    public let text: String
    public var phase: Phase
    /// The user turns that existed before this was sent, so an older identical message is never
    /// taken for its echo. Nil until a snapshot says (the phone had no copy of the transcript).
    var knownTurns: Set<String>?
    /// Names the held prompt (`sendId` of the answer); the `send_state` event carries it.
    var sendId: String?
    /// When the phone made it. A retry of a message older than the Mac's ten minute memory of a
    /// `clientId` gets a new one: the Mac would hold the prompt a second time. Nil when not known.
    var createdAt: Date?
    public var id: String { clientId }

    var isFailed: Bool {
        if case .failed = phase { true } else { false }
    }

    /// The short label under the bubble.
    var statusText: String {
        switch phase {
        case .sending: "Sending"
        case .queued: "Queued"
        case .held: "Waiting for your Mac"
        case .unknown: "Not sure it was sent"
        case .sent: "Sent"
        case .failed: "Failed. Tap to retry"
        }
    }

    /// Why it failed, in plain words. Always one of the fixed sentences of `SessionsMessage`.
    var failureReason: String? {
        if case .failed(let reason) = phase { reason } else { nil }
    }

    /// The user turns on screen now, or nil when there is no copy of the transcript yet.
    static func userTurns(in state: TranscriptState) -> Set<String>? {
        state.cursor == nil ? nil : Set(state.turns.filter { $0.role == .user }.map(\.id))
    }

    /// Drops each pending message whose own turn has arrived, matched by role, text and order:
    /// a turn carries no `clientId` (contracts `TurnView`). One turn answers one message, the
    /// oldest first, and only a turn that was not there when the message was sent counts.
    ///
    /// Two cases the Mac's acceptance makes certain (`.sent`) are matched more loosely, because the
    /// message cannot be unsent: one with no baseline (sent before the phone had a copy, so the
    /// first snapshot may already hold its turn) takes the newest turn with its text; and one the
    /// Mac ran together with another (sent while the agent was busy) takes the new turn that holds
    /// its text as a line. A queued, held or failed message is only ever matched by the strict rule.
    static func reconciled(_ messages: [OutgoingMessage], with state: TranscriptState) -> [OutgoingMessage] {
        let userTurns = state.turns.filter { $0.role == .user }
        var claimed = Set<String>()
        return messages.filter { message in
            guard let turn = echo(of: message, in: userTurns, claimed: claimed) else { return true }
            if let turn { claimed.insert(turn.id) }
            return false
        }
    }

    /// The turn that answers `message`: nil when none does, `.some(nil)` for a shared (merged) turn.
    private static func echo(
        of message: OutgoingMessage, in turns: [TurnView], claimed: Set<String>
    ) -> TurnView?? {
        let free = turns.filter { !claimed.contains($0.id) }
        guard let known = message.knownTurns else {
            guard message.phase == .sent else { return nil }
            return free.last(where: { same($0.text, message.text) }).map { .some($0) }
        }
        let fresh = free.filter { !known.contains($0.id) }
        if let turn = fresh.first(where: { same($0.text, message.text) }) { return .some(turn) }
        guard message.phase == .sent else { return nil }
        let merged = fresh.contains { turn in
            turn.text.split(whereSeparator: \.isNewline).contains { same(String($0), message.text) }
        }
        return merged ? .some(nil) : nil
    }

    private static func same(_ turnText: String, _ messageText: String) -> Bool {
        turnText.trimmingCharacters(in: .whitespacesAndNewlines) == messageText
    }

    /// A snapshot is the first sight of the transcript for a message sent without a copy: whatever
    /// user turns it holds were there before that message.
    static func settled(_ messages: [OutgoingMessage], with state: TranscriptState) -> [OutgoingMessage] {
        let ids = Set(state.turns.filter { $0.role == .user }.map(\.id))
        return messages.map { message in
            var message = message
            // An accepted message stays without a baseline: its turn may be in this very snapshot.
            if message.knownTurns == nil, message.phase != .sent { message.knownTurns = ids }
            return message
        }
    }
}
