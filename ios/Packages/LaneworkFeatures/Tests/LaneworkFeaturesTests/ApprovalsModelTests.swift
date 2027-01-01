import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Approvals", .timeLimit(.minutes(3)))
struct ApprovalsModelTests {
    private let backend = FakeApprovalsBackend()

    private func makeModel(_ cards: [PermissionCardView], connected: Bool = true) async -> ApprovalsModel {
        backend.setPending(cards)
        let model = ApprovalsModel(backend: backend)
        model.connectionChanged(connected ? connectedState : .waiting(attempt: 1, delay: .seconds(1)))
        await model.refresh()
        return model
    }

    @Test func listsWaitingCardsOldestFirst() async {
        let model = await makeModel([
            card("b", askedAt: "2026-12-17T10:05:00Z"), card("a", askedAt: "2026-12-17T10:00:00Z"),
        ])
        #expect(model.cards.map(\.id) == ["a", "b"])
        #expect(model.count == 2)
        #expect(model.phase == .loaded)
    }

    @Test func allowOnceSendsOnlyTheDecisionAndRemovesTheCard() async {
        let model = await makeModel([card("a"), card("b")])
        await model.answer(model.cards[0], .allowOnce)
        let call = backend.answerCalls.first
        #expect(backend.answerCalls.count == 1)
        #expect(call?.decision == .allowOnce)
        #expect(call?.requestId == "a")
        #expect(call?.message == nil)
        #expect(call?.answers == nil)
        #expect(model.cards.map(\.id) == ["b"])
        #expect(model.notice == nil)
    }

    @Test func denySendsDeny() async {
        let model = await makeModel([card("a")])
        await model.answer(model.cards[0], .deny)
        #expect(backend.answerCalls.first?.decision == .deny)
        #expect(model.cards.isEmpty)
    }

    @Test func offlineBlocksAndSendsNothing() async {
        let model = await makeModel([card("a")], connected: false)
        let item = model.cards[0]
        #expect(model.block(for: item) == .offline)
        #expect(!model.canAnswer(item))
        await model.answer(item, .allowOnce)
        #expect(backend.answerCalls.isEmpty)
        #expect(model.cards.count == 1)
    }

    @Test func goneRemovesTheCardAndShowsTheNotice() async {
        let model = await makeModel([card("a")])
        backend.script(answer: [.failure(errorBody(.gone))])
        await model.answer(model.cards[0], .allowOnce)
        #expect(model.cards.isEmpty)
        #expect(model.notice == .answeredOnMac)
        #expect(model.notice?.message == "Answered on your Mac")
    }

    @Test func aCardAnsweredOnTheMacLeavesWithTheNotice() async {
        let model = await makeModel([card("a")])
        model.apply(.done(requestId: "a"))
        #expect(model.cards.isEmpty)
        #expect(model.notice == .answeredOnMac)
        model.dismissNotice()
        #expect(model.notice == nil)
    }

    @Test func aManagedCardIsReadOnly() async throws {
        let model = await makeModel([card("a", managed: true)])
        let item = model.cards[0]
        #expect(model.block(for: item) == .managed)
        await model.answer(item, .deny)
        #expect(backend.answerCalls.isEmpty)
        try #require(model.cards.count == 1)
    }

    @Test func aQuestionCardIsNotAnsweredWithBareAllowOrDeny() async {
        let model = await makeModel([card("q", questions: true)])
        #expect(model.block(for: model.cards[0]) == nil)
        await model.answer(model.cards[0], .allowOnce)
        await model.answer(model.cards[0], .deny)
        #expect(backend.answerCalls.isEmpty)
    }

    @Test func answeringAQuestionCardSendsAnswersAndShowsAnsweredNotice() async {
        let model = await makeModel([card("q", questions: true)])
        let answers = ["Which one?": "bun"]
        await model.answer(model.cards[0], answers: answers)
        let call = backend.answerCalls.first
        #expect(backend.answerCalls.count == 1)
        #expect(call?.decision == .allowOnce)
        #expect(call?.requestId == "q")
        #expect(call?.answers == answers)
        #expect(model.cards.isEmpty)
        #expect(model.notice == .answered)
        #expect(model.notice?.message == "Answered")
    }

    @Test func skippingAQuestionCardSendsDenyWithoutAnswers() async {
        let model = await makeModel([card("q", questions: true)])
        await model.skip(model.cards[0])
        let call = backend.answerCalls.first
        #expect(backend.answerCalls.count == 1)
        #expect(call?.decision == .deny)
        #expect(call?.answers == nil)
        #expect(model.cards.isEmpty)
        #expect(model.notice == .answered)
    }

    @Test func retryingTheSameQuestionAnswerReusesTheClientId() async throws {
        let model = await makeModel([card("q", questions: true)])
        let answers = ["Which one?": "bun"]
        backend.script(answer: [.failure(TransportError.timeout)])
        await model.answer(model.cards[0], answers: answers)
        await model.answer(model.cards[0], answers: answers)
        let ids = backend.answerCalls.map(\.clientId)
        try #require(ids.count == 2)
        #expect(ids[0] == ids[1])
        #expect(model.cards.isEmpty)
    }

    @Test func emptyAnswersAreNotSentForQuestionCard() async {
        let model = await makeModel([card("q", questions: true)])
        await model.answer(model.cards[0], answers: [:])
        #expect(backend.answerCalls.isEmpty)
        #expect(model.cards.count == 1)
    }

    @Test func cancelledFaceIDShowsACalmMessageAndKeepsTheCard() async throws {
        let model = await makeModel([card("a")])
        backend.script(answer: [.failure(TransportError.authenticationCancelled)])
        await model.answer(model.cards[0], .allowOnce)
        try #require(model.cards.count == 1)
        #expect(model.failures["a"] == "Face ID was cancelled. Nothing was sent.")
        #expect(model.notice == nil)
        #expect(model.canAnswer(model.cards[0]))
    }

    @Test func aRetryOfTheSameDecisionReusesTheClientId() async throws {
        let model = await makeModel([card("a")])
        backend.script(answer: [.failure(TransportError.timeout)])
        await model.answer(model.cards[0], .allowOnce)
        await model.answer(model.cards[0], .allowOnce)
        let ids = backend.answerCalls.map(\.clientId)
        try #require(ids.count == 2)
        #expect(ids[0] == ids[1])
        #expect(model.cards.isEmpty)
    }

    @Test func aDoubleTapSendsOneAnswer() async {
        let model = await makeModel([card("a")])
        backend.holdAnswer()
        let item = model.cards[0]
        let first = Task { await model.answer(item, .allowOnce) }
        await until("the answer is sent") { !backend.answerCalls.isEmpty }
        #expect(model.answering.contains("a"))
        #expect(!model.canAnswer(item))
        await model.answer(item, .deny)
        await model.answer(item, .allowOnce)
        backend.releaseAnswer()
        await finish(first, "first")
        #expect(backend.answerCalls.count == 1)
        #expect(model.answering.isEmpty)
        #expect(model.cards.isEmpty)
    }

    @Test func aFailedReadKeepsTheCardsAndSaysSo() async {
        let model = await makeModel([card("a")])
        backend.failPending(TransportError.notConnected)
        await model.refresh()
        #expect(model.cards.count == 1)
        #expect(model.phase == .failed("Your Mac is not reachable. Nothing was sent."))
    }

    @Test func aNewCardArrivesOnceAndTheCountFollows() async {
        let model = await makeModel([])
        model.apply(.asked(card("a")))
        model.apply(.asked(card("a")))
        #expect(model.count == 1)
    }
}

/// A backend whose client asks Face ID before it signs Allow once (or not), like `LaneworkClient`.
private struct StepUpBackend: ApprovalsBackend, AllowOnceStepUpReporting {
    let inner: FakeApprovalsBackend
    let allowOnceAsksFaceID: Bool

    func states() async -> AsyncStream<ConnectionState> { await inner.states() }
    func approvalEvents() async -> AsyncStream<ApprovalEvent> { await inner.approvalEvents() }
    func pendingApprovals() async throws -> [PermissionCardView] { try await inner.pendingApprovals() }
    func answer(_ params: PermissionAnswerRequest) async throws { try await inner.answer(params) }
}

@MainActor
@Suite("Approvals: the Face ID label is honest", .timeLimit(.minutes(3)))
struct ApprovalsFaceIDLabelTests {
    private let backend = FakeApprovalsBackend()

    private func makeModel(_ cards: [PermissionCardView], asks: Bool) async -> ApprovalsModel {
        backend.setPending(cards)
        let model = ApprovalsModel(backend: StepUpBackend(inner: backend, allowOnceAsksFaceID: asks))
        model.connectionChanged(connectedState)
        await model.refresh()
        return model
    }

    @Test func aBackendThatCannotSayNeverClaimsFaceID() async {
        backend.setPending([card("a")])
        let model = ApprovalsModel(backend: backend)
        #expect(!model.allowOnceAsksFaceID)
    }

    @Test func nothingIsConfirmedBeforeATap() async {
        let model = await makeModel([card("a")], asks: true)
        #expect(model.allowOnceAsksFaceID)
        #expect(model.confirmedWithFaceID.isEmpty)
    }

    @Test func aRefusalAfterASteppedUpAllowOnceSaysConfirmed() async {
        let model = await makeModel([card("a")], asks: true)
        backend.script(answer: [.failure(ErrorBody(code: .rateLimited, message: "x", retryable: true))])
        await model.answer(model.cards[0], .allowOnce)
        #expect(model.confirmedWithFaceID == ["a"])
        #expect(model.failures["a"] != nil)
    }

    @Test func aCancelledCheckIsNotConfirmed() async {
        let model = await makeModel([card("a")], asks: true)
        backend.script(answer: [.failure(TransportError.authenticationCancelled)])
        await model.answer(model.cards[0], .allowOnce)
        #expect(model.confirmedWithFaceID.isEmpty)
        #expect(model.failures["a"] == "Face ID was cancelled. Nothing was sent.")
    }

    @Test func denyNeverSaysConfirmed() async {
        let model = await makeModel([card("a")], asks: true)
        backend.script(answer: [.failure(ErrorBody(code: .rateLimited, message: "x", retryable: true))])
        await model.answer(model.cards[0], .deny)
        #expect(model.confirmedWithFaceID.isEmpty)
    }

    @Test func aQuestionAnswerNeverSaysConfirmed() async {
        let model = await makeModel([card("q", questions: true)], asks: true)
        backend.script(answer: [.failure(ErrorBody(code: .rateLimited, message: "x", retryable: true))])
        await model.answer(model.cards[0], answers: ["Which one?": "A"])
        #expect(model.confirmedWithFaceID.isEmpty)
    }

    @Test func withoutAStepUpAllowOnceNeverSaysConfirmed() async {
        let model = await makeModel([card("a")], asks: false)
        backend.script(answer: [.failure(ErrorBody(code: .rateLimited, message: "x", retryable: true))])
        await model.answer(model.cards[0], .allowOnce)
        #expect(model.confirmedWithFaceID.isEmpty)
    }
}
