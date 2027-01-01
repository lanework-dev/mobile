import Testing

@testable import LaneworkFeatures

/// Repeated identical texts ("Heads", "Tails", ...) across rounds: each local send maps to one Mac
/// turn, and a message the Mac has not shown is never hidden. All text here is invented.
@Suite("Matching sent messages to the Mac's turns", .timeLimit(.minutes(3)))
struct OutgoingMatchingTests {
    private func state(_ turns: [(String, String)]) -> TranscriptState {
        var state = TranscriptState()
        let json = turns.map { turnJSON($0.0, $0.0.hasPrefix("a") ? "assistant" : "user", $0.1) }
        state.apply(snapshot: decoded(WireSnapshot.self, snapshotJSON(seq: 1, turns: json)))
        return state
    }

    private func sent(
        _ id: String, _ text: String, known: Set<String>?, phase: OutgoingMessage.Phase = .sent
    ) -> OutgoingMessage {
        OutgoingMessage(clientId: id, text: text, phase: phase, knownTurns: known)
    }

    @Test func repeatedTextsAcrossRoundsAreAllMatched() {
        // Four rounds, user turns u1..u4 say Heads, Tails, Heads, Tails.
        let mac = state([
            ("u1", "Heads"), ("a1", "ok"), ("u2", "Tails"), ("a2", "ok"), ("u3", "Heads"), ("a3", "ok"),
            ("u4", "Tails"), ("a4", "ok"),
        ])
        let pending = [
            sent("m3", "Heads", known: ["u1", "u2"]), sent("m4", "Tails", known: ["u1", "u2"]),
        ]
        #expect(OutgoingMessage.reconciled(pending, with: mac).isEmpty)
    }

    @Test func eachTurnAnswersOneMessageOnly() {
        let mac = state([("u1", "Heads"), ("a1", "ok")])
        let pending = [sent("m1", "Heads", known: []), sent("m2", "Heads", known: [])]
        #expect(OutgoingMessage.reconciled(pending, with: mac).map(\.clientId) == ["m2"])
    }

    @Test func aStaleCopyDoesNotLeaveExtraRows() {
        // The phone's saved copy ended at round two, then the snapshot holds all four rounds.
        let saved: Set<String> = ["u1", "u2"]
        let mac = state([
            ("u1", "Heads"), ("u2", "Tails"), ("u3", "Heads"), ("a3", "ok"), ("u4", "Tails"), ("a4", "ok"),
        ])
        let pending = [sent("m3", "Heads", known: saved), sent("m4", "Tails", known: saved)]
        #expect(OutgoingMessage.reconciled(pending, with: mac).isEmpty)
    }

    @Test func aMessageSentBeforeAnyCopyIsMatchedByASnapshotThatHoldsIt() {
        // No copy of the transcript when they were sent; the first snapshot already has the turns.
        let mac = state([
            ("u1", "Heads"), ("a1", "ok"), ("u2", "Tails"), ("a2", "ok"), ("u3", "Heads"), ("a3", "ok"),
        ])
        let pending = [sent("m2", "Tails", known: nil), sent("m3", "Heads", known: nil)]
        let settled = OutgoingMessage.settled(pending, with: mac)
        #expect(OutgoingMessage.reconciled(settled, with: mac).isEmpty)
    }

    @Test func aMessageTheMacMergedIntoOneTurnIsMatched() {
        // Sent while the agent was busy, the Mac ran both as one prompt.
        let mac = state([("u1", #"Heads\nTails"#), ("a1", "ok")])
        let pending = [sent("m1", "Heads", known: []), sent("m2", "Tails", known: [])]
        #expect(OutgoingMessage.reconciled(pending, with: mac).isEmpty)
    }

    @Test func unsentAndFailedMessagesAreNeverHidden() {
        let mac = state([("u1", "Heads"), ("a1", "ok")])
        let queued = sent("q", "Heads", known: nil, phase: .queued)
        let failed = sent("f", "Heads", known: nil, phase: .failed("x"))
        let settled = OutgoingMessage.settled([queued, failed], with: mac)
        #expect(OutgoingMessage.reconciled(settled, with: mac).count == 2)
        let held = sent("h", "Heads", known: ["u1"], phase: .held)
        #expect(OutgoingMessage.reconciled([held], with: mac).count == 1)
    }

    @Test func anOlderIdenticalTurnIsNotTakenForTheEcho() {
        let mac = state([("u1", "Heads"), ("a1", "ok")])
        #expect(OutgoingMessage.reconciled([sent("m", "Heads", known: ["u1"])], with: mac).count == 1)
    }
}
