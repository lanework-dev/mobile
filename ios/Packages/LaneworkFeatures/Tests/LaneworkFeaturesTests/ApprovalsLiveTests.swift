import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

/// The approvals follow the live link: events, reconnects and the foreground.
@MainActor
@Suite("Approvals live")
struct ApprovalsLiveTests {
    private let backend = FakeApprovalsBackend()

    /// Waits for a condition on the main actor, giving up after a few seconds.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func start(_ model: ApprovalsModel) async -> Task<Void, Never> {
        let task = Task { await model.run() }
        // `run` subscribes before it reads: wait until it has read once.
        backend.send(connectedState)
        _ = await eventually { model.phase == .loaded }
        return task
    }

    @Test func aNewCardShowsWhileConnectedWithoutARelaunch() async {
        let model = ApprovalsModel(backend: backend)
        let task = await start(model)
        defer { task.cancel() }
        #expect(model.cards.isEmpty)
        backend.send(.asked(card("a")))
        #expect(await eventually { model.count == 1 })
        #expect(model.cards.map(\.id) == ["a"])
    }

    @Test func aCardAnsweredOnTheMacLeavesWhileConnected() async {
        backend.setPending([card("a")])
        let model = ApprovalsModel(backend: backend)
        let task = await start(model)
        defer { task.cancel() }
        #expect(model.count == 1)
        backend.send(.done(requestId: "a"))
        #expect(await eventually { model.cards.isEmpty })
        #expect(model.notice == .answeredOnMac)
    }

    @Test func theNeedsCounterReadsTheCardsAgain() async {
        let model = ApprovalsModel(backend: backend)
        let task = await start(model)
        defer { task.cancel() }
        let before = backend.pendingCalls
        backend.setPending([card("a"), card("b")])
        backend.send(.needs(count: 2))
        #expect(await eventually { model.count == 2 })
        #expect(backend.pendingCalls > before)
    }

    @Test func aReconnectReadsTheCardsAgain() async {
        let model = ApprovalsModel(backend: backend)
        let task = await start(model)
        defer { task.cancel() }
        backend.send(.waiting(attempt: 1, delay: .seconds(1)))
        #expect(await eventually { !model.isConnected })
        // Raised while the link was down: no event reached the phone.
        backend.setPending([card("late")])
        backend.send(connectedState)
        #expect(await eventually { model.cards.map(\.id) == ["late"] })
        #expect(model.isConnected)
    }

    @Test func runTwiceFollowsTheLinkOnce() async {
        let model = ApprovalsModel(backend: backend)
        let first = await start(model)
        defer { first.cancel() }
        let before = backend.pendingCalls
        await model.run()
        #expect(backend.pendingCalls == before)
        backend.send(.asked(card("a")))
        #expect(await eventually { model.count == 1 })
    }

    @Test func comingToTheForegroundReadsTheCardsAgain() async {
        let model = ApprovalsModel(backend: backend)
        let task = await start(model)
        defer { task.cancel() }
        backend.setPending([card("a")])
        await model.appDidBecomeActive()
        #expect(model.cards.map(\.id) == ["a"])
    }

    @Test func theForegroundDoesNotReadWhileOffline() async {
        let model = ApprovalsModel(backend: backend)
        let before = backend.pendingCalls
        await model.appDidBecomeActive()
        #expect(backend.pendingCalls == before)
    }

    @Test func aChangeIsReportedSoTheListCanFollow() async {
        let model = ApprovalsModel(backend: backend)
        var changes = 0
        model.didChange = { changes += 1 }
        model.apply(.asked(card("a")))
        model.apply(.done(requestId: "a"))
        #expect(changes == 2)
    }
}
