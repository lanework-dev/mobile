import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Assistant: start", .timeLimit(.minutes(3)))
struct AssistantStartTests {
    /// A model whose Mac never opened the Assistant (`gone`) and, by default, can start it.
    @MainActor private struct Rig {
        let backend = FakeAssistantBackend()
        let sessions = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        let model: AssistantModel

        init(canStart: Bool = true) {
            backend.setStartSupported(canStart)
            sessions.setProjects(
                [ProjectItem(id: "p1", name: "Lanework"), ProjectItem(id: "p2", name: "Other")],
                pages: [:])
            model = AssistantModel(
                desktopId: "d1", backend: backend, sessionsBackend: sessions, cache: cache,
                now: { fixedNow })
        }
    }

    private func started(_ conversation: String, created: Bool) -> AssistantStartResult {
        decoded(AssistantStartResult.self, #"{"conversation":"\#(conversation)","created":\#(created)}"#)
    }

    private func failure(_ code: ErrorCode) -> ErrorBody {
        ErrorBody(code: code, message: "x", retryable: false)
    }

    @Test(arguments: [true, false])
    func tapOpensTheReturnedConversation(created: Bool) async throws {
        let rig = Rig()
        rig.backend.scriptStart(.success(started("a9", created: created)))
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }
        #expect(rig.model.canStart)

        await rig.model.startAssistant()

        #expect(rig.model.phase == .ready)
        #expect(rig.model.start == .idle)
        #expect(rig.model.transcript?.conversation == "a9")
        let cached = try await rig.cache.assistantConversation(desktopId: "d1")
        #expect(cached == CachedAssistantConversation(project: "p1", conversation: "a9"))
    }

    @Test(arguments: [
        (ErrorCode.forbiddenScope, "This phone is not allowed to do that."),
        (ErrorCode.gone, "This project is not shared with your phone any more."),
        (ErrorCode.internal, "Your Mac could not start the Assistant. Check its model."),
        (ErrorCode.unsupportedCapability, "Update Lanework on your Mac to start the Assistant."),
    ])
    func eachErrorShowsItsMessage(code: ErrorCode, message: String) async {
        let rig = Rig()
        rig.backend.scriptStart(.failure(failure(code)))
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }

        await rig.model.startAssistant()

        #expect(rig.model.start == .failed(message))
        #expect(rig.model.phase == .notOpenedOnMac)
    }

    @Test func timeoutThenRetryReusesTheClientId() async {
        let rig = Rig()
        rig.backend.scriptStart(.failure(TransportError.timeout))
        rig.backend.scriptStart(.success(started("a9", created: true)))
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }

        await rig.model.startAssistant()
        #expect(rig.model.start == .failed("Your Mac did not answer. Try again."))
        await rig.model.startAssistant()

        let ids = rig.backend.startClientIds
        #expect(ids.count == 2)
        #expect(ids.first == ids.last, "a lost answer must not make a second conversation")
        #expect(rig.model.phase == .ready)
    }

    @Test func offlineStartsNothing() async {
        let rig = Rig()
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }
        rig.sessions.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { !rig.model.isLive }

        await rig.model.startAssistant()

        #expect(rig.backend.startClientIds.isEmpty, "nothing is sent and nothing waits in the outbox")
        #expect(rig.model.start == .idle)
    }

    @Test func aMacWithoutTheCapabilityOffersNoButton() async {
        let rig = Rig(canStart: false)
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }

        #expect(!rig.model.canStart)
        await rig.model.startAssistant()
        #expect(rig.backend.startClientIds.isEmpty)
    }

    @Test func changingProjectResetsTheButton() async {
        let rig = Rig()
        rig.backend.scriptStart(.failure(failure(.internal)))
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }
        await rig.model.startAssistant()
        guard case .failed = rig.model.start else {
            Issue.record("expected a failure")
            return
        }

        await rig.model.selectProject("p2")

        #expect(rig.model.start == .idle)
        #expect(rig.model.canStart)
        rig.backend.scriptStart(.failure(failure(.internal)))
        await rig.model.startAssistant()
        let ids = rig.backend.startClientIds
        #expect(ids.count == 2)
        #expect(ids.first != ids.last, "the new project gets its own key")
    }

    @Test func aLateStartOfTheOldProjectLeavesTheNewOneAlone() async {
        let rig = Rig()
        let release = rig.backend.holdStart(project: "p1")
        rig.backend.scriptStart(.success(started("a1", created: true)))
        let task = Task { await rig.model.run() }
        defer { task.cancel() }
        rig.sessions.emit(connectedState)
        await until("not opened") { rig.model.phase == .notOpenedOnMac }
        let starting = Task { await rig.model.startAssistant() }
        await until("starting") { rig.model.start == .starting }

        await rig.model.selectProject("p2")
        #expect(rig.model.start == .idle)
        release()
        await finish(starting, "starting")

        #expect(rig.model.start == .idle)
        #expect(rig.model.phase == .notOpenedOnMac)
        #expect(rig.model.transcript == nil)
    }
}
