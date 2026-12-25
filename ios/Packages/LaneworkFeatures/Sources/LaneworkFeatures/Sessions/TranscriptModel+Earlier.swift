import Foundation
import LaneworkProtocol
import LaneworkTransport

extension TranscriptModel {
    // MARK: Older turns

    /// Reads the turns before the oldest one held (`sessions.earlier`, 50 at a time) and puts them
    /// on top. Needs the Mac: offline, the saved copy only holds the window it was saved with.
    public func loadEarlier() async {
        guard isLive, state.hasEarlier, !isLoadingEarlier, let before = state.turns.first?.id else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        do {
            let result = try await backend.earlier(
                project: project, conversation: conversation, before: before)
            // A snapshot that came meanwhile replaced the turns: this answer no longer fits on top.
            guard state.turns.first?.id == before else { return }
            state.prepend(earlier: result.turns, hasEarlier: result.earlier)
            notice = nil
        } catch {
            notice = SessionsMessage.text(for: error)
        }
    }

    // MARK: Sends settled while no screen listened

    /// Prompts that left the outbox after a relaunch, before this screen opened, and that the Mac
    /// holds or refused: shown as a bubble that says so. A prompt that was accepted is a turn.
    func restoreSettled() async {
        let settled = await backend.settledSends(conversation: conversation)
        for item in settled where !outgoing.contains(where: { $0.clientId == item.clientId }) {
            let phase: OutgoingMessage.Phase =
                switch item.outcome {
                case .held: .held
                case .rejected(let code): .failed(Self.refusalText(code: code))
                }
            outgoing.append(
                OutgoingMessage(
                    clientId: item.clientId, text: item.text, phase: phase, knownTurns: knownUserTurns()))
        }
    }

    func forgetSettled(_ clientIds: some Collection<String>) {
        guard !clientIds.isEmpty else { return }
        let backend = backend
        let ids = Array(clientIds)
        Task {
            for id in ids {
                await backend.forgetSettled(clientId: id)
                await backend.forgetHeld(clientId: id)
            }
        }
    }

    static func refusalText(code: String) -> String {
        code == "cancelled"
            ? SessionsMessage.text(for: TransportError.authenticationCancelled)
            : SessionsMessage.text(for: ErrorBody(code: ErrorCode(wire: code), message: "", retryable: false))
    }
}
