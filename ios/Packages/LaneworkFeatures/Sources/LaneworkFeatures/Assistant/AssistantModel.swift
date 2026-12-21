import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// The Home screen's model: resolves the Mac's Assistant conversation, caches it per desktop, and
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
    /// A project the reader picked is opening on the Mac.
    public private(set) var isSwitchingProject = false

    private let desktopId: String
    private let backend: any AssistantBackend
    private let sessionsBackend: any SessionsBackend
    private let cache: any SessionsCaching
    private let now: @Sendable () -> Date
    private var loadedCache = false
    /// Bumped by every user or refresh choice of a project; an open that returns after a newer one
    /// started is stale and must not replace the screen.
    private var openEpoch = 0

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
                // Nothing cached and no socket: the Mac was not asked, so this is not "not opened".
                if transcript == nil, phase == .loading {
                    phase = .failed(SessionsMessage.text(for: TransportError.notConnected))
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
            openEpoch += 1
            isSwitchingProject = false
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
        openEpoch += 1
        guard isLive else {
            // The Mac cannot open it now. Say so instead of keeping the last project's chat under
            // the new name; Reload (or the next connect) opens the choice.
            transcript = nil
            phase = .failed(SessionsMessage.text(for: TransportError.notConnected))
            return
        }
        let epoch = openEpoch
        isSwitchingProject = true
        await openProject(projectId, userChoice: true)
        // A newer choice owns the indicator now.
        if epoch == openEpoch { isSwitchingProject = false }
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
        let epoch = openEpoch
        for project in projects {
            do {
                let result = try await backend.assistantOpen(project: project.id)
                guard epoch == openEpoch else { return }
                await applyOpened(project: project.id, conversation: result.conversation)
                return
            } catch let error as ErrorBody where error.code == .gone {
                guard epoch == openEpoch else { return }
                continue
            } catch {
                guard epoch == openEpoch else { return }
                await handleOpenError(error)
                return
            }
        }
        guard epoch == openEpoch else { return }
        try? await cache.clearAssistantConversation(desktopId: desktopId, at: now())
        transcript = nil
        phase = .notOpenedOnMac
    }

    private func openProject(_ projectId: String, userChoice: Bool = false) async {
        let epoch = openEpoch
        do {
            let result = try await backend.assistantOpen(project: projectId)
            guard epoch == openEpoch else { return }
            await applyOpened(project: projectId, conversation: result.conversation)
        } catch {
            guard epoch == openEpoch else { return }
            await handleOpenError(error, userChoice: userChoice)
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

    /// A refresh keeps the chat on screen when it fails; a project the reader chose must not, or the
    /// old project's chat would sit under the new name.
    private func handleOpenError(_ error: any Error, userChoice: Bool = false) async {
        if let body = error as? ErrorBody {
            switch body.code {
            case .gone:
                try? await cache.clearAssistantConversation(desktopId: desktopId, at: now())
                transcript = nil
                phase = .notOpenedOnMac
            case .unsupportedCapability, .forbiddenScope:
                if transcript == nil { phase = .unsupported }
            default:
                if transcript == nil || userChoice {
                    transcript = nil
                    phase = .failed(SessionsMessage.text(for: body))
                }
            }
        } else if transcript == nil || userChoice {
            transcript = nil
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
