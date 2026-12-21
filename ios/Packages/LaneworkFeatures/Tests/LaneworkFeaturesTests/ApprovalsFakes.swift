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
