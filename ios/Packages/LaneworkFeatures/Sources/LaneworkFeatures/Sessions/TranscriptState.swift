import Foundation
import LaneworkProtocol

/// What the phone shows of one conversation, built from a snapshot and then events.
/// Pure: no I/O, so the rules from `docs/protocol.md` are easy to test.
public struct TranscriptState: Equatable, Sendable {
    public private(set) var turns: [TurnView] = []
    /// The engine's state; nil until a snapshot or a `state` event says.
    public private(set) var engine: EngineStateView?
    /// Older turns exist on the Mac that this transcript does not hold.
    public private(set) var hasEarlier = false
    /// The prompts that waited on the user when the snapshot was taken. The protocol has no event
    /// for a prompt appearing or ending inside a transcript, so the live source is the approvals.
    public private(set) var cards: [PermissionCardView] = []
    public private(set) var cursor: ConversationCursor?
    /// An event said to read the transcript again, or a delta had no turn to land in.
    public private(set) var needsReload = false

    public init() {}

    public init(snapshot: WireSnapshot) {
        apply(snapshot: snapshot)
    }

    /// Replaces everything with a snapshot.
    public mutating func apply(snapshot: WireSnapshot) {
        turns = snapshot.turns
        engine = snapshot.engine
        hasEarlier = snapshot.earlier
        cards = snapshot.cards
        cursor = ConversationCursor(epoch: snapshot.epoch, seq: snapshot.seq)
        needsReload = false
    }

    /// Puts older turns (oldest first) before the ones held. Turns already held are skipped, so a
    /// repeated answer changes nothing; an answer with nothing new says there is no more.
    public mutating func prepend(earlier older: [TurnView], hasEarlier more: Bool) {
        let held = Set(turns.map(\.id))
        let fresh = older.filter { !held.contains($0.id) }
        turns = fresh + turns
        hasEarlier = more && !fresh.isEmpty
    }

    /// Applies one event that the cursor judged `.apply`, or a replayed cached one.
    public mutating func apply(event: TranscriptEvent) {
        switch event {
        case .turn(let turn):
            if let index = turns.firstIndex(where: { $0.id == turn.id }) {
                turns[index] = turn
            } else {
                turns.append(turn)
            }
        case .delta(let text):
            if let index = turns.indices.last, turns[index].role == .assistant {
                turns[index].text += text
            } else {
                needsReload = true
            }
        case .state(let engine):
            self.engine = engine
        case .moved:
            needsReload = true
        case .unknown:
            // A kind this build does not know: ignored, never a reason to fail.
            break
        }
    }

    /// What to do with a live or replayed event, judged against the cursor.
    public func verdict(epoch: String, seq: Int) -> ConversationCursor.Verdict {
        guard let cursor else { return .newEpoch }
        return cursor.verdict(epoch: epoch, seq: seq)
    }

    /// Records an applied event's `seq`.
    public mutating func advance(to seq: Int) {
        cursor?.advance(to: seq)
    }

    /// Clears the reload flag once the transcript was read again.
    public mutating func didReload() { needsReload = false }

    /// A prompt waited on the user at the snapshot.
    public var isWaitingOnYou: Bool { !cards.isEmpty }

    /// A turn is running or about to.
    public var isRunning: Bool { engine?.state == .running || engine?.state == .starting }
}

/// How the transcript says how old its data is.
public enum FreshnessLabel {
    /// Nothing while live. Otherwise a short sentence for a saved copy.
    public static func text(live: Bool, asOf: Date?, now: Date = .now, locale: Locale = .current) -> String? {
        if live { return nil }
        guard let asOf else { return "No saved copy yet" }
        let age = now.timeIntervalSince(asOf)
        if age < 60 { return "Saved copy, updated just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return "Saved copy, updated \(formatter.localizedString(for: asOf, relativeTo: now))"
    }
}
