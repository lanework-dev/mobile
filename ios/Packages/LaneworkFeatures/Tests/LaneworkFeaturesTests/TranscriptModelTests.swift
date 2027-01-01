import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
struct TranscriptRig {
    let backend: FakeSessionsBackend
    let cache: FakeSessionsCache
    let model: TranscriptModel

    /// A new screen over a backend and cache that may already exist: a second visit.
    init(
        _ item: SessionItem = session("c1", status: "idle"),
        backend: FakeSessionsBackend = FakeSessionsBackend(), cache: FakeSessionsCache = FakeSessionsCache(),
        now: @escaping @Sendable () -> Date = { fixedNow }
    ) {
        self.backend = backend
        self.cache = cache
        model = TranscriptModel(row: row(item), desktopId: "d1", backend: backend, cache: cache, now: now)
    }

    /// Runs the model and brings the link up.
    func start(connected: Bool = true) -> Task<Void, Never> {
        let model = model
        let running = Task { await model.run() }
        if connected { backend.emit(connectedState) }
        return running
    }

    func update(_ seq: Int, _ event: TranscriptEvent, sub: String = "s1") {
        backend.emit(TranscriptUpdate(sub: sub, seq: seq, event: event))
    }
}

@MainActor
@Suite("Transcript: following the Mac", .timeLimit(.minutes(3)))
struct TranscriptFollowTests {
    @Test func aSnapshotShowsTheTurnsAndMarksItLive() async {
        let rig = TranscriptRig()
        rig.backend.script(
            subscribe: [
                .success(
                    snapshotResult(
                        seq: 3, turns: [turnJSON("t1", "user", "hi"), turnJSON("t2", "assistant", "yo")]))
            ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        #expect(rig.model.state.turns.map(\.text) == ["hi", "yo"])
        #expect(rig.backend.subscribeCalls == [.init(conversation: "c1", after: nil)])
        #expect(rig.model.freshnessLabel == nil)
        await rig.model.settle()
        #expect(rig.cache.snapshots == 1)
        running.cancel()
    }

    @Test func liveEventsApplyInOrderAndAreSaved() async {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [
            .success(snapshotResult(seq: 1, turns: [turnJSON("t1", "user", "hi")]))
        ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.update(2, transcriptEvent(turnEvent("t2", "assistant", "He")))
        rig.update(3, .delta("llo"))
        rig.update(3, .delta("llo"))  // a duplicate is dropped
        rig.update(9, .delta("x"), sub: "other")  // another subscription is ignored
        await until("delta") { rig.model.state.turns.last?.text == "Hello" }
        await rig.model.settle()
        #expect(rig.model.state.cursor?.seq == 3)
        #expect(rig.cache.appended.map(\.seq) == [2, 3])
        running.cancel()
    }

    @Test func aCachedCursorSubscribesWithAfterAndAppliesTheMissedEvents() async {
        let rig = TranscriptRig()
        rig.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(
                    snapshot: decoded(
                        WireSnapshot.self, snapshotJSON(seq: 4, turns: [turnJSON("t1", "user", "hi")]))),
                confirmedAt: fixedNow.addingTimeInterval(-60)),
            conversation: "c1")
        rig.backend.script(
            subscribe: [
                .success(
                    eventsResult(
                        seq: 6, events: [(5, turnEvent("t2", "assistant", "a")), (6, stateEvent("running"))]))
            ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        #expect(rig.backend.subscribeCalls == [.init(conversation: "c1", after: 4)])
        #expect(rig.model.state.turns.map(\.id) == ["t1", "t2"])
        #expect(rig.model.state.isRunning)
        #expect(rig.model.state.cursor?.seq == 6)
        running.cancel()
    }

    @Test func aReplyThatCannotBeReadIsFollowedBySubscribingWithoutAfter() async {
        let rig = TranscriptRig()
        rig.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(snapshot: decoded(WireSnapshot.self, snapshotJSON(seq: 4))),
                confirmedAt: fixedNow),
            conversation: "c1")
        let mixed = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "mixed"))
        rig.backend.script(subscribe: [
            .failure(mixed), .success(snapshotResult(seq: 8, turns: [turnJSON("t1", "user", "fresh")])),
        ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        #expect(rig.backend.subscribeCalls.map(\.after) == [4, nil])
        #expect(rig.model.state.turns.map(\.text) == ["fresh"])
        running.cancel()
    }

    @Test func aGapSubscribesAgainFromTheCursorAndMovedTakesASnapshot() async {
        let rig = TranscriptRig()
        rig.backend.script(
            subscribe: [
                .success(snapshotResult(seq: 1)),
                .success(
                    eventsResult(
                        seq: 4,
                        events: [
                            (2, turnEvent("t2", "user", "a")), (3, turnEvent("t3", "user", "b")),
                            (4, turnEvent("t4", "user", "c")),
                        ])),
                .success(snapshotResult(seq: 10, turns: [turnJSON("t9", "user", "whole")])),
            ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.update(4, transcriptEvent(turnEvent("t4", "user", "c")))  // 2 and 3 are missing
        await until("caught up") { rig.model.state.cursor?.seq == 4 }
        rig.update(5, .moved)
        await until("snapshot") { rig.model.state.turns.map(\.id) == ["t9"] }
        #expect(rig.backend.subscribeCalls.map(\.after) == [nil, 1, nil])
        running.cancel()
    }

    @Test func aRestartedMacTakesANewSnapshot() async {
        let rig = TranscriptRig()
        rig.backend.script(subscribe: [
            .success(snapshotResult(seq: 5)),
            .success(
                snapshotResult(sub: "s2", epoch: "e2", seq: 1, turns: [turnJSON("n", "user", "new run")])),
        ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.backend.emit(.snapshotRequired)
        await until("new run") { rig.model.state.cursor?.epoch == "e2" }
        #expect(rig.backend.subscribeCalls.map(\.after) == [nil, nil])
        #expect(rig.model.state.turns.map(\.text) == ["new run"])
        running.cancel()
    }

    @Test func theCachedTranscriptReadsOfflineWithAFreshnessLabel() async {
        let rig = TranscriptRig()
        rig.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(
                    snapshot: decoded(
                        WireSnapshot.self,
                        snapshotJSON(seq: 4, turns: [turnJSON("t1", "user", "saved words")]))),
                confirmedAt: fixedNow.addingTimeInterval(-300)),
            conversation: "c1")
        let running = rig.start(connected: false)
        await until("cached turns") { !rig.model.state.turns.isEmpty }
        #expect(rig.model.state.turns.map(\.text) == ["saved words"])
        #expect(!rig.model.isLive)
        #expect(rig.model.confirmedAt == fixedNow.addingTimeInterval(-300))
        #expect(rig.model.freshnessLabel?.hasPrefix("Saved copy, updated") == true)
        #expect(rig.backend.subscribeCalls.isEmpty, "offline: nothing is asked of the Mac")
        // The link drops after being live: back to a saved copy.
        rig.backend.emit(connectedState)
        await until("live") { rig.model.isLive }
        rig.backend.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("not live") { !rig.model.isLive }
        #expect(rig.model.freshnessLabel != nil)
        running.cancel()
    }
}

@MainActor
@Suite("Transcript: send and stop", .timeLimit(.minutes(3)))
struct TranscriptSendTests {
    @Test func aDraftIsSavedWhileTypingAndComesBack() async {
        let rig = TranscriptRig()
        let running = rig.start(connected: false)
        rig.model.draft = "half a thought"
        await rig.model.settle()
        #expect(rig.cache.savedDraft("c1") == "half a thought")
        running.cancel()

        let again = TranscriptRig()
        again.cache.seed(draft: "half a thought", conversation: "c1")
        let second = again.start(connected: false)
        await until("restored") { !again.model.draft.isEmpty }
        #expect(again.model.draft == "half a thought")
        second.cancel()
    }

    @Test func aQueuedSendFromAnEarlierLaunchShowsAsQueued() async {
        let rig = TranscriptRig()
        rig.backend.setQueued([QueuedSend(clientId: "k1", text: "from before")])
        let running = rig.start(connected: false)
        await until("queued row") { rig.model.outgoing.count == 1 }
        #expect(rig.model.outgoing.first?.phase == .queued)
        running.cancel()
    }

    @Test func stopSendsOneStopForARunningTurn() async throws {
        let rig = TranscriptRig(session("c1", status: "working"))
        rig.backend.script(subscribe: [.success(snapshotResult(seq: 2, engine: "running"))])
        let running = rig.start()
        await until("running") { rig.model.canStop }
        await rig.model.stop()
        try #require(rig.backend.stopCalls.count == 1)
        #expect(rig.backend.stopCalls[0].conversation == "c1")
        #expect(rig.model.notice == nil)
        running.cancel()
    }

    @Test func stopIsNotOfferedWhenIdleOrOffline() async {
        let idle = TranscriptRig()
        let first = idle.start()
        await until("live") { idle.model.isLive }
        #expect(!idle.model.canStop)
        await idle.model.stop()
        #expect(idle.backend.stopCalls.isEmpty)
        first.cancel()

        let offline = TranscriptRig(session("c1", status: "working"))
        offline.cache.seed(
            transcript: CachedTranscript(
                state: TranscriptState(
                    snapshot: decoded(WireSnapshot.self, snapshotJSON(seq: 1, engine: "running"))),
                confirmedAt: fixedNow),
            conversation: "c1")
        let second = offline.start(connected: false)
        await until("cached") { offline.model.state.isRunning }
        #expect(!offline.model.canStop, "a stop is never queued for later")
        second.cancel()
    }

    @Test func aManagedSessionIsReadOnly() async {
        let rig = TranscriptRig(session("c1", status: "working", managed: true))
        rig.backend.script(subscribe: [.success(snapshotResult(seq: 2, engine: "running"))])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        rig.model.draft = "let me in"
        #expect(!rig.model.canSend)
        #expect(!rig.model.canStop)
        await rig.model.send()
        await rig.model.stop()
        #expect(
            rig.backend.sendCalls.isEmpty && rig.backend.stopCalls.isEmpty && rig.backend.enqueued.isEmpty)
        running.cancel()
    }
}
