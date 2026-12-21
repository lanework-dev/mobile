import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Sessions list")
struct SessionsListTests {
    private let backend = FakeSessionsBackend()
    private let cache = FakeSessionsCache()

    private func makeModel() -> SessionsListModel {
        SessionsListModel(desktopId: "d1", backend: backend, cache: cache, now: { fixedNow })
    }

    @Test func rowsAreNewestFirstAndTiesKeepAStableOrder() async {
        backend.setProjects(
            [project("p1", "Lanework")],
            pages: [
                "p1": [
                    listResult([
                        session("a", title: "Old", updatedAt: "2026-12-17T08:00:00Z"),
                        session("c", title: "Beta", updatedAt: "2026-12-17T10:00:00.500Z"),
                        session("b", title: "Alpha", updatedAt: "2026-12-17T10:00:00.500Z"),
                        session("d", title: "Newest", updatedAt: "2026-12-17T11:00:00.000Z"),
                    ])
                ]
            ])
        let model = makeModel()
        await model.refresh()
        #expect(model.rows.map(\.id) == ["d", "b", "c", "a"])
        #expect(model.rows.first?.projectName == "Lanework")
        #expect(model.phase == .loaded)
        #expect(model.confirmedAt == fixedNow)
    }

    @Test func statusMapsToAWordAndATone() {
        #expect(SessionStatus.working.label == "Running")
        #expect(SessionStatus.waiting.label == "Needs you")
        #expect(SessionStatus.failed.tone == .critical)
        #expect(SessionStatus.waiting.tone == .warning)
        #expect(SessionStatus.idle.tone == .neutral)
        #expect(SessionStatus.unknown("paused").label == "Paused")
    }

    @Test func pagesLoadLazilyAndSaveToTheCache() async {
        backend.setProjects(
            [project("p1", "Lanework")],
            pages: ["p1": [listResult([session("a")], next: "n2"), listResult([session("b")])]])
        let model = makeModel()
        await model.refresh()
        #expect(model.rows.map(\.id) == ["a"])
        #expect(model.hasMore)

        await model.loadMore()
        #expect(Set(model.rows.map(\.id)) == ["a", "b"])
        #expect(!model.hasMore)
        #expect(Set(cache.savedSessions.map(\.id)) == ["a", "b"])
    }

    @Test func largeSinglePageBatchesDisplayAndRevealsMore() async {
        let many = (0..<35).map { index in
            session("s\(index)", title: "Session \(index)", updatedAt: "2026-12-17T10:00:00Z")
        }
        backend.setProjects([project("p1", "Lanework")], pages: ["p1": [listResult(many)]])
        let model = makeModel()
        await model.refresh()
        #expect(model.rows.count == SessionsListModel.pageSize)
        #expect(model.hasMore)
        #expect(!model.shouldLoadMore(for: model.rows[0]))
        #expect(model.shouldLoadMore(for: model.rows[model.rows.count - 1]))

        await model.loadMore()
        #expect(model.rows.count == 35)
        #expect(!model.hasMore)
    }

    @Test func managedAndTerminalRowsAreReadOnly() {
        #expect(row(session("a", managed: true)).isReadOnly)
        #expect(row(session("b", status: "terminal")).isReadOnly)
        #expect(!row(session("c", status: "working")).isReadOnly)
    }

    @Test func theCachedListShowsOfflineAndAFailedRefreshKeepsIt() async {
        cache.seed(
            sessions: [session("a", title: "Saved")], confirmed: fixedNow.addingTimeInterval(-600))
        backend.failList(TransportError.notConnected)
        let model = makeModel()
        let running = Task { await model.run() }
        await until("cached rows") { model.rows.map(\.id) == ["a"] }
        #expect(model.confirmedAt == fixedNow.addingTimeInterval(-600))
        #expect(!model.isLive)

        backend.emit(connectedState)
        await until("refresh failed") { model.phase != .loaded }
        #expect(model.phase == .failed("Your Mac is not reachable."))
        #expect(model.rows.map(\.id) == ["a"], "the saved rows stay on screen")
        running.cancel()
    }

    @Test func theListRefreshesWhenTheLinkComesUp() async {
        backend.setProjects([project("p1", "Lanework")], pages: ["p1": [listResult([session("x")])]])
        let model = makeModel()
        let running = Task { await model.run() }
        backend.emit(connectedState)
        await until("live rows") { model.rows.map(\.id) == ["x"] && model.isLive }
        running.cancel()
    }
}

@MainActor
@Suite("Sessions list: project names and refresh")
struct SessionsListFreshnessTests {
    private let backend = FakeSessionsBackend()
    private let cache = FakeSessionsCache()

    private func makeModel() -> SessionsListModel {
        SessionsListModel(desktopId: "d1", backend: backend, cache: cache, now: { fixedNow })
    }

    @Test func projectNamesAreSavedAndShownOffline() async {
        backend.setProjects(
            [project("p1", "Lanework")], pages: ["p1": [listResult([session("a")])]])
        let online = makeModel()
        await online.refresh()
        #expect(cache.savedProjects.map(\.name) == ["Lanework"])

        // A later launch with no Mac: the saved rows come back with their project's name.
        let offline = makeModel()
        let running = Task { await offline.run() }
        await until("cached") { !offline.rows.isEmpty }
        #expect(offline.rows.first?.projectName == "Lanework")
        running.cancel()
    }

    @Test func aProjectMissingFromTheCacheHasNoNameInsteadOfAWrongOne() async {
        cache.seed(sessions: [session("a", project: "gone")], confirmed: fixedNow)
        cache.seed(projects: [project("p1", "Lanework")])
        let model = makeModel()
        let running = Task { await model.run() }
        await until("cached") { !model.rows.isEmpty }
        #expect(model.rows.first?.projectName == nil)
        running.cancel()
    }

    @Test func keepFreshReadsNowAndThenOnEveryTickWhileTheMacIsReachable() async {
        backend.setProjects([project("p1", "Lanework")], pages: ["p1": [listResult([session("a")])]])
        let model = makeModel()
        let running = Task { await model.run() }
        backend.emit(connectedState)
        await until("live") { model.isLive && model.rows.count == 1 }
        backend.setProjects(
            [project("p1", "Lanework")],
            pages: [
                "p1": [
                    listResult([session("a"), session("b")]),
                    listResult([session("a"), session("b"), session("c")]),
                ]
            ]
        )
        let polling = Task { await model.keepFresh(every: .milliseconds(20)) }
        await until("polled twice") { model.rows.count == 3 }
        polling.cancel()
        running.cancel()
    }

    @Test func aQuietRefreshThatFailsKeepsTheRowsAndShowsNoError() async {
        cache.seed(sessions: [session("a")], confirmed: fixedNow)
        let model = makeModel()
        let running = Task { await model.run() }
        await until("cached") { !model.rows.isEmpty }
        backend.failList(TransportError.timeout)
        await model.refresh(quiet: true)
        #expect(model.phase == .loaded)
        #expect(model.rows.count == 1)
        await model.refresh()
        #expect(model.phase == .failed("Your Mac is not reachable."))
        running.cancel()
    }

    @Test func keepFreshStaysQuietWhileTheMacIsNotReachable() async {
        let model = makeModel()
        let polling = Task { await model.keepFresh(every: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(60))
        polling.cancel()
        #expect(model.rows.isEmpty)
        #expect(model.phase == .loading)
    }
}
