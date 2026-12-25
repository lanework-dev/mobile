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

func sendResult(held: Bool = false, sendId: String? = nil) -> SessionsSendResult {
    let id = sendId.map { #","sendId":"\#($0)""# } ?? ""
    return decoded(
        SessionsSendResult.self,
        #"{"engine":{"state":"running","queued":0,"paused":false},"held":\#(held)\#(id)}"#)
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
        var heldRecords: [HeldSendRecord] = []
        var recordedHeld: [String] = []
        var forgottenHeld: [String] = []
        var earlierResults: [Result<SessionsEarlierResult, any Error>] = []
        var earlierCalls: [SessionsEarlierParams] = []
        var unsubscribed: [String] = []
        var sendGate: AsyncStream<Void>.Continuation?
        var sendGateStream: AsyncStream<Void>?
        var subscribesHeld = false
        var heldSubscribes: [CheckedContinuation<Void, Never>] = []
        var statesRequested = 0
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

    /// Makes every `subscribe` from now on wait, after it is counted and its reply is picked, until the
    /// test releases it. Replies are picked in call order, whatever order they are released in.
    func holdSubscribes() { state.withLock { $0.subscribesHeld = true } }
    /// How many subscribes are waiting to be released.
    var heldSubscribeCount: Int { state.withLock { $0.heldSubscribes.count } }
    /// Releases one waiting subscribe: `index` 0 is the oldest still waiting.
    func releaseSubscribe(at index: Int = 0) {
        let held = state.withLock { $0.heldSubscribes.isEmpty ? nil : $0.heldSubscribes.remove(at: index) }
        held?.resume()
    }
    /// Stops holding, and releases all that wait.
    func releaseAllSubscribes() {
        let held = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.subscribesHeld = false
            defer { state.heldSubscribes = [] }
            return state.heldSubscribes
        }
        for continuation in held { continuation.resume() }
    }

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

    /// How many times the connection states were asked for. `TranscriptModel.run` asks last, after it
    /// has read the cache, the draft and the queue, so a test can wait for that to know the screen is open.
    var statesRequested: Int { state.withLock { $0.statesRequested } }

    func states() async -> AsyncStream<ConnectionState> {
        state.withLock { $0.statesRequested += 1 }
        return stateStream.stream
    }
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
        if state.withLock({ $0.subscribesHeld }) {
            await withCheckedContinuation { continuation in
                state.withLock { $0.heldSubscribes.append(continuation) }
            }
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

    func heldSends(conversation: String) async -> [HeldSendRecord] {
        state.withLock { $0.heldRecords.filter { $0.conversation == conversation } }
    }

    /// Like the client: a record is made once, and an end that came first is applied to it.
    func recordHeld(sendId: String, params: SessionsSendParams) async {
        state.withLock {
            $0.recordedHeld.append(sendId)
            guard !$0.heldRecords.contains(where: { $0.sendId == sendId }) else { return }
            $0.heldRecords.append(
                HeldSendRecord(
                    sendId: sendId, clientId: params.clientId, project: params.project,
                    conversation: params.conversation, text: params.text, since: fixedNow))
        }
    }

    func forgetHeld(clientId: String) async {
        state.withLock {
            $0.forgottenHeld.append(clientId)
            $0.heldRecords.removeAll { $0.clientId == clientId }
        }
    }

    /// The Mac's ledger gets an end (first one wins, like the client's) and the model is told.
    func end(sendId: String, _ end: HeldSendRecord.End) {
        state.withLock {
            guard let index = $0.heldRecords.firstIndex(where: { $0.sendId == sendId }),
                $0.heldRecords[index].end == nil
            else { return }
            $0.heldRecords[index].end = end
        }
        emit(.sendEnded)
    }

    func setHeld(_ records: [HeldSendRecord]) { state.withLock { $0.heldRecords = records } }
    var recordedHeldIds: [String] { state.withLock { $0.recordedHeld } }
    var forgottenHeldClientIds: [String] { state.withLock { $0.forgottenHeld } }
}

// swiftlint:enable opening_brace
