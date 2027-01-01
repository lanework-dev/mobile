import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

/// Subscribes that overlap, or that come back late, must not leave a subscription nobody reads.
@MainActor
@Suite("Transcript: overlapping subscribes", .timeLimit(.minutes(3)))
struct TranscriptSubscribeTests {
    @Test func twoSubscribesInFlightLeaveOnlyTheNewestOpen() async {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [
            .success(snapshotResult(sub: "s1", seq: 1)),
            .success(snapshotResult(sub: "s2", seq: 1)),
            .success(snapshotResult(sub: "s3", seq: 1)),
        ])
        let running = rig.start()
        await until("live on s1") { rig.model.isLive && rig.backend.subscribeCalls.count == 1 }

        // A reconnect and a snapshot request arrive together: two subscribes wait for the Mac.
        rig.backend.holdSubscribes()
        rig.backend.emit(connectedState)
        await until("first overlap waits") { rig.backend.heldSubscribeCount == 1 }
        rig.backend.emit(.snapshotRequired)
        await until("both wait") { rig.backend.heldSubscribeCount == 2 }

        // The older reply comes back stale: its subscription is closed at once.
        rig.backend.releaseSubscribe(at: 0)
        await until("stale closed") { rig.backend.unsubscribed == ["s2"] }

        // The newest reply replaces s1, which is closed too. Only s3 stays open.
        rig.backend.releaseSubscribe(at: 0)
        await until("s1 closed") { rig.backend.unsubscribed == ["s2", "s1"] }
        #expect(rig.backend.subscribeCalls.count == 3)

        // Closing the screen closes the one that is left.
        running.cancel()
        await finish(running, "running")
        await until("s3 closed") { rig.backend.unsubscribed == ["s2", "s1", "s3"] }
        #expect(!rig.model.isLive)
    }

    @Test func aReplyThatComesBackAfterTheScreenWasClosedIsUnsubscribed() async {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [.success(snapshotResult(sub: "s1", seq: 1))])
        rig.backend.holdSubscribes()
        let running = rig.start()
        await until("subscribe waits") { rig.backend.heldSubscribeCount == 1 }

        // The screen closes while the Mac has not answered yet. `run` ends only once the subscribe is
        // back, so the reply is read, and then the model closes its subscription on the way out.
        running.cancel()
        rig.backend.releaseSubscribe()
        await finish(running, "running")
        await until("unsubscribed") { rig.backend.unsubscribed == ["s1"] }
        #expect(!rig.model.isLive)
        #expect(rig.backend.heldSubscribeCount == 0)
    }

    @Test func aSubscribeErrorIsClearedByTheNextSuccessfulSubscribe() async {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [
            .success(snapshotResult(sub: "s1", seq: 5)),
            .failure(TransportError.timeout),
            .success(snapshotResult(sub: "s2", seq: 6)),
        ])
        let running = rig.start()
        defer { running.cancel() }
        await until("live") { rig.model.isLive }

        rig.backend.emit(.snapshotRequired)
        await until("failed") { rig.model.notice == "Your Mac is not reachable." }
        #expect(!rig.model.isLive)

        rig.backend.emit(.snapshotRequired)
        await until("live again") { rig.model.isLive }
        #expect(rig.model.notice == nil)
    }
}
