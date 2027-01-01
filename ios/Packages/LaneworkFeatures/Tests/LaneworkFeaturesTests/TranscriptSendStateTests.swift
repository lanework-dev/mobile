import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

/// How a held message ended (`send_state`, contracts 0.15.0): the bubble, the draft and the notice.
@MainActor
@Suite("Transcript: how a held message ended", .timeLimit(.minutes(3)))
struct TranscriptSendStateTests {
    private struct Held {
        let rig: TranscriptRig
        let running: Task<Void, Never>
        let sendId: String
        let clientId: String
    }

    /// Opens the screen and sends "Please run it", which the Mac holds under `sendId`.
    private func hold(_ sendId: String = "s1", draft: String = "") async -> Held {
        let rig = TranscriptRig()
        rig.backend.script(send: [.success(sendResult(held: true, sendId: sendId))])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "Please run it"
        await rig.model.send()
        let clientId = rig.backend.sendCalls[0].clientId
        rig.model.draft = draft
        return Held(rig: rig, running: running, sendId: sendId, clientId: clientId)
    }

    @Test func aHeldMessageWaitsUntilItsEvent() async {
        let held = await hold()
        defer { held.running.cancel() }
        #expect(held.rig.model.outgoing.map(\.phase) == [.held])
        #expect(held.rig.model.outgoing.first?.sendId == "s1")
        #expect(held.rig.backend.recordedHeldIds == ["s1"])
        #expect(held.rig.model.outgoing.first?.statusText == "Waiting for your Mac")
    }

    @Test func sentBecomesAnOrdinarySentMessageAndNeverShowsTwice() async {
        let held = await hold()
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", .sent)
        await until("sent") { held.rig.model.outgoing.map(\.phase) == [.sent] }
        #expect(held.rig.model.draft.isEmpty && held.rig.model.notice == nil)
        // The Mac's own turn replaces the bubble: one message, not two.
        held.rig.update(1, transcriptEvent(turnEvent("t1", "user", "Please run it")))
        await until("turn") { held.rig.model.outgoing.isEmpty }
        #expect(held.rig.model.state.turns.filter { $0.role == .user }.count == 1)
    }

    @Test(arguments: [
        (HeldSendRecord.End.denied, "Denied on your Mac. Your message is back in the draft."),
        (HeldSendRecord.End.expired, "Not answered on your Mac in time. Your message is back in the draft."),
        (HeldSendRecord.End.failed, "Your Mac could not send it. Your message is back in the draft."),
    ])
    func aMessageThatNeverArrivedGoesBackToTheDraftWithTheReason(
        end: HeldSendRecord.End, reason: String
    ) async {
        let held = await hold()
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", end)
        await until("back in the draft") { held.rig.model.draft == "Please run it" }
        #expect(held.rig.model.outgoing.isEmpty)
        #expect(held.rig.model.notice == reason)
        // `forgetSettled` forgets in a task, after the draft write.
        await until("forgotten") { held.rig.backend.forgottenHeldClientIds == [held.clientId] }
        #expect(held.rig.backend.forgottenHeldClientIds == [held.clientId])
    }

    @Test func aDraftThatHasTextLosesNothing() async {
        let held = await hold(draft: "Something new")
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", .denied)
        await until("merged") { held.rig.model.draft.contains("Please run it") }
        #expect(held.rig.model.draft == "Please run it\n\nSomething new")
    }

    @Test func aRepeatedEventChangesNothing() async {
        let held = await hold()
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", .denied)
        await until("back") { held.rig.model.draft == "Please run it" }
        // The user edits; the same event comes again after a reconnect and a later `sent` loses.
        held.rig.model.draft = "Edited"
        held.rig.backend.end(sendId: "s1", .sent)
        held.rig.backend.emit(.sendEnded)
        await held.rig.model.settle()
        #expect(held.rig.model.draft == "Edited")
        #expect(held.rig.model.outgoing.isEmpty)
    }

    @Test func aNewDesktopRunLeavesItUnknownNeverSent() async {
        let held = await hold()
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", .unknown)
        await until("unknown") { held.rig.model.outgoing.map(\.phase) == [.unknown] }
        #expect(held.rig.model.outgoing.first?.statusText == "Not sure it was sent")
        #expect(held.rig.model.draft.isEmpty, "the text stays in the bubble: it may have gone")
        // Remove is offered, retry is not: sending it again could send it twice.
        held.rig.model.dismiss(held.rig.model.outgoing[0])
        #expect(held.rig.model.outgoing.isEmpty)
        // `forgetSettled` forgets in a task, after the draft write.
        await until("forgotten") { held.rig.backend.forgottenHeldClientIds == [held.clientId] }
        #expect(held.rig.backend.forgottenHeldClientIds == [held.clientId])
    }

    @Test func comingBackToTheScreenShowsTheEndThatCameMeanwhile() async {
        let held = await hold()
        held.running.cancel()
        held.rig.backend.end(sendId: "s1", .expired)
        // A new model for the same conversation: the ledger is the Mac client's, not the screen's.
        let second = TranscriptRig(backend: held.rig.backend, cache: held.rig.cache)
        let running = second.start()
        defer { running.cancel() }
        await until("back in the draft") { second.model.draft == "Please run it" }
        #expect(second.model.notice?.hasPrefix("Not answered on your Mac in time") == true)
        #expect(second.model.outgoing.isEmpty)
    }

    @Test func aStillOpenMessageComesBackAsHeldOnReturn() async {
        let held = await hold()
        held.running.cancel()
        let second = TranscriptRig(backend: held.rig.backend, cache: held.rig.cache)
        let running = second.start()
        defer { running.cancel() }
        await until("restored") { second.model.outgoing.map(\.phase) == [.held] }
        #expect(second.model.outgoing.first?.text == "Please run it")
    }

    @Test func aDesktopWithoutTheCapabilityWorksAsBefore() async {
        let rig = TranscriptRig()
        rig.backend.script(send: [.success(sendResult(held: true))])
        let running = rig.start()
        defer { running.cancel() }
        await until("live") { rig.model.isLive }
        rig.model.draft = "Please run it"
        await rig.model.send()
        #expect(rig.model.outgoing.map(\.phase) == [.held])
        #expect(rig.backend.recordedHeldIds.isEmpty, "no sendId, no record, no event to wait for")
    }

    @Test func retryAfterTenMinutesUsesANewKey() async {
        let clock = Mutex(fixedNow)
        let rig = TranscriptRig(now: { clock.withLock { $0 } })
        rig.backend.script(send: [
            .failure(ErrorBody(code: .internal, message: "x", retryable: false)), .success(sendResult()),
            .failure(ErrorBody(code: .internal, message: "x", retryable: false)), .success(sendResult()),
        ])
        let running = rig.start()
        defer { running.cancel() }
        await until("live") { rig.model.isLive }
        rig.model.draft = "First"
        await rig.model.send()
        let first = rig.backend.sendCalls[0].clientId
        // Within the window the key is reused.
        clock.withLock { $0 = fixedNow.addingTimeInterval(599) }
        await rig.model.retry(rig.model.outgoing[0])
        #expect(rig.backend.sendCalls[1].clientId == first)
        // Failed again, now past ten minutes: the Mac forgot the key, so a new one is made.
        rig.model.draft = "Second"
        await rig.model.send()
        let second = rig.backend.sendCalls[2].clientId
        clock.withLock { $0 = fixedNow.addingTimeInterval(599 + 601) }
        await rig.model.retry(rig.model.outgoing.first { $0.clientId == second }!)
        #expect(rig.backend.sendCalls[3].clientId != second)
        #expect(rig.backend.sendCalls[3].text == "Second")
    }

    @Test func theDraftIsOnDiskBeforeTheRecordIsForgotten() async {
        let held = await hold()
        defer { held.running.cancel() }
        held.rig.backend.end(sendId: "s1", .denied)
        await until("forgotten") { !held.rig.backend.forgottenHeldClientIds.isEmpty }
        // The record only went once the draft write was done: a crash before it gives the text again.
        #expect(held.rig.cache.savedDraft("c1") == "Please run it")
    }

    @Test func afterACrashTheTextIsNotAddedTwice() async {
        let rig = TranscriptRig()
        rig.cache.seed(draft: "Please run it", conversation: "c1")
        rig.backend.setHeld([
            HeldSendRecord(
                sendId: "s1", clientId: "k", project: "p1", conversation: "c1", text: "Please run it",
                since: fixedNow, end: .denied)
        ])
        let running = rig.start()
        defer { running.cancel() }
        // The link comes up and the subscribe succeeds after the text went back: that must not wipe why.
        await until("live") { rig.model.isLive }
        await until("shown") { rig.model.notice != nil }
        #expect(rig.model.notice == "Denied on your Mac. Your message is back in the draft.")
        #expect(rig.model.draft == "Please run it")
        await until("forgotten") { rig.backend.forgottenHeldClientIds == ["k"] }
    }

    @Test func aShortTextInsideAnotherDraftIsStillGivenBack() async {
        let rig = TranscriptRig()
        rig.cache.seed(draft: "yesterday it broke", conversation: "c1")
        rig.backend.setHeld([
            HeldSendRecord(
                sendId: "s1", clientId: "k", project: "p1", conversation: "c1", text: "yes",
                since: fixedNow, end: .denied)
        ])
        let running = rig.start()
        defer { running.cancel() }
        await until("shown") { rig.model.notice != nil }
        #expect(rig.model.draft == "yes\n\nyesterday it broke")
    }
}
