import Foundation
import LaneworkProtocol
import LaneworkTransport

extension TranscriptModel {
    // MARK: Send and stop

    /// Sends the draft. The message shows at once as a bubble that says where it is. Offline, it
    /// waits in the outbox under the same `clientId`; a failure leaves the bubble with a retry that
    /// reuses that key, so the Mac applies the prompt once.
    public func send() async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = OutgoingMessage(
            clientId: MobileID.make(), text: text, phase: .sending, knownTurns: knownUserTurns(),
            createdAt: now())
        outgoing.append(message)
        notice = nil
        clearDraft()
        await deliver(message.clientId)
    }

    /// Sends a failed message again under its own `clientId`.
    public func retry(_ message: OutgoingMessage) async {
        guard !isSending, let index = outgoing.firstIndex(where: { $0.clientId == message.clientId }),
            outgoing[index].isFailed
        else { return }
        notice = nil
        forgetSettled([message.clientId])
        var clientId = message.clientId
        // The Mac forgets a `clientId` after ten minutes and would hold the prompt a second time.
        if message.createdAt.map({ now().timeIntervalSince($0) >= Self.idempotencyWindow }) != false {
            clientId = MobileID.make()
        }
        outgoing[index] = OutgoingMessage(
            clientId: clientId, text: message.text, phase: .sending, knownTurns: message.knownTurns,
            createdAt: clientId == message.clientId ? message.createdAt : now())
        await deliver(clientId)
    }

    private func setPhase(_ phase: OutgoingMessage.Phase, of clientId: String) {
        // The Mac's own turn may have replaced the bubble while the answer was on its way.
        if let index = outgoing.firstIndex(where: { $0.clientId == clientId }) {
            outgoing[index].phase = phase
        }
    }

    private func deliver(_ clientId: String) async {
        guard let message = outgoing.first(where: { $0.clientId == clientId }) else { return }
        let params = SessionsSendParams(
            clientId: clientId, project: project, conversation: conversation, text: message.text)
        isSending = true
        defer { isSending = false }
        do {
            let result = try await backend.send(params)
            state.apply(event: .state(result.engine))
            setPhase(result.held ? .held : .sent, of: clientId)
            if result.held, let sendId = result.sendId {
                await backend.recordHeld(sendId: sendId, params: params)
                await syncHeld()
            }
        } catch let error as TransportError where Self.canWait(error) {
            do {
                try await backend.enqueueSend(params)
                setPhase(.queued, of: clientId)
            } catch {
                setPhase(.failed(SessionsMessage.text(for: error)), of: clientId)
            }
        } catch {
            setPhase(.failed(SessionsMessage.text(for: error)), of: clientId)
        }
    }

    /// Stops the running turn. Never queued: a stop that lands hours later would stop the wrong turn.
    public func stop() async {
        guard canStop else { return }
        let clientId = stopClientId ?? MobileID.make()
        stopClientId = clientId
        notice = nil
        isStopping = true
        defer { isStopping = false }
        do {
            try await backend.stop(
                SessionsStopParams(clientId: clientId, project: project, conversation: conversation))
            stopClientId = nil
        } catch let error as ErrorBody where !error.retryable {
            stopClientId = nil
            notice = SessionsMessage.text(for: error)
        } catch {
            notice = SessionsMessage.text(for: error)
        }
    }

    /// Removes a held or failed message from the screen. The Mac still holds a held one. A failed one
    /// is gone for good: it is never in the outbox (the transport drops a rejected or cancelled
    /// command, and one that could not be queued never went in), so nothing can send it later.
    public func dismiss(_ message: OutgoingMessage) {
        guard let index = outgoing.firstIndex(where: { $0.clientId == message.clientId }) else { return }
        switch outgoing[index].phase {
        case .held, .failed, .unknown:
            forgetSettled([outgoing[index].clientId])
            outgoing.remove(at: index)
        default:
            break
        }
    }

    /// The Mac forgets a `clientId` after this long (contracts: ten minutes).
    static let idempotencyWindow: TimeInterval = 600

    private func clearDraft() {
        draft = ""
    }

    /// Errors after which the prompt may wait in the outbox for a socket.
    private static func canWait(_ error: TransportError) -> Bool {
        switch error {
        case .notConnected, .timeout, .connectionLost, .network: true
        default: false
        }
    }
}
