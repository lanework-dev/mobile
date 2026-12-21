import Foundation
import LaneworkProtocol
import LaneworkTransport

/// What the Assistant feature needs from the live client beyond `SessionsBackend`.
public protocol AssistantBackend: Sendable {
    func supportsAssistant() async -> Bool
    func assistantOpen(project: String) async throws -> AssistantOpenResult
    /// Whether the desktop named `assistant.start` in its last hello.
    func supportsAssistantStart() async -> Bool
    /// Creates the project's Assistant conversation. Signed, never queued: it needs a live socket.
    /// A retry with the same `clientId` replays the first answer.
    func assistantStart(clientId: String, project: String) async throws -> AssistantStartResult
    /// Whether the desktop named `capability` (`assistant.clear` or `assistant.wrapup`).
    func supportsAssistantCommand(_ capability: String) async -> Bool
    /// Starts a fresh conversation. Signed, never queued; the same `clientId` replays the answer.
    func assistantClear(clientId: String, project: String) async throws -> AssistantClearResult
    /// Writes the handoff, then starts fresh. `running` first; the end arrives as `assistantWrapped`
    /// events, or as `done` when the same `clientId` is sent again.
    func assistantWrapup(clientId: String, project: String) async throws -> AssistantWrapupResult
    /// How wrap-ups end (`assistant_wrapped`), sent to the asking device.
    func assistantWrappedEvents() async -> AsyncStream<AssistantWrappedEvent>
}

extension LaneworkClient: AssistantBackend {
    public func supportsAssistant() async -> Bool {
        desktopSupports(Capability.assistant)
    }

    public func assistantOpen(project: String) async throws -> AssistantOpenResult {
        try await request(AssistantOpenParams(project: project))
    }

    public func supportsAssistantStart() async -> Bool {
        desktopSupports(Capability.assistantStart)
    }

    public func assistantStart(clientId: String, project: String) async throws -> AssistantStartResult {
        try await request(AssistantStartParams(clientId: clientId, project: project))
    }
}

extension LaneworkClient {
    public func supportsAssistantCommand(_ capability: String) async -> Bool {
        desktopSupports(capability)
    }

    public func assistantClear(clientId: String, project: String) async throws -> AssistantClearResult {
        try await request(AssistantClearParams(clientId: clientId, project: project))
    }

    public func assistantWrapup(clientId: String, project: String) async throws -> AssistantWrapupResult {
        try await request(AssistantWrapupParams(clientId: clientId, project: project))
    }

    public func assistantWrappedEvents() async -> AsyncStream<AssistantWrappedEvent> {
        let events = events()
        let (stream, continuation) = AsyncStream.makeStream(of: AssistantWrappedEvent.self)
        let pump = Task {
            for await event in events {
                if case .assistantWrapped(let wrapped) = event { continuation.yield(wrapped) }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in pump.cancel() }
        return stream
    }
}
