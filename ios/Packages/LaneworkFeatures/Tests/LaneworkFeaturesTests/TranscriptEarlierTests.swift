import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript: older turns", .timeLimit(.minutes(3)))
struct TranscriptEarlierTests {
    private func openedRig(earlier: Bool = true) async -> (TranscriptRig, Task<Void, Never>) {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [
            .success(
                SubscribeReply.snapshotReply(
                    seq: 5, earlier: earlier,
                    turns: [turnJSON("t3", "user", "three"), turnJSON("t4", "assistant", "four")]))
        ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        return (rig, running)
    }

    @Test func olderTurnsGoOnTopOfWhatIsHeldAndTheNextPageStartsAtTheOldestOne() async {
        let (rig, running) = await openedRig()
        rig.backend.script(earlier: [
            .success(
                earlierResult(
                    turns: [turnJSON("t1", "user", "one"), turnJSON("t2", "assistant", "two")],
                    earlier: true)),
            .success(earlierResult(turns: [turnJSON("t0", "user", "zero")], earlier: false)),
        ])
        #expect(rig.model.state.hasEarlier)
        await rig.model.loadEarlier()
        #expect(rig.model.state.turns.map(\.id) == ["t1", "t2", "t3", "t4"])
        #expect(rig.model.state.hasEarlier)
        await rig.model.loadEarlier()
        #expect(rig.model.state.turns.map(\.id) == ["t0", "t1", "t2", "t3", "t4"])
        #expect(!rig.model.state.hasEarlier)
        #expect(rig.backend.earlierCalls.map(\.before) == ["t3", "t1"])
        #expect(rig.backend.earlierCalls.map(\.limit) == [50, 50])
        // Nothing more to read: no third request.
        await rig.model.loadEarlier()
        #expect(rig.backend.earlierCalls.count == 2)
        running.cancel()
    }

    @Test func turnsAlreadyHeldAreNotDuplicatedAndAnEmptyAnswerEndsTheList() async {
        let (rig, running) = await openedRig()
        rig.backend.script(earlier: [
            .success(earlierResult(turns: [turnJSON("t3", "user", "three")], earlier: true))
        ])
        await rig.model.loadEarlier()
        #expect(rig.model.state.turns.map(\.id) == ["t3", "t4"])
        #expect(!rig.model.state.hasEarlier)
        running.cancel()
    }

    @Test func aFailureSaysSoAndKeepsTheTurnsAndTheOption() async {
        let (rig, running) = await openedRig()
        rig.backend.script(earlier: [.failure(TransportError.timeout)])
        await rig.model.loadEarlier()
        #expect(rig.model.notice == "Your Mac is not reachable.")
        #expect(rig.model.state.turns.count == 2)
        #expect(rig.model.state.hasEarlier)
        #expect(!rig.model.isLoadingEarlier)
        running.cancel()
    }

    @Test func nothingIsReadOfflineOrWhenThereIsNothingEarlier() async {
        let offline = TranscriptRig()
        offline.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(
                    snapshot: decoded(
                        WireSnapshot.self,
                        snapshotJSON(seq: 2, turns: [turnJSON("t3", "user", "x")], earlier: true))),
                confirmedAt: fixedNow),
            conversation: "c1")
        let running = offline.start(connected: false)
        await until("cached") { offline.model.state.hasEarlier }
        await offline.model.loadEarlier()
        #expect(offline.backend.earlierCalls.isEmpty)
        running.cancel()

        let (rig, live) = await openedRig(earlier: false)
        await rig.model.loadEarlier()
        #expect(rig.backend.earlierCalls.isEmpty)
        live.cancel()
    }
}

extension SubscribeReply {
    static func snapshotReply(seq: Int, earlier: Bool, turns: [String]) -> SubscribeReply {
        decoded(
            SubscribeReply.self,
            """
            {"subscription":"s1","epoch":"e1","seq":\(seq),"events":null,\
            "snapshot":\(snapshotJSON(seq: seq, turns: turns, earlier: earlier))}
            """)
    }
}
