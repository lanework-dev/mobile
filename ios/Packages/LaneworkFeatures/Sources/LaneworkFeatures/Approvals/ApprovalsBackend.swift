import Foundation
import LaneworkProtocol
import LaneworkTransport

/// A change to the prompts that wait on the user.
public enum ApprovalEvent: Sendable, Equatable {
    /// A prompt appeared on the Mac.
    case asked(PermissionCardView)
    /// A prompt was answered (here or on the Mac) or its turn ended.
    case done(requestId: String)
    /// The Mac's counter of what waits on the user moved (cards and waiting sessions together).
    case needs(count: Int)
}

/// What the Approvals feature needs from the live client. `LaneworkClient` is the real one.
public protocol ApprovalsBackend: Sendable {
    func states() async -> AsyncStream<ConnectionState>
    func approvalEvents() async -> AsyncStream<ApprovalEvent>
    /// The permission cards that wait now (`needs.list`).
    func pendingApprovals() async throws -> [PermissionCardView]
    /// Sends the answer now and waits for the Mac. Never queued: it throws a `TransportError` when
    /// there is no socket or Face ID was cancelled, and the Mac's `ErrorBody` on a refusal.
    func answer(_ params: PermissionAnswerRequest) async throws
}

extension LaneworkClient: ApprovalsBackend {
    public func approvalEvents() async -> AsyncStream<ApprovalEvent> {
        let envelopes = envelopes()
        let (stream, continuation) = AsyncStream.makeStream(of: ApprovalEvent.self)
        let pump = Task {
            for await envelope in envelopes {
                guard case .event(let frame) = envelope, let event = try? MobileEvent(frame) else { continue }
                switch event {
                case .permission(let added): continuation.yield(.asked(added.card))
                case .permissionDone(let done): continuation.yield(.done(requestId: done.requestId))
                case .needs(let needs): continuation.yield(.needs(count: needs.count))
                default: continue
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in pump.cancel() }
        return stream
    }

    public func pendingApprovals() async throws -> [PermissionCardView] {
        try await request(NeedsListParams()).items.compactMap { item in
            if case .permission(let card) = item { card } else { nil }
        }
    }

    public func answer(_ params: PermissionAnswerRequest) async throws {
        _ = try await request(params)
    }
}
