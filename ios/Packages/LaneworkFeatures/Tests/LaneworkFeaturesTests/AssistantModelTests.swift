import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

private final class FakeAssistantBackend: AssistantBackend, Sendable {
    private struct State {
        var supported = true
        var responses: [String: Result<AssistantOpenResult, ErrorBody>] = [:]
        var openedProjects: [String] = []
    }

    private let state = Mutex(State())

    func setSupported(_ supported: Bool) {
        state.withLock { $0.supported = supported }
    }

    func script(project: String, result: Result<AssistantOpenResult, ErrorBody>) {
        state.withLock { $0.responses[project] = result }
    }

    var openedProjects: [String] { state.withLock { $0.openedProjects } }

    func supportsAssistant() async -> Bool {
        state.withLock { $0.supported }
    }

    func assistantOpen(project: String) async throws -> AssistantOpenResult {
        let reply = state.withLock { state -> Result<AssistantOpenResult, ErrorBody> in
            state.openedProjects.append(project)
            return state.responses[project]
                ?? .failure(ErrorBody(code: .gone, message: "Not opened", retryable: false))
        }
        return try reply.get()
    }
}

@MainActor
@Suite("Assistant model")
struct AssistantModelTests {
    @Test func opensConversationAndCachesItPerDesktop() async throws {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        sessionsBackend.setProjects([ProjectItem(id: "p1", name: "Lanework")], pages: [:])
        assistantBackend.script(
            project: "p1",
            result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        sessionsBackend.emit(connectedState)
        await until("assistant ready") { model.phase == .ready }

        #expect(model.transcript?.conversation == "a1")
        #expect(model.transcript?.project == "p1")
        #expect(model.transcript?.row.projectName == "Lanework")
        #expect(model.transcript?.row.item.agent == "assistant")
        let cached = try await cache.assistantConversation(desktopId: "d1")
        #expect(cached == CachedAssistantConversation(project: "p1", conversation: "a1"))
        #expect(try await cache.assistantConversation(desktopId: "d2") == nil)
    }

    @Test func showsNotOpenedOnMacWhenDesktopReturnsGoneAndClearsStaleCache() async throws {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        cache.seed(projects: [ProjectItem(id: "p1", name: "Lanework")])
        cache.seed(
            assistant: CachedAssistantConversation(project: "p1", conversation: "stale"),
            desktopId: "d1")
        sessionsBackend.setProjects([ProjectItem(id: "p1", name: "Lanework")], pages: [:])
        assistantBackend.script(
            project: "p1",
            result: .failure(ErrorBody(code: .gone, message: "Not opened", retryable: false)))

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        await until("restored from cache") { model.phase == .ready }
        #expect(model.transcript?.conversation == "stale")

        sessionsBackend.emit(connectedState)
        await until("cleared on gone") { model.phase == .notOpenedOnMac }
        #expect(model.transcript == nil)
        #expect(try await cache.assistantConversation(desktopId: "d1") == nil)
    }

    @Test func showsUnsupportedWhenCapabilityIsMissing() async {
        let assistantBackend = FakeAssistantBackend()
        assistantBackend.setSupported(false)
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        sessionsBackend.emit(connectedState)
        await until("unsupported") { model.phase == .unsupported }
        #expect(assistantBackend.openedProjects.isEmpty)
    }

    @Test func offlineShowsSavedTranscriptAndQueuesSendToOutbox() async throws {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        cache.seed(projects: [ProjectItem(id: "p1", name: "Lanework")])
        cache.seed(
            assistant: CachedAssistantConversation(project: "p1", conversation: "a1"),
            desktopId: "d1")
        let snapshot: WireSnapshot = decoded(
            WireSnapshot.self,
            snapshotJSON(seq: 1, turns: [turnJSON("t1", "assistant", "Hello")]))
        cache.seed(
            transcript: CachedTranscript(state: TranscriptState(snapshot: snapshot), confirmedAt: fixedNow),
            conversation: "a1")

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        await until("ready from cache") { model.phase == .ready }
        let transcript = try #require(model.transcript)
        let transcriptTask = Task { await transcript.run() }
        defer { transcriptTask.cancel() }
        await until("cached turn loaded") { transcript.state.turns.count == 1 }

        sessionsBackend.script(send: [.failure(TransportError.notConnected)])
        transcript.draft = "Check status"
        await transcript.send()

        #expect(sessionsBackend.enqueued.map(\.conversation) == ["a1"])
        #expect(transcript.outgoing.first?.phase == .queued)
    }

    @Test func picksFirstOpenedProjectAndAllowsSwitching() async {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        sessionsBackend.setProjects(
            [
                ProjectItem(id: "p1", name: "Alpha"),
                ProjectItem(id: "p2", name: "Beta"),
            ], pages: [:])
        assistantBackend.script(
            project: "p1",
            result: .failure(ErrorBody(code: .gone, message: "Not opened", retryable: false)))
        assistantBackend.script(
            project: "p2",
            result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a2"}"#)))

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        sessionsBackend.emit(connectedState)
        await until("opened second project") { model.phase == .ready }
        #expect(model.selectedProjectId == "p2")
        #expect(model.transcript?.conversation == "a2")

        assistantBackend.script(
            project: "p1",
            result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))
        await model.selectProject("p1")
        #expect(model.selectedProjectId == "p1")
        #expect(model.transcript?.conversation == "a1")
        #expect(model.transcript?.row.projectName == "Alpha")
    }
}
