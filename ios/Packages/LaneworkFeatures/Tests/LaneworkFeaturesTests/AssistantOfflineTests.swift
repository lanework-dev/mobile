import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Assistant: connection lost", .timeLimit(.minutes(3)))
struct AssistantOfflineTests {
    @Test func choosingAProjectOfflineFailsLoudlyAndReloadOpensItOnceBack() async {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        sessionsBackend.setProjects(
            [ProjectItem(id: "p1", name: "Alpha"), ProjectItem(id: "p2", name: "Beta")], pages: [:])
        for (project, conversation) in [("p1", "a1"), ("p2", "a2")] {
            assistantBackend.script(
                project: project,
                result: .success(
                    decoded(AssistantOpenResult.self, #"{"conversation":"\#(conversation)"}"#)))
        }
        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }
        sessionsBackend.emit(connectedState)
        await until("first project") { model.transcript?.conversation == "a1" }

        sessionsBackend.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { !model.isLive }
        await model.selectProject("p2")

        #expect(model.transcript == nil, "the old project's chat must not sit under the new name")
        #expect(model.phase == .failed("Your Mac is not reachable."))
        #expect(model.selectedProjectId == "p2")

        sessionsBackend.emit(connectedState)
        await until("opened the choice") { model.transcript?.conversation == "a2" }
        #expect(model.phase == .ready)
    }

    @Test func aProjectThatFailsToOpenReplacesTheChatWithTheError() async {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        sessionsBackend.setProjects(
            [ProjectItem(id: "p1", name: "Alpha"), ProjectItem(id: "p2", name: "Beta")], pages: [:])
        assistantBackend.script(
            project: "p1", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))
        assistantBackend.script(
            project: "p2", result: .failure(ErrorBody(code: .notReady, message: "x", retryable: true)))
        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: FakeSessionsCache(), now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }
        sessionsBackend.emit(connectedState)
        await until("first project") { model.transcript?.conversation == "a1" }

        await model.selectProject("p2")
        #expect(model.transcript == nil)
        guard case .failed = model.phase else {
            Issue.record("expected a failed phase")
            return
        }
    }

    @Test func offlineWithARunningTurnTheStatusIsUnknownNotRunning() async {
        let rig = TranscriptRig()
        rig.backend.script(
            subscribe: [
                .success(snapshotResult(seq: 1, turns: [turnJSON("t1", "user", "hi")], engine: "running"))
            ])
        let running = rig.start()
        await until("live") { rig.model.isLive }
        #expect(rig.model.state.isRunning)
        #expect(!rig.model.isRunStatusUnknown)

        rig.backend.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { !rig.model.isLive }
        #expect(rig.model.isRunStatusUnknown)
        running.cancel()
    }
}
