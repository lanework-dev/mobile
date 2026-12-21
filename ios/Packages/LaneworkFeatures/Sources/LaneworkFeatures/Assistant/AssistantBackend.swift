import Foundation
import LaneworkProtocol
import LaneworkTransport

/// What the Assistant feature needs from the live client beyond `SessionsBackend`.
public protocol AssistantBackend: Sendable {
    func supportsAssistant() async -> Bool
    func assistantOpen(project: String) async throws -> AssistantOpenResult
}

extension LaneworkClient: AssistantBackend {
    public func supportsAssistant() async -> Bool {
        desktopSupports(Capability.assistant)
    }

    public func assistantOpen(project: String) async throws -> AssistantOpenResult {
        try await request(AssistantOpenParams(project: project))
    }
}
