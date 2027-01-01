import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization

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
        var commandCapabilities: Set<String> = []
        var clearReplies: [Result<AssistantClearResult, any Error>] = []
        var wrapReplies: [Result<AssistantWrapupResult, any Error>] = []
        var clearIds: [String] = []
        var wrapIds: [String] = []
        var wrapped: AsyncStream<AssistantWrappedEvent>.Continuation?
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

    func setCommands(_ capabilities: Set<String>) {
        state.withLock { $0.commandCapabilities = capabilities }
    }

    func scriptClear(_ reply: Result<AssistantClearResult, any Error>) {
        state.withLock { $0.clearReplies.append(reply) }
    }

    func scriptWrap(_ reply: Result<AssistantWrapupResult, any Error>) {
        state.withLock { $0.wrapReplies.append(reply) }
    }

    var clearClientIds: [String] { state.withLock { $0.clearIds } }
    var wrapClientIds: [String] { state.withLock { $0.wrapIds } }

    /// True once the model has subscribed. An event emitted before that is dropped, so a test waits for
    /// this first: its listener is a separate Task that may not have run yet.
    var isListeningForWrapped: Bool { state.withLock { $0.wrapped != nil } }

    /// Sends an `assistant_wrapped` event to whoever listens.
    func emitWrapped(_ event: AssistantWrappedEvent) {
        _ = state.withLock { $0.wrapped }?.yield(event)
    }

    func supportsAssistantCommand(_ capability: String) async -> Bool {
        state.withLock { $0.commandCapabilities.contains(capability) }
    }

    func assistantClear(clientId: String, project: String) async throws -> AssistantClearResult {
        let reply = state.withLock { state -> Result<AssistantClearResult, any Error> in
            state.clearIds.append(clientId)
            return state.clearReplies.isEmpty
                ? .failure(TransportError.timeout) : state.clearReplies.removeFirst()
        }
        return try reply.get()
    }

    func assistantWrapup(clientId: String, project: String) async throws -> AssistantWrapupResult {
        let reply = state.withLock { state -> Result<AssistantWrapupResult, any Error> in
            state.wrapIds.append(clientId)
            return state.wrapReplies.isEmpty
                ? .failure(TransportError.timeout) : state.wrapReplies.removeFirst()
        }
        return try reply.get()
    }

    func assistantWrappedEvents() async -> AsyncStream<AssistantWrappedEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: AssistantWrappedEvent.self)
        state.withLock { $0.wrapped = continuation }
        return stream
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
