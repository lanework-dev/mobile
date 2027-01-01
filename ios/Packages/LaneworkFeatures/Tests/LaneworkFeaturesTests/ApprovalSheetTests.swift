import LaneworkProtocol
import Testing

@testable import LaneworkFeatures

extension Tag {
    /// Tests that put a SwiftUI view into a real `UIWindow`. They are the slow ones (a second or
    /// more each), so a quick local run can leave them out with `--skip-tag uikit`.
    @Tag static var uikit: Self
}

/// `ApprovalSheetView` closes itself when `model.cards` no longer holds its card
/// (`onChange(of: isWaiting)`). A test window has no display link, so a presented sheet never
/// finishes animating in and a dismissal cannot be observed; these tests hold the data that
/// decision reads: the card leaves the model exactly when it is answered or taken elsewhere.
@MainActor
@Suite("Approval sheet: when its card is still waiting", .timeLimit(.minutes(3)))
struct ApprovalSheetTests {
    private let backend = FakeApprovalsBackend()

    private func start(_ model: ApprovalsModel) -> Task<Void, Never> {
        let run = Task { await model.run() }
        backend.send(connectedState)
        return run
    }

    @Test func theCardLeavesTheModelWhenItIsAnsweredOnTheMac() async {
        backend.setPending([card("a")])
        let model = ApprovalsModel(backend: backend)
        let run = start(model)
        defer { run.cancel() }
        await until("card loaded") { model.cards.map(\.id) == ["a"] }

        backend.send(.done(requestId: "a"))
        await until("card gone") { model.cards.first(where: { $0.id == "a" }) == nil }
    }

    @Test func anotherCardLeavingKeepsThisOneWaiting() async {
        backend.setPending([card("a"), card("b")])
        let model = ApprovalsModel(backend: backend)
        let run = start(model)
        defer { run.cancel() }
        await until("cards loaded") { model.cards.count == 2 }

        backend.send(.done(requestId: "b"))
        await until("other card gone") { model.cards.map(\.id) == ["a"] }
        #expect(model.cards.first(where: { $0.id == "a" }) != nil)
    }
}
