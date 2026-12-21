import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

final class FakeAssistantBackend: AssistantBackend, Sendable {
    private struct State {
        var supported = true
        var responses: [String: Result<AssistantOpenResult, ErrorBody>] = [:]
        var openedProjects: [String] = []
        var held: [String: AsyncStream<Void>] = [:]
        var startSupported = false
        var startReplies: [Result<AssistantStartResult, any Error>] = []
        var startIds: [String] = []
        var startHeld: [String: AsyncStream<Void>] = [:]
    }

    private let state = Mutex(State())

    func setSupported(_ supported: Bool) {
        state.withLock { $0.supported = supported }
    }

    func script(project: String, result: Result<AssistantOpenResult, ErrorBody>) {
        state.withLock { $0.responses[project] = result }
    }

    func setStartSupported(_ supported: Bool) {
        state.withLock { $0.startSupported = supported }
    }

    /// The next `assistantStart` answers with `reply`; replies are used in order.
    func scriptStart(_ reply: Result<AssistantStartResult, any Error>) {
        state.withLock { $0.startReplies.append(reply) }
    }

    var startClientIds: [String] { state.withLock { $0.startIds } }

    var openedProjects: [String] { state.withLock { $0.openedProjects } }

    /// The next `assistantOpen` for `project` waits until the returned closure is called.
    func hold(project: String) -> @Sendable () -> Void {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        state.withLock { $0.held[project] = stream }
        return { continuation.yield() }
    }

    /// The next `assistantStart` for `project` waits until the returned closure is called.
    func holdStart(project: String) -> @Sendable () -> Void {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        state.withLock { $0.startHeld[project] = stream }
        return { continuation.yield() }
    }

    func supportsAssistant() async -> Bool {
        state.withLock { $0.supported }
    }

    func supportsAssistantStart() async -> Bool {
        state.withLock { $0.startSupported }
    }

    func assistantStart(clientId: String, project: String) async throws -> AssistantStartResult {
        let gate = state.withLock { $0.startHeld.removeValue(forKey: project) }
        if let gate { for await _ in gate { break } }
        let reply = state.withLock { state -> Result<AssistantStartResult, any Error> in
            state.startIds.append(clientId)
            return state.startReplies.isEmpty
                ? .failure(TransportError.timeout) : state.startReplies.removeFirst()
        }
        return try reply.get()
    }

    func assistantOpen(project: String) async throws -> AssistantOpenResult {
        let gate = state.withLock { state -> AsyncStream<Void>? in
            state.openedProjects.append(project)
            return state.held.removeValue(forKey: project)
        }
        if let gate { for await _ in gate { break } }
        let reply = state.withLock { state -> Result<AssistantOpenResult, ErrorBody> in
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

    @Test func offlineWithNothingSavedSaysTheMacIsNotReachableNotNotOpened() async {
        let sessionsBackend = FakeSessionsBackend()
        let offline = AssistantModel(
            desktopId: "d1", backend: FakeAssistantBackend(), sessionsBackend: sessionsBackend,
            cache: FakeSessionsCache(), now: { fixedNow })
        let task = Task { await offline.run() }
        defer { task.cancel() }

        sessionsBackend.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { offline.phase != .loading }
        #expect(offline.phase == .failed("Your Mac is not reachable."))
        #expect(offline.transcript == nil)
        #expect(!offline.isLive)
    }

    @Test func offlineKeepsTheSavedTranscriptInsteadOfAnError() async {
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        cache.seed(projects: [ProjectItem(id: "p1", name: "Lanework")])
        cache.seed(
            assistant: CachedAssistantConversation(project: "p1", conversation: "a1"), desktopId: "d1")
        let model = AssistantModel(
            desktopId: "d1", backend: FakeAssistantBackend(), sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        await until("ready from cache") { model.phase == .ready }
        sessionsBackend.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { !model.isLive }
        #expect(model.phase == .ready)
        #expect(model.transcript?.conversation == "a1")
    }

    @Test func aProjectPickedWhileARefreshIsOpeningAnotherWins() async {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        sessionsBackend.setProjects(
            [ProjectItem(id: "p1", name: "Alpha"), ProjectItem(id: "p2", name: "Beta")], pages: [:])
        assistantBackend.script(
            project: "p1", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))
        assistantBackend.script(
            project: "p2", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a2"}"#)))
        let releaseFirst = assistantBackend.hold(project: "p1")

        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }

        // The refresh starts opening p1 and waits on it.
        sessionsBackend.emit(connectedState)
        await until("p1 requested") { assistantBackend.openedProjects == ["p1"] }

        await model.selectProject("p2")
        #expect(model.transcript?.conversation == "a2")

        // The slow p1 answer arrives last and must not take the screen back.
        releaseFirst()
        await until("p1 answered") { assistantBackend.openedProjects.count == 2 }
        await Task.yield()
        #expect(model.selectedProjectId == "p2")
        #expect(model.transcript?.conversation == "a2")
        let saved = try? await cache.assistantConversation(desktopId: "d1")
        #expect(saved == CachedAssistantConversation(project: "p2", conversation: "a2"))
    }

    @Test func switchingAProjectShowsProgressUntilItOpens() async {
        let assistantBackend = FakeAssistantBackend()
        let sessionsBackend = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        sessionsBackend.setProjects(
            [ProjectItem(id: "p1", name: "Alpha"), ProjectItem(id: "p2", name: "Beta")], pages: [:])
        assistantBackend.script(
            project: "p1", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))
        assistantBackend.script(
            project: "p2", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a2"}"#)))
        let model = AssistantModel(
            desktopId: "d1", backend: assistantBackend, sessionsBackend: sessionsBackend,
            cache: cache, now: { fixedNow })
        let task = Task { await model.run() }
        defer { task.cancel() }
        sessionsBackend.emit(connectedState)
        await until("p1 open") { model.transcript?.conversation == "a1" }
        #expect(!model.isSwitchingProject)

        let release = assistantBackend.hold(project: "p2")
        let pick = Task { await model.selectProject("p2") }
        await until("switching") { model.isSwitchingProject }
        release()
        await pick.value
        #expect(!model.isSwitchingProject)
        #expect(model.transcript?.conversation == "a2")
    }
}

@Suite("Assistant greeting")
struct AssistantGreetingTests {
    @Test func greetsTheOwnerByFirstName() {
        #expect(AssistantGreeting.text(desktopName: "Phuong Phung's Mac") == "Hi, Phuong")
        #expect(AssistantGreeting.text(desktopName: "Phuong's Mac") == "Hi, Phuong")
        #expect(AssistantGreeting.text(desktopName: "fuongz-m1.local") == "Hi there")
        #expect(AssistantGreeting.text(desktopName: nil) == "Hi there")
    }

    @Test func theAvatarTakesTheOwnersInitials() {
        #expect(AssistantGreeting.avatarName(desktopName: "Phuong Phung's Mac") == "Phuong Phung")
        #expect(AssistantGreeting.avatarName(desktopName: nil) == "")
    }

    @Test func suggestionsNameTheProject() {
        let named = AssistantGreeting.suggestions(projectName: "Alpha")
        #expect(named.count == 3)
        #expect(named.allSatisfy { $0.title.contains("in Alpha") })
        #expect(AssistantGreeting.suggestions(projectName: nil).allSatisfy { !$0.title.contains(" in ") })
    }
}
