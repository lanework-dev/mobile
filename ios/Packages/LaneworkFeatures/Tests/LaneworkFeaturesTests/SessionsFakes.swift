// swiftlint:disable opening_brace
// swift-format wraps long signatures with the brace on its own line.
import Foundation
import LaneworkProtocol
import LaneworkTransport
import Synchronization
import Testing

@testable import LaneworkFeatures

// Fake values only: no real session, id or key.

let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
let connectedState = ConnectionState.connected(Endpoint(host: "mac.test", port: 38842))

func session(
    _ id: String, title: String = "Session", status: String = "idle", managed: Bool = false,
    updatedAt: String = "2026-12-17T10:00:00.000Z", project: String = "p1"
) -> SessionItem {
    decoded(
        SessionItem.self,
        """
        {"conversation":"\(id)","project":"\(project)","title":"\(title)","agent":"claude","model":"m",\
        "status":"\(status)","updatedAt":"\(updatedAt)","managed":\(managed),"waitingCount":0}
        """)
}

func row(_ item: SessionItem, project: String? = "Lanework") -> SessionRow {
    SessionRow(item: item, projectName: project)
}

/// A turn as JSON. `at` is the wire name of the time.
func turnJSON(_ id: String, _ role: String, _ text: String, tools: [(String, String)] = []) -> String {
    let rows = tools.map { #"{"tool":"\#($0.0)","summary":"\#($0.1)"}"# }.joined(separator: ",")
    return #"{"id":"\#(id)","role":"\#(role)","text":"\#(text)","truncated":false,"tools":[\#(rows)]}"#
}

func snapshotJSON(
    epoch: String = "e1", seq: Int, turns: [String] = [], engine: String = "idle", earlier: Bool = false
) -> String {
    """
    {"epoch":"\(epoch)","seq":\(seq),"windowStart":0,"earlier":\(earlier),"cards":[],\
    "engine":{"state":"\(engine)","queued":0,"paused":false},"turns":[\(turns.joined(separator: ","))]}
    """
}

func snapshotResult(
    sub: String = "s1", epoch: String = "e1", seq: Int, turns: [String] = [], engine: String = "idle"
)
    -> SubscribeReply
{
    decoded(
        SubscribeReply.self,
        """
        {"subscription":"\(sub)","epoch":"\(epoch)","seq":\(seq),"events":null,\
        "snapshot":\(snapshotJSON(epoch: epoch, seq: seq, turns: turns, engine: engine))}
        """)
}

/// `events` is a list of `(seq, event JSON)`.
func eventsResult(sub: String = "s1", epoch: String = "e1", seq: Int, events: [(Int, String)])
    -> SubscribeReply
{
    let list = events.map { #"{"seq":\#($0.0),"event":\#($0.1)}"# }.joined(separator: ",")
    return decoded(
        SubscribeReply.self,
        #"{"subscription":"\#(sub)","epoch":"\#(epoch)","seq":\#(seq),"events":[\#(list)],"snapshot":null}"#)
}

func turnEvent(_ id: String, _ role: String, _ text: String) -> String {
    #"{"kind":"turn","turn":\#(turnJSON(id, role, text))}"#
}

func stateEvent(_ state: String) -> String {
    #"{"kind":"state","engine":{"state":"\#(state)","queued":0,"paused":false}}"#
}

func transcriptEvent(_ json: String) -> TranscriptEvent { decoded(TranscriptEvent.self, json) }

func sendResult(held: Bool = false) -> SessionsSendResult {
    decoded(
        SessionsSendResult.self,
        #"{"engine":{"state":"running","queued":0,"paused":false},"held":\#(held)}"#)
}

func listResult(_ items: [SessionItem], next: String? = nil) -> SessionsListResult {
    let data = (try? JSONEncoder().encode(items)) ?? Data()
    let json = String(bytes: data, encoding: .utf8) ?? "[]"
    let cursor = next.map { "\"\($0)\"" } ?? "null"
    return decoded(SessionsListResult.self, #"{"items":\#(json),"nextCursor":\#(cursor)}"#)
}

func project(_ id: String, _ name: String) -> ProjectItem {
    decoded(ProjectItem.self, #"{"id":"\#(id)","name":"\#(name)","waitingCount":0}"#)
}

func earlierResult(turns: [String], earlier: Bool) -> SessionsEarlierResult {
    decoded(
        SessionsEarlierResult.self, #"{"turns":[\#(turns.joined(separator: ","))],"earlier":\#(earlier)}"#)
}

func errorBody(_ code: ErrorCode, retryable: Bool = false) -> ErrorBody {
    ErrorBody(code: code, message: "fixed", retryable: retryable)
}

/// A scripted desktop. Streams are shared, so use one consumer per kind.
final class FakeSessionsBackend: SessionsBackend, Sendable {
    struct SubscribeCall: Equatable, Sendable {
        let conversation: String
        let after: Int?
    }

    private struct State {
        var projects: [ProjectItem] = []
        var pages: [String: [SessionsListResult]] = [:]
        var listError: (any Error)?
        var subscribeResults: [Result<SubscribeReply, any Error>] = []
        var subscribeCalls: [SubscribeCall] = []
        var sendResults: [Result<SessionsSendResult, any Error>] = []
        var sendCalls: [SessionsSendParams] = []
        var enqueued: [SessionsSendParams] = []
        var enqueueError: (any Error)?
        var stopCalls: [SessionsStopParams] = []
        var stopResults: [Result<Void, any Error>] = []
        var queued: [QueuedSend] = []
        var settled: [SettledSend] = []
        var forgotten: [String] = []
        var earlierResults: [Result<SessionsEarlierResult, any Error>] = []
        var earlierCalls: [SessionsEarlierParams] = []
        var unsubscribed: [String] = []
        var sendGate: AsyncStream<Void>.Continuation?
        var sendGateStream: AsyncStream<Void>?
    }

    private let state = Mutex(State())
    private let stateStream = AsyncStream.makeStream(of: ConnectionState.self)
    private let noticeStream = AsyncStream.makeStream(of: TransportNotice.self)
    private let updateStream = AsyncStream.makeStream(of: TranscriptUpdate.self)

    // Scripting
    func setProjects(_ projects: [ProjectItem], pages: [String: [SessionsListResult]]) {
        state.withLock {
            $0.projects = projects
            $0.pages = pages
        }
    }
    func failList(_ error: (any Error)?) { state.withLock { $0.listError = error } }
    func script(subscribe results: [Result<SubscribeReply, any Error>]) {
        state.withLock { $0.subscribeResults = results }
    }
    func script(send results: [Result<SessionsSendResult, any Error>]) {
        state.withLock { $0.sendResults = results }
    }
    func script(stop results: [Result<Void, any Error>]) { state.withLock { $0.stopResults = results } }
    func failEnqueue(_ error: any Error) { state.withLock { $0.enqueueError = error } }
    func setQueued(_ queued: [QueuedSend]) { state.withLock { $0.queued = queued } }
    func setSettled(_ settled: [SettledSend]) { state.withLock { $0.settled = settled } }
    func script(earlier results: [Result<SessionsEarlierResult, any Error>]) {
        state.withLock { $0.earlierResults = results }
    }

    /// Makes the next `send` wait until `releaseSends()`, so a test can look at the bubble meanwhile.
    func holdSends() {
        let gate = AsyncStream.makeStream(of: Void.self)
        state.withLock {
            $0.sendGate = gate.continuation
            $0.sendGateStream = gate.stream
        }
    }
    func releaseSends() { state.withLock { $0.sendGate?.yield() } }

    func emit(_ value: ConnectionState) { stateStream.continuation.yield(value) }
    func emit(_ value: TransportNotice) { noticeStream.continuation.yield(value) }
    func emit(_ update: TranscriptUpdate) { updateStream.continuation.yield(update) }

    // Reading
    var subscribeCalls: [SubscribeCall] { state.withLock { $0.subscribeCalls } }
    var sendCalls: [SessionsSendParams] { state.withLock { $0.sendCalls } }
    var enqueued: [SessionsSendParams] { state.withLock { $0.enqueued } }
    var stopCalls: [SessionsStopParams] { state.withLock { $0.stopCalls } }
    var unsubscribed: [String] { state.withLock { $0.unsubscribed } }
    var earlierCalls: [SessionsEarlierParams] { state.withLock { $0.earlierCalls } }
    var forgotten: [String] { state.withLock { $0.forgotten } }

    func states() async -> AsyncStream<ConnectionState> { stateStream.stream }
    func notices() async -> AsyncStream<TransportNotice> { noticeStream.stream }
    func transcriptUpdates() async -> AsyncStream<TranscriptUpdate> { updateStream.stream }

    func projects() async throws -> [ProjectItem] {
        try state.withLock {
            if let error = $0.listError { throw error }
            return $0.projects
        }
    }

    func sessions(project: String, cursor: String?) async throws -> SessionsListResult {
        try state.withLock {
            if let error = $0.listError { throw error }
            var pages = $0.pages[project] ?? []
            let next = pages.isEmpty ? listResult([]) : pages.removeFirst()
            $0.pages[project] = pages
            return next
        }
    }

    func subscribe(project: String, conversation: String, after: Int?) async throws
        -> SubscribeReply
    {
        let next = state.withLock { state -> Result<SubscribeReply, any Error> in
            state.subscribeCalls.append(SubscribeCall(conversation: conversation, after: after))
            return state.subscribeResults.isEmpty
                ? .success(snapshotResult(seq: 0)) : state.subscribeResults.removeFirst()
        }
        return try next.get()
    }

    func unsubscribe(subscription: String) async {
        state.withLock { $0.unsubscribed.append(subscription) }
    }

    func send(_ params: SessionsSendParams) async throws -> SessionsSendResult {
        let gated = state.withLock { state -> AsyncStream<Void>? in
            defer { state.sendGateStream = nil }
            return state.sendGateStream
        }
        if let gate = gated {
            for await _ in gate { break }
        }
        let next = state.withLock { state -> Result<SessionsSendResult, any Error> in
            state.sendCalls.append(params)
            return state.sendResults.isEmpty ? .success(sendResult()) : state.sendResults.removeFirst()
        }
        return try next.get()
    }

    func stop(_ params: SessionsStopParams) async throws {
        let next = state.withLock { state -> Result<Void, any Error> in
            state.stopCalls.append(params)
            return state.stopResults.isEmpty ? .success(()) : state.stopResults.removeFirst()
        }
        try next.get()
    }

    func enqueueSend(_ params: SessionsSendParams) async throws {
        try state.withLock {
            if let error = $0.enqueueError { throw error }
            $0.enqueued.append(params)
        }
    }

    func queuedSends(conversation: String) async -> [QueuedSend] { state.withLock { $0.queued } }

    func earlier(project: String, conversation: String, before: String) async throws
        -> SessionsEarlierResult
    {
        let next = state.withLock { state -> Result<SessionsEarlierResult, any Error> in
            state.earlierCalls.append(
                SessionsEarlierParams(project: project, conversation: conversation, before: before))
            return state.earlierResults.isEmpty
                ? .success(earlierResult(turns: [], earlier: false)) : state.earlierResults.removeFirst()
        }
        return try next.get()
    }

    func settledSends(conversation: String) async -> [SettledSend] { state.withLock { $0.settled } }

    func forgetSettled(clientId: String) async {
        state.withLock {
            $0.forgotten.append(clientId)
            $0.settled.removeAll { $0.clientId == clientId }
        }
    }
}

/// An in-memory cache with the same read-back rules as the Store.
final class FakeSessionsCache: SessionsCaching, Sendable {
    private struct State {
        var sessions: [SessionItem] = []
        var sessionsConfirmed: Date?
        var projects: [ProjectItem] = []
        var assistant: [String: CachedAssistantConversation] = [:]
        var transcripts: [String: CachedTranscript] = [:]
        var drafts: [String: String] = [:]
        var appended: [AppliedEvent] = []
        var snapshots = 0
    }

    private let state = Mutex(State())

    func seed(sessions: [SessionItem], confirmed: Date?) {
        state.withLock {
            $0.sessions = sessions
            $0.sessionsConfirmed = confirmed
        }
    }
    func seed(transcript: CachedTranscript, conversation: String) {
        state.withLock { $0.transcripts[conversation] = transcript }
    }
    func seed(draft: String, conversation: String) { state.withLock { $0.drafts[conversation] = draft } }

    var savedSessions: [SessionItem] { state.withLock { $0.sessions } }
    var appended: [AppliedEvent] { state.withLock { $0.appended } }
    var snapshots: Int { state.withLock { $0.snapshots } }
    func savedDraft(_ conversation: String) -> String? { state.withLock { $0.drafts[conversation] } }

    func replaceSessions(desktopId: String, _ items: [SessionItem], at date: Date) async throws {
        state.withLock {
            $0.sessions = items
            $0.sessionsConfirmed = date
        }
    }
    func sessions(desktopId: String) async throws -> [SessionItem] { state.withLock { $0.sessions } }
    func replaceProjects(desktopId: String, _ items: [ProjectItem], at date: Date) async throws {
        state.withLock { $0.projects = items }
    }
    func projects(desktopId: String) async throws -> [ProjectItem] { state.withLock { $0.projects } }
    func seed(projects: [ProjectItem]) { state.withLock { $0.projects = projects } }
    var savedProjects: [ProjectItem] { state.withLock { $0.projects } }
    func saveAssistantConversation(
        desktopId: String, project: String, conversation: String, at date: Date
    ) async throws {
        state.withLock {
            $0.assistant[desktopId] = CachedAssistantConversation(
                project: project, conversation: conversation)
        }
    }
    func assistantConversation(desktopId: String) async throws -> CachedAssistantConversation? {
        state.withLock { $0.assistant[desktopId] }
    }
    func clearAssistantConversation(desktopId: String, at date: Date) async throws {
        state.withLock { $0.assistant[desktopId] = nil }
    }
    func seed(assistant: CachedAssistantConversation, desktopId: String) {
        state.withLock { $0.assistant[desktopId] = assistant }
    }
    func sessionsConfirmed(desktopId: String) async -> Date? { state.withLock { $0.sessionsConfirmed } }

    func storeSnapshot(desktopId: String, conversation: String, snapshot: WireSnapshot, at date: Date)
        async throws
    {
        state.withLock {
            $0.snapshots += 1
            $0.transcripts[conversation] = CachedTranscript(
                state: TranscriptState(snapshot: snapshot), confirmedAt: date)
        }
    }

    func appendEvents(
        desktopId: String, conversation: String, epoch: String, events: [AppliedEvent], at date: Date
    ) async throws {
        state.withLock {
            $0.appended += events
            var cached = $0.transcripts[conversation] ?? CachedTranscript()
            for event in events {
                cached.state.apply(event: event.event)
                cached.state.advance(to: event.seq)
            }
            cached.confirmedAt = date
            $0.transcripts[conversation] = cached
        }
    }

    func transcript(desktopId: String, conversation: String) async throws -> CachedTranscript {
        state.withLock { $0.transcripts[conversation] ?? CachedTranscript() }
    }

    func confirm(desktopId: String, conversation: String, at date: Date) async throws {
        state.withLock { $0.transcripts[conversation]?.confirmedAt = date }
    }

    func saveDraft(desktopId: String, conversation: String, text: String, at date: Date) async throws {
        state.withLock { $0.drafts[conversation] = text.isEmpty ? nil : text }
    }

    func draft(desktopId: String, conversation: String) async throws -> String? {
        state.withLock { $0.drafts[conversation] }
    }
}
// swiftlint:enable opening_brace
