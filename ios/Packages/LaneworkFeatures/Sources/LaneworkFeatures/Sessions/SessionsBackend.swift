// swiftlint:disable opening_brace
// swift-format wraps long signatures with the brace on its own line.
import Foundation
import LaneworkProtocol
import LaneworkStore
import LaneworkTransport

/// The answer to `sessions.subscribe`.
public typealias SubscribeReply = SessionsSubscribeResult

/// One transcript event of a subscription, with its cursor.
public struct TranscriptUpdate: Sendable, Equatable {
    public let sub: String
    public let seq: Int
    public let event: TranscriptEvent

    public init(sub: String, seq: Int, event: TranscriptEvent) {
        self.sub = sub
        self.seq = seq
        self.event = event
    }
}

/// A prompt that waits in the outbox for a socket.
public struct QueuedSend: Sendable, Equatable {
    public let clientId: String
    public let text: String

    public init(clientId: String, text: String) {
        self.clientId = clientId
        self.text = text
    }
}

/// A prompt the Mac answered after it left the outbox, and that the person still has to hear
/// about: it holds it for approval, or it refused it. A prompt that was accepted is a turn.
public struct SettledSend: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case held
        case rejected(code: String)
    }

    public let clientId: String
    public let text: String
    public let outcome: Outcome

    public init(clientId: String, text: String, outcome: Outcome) {
        self.clientId = clientId
        self.text = text
        self.outcome = outcome
    }
}

/// What the Sessions feature needs from the live client. `LaneworkClient` is the real one.
public protocol SessionsBackend: Sendable {
    func states() async -> AsyncStream<ConnectionState>
    func notices() async -> AsyncStream<TransportNotice>
    func transcriptUpdates() async -> AsyncStream<TranscriptUpdate>
    func projects() async throws -> [ProjectItem]
    func sessions(project: String, cursor: String?) async throws -> SessionsListResult
    func subscribe(project: String, conversation: String, after: Int?) async throws -> SubscribeReply
    func unsubscribe(subscription: String) async
    /// Sends now. Throws a `TransportError` when it cannot, and the desktop's `ErrorBody` on a refusal.
    func send(_ params: SessionsSendParams) async throws -> SessionsSendResult
    func stop(_ params: SessionsStopParams) async throws
    /// Queues a prompt with the params' own `clientId`, so a replay is applied once.
    func enqueueSend(_ params: SessionsSendParams) async throws
    func queuedSends(conversation: String) async -> [QueuedSend]
    /// Turns older than `before` (the oldest turn held), oldest first. `sessions.earlier`.
    func earlier(project: String, conversation: String, before: String) async throws
        -> SessionsEarlierResult
    /// Queued prompts the Mac answered since launch with a hold or a refusal, for this conversation.
    func settledSends(conversation: String) async -> [SettledSend]
    func forgetSettled(clientId: String) async
    /// Held prompts of this conversation and how they ended (`send_state`, contracts 0.15.0).
    func heldSends(conversation: String) async -> [HeldSendRecord]
    /// Notes a held prompt the answer named with a `sendId`.
    func recordHeld(sendId: String, params: SessionsSendParams) async
    /// Drops the record once the person has seen how it ended.
    func forgetHeld(clientId: String) async
}

extension LaneworkClient: SessionsBackend {
    public func transcriptUpdates() async -> AsyncStream<TranscriptUpdate> {
        let events = events()
        let (stream, continuation) = AsyncStream.makeStream(of: TranscriptUpdate.self)
        let pump = Task {
            for await incoming in events {
                guard case .transcript(let event, let sub?, let seq?) = incoming else { continue }
                continuation.yield(TranscriptUpdate(sub: sub, seq: seq, event: event))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in pump.cancel() }
        return stream
    }

    public func projects() async throws -> [ProjectItem] {
        try await request(ProjectsListParams()).projects
    }

    public func sessions(project: String, cursor: String?) async throws -> SessionsListResult {
        try await request(SessionsListParams(project: project, cursor: cursor))
    }

    public func subscribe(project: String, conversation: String, after: Int?) async throws -> SubscribeReply {
        try await request(
            SessionsSubscribeParams(project: project, conversation: conversation, after: after))
    }

    public func unsubscribe(subscription: String) async {
        _ = try? await request(SessionsUnsubscribeParams(subscription: subscription))
    }

    public func send(_ params: SessionsSendParams) async throws -> SessionsSendResult {
        try await request(params)
    }

    public func stop(_ params: SessionsStopParams) async throws {
        _ = try await request(params)
    }

    public func enqueueSend(_ params: SessionsSendParams) async throws {
        let _: String = try await enqueue(params)
    }

    public func queuedSends(conversation: String) async -> [QueuedSend] {
        await restoreOutbox()
        return pendingOutbox.compactMap { item in
            guard item.method == .sessionsSend,
                let params = try? item.params.decoded(as: SessionsSendParams.self),
                params.conversation == conversation
            else { return nil }
            return QueuedSend(clientId: params.clientId, text: params.text)
        }
    }

    public func earlier(project: String, conversation: String, before: String) async throws
        -> SessionsEarlierResult
    {
        try await request(
            SessionsEarlierParams(project: project, conversation: conversation, before: before))
    }

    // `forgetSettled(clientId:)` is the client's own method.
    public func settledSends(conversation: String) async -> [SettledSend] {
        settledOutbox.compactMap { item in
            guard item.method == .sessionsSend,
                let params = try? item.params.decoded(as: SessionsSendParams.self),
                params.conversation == conversation
            else { return nil }
            switch item.outcome {
            case .held: return SettledSend(clientId: params.clientId, text: params.text, outcome: .held)
            case .rejected(let code):
                return SettledSend(
                    clientId: params.clientId, text: params.text, outcome: .rejected(code: code))
            }
        }
    }
}
// swiftlint:enable opening_brace
