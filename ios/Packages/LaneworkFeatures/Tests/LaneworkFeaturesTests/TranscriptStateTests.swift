import Foundation
import LaneworkProtocol
import LaneworkStore
import Testing

@testable import LaneworkFeatures

@Suite("Transcript state", .timeLimit(.minutes(3)))
struct TranscriptStateTests {
    private func snapshot(seq: Int = 4) -> WireSnapshot {
        decoded(
            WireSnapshot.self,
            snapshotJSON(
                seq: seq, turns: [turnJSON("t1", "user", "hi"), turnJSON("t2", "assistant", "Hel")],
                engine: "running", earlier: true))
    }

    @Test func aSnapshotReplacesEverything() {
        var state = TranscriptState(snapshot: snapshot())
        #expect(state.turns.map(\.id) == ["t1", "t2"])
        #expect(state.cursor == ConversationCursor(epoch: "e1", seq: 4))
        #expect(state.isRunning)
        #expect(state.hasEarlier)
        state.apply(snapshot: decoded(WireSnapshot.self, snapshotJSON(epoch: "e2", seq: 1)))
        #expect(state.turns.isEmpty)
        #expect(state.cursor == ConversationCursor(epoch: "e2", seq: 1))
        #expect(!state.isRunning)
    }

    @Test func eventsReplaceByIdAppendDeltasAndSetTheState() {
        var state = TranscriptState(snapshot: snapshot())
        state.apply(event: transcriptEvent(turnEvent("t2", "assistant", "Hello")))
        state.apply(event: transcriptEvent(turnEvent("t3", "user", "more")))
        #expect(state.turns.map(\.text) == ["hi", "Hello", "more"])
        state.apply(event: transcriptEvent(turnEvent("t4", "assistant", "A")))
        state.apply(event: .delta("BC"))
        #expect(state.turns.last?.text == "ABC")
        state.apply(event: transcriptEvent(stateEvent("idle")))
        #expect(!state.isRunning)
    }

    @Test func movedAndAnOrphanDeltaAskForAReloadAndUnknownKindsAreIgnored() {
        var state = TranscriptState(snapshot: snapshot())
        state.apply(event: .unknown(kind: "future"))
        #expect(!state.needsReload)
        state.apply(event: .moved)
        #expect(state.needsReload)
        state.apply(snapshot: snapshot())
        #expect(!state.needsReload)
        state.apply(event: transcriptEvent(turnEvent("t9", "user", "q")))
        state.apply(event: .delta("lost"))
        #expect(state.needsReload, "no open assistant turn to take the text")
    }

    @Test func theCursorJudgesApplyDropGapAndNewEpoch() {
        let state = TranscriptState(snapshot: snapshot(seq: 4))
        #expect(state.verdict(epoch: "e1", seq: 5) == .apply)
        #expect(state.verdict(epoch: "e1", seq: 4) == .drop)
        #expect(state.verdict(epoch: "e1", seq: 7) == .gap)
        #expect(state.verdict(epoch: "e2", seq: 5) == .newEpoch)
    }

    @Test func aMixedSubscribeResultThrows() {
        let both =
            #"{"subscription":"s","epoch":"e","seq":1,"events":[],"snapshot":\#(snapshotJSON(seq: 1))}"#
        let neither = #"{"subscription":"s","epoch":"e","seq":1,"events":null,"snapshot":null}"#
        for json in [both, neither] {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(SessionsSubscribeResult.self, from: Data(json.utf8))
            }
        }
    }

    @Test func theFreshnessLabelIsQuietWhenLiveAndPlainWhenSaved() {
        let english = Locale(identifier: "en_US")
        let now = fixedNow
        #expect(FreshnessLabel.text(live: true, asOf: now, now: now, locale: english) == nil)
        #expect(FreshnessLabel.text(live: false, asOf: nil, now: now, locale: english) == "No saved copy yet")
        #expect(
            FreshnessLabel.text(live: false, asOf: now.addingTimeInterval(-20), now: now, locale: english)
                == "Saved copy, updated just now")
        #expect(
            FreshnessLabel.text(live: false, asOf: now.addingTimeInterval(-300), now: now, locale: english)
                == "Saved copy, updated 5 minutes ago")
    }

    @Test func theStoreKeepsATranscriptAndItsFreshnessForOffline() async throws {
        let store = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(inMemory: true))
        let first = fixedNow
        let later = fixedNow.addingTimeInterval(30)
        try await store.storeSnapshot(
            desktopId: "d1", conversation: "c1", snapshot: snapshot(seq: 4), at: first)
        try await store.appendEvents(
            desktopId: "d1", conversation: "c1", epoch: "e1",
            events: [
                AppliedEvent(seq: 5, event: transcriptEvent(turnEvent("t3", "assistant", "next"))),
                AppliedEvent(seq: 6, event: .delta("!")),
            ], at: later)
        // A replayed event is a duplicate and changes nothing.
        try await store.appendEvents(
            desktopId: "d1", conversation: "c1", epoch: "e1",
            events: [AppliedEvent(seq: 5, event: transcriptEvent(turnEvent("t3", "user", "again")))],
            at: later)

        let cached = try await store.transcript(desktopId: "d1", conversation: "c1")
        #expect(cached.state.turns.map(\.text) == ["hi", "Hel", "next!"])
        #expect(cached.state.cursor == ConversationCursor(epoch: "e1", seq: 6))
        #expect(cached.confirmedAt == later)

        try await store.saveDraft(desktopId: "d1", conversation: "c1", text: "half a thought", at: later)
        #expect(try await store.draft(desktopId: "d1", conversation: "c1") == "half a thought")
        try await store.saveDraft(
            desktopId: "d1", conversation: "c1", text: "", at: later.addingTimeInterval(1))
        #expect(try await store.draft(desktopId: "d1", conversation: "c1") == nil)

        try await store.replaceSessions(desktopId: "d1", [session("c1", title: "T")], at: later)
        #expect(try await store.sessions(desktopId: "d1").map(\.id) == ["c1"])
        #expect(await store.sessionsConfirmed(desktopId: "d1") == later)
    }
}
