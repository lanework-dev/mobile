import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// The Assistant tab: resolves the Mac's Assistant conversation, caches it per desktop, and
/// drives its transcript through the shared `TranscriptModel`.
@MainActor
@Observable
public final class AssistantModel {
    public enum Phase: Equatable {
        case loading
        case ready
        case notOpenedOnMac
        case unsupported
        case failed(String)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var transcript: TranscriptModel?
    public private(set) var projects: [ProjectItem] = []
    public private(set) var selectedProjectId: String?
    public private(set) var isLive = false

    private let desktopId: String
    private let backend: any AssistantBackend
    private let sessionsBackend: any SessionsBackend
    private let cache: any SessionsCaching
    private let now: @Sendable () -> Date
    private var loadedCache = false

    public init(
        desktopId: String,
        backend: any AssistantBackend,
        sessionsBackend: any SessionsBackend,
        cache: any SessionsCaching,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.desktopId = desktopId
        self.backend = backend
        self.sessionsBackend = sessionsBackend
        self.cache = cache
        self.now = now
    }

    /// Loads any cached Assistant conversation, then resolves it live whenever the socket connects.
    public func run() async {
        await loadCache()
        for await state in await sessionsBackend.states() {
            switch state {
            case .connected:
                isLive = true
                await refresh()
            case .waiting, .stopped:
                isLive = false
                if transcript == nil, phase == .loading {
                    phase = .notOpenedOnMac
                }
            case .idle, .connecting:
                isLive = false
            }
        }
    }

    /// Re-checks Assistant availability and opens the conversation on the Mac.
    public func refresh() async {
        guard await backend.supportsAssistant() else {
            if transcript == nil { phase = .unsupported }
            return
        }
        do {
            let fetchedProjects = try await sessionsBackend.projects()
            projects = fetchedProjects
            try? await cache.replaceProjects(desktopId: desktopId, fetchedProjects, at: now())
            guard !fetchedProjects.isEmpty else {
                try? await cache.clearAssistantConversation(desktopId: desktopId, at: now())
                transcript = nil
                phase = .notOpenedOnMac
                return
            }
            if let chosen = selectedProjectId, fetchedProjects.contains(where: { $0.id == chosen }) {
                await openProject(chosen)
            } else {
                await openFirstAvailable(in: fetchedProjects)
            }
        } catch {
            if transcript == nil { phase = .failed(SessionsMessage.text(for: error)) }
        }
    }

    /// Switches which project's Assistant conversation is shown.
    public func selectProject(_ projectId: String) async {
        guard projects.contains(where: { $0.id == projectId }) else { return }
        selectedProjectId = projectId
        if isLive {
            await openProject(projectId)
        }
    }

    private func loadCache() async {
        guard !loadedCache else { return }
        loadedCache = true
        let cachedProjects = (try? await cache.projects(desktopId: desktopId)) ?? []
        if projects.isEmpty, !cachedProjects.isEmpty {
            projects = cachedProjects
        }
        guard let cached = try? await cache.assistantConversation(desktopId: desktopId),
            transcript == nil
        else { return }
        selectedProjectId = cached.project
        transcript = makeTranscript(project: cached.project, conversation: cached.conversation)
        phase = .ready
    }

    private func openFirstAvailable(in projects: [ProjectItem]) async {
        for project in projects {
            do {
                let result = try await backend.assistantOpen(project: project.id)
                await applyOpened(project: project.id, conversation: result.conversation)
                return
            } catch let error as ErrorBody where error.code == .gone {
                continue
            } catch {
                await handleOpenError(error)
                return
            }
        }
        try? await cache.clearAssistantConversation(desktopId: desktopId, at: now())
        transcript = nil
        phase = .notOpenedOnMac
    }

    private func openProject(_ projectId: String) async {
        do {
            let result = try await backend.assistantOpen(project: projectId)
            await applyOpened(project: projectId, conversation: result.conversation)
        } catch {
            await handleOpenError(error)
        }
    }

    private func applyOpened(project: String, conversation: String) async {
        selectedProjectId = project
        try? await cache.saveAssistantConversation(
            desktopId: desktopId, project: project, conversation: conversation, at: now())
        if transcript?.conversation != conversation || transcript?.project != project {
            transcript = makeTranscript(project: project, conversation: conversation)
        }
        phase = .ready
    }

    private func handleOpenError(_ error: any Error) async {
        if let body = error as? ErrorBody {
            switch body.code {
            case .gone:
                try? await cache.clearAssistantConversation(desktopId: desktopId, at: now())
                transcript = nil
                phase = .notOpenedOnMac
            case .unsupportedCapability, .forbiddenScope:
                if transcript == nil { phase = .unsupported }
            default:
                if transcript == nil { phase = .failed(SessionsMessage.text(for: body)) }
            }
        } else if transcript == nil {
            phase = .failed(SessionsMessage.text(for: error))
        }
    }

    private func makeTranscript(project: String, conversation: String) -> TranscriptModel {
        let projectName = projects.first(where: { $0.id == project })?.name
        let item = SessionItem(
            conversation: conversation,
            project: project,
            title: "Assistant",
            agent: "assistant",
            model: "",
            status: .idle,
            updatedAt: "",
            managed: false,
            waitingCount: 0
        )
        return TranscriptModel(
            row: SessionRow(item: item, projectName: projectName),
            desktopId: desktopId,
            backend: sessionsBackend,
            cache: cache,
            now: now
        )
    }
}
