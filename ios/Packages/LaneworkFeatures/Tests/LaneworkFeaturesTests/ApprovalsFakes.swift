// swiftlint:disable opening_brace
// swift-format wraps long signatures with the brace on its own line.
import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization

@testable import LaneworkFeatures

// Fake values only: no real prompt, id or key.

func card(
    _ id: String, tool: String = "Bash", preview: String = "swift test", managed: Bool = false,
    questions: Bool = false, askedAt: String = "2026-12-17T10:00:00.000Z"
) -> PermissionCardView {
    let extra =
        questions
        ? #","questions":[{"question":"Which one?","header":"Pick","options":[],"multiSelect":false}]"# : ""
    return decoded(
        PermissionCardView.self,
        """
        {"requestId":"\(id)","project":"p1","conversation":"c1","tool":"\(tool)","preview":"\(preview)",\
        "truncated":false,"askedAt":"\(askedAt)","managed":\(managed)\(extra)}
        """)
}

/// A scripted desktop for approvals.
final class FakeApprovalsBackend: ApprovalsBackend, Sendable {
    private struct State {
        var pending: [PermissionCardView] = []
        var pendingError: (any Error)?
        var answerResults: [Result<Void, any Error>] = []
        var answerCalls: [PermissionAnswerRequest] = []
        var gate: AsyncStream<Void>?
        var pendingCalls = 0
        var lastState: ConnectionState?
        var stateSinks: [AsyncStream<ConnectionState>.Continuation] = []
        var eventSinks: [AsyncStream<ApprovalEvent>.Continuation] = []
    }

    private let state = Mutex(State())

    func setPending(_ cards: [PermissionCardView]) { state.withLock { $0.pending = cards } }
    func failPending(_ error: (any Error)?) { state.withLock { $0.pendingError = error } }
    func script(answer results: [Result<Void, any Error>]) { state.withLock { $0.answerResults = results } }
    var answerCalls: [PermissionAnswerRequest] { state.withLock { $0.answerCalls } }

    /// The next `answer` waits until `releaseAnswer()`.
    private let gateSource = AsyncStream.makeStream(of: Void.self)
    func holdAnswer() { state.withLock { $0.gate = gateSource.stream } }
    func releaseAnswer() { gateSource.continuation.yield() }

    var pendingCalls: Int { state.withLock { $0.pendingCalls } }

    /// Pushes a state to every `states()` stream, as the live client does.
    func send(_ connection: ConnectionState) {
        state.withLock {
            $0.lastState = connection
            $0.stateSinks.forEach { $0.yield(connection) }
        }
    }

    /// Pushes an event to every `approvalEvents()` stream.
    func send(_ event: ApprovalEvent) {
        state.withLock { $0.eventSinks.forEach { $0.yield(event) } }
    }

    func states() async -> AsyncStream<ConnectionState> {
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionState.self)
        // Like the live client, a late subscriber sees the current state first.
        state.withLock {
            if let last = $0.lastState { continuation.yield(last) }
            $0.stateSinks.append(continuation)
        }
        return stream
    }

    func approvalEvents() async -> AsyncStream<ApprovalEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: ApprovalEvent.self)
        state.withLock { $0.eventSinks.append(continuation) }
        return stream
    }

    func pendingApprovals() async throws -> [PermissionCardView] {
        try state.withLock {
            $0.pendingCalls += 1
            if let error = $0.pendingError { throw error }
            return $0.pending
        }
    }

    func answer(_ params: PermissionAnswerRequest) async throws {
        let gate = state.withLock { state -> AsyncStream<Void>? in
            state.answerCalls.append(params)
            defer { state.gate = nil }
            return state.gate
        }
        if let gate { for await _ in gate { break } }
        let next = state.withLock { state -> Result<Void, any Error> in
            state.answerResults.isEmpty ? .success(()) : state.answerResults.removeFirst()
        }
        try next.get()
    }
}

/// A whole desktop client for `AppModel`: the connection fake plus scripted sessions and approvals,
/// and an Assistant that is not supported. Every call goes to the part that owns it.
final class FakeDesktopClient: DesktopClient, Sendable {
    let connection: FakeConnection
    let sessionsBackend: FakeSessionsBackend
    let approvalsBackend: FakeApprovalsBackend

    private struct AssistantUnavailable: Error {}

    /// `states()` is one method for the connection, sessions and approvals alike, and the fake
    /// connection has a single stream: this fans it out so every consumer sees every state.
    private let sinks = Mutex<(pump: Task<Void, Never>?, all: [AsyncStream<ConnectionState>.Continuation])>(
        (nil, []))

    init(
        _ connection: FakeConnection = FakeConnection(),
        sessions: FakeSessionsBackend = FakeSessionsBackend(),
        approvals: FakeApprovalsBackend = FakeApprovalsBackend()
    ) {
        self.connection = connection
        sessionsBackend = sessions
        approvalsBackend = approvals
    }

    // DesktopConnection
    func states() async -> AsyncStream<ConnectionState> {
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionState.self)
        let source = await connection.states()
        sinks.withLock { held in
            held.all.append(continuation)
            guard held.pump == nil else { return }
            held.pump = Task { [weak self] in
                for await state in source { self?.sinks.withLock { $0.all.forEach { $0.yield(state) } } }
            }
        }
        return stream
    }
    func notices() async -> AsyncStream<TransportNotice> { await connection.notices() }
    func start() async { await connection.start() }
    func stop() async { await connection.stop() }
    func resume() async { await connection.resume() }
    func appDidBecomeActive() async { await connection.appDidBecomeActive() }
    func clearOutbox() async { await connection.clearOutbox() }
    func supportsDeviceRevoke() async -> Bool { await connection.supportsDeviceRevoke() }
    func revokeThisDevice() async throws { try await connection.revokeThisDevice() }

    // SessionsBackend
    func transcriptUpdates() async -> AsyncStream<TranscriptUpdate> {
        await sessionsBackend.transcriptUpdates()
    }
    func projects() async throws -> [ProjectItem] { try await sessionsBackend.projects() }
    func sessions(project: String, cursor: String?) async throws -> SessionsListResult {
        try await sessionsBackend.sessions(project: project, cursor: cursor)
    }
    func subscribe(project: String, conversation: String, after: Int?) async throws
        -> SubscribeReply
    {
        try await sessionsBackend.subscribe(project: project, conversation: conversation, after: after)
    }
    func unsubscribe(subscription: String) async {
        await sessionsBackend.unsubscribe(subscription: subscription)
    }
    func send(_ params: SessionsSendParams) async throws -> SessionsSendResult {
        try await sessionsBackend.send(params)
    }
    func stop(_ params: SessionsStopParams) async throws { try await sessionsBackend.stop(params) }
    func enqueueSend(_ params: SessionsSendParams) async throws {
        try await sessionsBackend.enqueueSend(params)
    }
    func queuedSends(conversation: String) async -> [QueuedSend] {
        await sessionsBackend.queuedSends(conversation: conversation)
    }
    func earlier(project: String, conversation: String, before: String) async throws
        -> SessionsEarlierResult
    {
        try await sessionsBackend.earlier(project: project, conversation: conversation, before: before)
    }
    func settledSends(conversation: String) async -> [SettledSend] {
        await sessionsBackend.settledSends(conversation: conversation)
    }
    func forgetSettled(clientId: String) async {
        await sessionsBackend.forgetSettled(clientId: clientId)
    }
    func heldSends(conversation: String) async -> [HeldSendRecord] {
        await sessionsBackend.heldSends(conversation: conversation)
    }
    func recordHeld(sendId: String, params: SessionsSendParams) async {
        await sessionsBackend.recordHeld(sendId: sendId, params: params)
    }
    func forgetHeld(clientId: String) async { await sessionsBackend.forgetHeld(clientId: clientId) }

    // ApprovalsBackend
    func approvalEvents() async -> AsyncStream<ApprovalEvent> { await approvalsBackend.approvalEvents() }
    func pendingApprovals() async throws -> [PermissionCardView] {
        try await approvalsBackend.pendingApprovals()
    }
    func answer(_ params: PermissionAnswerRequest) async throws { try await approvalsBackend.answer(params) }

    // AssistantBackend
    func supportsAssistant() async -> Bool { false }
    func assistantOpen(project: String) async throws -> AssistantOpenResult { throw AssistantUnavailable() }
    func supportsAssistantStart() async -> Bool { false }
    func assistantStart(clientId: String, project: String) async throws -> AssistantStartResult {
        throw AssistantUnavailable()
    }
    func supportsAssistantCommand(_ capability: String) async -> Bool { false }
    func assistantClear(clientId: String, project: String) async throws -> AssistantClearResult {
        throw AssistantUnavailable()
    }
    func assistantWrapup(clientId: String, project: String) async throws -> AssistantWrapupResult {
        throw AssistantUnavailable()
    }
    func assistantWrappedEvents() async -> AsyncStream<AssistantWrappedEvent> { AsyncStream { $0.finish() } }
}
// swiftlint:enable opening_brace
