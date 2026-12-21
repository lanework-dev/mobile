import Foundation
import Testing

@testable import LaneworkStore

private let desk = "desk-1"
private let other = "desk-2"
private let early = Date(timeIntervalSince1970: 1_000)
private let middle = Date(timeIntervalSince1970: 2_000)
private let late = Date(timeIntervalSince1970: 3_000)

private func data(_ text: String) -> Data { Data(text.utf8) }

private func makeStore() throws -> LaneworkStore {
    LaneworkStore(modelContainer: try LaneworkStore.makeContainer(inMemory: true))
}

private func event(_ seq: Int) -> EventEntry {
    EventEntry(seq: seq, kind: "turn", payload: data("e\(seq)"))
}

private func outboxEntry(_ id: String, method: String = "sessions.send") -> OutboxEntry {
    OutboxEntry(clientId: id, method: method, payload: data("{\"clientId\":\"\(id)\"}"), createdAt: early)
}

@Suite struct OutboxTests {
    @Test func keepsOrderAndSurvivesANewStoreOnTheSameFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        try await first.addOutbox(desktopId: desk, entry: outboxEntry("a"))
        try await first.addOutbox(desktopId: desk, entry: outboxEntry("b", method: "sessions.stop"))
        try await first.addOutbox(desktopId: desk, entry: outboxEntry("c"))

        // A new container on the same file is what the next app launch sees.
        let second = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        #expect(try await second.outbox(desktopId: desk).map(\.clientId) == ["a", "b", "c"])
    }

    @Test func theSameClientIdIsKeptOnceAndRemoveDropsIt() async throws {
        let store = try makeStore()
        try await store.addOutbox(desktopId: desk, entry: outboxEntry("a"))
        try await store.addOutbox(desktopId: desk, entry: outboxEntry("a"))
        try await store.addOutbox(desktopId: desk, entry: outboxEntry("b"))
        #expect(try await store.outbox(desktopId: desk).count == 2)
        try await store.removeOutbox(desktopId: desk, clientId: "a")
        #expect(try await store.outbox(desktopId: desk).map(\.clientId) == ["b"])
        try await store.removeOutbox(desktopId: desk, clientId: "missing")
    }

    @Test func aPermissionAnswerIsRefused() async throws {
        let store = try makeStore()
        await #expect(throws: OutboxError.notQueueable(method: "permission.answer")) {
            try await store.addOutbox(desktopId: desk, entry: outboxEntry("a", method: "permission.answer"))
        }
        #expect(try await store.outbox(desktopId: desk).isEmpty)
    }

    @Test func eachDesktopHasItsOwnQueue() async throws {
        let store = try makeStore()
        try await store.addOutbox(desktopId: desk, entry: outboxEntry("a"))
        try await store.addOutbox(desktopId: other, entry: outboxEntry("a"))
        try await store.wipeOutbox(desktopId: desk)
        #expect(try await store.outbox(desktopId: desk).isEmpty)
        #expect(try await store.outbox(desktopId: other).count == 1)
    }
}

@Suite struct ItemMergeTests {
    @Test func olderCachedRowNeverOverwritesNewerLiveRow() async throws {
        let store = try makeStore()
        try await store.upsert(
            .session, desktopId: desk, scope: "p", entries: [CacheEntry(id: "s1", payload: data("live"))],
            observedAt: late)
        let result = try await store.upsert(
            .session, desktopId: desk, scope: "p", entries: [CacheEntry(id: "s1", payload: data("cached"))],
            observedAt: middle)
        #expect(result == MergeResult(applied: 0, ignored: 1))
        let stored = try await store.item(.session, desktopId: desk, id: "s1")
        #expect(stored?.payload == data("live"))
        #expect(stored?.observedAt == late)
    }

    @Test func newerRowReplacesOlder() async throws {
        let store = try makeStore()
        try await store.upsert(
            .card, desktopId: desk, scope: "p", entries: [CacheEntry(id: "c1", payload: data("old"))],
            observedAt: early)
        try await store.upsert(
            .card, desktopId: desk, scope: "p", entries: [CacheEntry(id: "c1", payload: data("new"))],
            observedAt: middle)
        #expect(try await store.item(.card, desktopId: desk, id: "c1")?.payload == data("new"))
    }

    @Test func staleSnapshotKeepsNewerRowsAndDropsOlderMissingOnes() async throws {
        let store = try makeStore()
        try await store.upsert(
            .session, desktopId: desk, scope: "p", entries: [CacheEntry(id: "fresh", payload: data("a"))],
            observedAt: late)
        try await store.upsert(
            .session, desktopId: desk, scope: "p", entries: [CacheEntry(id: "old", payload: data("b"))],
            observedAt: early)
        try await store.replaceList(.session, desktopId: desk, scope: "p", entries: [], observedAt: middle)
        let ids = try await store.items(.session, desktopId: desk, scope: "p").map(\.id)
        #expect(ids == ["fresh"])
    }

    @Test func kindsAndDesktopsAreSeparate() async throws {
        let store = try makeStore()
        let entry = CacheEntry(id: "x", payload: data("1"))
        try await store.upsert(.session, desktopId: desk, scope: "p", entries: [entry], observedAt: early)
        #expect(try await store.item(.card, desktopId: desk, id: "x") == nil)
        #expect(try await store.item(.session, desktopId: other, id: "x") == nil)
    }

    @Test func projectsAreAListOfTheirOwnThatSurvivesALaunch() async throws {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "projects-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        let entries = [CacheEntry(id: "p1", payload: data("a")), CacheEntry(id: "p2", payload: data("b"))]
        try await first.replaceList(
            .project, desktopId: desk, scope: "all", entries: entries, observedAt: early)
        try await first.upsert(
            .session, desktopId: desk, scope: "all", entries: [CacheEntry(id: "p1", payload: data("s"))],
            observedAt: early)

        let second = LaneworkStore(modelContainer: try LaneworkStore.makeContainer(url: url))
        #expect(try await second.items(.project, desktopId: desk, scope: "all").map(\.id) == ["p1", "p2"])
        // A project and a session with the same id do not collide.
        #expect(try await second.item(.project, desktopId: desk, id: "p1")?.payload == data("a"))
        try await second.replaceList(
            .project, desktopId: desk, scope: "all", entries: [entries[0]], observedAt: middle)
        #expect(try await second.items(.project, desktopId: desk, scope: "all").map(\.id) == ["p1"])
        #expect(
            try await second.lastConfirmed(desktopId: desk, scope: .list(.project, scope: "all")) == middle)
    }
}

@Suite struct TranscriptTests {
    @Test func appendSkipsDuplicatesAndAdvancesCursor() async throws {
        let store = try makeStore()
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [event(1), event(2)], observedAt: early
        )
        let result = try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [event(2), event(3)],
            observedAt: middle)
        #expect(result == MergeResult(applied: 1, ignored: 1))
        #expect(try await store.cursor(desktopId: desk, conversationId: "c")?.seq == 3)
        #expect(try await store.events(desktopId: desk, conversationId: "c").map(\.seq) == [1, 2, 3])
    }

    @Test func newEpochDropsCursorsAndEventsButKeepsItems() async throws {
        let store = try makeStore()
        try await store.upsert(
            .session, desktopId: desk, scope: "p", entries: [CacheEntry(id: "s", payload: data("x"))],
            observedAt: early)
        try await store.appendEvents(
            desktopId: desk, conversationId: "c", epoch: "e1", events: [event(1), event(2)], observedAt: early
        )
        let change = try await store.observeEpoch(desktopId: desk, epoch: "e2", observedAt: middle)
        #expect(change == .changed(previous: "e1"))
        #expect(try await store.cursor(desktopId: desk, conversationId: "c") == nil)
        #expect(try await store.events(desktopId: desk, conversationId: "c").isEmpty)
        #expect(try await store.item(.session, desktopId: desk, id: "s") != nil)
    }

    @Test func olderSnapshotDoesNotReplaceNewerTranscript() async throws {
        let store = try makeStore()
        try await store.applySnapshot(
            desktopId: desk, conversationId: "c",
            snapshot: TranscriptSnapshot(epoch: "e1", seq: 5, events: [event(5)]), observedAt: middle)
        let applied = try await store.applySnapshot(
            desktopId: desk, conversationId: "c",
            snapshot: TranscriptSnapshot(epoch: "e1", seq: 3, events: [event(3)]), observedAt: late)
        #expect(applied == false)
        #expect(try await store.cursor(desktopId: desk, conversationId: "c")?.seq == 5)
        #expect(try await store.events(desktopId: desk, conversationId: "c").map(\.seq) == [5])
    }
}

@Suite struct FreshnessAndDraftTests {
    @Test func freshnessNeverMovesBackwards() async throws {
        let store = try makeStore()
        let scope = FreshnessScope.list(.session, scope: "p")
        #expect(try await store.lastConfirmed(desktopId: desk, scope: scope) == nil)
        try await store.markConfirmed(desktopId: desk, scope: scope, at: middle)
        try await store.markConfirmed(desktopId: desk, scope: scope, at: early)
        #expect(try await store.lastConfirmed(desktopId: desk, scope: scope) == middle)
    }

    @Test func olderDraftDoesNotReplaceNewer() async throws {
        let store = try makeStore()
        try await store.saveDraft(desktopId: desk, conversationId: "c", text: "new", updatedAt: middle)
        try await store.saveDraft(desktopId: desk, conversationId: "c", text: "old", updatedAt: early)
        #expect(try await store.draft(desktopId: desk, conversationId: "c")?.text == "new")
    }
}

@Suite struct WipeTests {
    @Test func wipeRemovesOnlyThatDesktop() async throws {
        let store = try makeStore()
        for id in [desk, other] {
            try await store.upsert(
                .session, desktopId: id, scope: "p", entries: [CacheEntry(id: "s", payload: data("x"))],
                observedAt: early)
            try await store.appendEvents(
                desktopId: id, conversationId: "c", epoch: "e1", events: [event(1)], observedAt: early)
            try await store.saveDraft(desktopId: id, conversationId: "c", text: "hi", updatedAt: early)
            try await store.markConfirmed(desktopId: id, scope: .transcript(conversationId: "c"), at: early)
            try await store.addOutbox(desktopId: id, entry: outboxEntry("a"))
        }
        try await store.wipe(desktopId: desk)
        #expect(try await store.outbox(desktopId: desk).isEmpty)
        #expect(try await store.outbox(desktopId: other).count == 1)

        #expect(try await store.item(.session, desktopId: desk, id: "s") == nil)
        #expect(try await store.events(desktopId: desk, conversationId: "c").isEmpty)
        #expect(try await store.cursor(desktopId: desk, conversationId: "c") == nil)
        #expect(try await store.epoch(desktopId: desk) == nil)
        #expect(try await store.draft(desktopId: desk, conversationId: "c") == nil)
        #expect(
            try await store.lastConfirmed(desktopId: desk, scope: .transcript(conversationId: "c")) == nil)

        #expect(try await store.item(.session, desktopId: other, id: "s") != nil)
        #expect(try await store.events(desktopId: other, conversationId: "c").count == 1)
        #expect(try await store.draft(desktopId: other, conversationId: "c") != nil)
    }
}
