import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript: sends settled while no screen listened", .timeLimit(.minutes(3)))
struct TranscriptSettledTests {
    private func cachedRig() -> TranscriptRig {
        let rig = TranscriptRig()
        rig.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(
                    snapshot: decoded(
                        WireSnapshot.self, snapshotJSON(seq: 2, turns: [turnJSON("t1", "user", "old")]))),
                confirmedAt: fixedNow),
            conversation: "c1")
        return rig
    }

    @Test func aPromptTheMacHeldWhileTheAppReopenedShowsAsWaitingForTheMac() async {
        let rig = cachedRig()
        rig.backend.setSettled([SettledSend(clientId: "q1", text: "run the build", outcome: .held)])
        let running = rig.start(connected: false)
        await until("restored") { !rig.model.outgoing.isEmpty }
        #expect(rig.model.outgoing.map(\.text) == ["run the build"])
        #expect(rig.model.outgoing.first?.phase == .held)
        running.cancel()
    }

    @Test func aPromptTheMacRefusedShowsAsFailedWithTheReason() async {
        let rig = cachedRig()
        rig.backend.setSettled([
            SettledSend(clientId: "q2", text: "too late", outcome: .rejected(code: "terminal"))
        ])
        let running = rig.start(connected: false)
        await until("restored") { !rig.model.outgoing.isEmpty }
        #expect(
            rig.model.outgoing.first?.phase
                == .failed("A terminal runs this session, so Lanework cannot send to it."))
        running.cancel()
    }

    @Test func theMacsOwnTurnReplacesTheHeldBubbleAndTheRecordIsForgotten() async {
        let rig = cachedRig()
        rig.backend.setSettled([SettledSend(clientId: "q1", text: "run the build", outcome: .held)])
        rig.backend.script(subscribe: [
            .success(
                snapshotResult(
                    seq: 4,
                    turns: [turnJSON("t1", "user", "old"), turnJSON("t2", "user", "run the build")]))
        ])
        let running = rig.start()
        await until("replaced") { rig.model.isLive && rig.model.outgoing.isEmpty }
        await until("forgotten") { rig.backend.forgotten == ["q1"] }
        running.cancel()
    }

    @Test func removingOrRetryingAFailedBubbleForgetsItsRecord() async throws {
        let rig = cachedRig()
        rig.backend.setSettled([
            SettledSend(clientId: "q2", text: "again", outcome: .rejected(code: "terminal")),
            SettledSend(clientId: "q3", text: "held", outcome: .held),
        ])
        let running = rig.start(connected: false)
        await until("restored") { rig.model.outgoing.count == 2 }
        try #require(rig.model.outgoing.count == 2, "both bubbles are restored before one is touched")
        rig.model.dismiss(rig.model.outgoing[1])
        await until("forgot held") { rig.backend.forgotten == ["q3"] }
        await rig.model.retry(rig.model.outgoing[0])
        await until("forgot failed") { rig.backend.forgotten.contains("q2") }
        running.cancel()
    }

    @Test func aMessageIsNotShownTwiceWhenItIsAlsoQueued() async {
        let rig = cachedRig()
        rig.backend.setQueued([QueuedSend(clientId: "q1", text: "x")])
        rig.backend.setSettled([SettledSend(clientId: "q1", text: "x", outcome: .held)])
        let running = rig.start(connected: false)
        await until("restored") { !rig.model.outgoing.isEmpty }
        #expect(rig.model.outgoing.count == 1)
        running.cancel()
    }
}
