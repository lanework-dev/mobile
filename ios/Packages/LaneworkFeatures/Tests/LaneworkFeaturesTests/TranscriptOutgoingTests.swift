import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript: the messages you send", .timeLimit(.minutes(3)))
struct TranscriptOutgoingTests {
    @Test func aSentMessageClearsTheDraftAndKeepsOneKey() async throws {
        let rig = TranscriptRig()
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "  Ship it  "
        await rig.model.send()
        try #require(rig.backend.sendCalls.count == 1)
        let call = rig.backend.sendCalls[0]
        #expect(call.text == "Ship it")
        #expect(call.project == "p1" && call.conversation == "c1")
        #expect(!call.clientId.isEmpty)
        #expect(rig.model.draft.isEmpty)
        #expect(rig.model.outgoing.map(\.phase) == [.sent])
        #expect(rig.model.outgoing.first?.clientId == call.clientId)
        #expect(rig.model.notice == nil)
        #expect(rig.model.state.isRunning, "the answer's engine state shows at once")
        await rig.model.settle()
        #expect(rig.cache.savedDraft("c1") == nil)
        running.cancel()
    }

    @Test func theBubbleAppearsAtOnceBeforeTheMacAnswers() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.success(sendResult())])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.backend.holdSends()
        rig.model.draft = "Right away"
        let sending = Task { await rig.model.send() }
        await until("bubble") { rig.model.outgoing.count == 1 }
        #expect(rig.model.outgoing.map(\.phase) == [.sending])
        #expect(rig.model.outgoing.first?.text == "Right away")
        #expect(rig.model.draft.isEmpty, "the bubble owns the words now")
        rig.backend.releaseSends()
        await finish(sending, "sending")
        #expect(rig.model.outgoing.map(\.phase) == [.sent])
        running.cancel()
    }

    @Test func aHeldMessageIsShownAsHeldNotAsSent() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.success(sendResult(held: true))])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "Please run it"
        await rig.model.send()
        #expect(rig.model.outgoing.map(\.phase) == [.held])
        #expect(rig.model.outgoing.first?.text == "Please run it")
        #expect(rig.backend.enqueued.isEmpty)
        // Once the Mac approves, the user turn arrives and the held row goes away.
        rig.update(1, transcriptEvent(turnEvent("t1", "user", "Please run it")))
        await until("approved") { rig.model.outgoing.isEmpty }
        running.cancel()
    }

    @Test func offlineItIsQueuedThenSentThenMergedWithTheMacsTurn() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(TransportError.notConnected)])
        let running = rig.start(connected: false)
        // The saved draft is read once when the screen opens; let that finish before typing.
        await until("screen open") { rig.backend.statesRequested > 0 }
        rig.model.draft = "Do it later"
        await rig.model.send()
        #expect(rig.backend.sendCalls.count == 1)
        #expect(rig.backend.enqueued.map(\.clientId) == rig.backend.sendCalls.map(\.clientId))
        #expect(rig.backend.enqueued.first?.text == "Do it later")
        #expect(rig.model.outgoing.map(\.phase) == [.queued])
        #expect(rig.model.outgoing.first?.clientId == rig.backend.sendCalls.first?.clientId)
        #expect(rig.model.draft.isEmpty)

        let clientId = rig.backend.enqueued[0].clientId
        rig.backend.emit(.outboxDelivered(clientId: clientId))
        await until("sent") { rig.model.outgoing.map(\.phase) == [.sent] }

        rig.backend.script(subscribe: [.success(snapshotResult(seq: 0))])
        rig.backend.emit(connectedState)
        await until("live") { rig.model.isLive }
        rig.update(1, transcriptEvent(turnEvent("t1", "user", "Do it later")))
        await until("merged") { rig.model.outgoing.isEmpty }
        #expect(rig.model.state.turns.map(\.id) == ["t1"])
        running.cancel()
    }

    @Test func aQueuedMessageTheMacHoldsWaitsForApprovalInsteadOfShowingSent() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(TransportError.notConnected)])
        let running = rig.start(connected: false)
        await until("screen open") { rig.backend.statesRequested > 0 }
        rig.model.draft = "Hold me"
        await rig.model.send()
        #expect(rig.model.outgoing.map(\.phase) == [.queued])

        let clientId = rig.backend.enqueued[0].clientId
        rig.backend.emit(.outboxDelivered(clientId: clientId, held: true))
        await until("held") { rig.model.outgoing.map(\.phase) == [.held] }
        #expect(rig.model.outgoing.first?.statusText == "Waiting for your Mac")
        running.cancel()
    }

    @Test func aQueuedMessageDeliveredWithoutTheFlagShowsSent() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(TransportError.notConnected)])
        let running = rig.start(connected: false)
        await until("screen open") { rig.backend.statesRequested > 0 }
        rig.model.draft = "Plain"
        await rig.model.send()
        let clientId = rig.backend.enqueued[0].clientId
        rig.backend.emit(.outboxDelivered(clientId: clientId, held: false))
        await until("sent") { rig.model.outgoing.map(\.phase) == [.sent] }
        running.cancel()
    }

    @Test func theMacsTurnMergesWithTheBubbleAndIsNeverShownTwice() async {
        let rig = TranscriptRig()
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "Add a test"
        await rig.model.send()
        #expect(rig.model.outgoing.count == 1)
        rig.update(1, transcriptEvent(turnEvent("t1", "user", "Add a test")))
        rig.update(2, transcriptEvent(turnEvent("t2", "assistant", "On it.")))
        await until("merged") { rig.model.outgoing.isEmpty && rig.model.state.turns.count == 2 }
        #expect(rig.model.state.turns.filter { $0.role == .user }.count == 1)
        running.cancel()
    }

    @Test func anEarlierIdenticalMessageIsNotTakenForTheEcho() async {
        let rig = TranscriptRig()
        rig.backend.script(
            subscribe: [
                .success(snapshotResult(seq: 1, turns: [turnJSON("t0", "user", "continue")]))
            ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "continue"
        await rig.model.send()
        #expect(rig.model.outgoing.count == 1, "the older `continue` is not this one")
        rig.update(2, transcriptEvent(turnEvent("t1", "user", "continue")))
        await until("merged") { rig.model.outgoing.isEmpty }
        running.cancel()
    }

    @Test func twoIdenticalMessagesAreMatchedOneToOneInOrder() async {
        let rig = TranscriptRig()
        let running = rig.start()
        await until("live") { rig.model.isLive }
        for _ in 0..<2 {
            rig.model.draft = "again"
            await rig.model.send()
        }
        #expect(rig.model.outgoing.count == 2)
        rig.update(1, transcriptEvent(turnEvent("t1", "user", "again")))
        await until("first merged") { rig.model.outgoing.count == 1 }
        rig.update(2, transcriptEvent(turnEvent("t2", "user", "again")))
        await until("second merged") { rig.model.outgoing.isEmpty }
        running.cancel()
    }

    @Test func aMessageSentWithoutACopyIsNotMergedWithTheOldTurnsOfTheFirstSnapshot() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(TransportError.notConnected)])
        let running = rig.start(connected: false)
        rig.model.draft = "continue"
        await rig.model.send()
        rig.backend.script(
            subscribe: [
                .success(snapshotResult(seq: 3, turns: [turnJSON("t0", "user", "continue")]))
            ])
        rig.backend.emit(connectedState)
        await until("live") { rig.model.isLive }
        #expect(rig.model.outgoing.map(\.phase) == [.queued], "t0 was there before it")
        running.cancel()
    }

    @Test func aSnapshotThatHoldsTheTurnMergesTheBubble() async {
        let rig = TranscriptRig()
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "while you were away"
        await rig.model.send()
        rig.backend.script(
            subscribe: [
                .success(
                    snapshotResult(
                        seq: 5, turns: [turnJSON("t9", "user", "while you were away")]))
            ])
        rig.backend.emit(.snapshotRequired)
        await until("merged") { rig.model.outgoing.isEmpty }
        running.cancel()
    }
}
