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
