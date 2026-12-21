import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// One row of the sessions list, ready to draw.
public struct SessionRow: Hashable, Identifiable, Sendable {
    public let item: SessionItem
    public let projectName: String?
    public var id: String { item.id }

    /// Read only: a conductor runs it, or a terminal does. Neither accepts a send or a stop.
    public var isReadOnly: Bool { item.managed || item.status == .terminal }
}

/// The sessions list: the cached rows at once, then the live ones.
@MainActor
@Observable
public final class SessionsListModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        /// The refresh failed. Cached rows, if any, stay on screen.
        case failed(String)
    }

    public static let pageSize = 30
    private static let loadThreshold = 5

    public private(set) var rows: [SessionRow] = []
    public private(set) var phase: Phase = .loading
    /// When the list was last confirmed live. Nil if never.
    public private(set) var confirmedAt: Date?
    public private(set) var isLive = false
    public private(set) var isLoadingMore = false
    /// The approvals behind the toolbar button; nil when this desktop has none.
    public var approvals: ApprovalsModel?

    public var hasMore: Bool {
        visibleLimit < items.count || !pendingCursors.isEmpty
    }

    private let desktopId: String
    private let backend: any SessionsBackend
    private let cache: any SessionsCaching
    private let now: @Sendable () -> Date
    private var items: [SessionItem] = []
    private var projectNames: [String: String] = [:]
    private var pendingCursors: [String: String] = [:]
    private var projectOrder: [String] = []
    private var visibleLimit = SessionsListModel.pageSize
    private var loadedCache = false

    public init(
        desktopId: String, backend: any SessionsBackend, cache: any SessionsCaching,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.desktopId = desktopId
        self.backend = backend
        self.cache = cache
        self.now = now
    }

    /// Shows the cached list, then refreshes each time the link comes up. Ends when cancelled.
    public func run() async {
        await loadCache()
        for await state in await backend.states() {
            if case .connected = state {
                isLive = true
                await refresh()
            } else {
                isLive = false
            }
        }
    }

    /// How often the list is read again while it is on screen and the Mac is reachable. The protocol
    /// has no event for the session list (only transcripts, permissions and needs), so it is polled.
    public static let pollInterval: Duration = .seconds(30)

    /// Reads the list again now, then every `interval`, until cancelled. The screen runs it while it
    /// is visible and the app is in the foreground. A failure on the way is silent: the rows stay.
    public func keepFresh(every interval: Duration = SessionsListModel.pollInterval) async {
        if isLive { await refresh(quiet: true) }
        while !Task.isCancelled {
            do { try await Task.sleep(for: interval) } catch { return }
            if isLive { await refresh(quiet: true) }
        }
    }

    /// Reads the first page per project from the Mac and saves it; remaining pages load lazily via
    /// ``loadMore()``. On failure the cached rows stay. With `quiet`, a failure leaves the screen as
    /// it is instead of showing an error.
    public func refresh(quiet: Bool = false) async {
        do {
            let projects = try await backend.projects()
            var fetched: [SessionItem] = []
            var cursors: [String: String] = [:]
            for project in projects {
                let page = try await backend.sessions(project: project.id, cursor: nil)
                fetched += page.items
                if let next = page.nextCursor {
                    cursors[project.id] = next
                }
            }
            projectNames = Dictionary(
                projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            projectOrder = projects.map(\.id)
            pendingCursors = cursors
            items = Self.deduped(fetched)
            if !quiet { visibleLimit = Self.pageSize }
            let stamp = now()
            confirmedAt = stamp
            phase = .loaded
            rebuild()
            try? await cache.replaceSessions(desktopId: desktopId, items, at: stamp)
            try? await cache.replaceProjects(desktopId: desktopId, projects, at: stamp)
        } catch {
            if !quiet || rows.isEmpty { phase = .failed(SessionsMessage.text(for: error)) }
        }
    }

    /// True when `row` is near the end of the visible list and more rows or pages are available.
    public func shouldLoadMore(for row: SessionRow) -> Bool {
        guard hasMore, !isLoadingMore, let index = rows.firstIndex(where: { $0.id == row.id }) else {
            return false
        }
        return index >= max(0, rows.count - Self.loadThreshold)
    }

    /// Reveals the next batch of rows, or fetches the next page from the Mac when needed.
    public func loadMore() async {
        guard hasMore, !isLoadingMore else { return }
        if visibleLimit < items.count {
            visibleLimit += Self.pageSize
            rebuild()
            return
        }
        guard let projectId = projectOrder.first(where: { pendingCursors[$0] != nil }),
            let cursor = pendingCursors[projectId]
        else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await backend.sessions(project: projectId, cursor: cursor)
            pendingCursors[projectId] = page.nextCursor
            items = Self.deduped(items + page.items)
            visibleLimit += Self.pageSize
            rebuild()
            try? await cache.replaceSessions(desktopId: desktopId, items, at: now())
        } catch {
            // Leave existing rows on screen; the next scroll or refresh can try again.
        }
    }

    /// A model for one conversation of this desktop.
    public func makeTranscript(for row: SessionRow) -> TranscriptModel {
        TranscriptModel(row: row, desktopId: desktopId, backend: backend, cache: cache, now: now)
    }

    private func loadCache() async {
        guard !loadedCache else { return }
        loadedCache = true
        let cached = (try? await cache.sessions(desktopId: desktopId)) ?? []
        let cachedProjects = (try? await cache.projects(desktopId: desktopId)) ?? []
        // A live refresh that finished first wins.
        guard confirmedAt == nil else { return }
        projectNames = Dictionary(
            cachedProjects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        items = cached
        confirmedAt = await cache.sessionsConfirmed(desktopId: desktopId)
        if phase == .loading, !cached.isEmpty { phase = .loaded }
        rebuild()
    }

    private func rebuild() {
        rows = Array(Self.ordered(items).prefix(visibleLimit)).map {
            SessionRow(item: $0, projectName: projectNames[$0.project])
        }
    }

    private nonisolated static func deduped(_ items: [SessionItem]) -> [SessionItem] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0.conversation).inserted }
    }

    /// Newest update first; the title and then the id settle ties, so the order never jumps.
    nonisolated static func ordered(_ items: [SessionItem]) -> [SessionItem] {
        items.sorted { lhs, rhs in
            let (left, right) = (instant(lhs.updatedAt), instant(rhs.updatedAt))
            if left != right { return left > right }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.conversation < rhs.conversation
        }
    }

    nonisolated static func instant(_ iso: String) -> Date {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? fractional.parse(iso)) ?? (try? Date.ISO8601FormatStyle().parse(iso))
            ?? .distantPast
    }
}

/// Words for what can go wrong, never the desktop's own text and never a secret.
public enum SessionsMessage {
    public static func text(for error: any Error) -> String {
        if let body = error as? ErrorBody { return text(for: body) }
        switch error as? TransportError {
        case .authenticationCancelled:
            return "Face ID was cancelled. Nothing was sent."
        case .proofFailed:
            return "This phone could not sign the request. Nothing was sent."
        case .notConnected, .connectionLost, .network, .timeout:
            return "Your Mac is not reachable."
        default:
            return "Something went wrong. Try again."
        }
    }

    public static func text(for body: ErrorBody) -> String {
        switch body.code {
        case .managed: "A conductor runs this session, so it is read only."
        case .terminal: "A terminal runs this session, so Lanework cannot send to it."
        case .forbiddenScope, .unauthorized: "This phone is not allowed to do that."
        case .gone: "This session is no longer on your Mac."
        case .rateLimited: "Too many requests. Try again in a moment."
        case .notReady: "Your Mac is not ready yet. Try again in a moment."
        case .tooLarge: "That message is too long."
        case .revoked: "Your Mac removed this phone. Pair again to continue."
        default: "Something went wrong. Try again."
        }
    }
}
