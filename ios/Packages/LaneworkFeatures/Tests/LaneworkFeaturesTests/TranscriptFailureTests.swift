import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript: a message that failed", .timeLimit(.minutes(3)))
struct TranscriptFailureTests {
    @Test func aFailedSendShowsFailedAndRetryReusesTheSameKey() async throws {
        let rig = TranscriptRig()
        rig.backend.script(
            send: [.failure(errorBody(.rateLimited, retryable: true)), .success(sendResult())])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "same words"
        await rig.model.send()
        #expect(rig.model.outgoing.count == 1)
        guard case .failed(let reason)? = rig.model.outgoing.first?.phase else {
            Issue.record("expected a failed bubble")
            return
        }
        #expect(reason == "Too many requests. Try again in a moment.")
        #expect(rig.model.draft.isEmpty)
        let failed = rig.model.outgoing[0]
        await rig.model.retry(failed)
        try #require(rig.backend.sendCalls.count == 2)
        #expect(rig.backend.sendCalls[0].clientId == rig.backend.sendCalls[1].clientId)
        #expect(rig.backend.sendCalls[1].clientId == failed.clientId)
        #expect(rig.model.outgoing.map(\.phase) == [.sent])
        #expect(rig.model.outgoing.count == 1, "one bubble, not two")

        rig.model.draft = "same words"
        await rig.model.send()
        #expect(rig.backend.sendCalls[2].clientId != failed.clientId, "new text is a new command")
        running.cancel()
    }

    @Test func aCancelledFaceIDFailsTheBubblePlainlyAndNothingIsQueued() async throws {
        let rig = TranscriptRig()
        rig.backend.script(
            send: [.failure(TransportError.authenticationCancelled), .success(sendResult())])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "needs signing"
        await rig.model.send()
        #expect(
            rig.model.outgoing.map(\.phase) == [.failed("Face ID was cancelled. Nothing was sent.")])
        #expect(rig.backend.enqueued.isEmpty)
        await rig.model.retry(rig.model.outgoing[0])
        try #require(rig.backend.sendCalls.count == 2)
        #expect(rig.backend.sendCalls[0].clientId == rig.backend.sendCalls[1].clientId)
        #expect(rig.model.outgoing.map(\.phase) == [.sent])
        running.cancel()
    }

    @Test func aQueuedSendThatIsRejectedFailsTheBubbleAndRetryKeepsTheKey() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(TransportError.notConnected), .success(sendResult())])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "queued words"
        await rig.model.send()
        let clientId = rig.backend.enqueued[0].clientId
        rig.backend.emit(.outboxRejected(clientId: clientId, code: "cancelled"))
        await until("failed") { rig.model.outgoing.first?.isFailed == true }
        #expect(
            rig.model.outgoing.map(\.phase) == [.failed("Face ID was cancelled. Nothing was sent.")])
        #expect(rig.model.draft.isEmpty)

        await rig.model.retry(rig.model.outgoing[0])
        #expect(rig.backend.sendCalls.last?.clientId == clientId)
        #expect(rig.model.outgoing.map(\.phase) == [.sent])
        running.cancel()
    }

    @Test func aRejectedSendByTheMacFailsTheBubbleWithItsReason() async {
        let rig = TranscriptRig()
        let running = rig.start(connected: false)
        rig.backend.script(send: [.failure(TransportError.notConnected)])
        rig.model.draft = "nope"
        await rig.model.send()
        let clientId = rig.backend.enqueued[0].clientId
        rig.backend.emit(.outboxRejected(clientId: clientId, code: "terminal"))
        await until("failed") { rig.model.outgoing.first?.isFailed == true }
        #expect(rig.model.outgoing.first?.clientId == clientId)
        running.cancel()
    }

    @Test func removingAFailedBubbleDeletesItAndNothingIsSentOrQueued() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(errorBody(.invalid))])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "never send these"
        await rig.model.send()
        #expect(rig.model.outgoing.first?.isFailed == true)
        rig.model.dismiss(rig.model.outgoing[0])
        #expect(rig.model.outgoing.isEmpty)
        #expect(rig.model.draft.isEmpty, "removed, not put back")
        await rig.model.settle()
        #expect(rig.cache.savedDraft("c1") == nil)
        #expect(rig.backend.sendCalls.count == 1, "only the first attempt")
        #expect(rig.backend.enqueued.isEmpty, "never in the outbox")
        running.cancel()
    }

    @Test func aFailedMessageStatesWhyInPlainWords() async {
        let cancelled = OutgoingMessage(
            clientId: "a", text: "x",
            phase: .failed(SessionsMessage.text(for: TransportError.authenticationCancelled)),
            knownTurns: [])
        #expect(cancelled.statusText == "Failed. Tap to retry")
        #expect(cancelled.failureReason == "Face ID was cancelled. Nothing was sent.")
        let sent = OutgoingMessage(clientId: "b", text: "x", phase: .sent, knownTurns: [])
        #expect(sent.failureReason == nil && sent.statusText == "Sent")
    }

    @Test func anUnknownErrorNeverLeaksItsOwnWordsIntoTheReason() async {
        struct Odd: Error, CustomStringConvertible {
            var description: String { "token=abc123 secret path /Users/someone" }
        }
        let rig = TranscriptRig()
        rig.backend.script(send: [.failure(Odd())])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "hello"
        await rig.model.send()
        #expect(rig.model.outgoing.first?.failureReason == "Something went wrong. Try again.")
        running.cancel()
    }
}
