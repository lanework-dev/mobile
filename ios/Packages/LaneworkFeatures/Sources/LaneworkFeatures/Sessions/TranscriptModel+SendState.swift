import Foundation
import LaneworkProtocol
import LaneworkTransport

extension TranscriptModel {
    /// Brings the bubbles in line with the Mac's ledger of held prompts (`send_state`). Safe to call
    /// again and again: an end is applied once, and a prompt whose text went back is not given back
    /// twice. A message the transcript already brought as a turn needs nothing.
    func syncHeld() async {
        var givenBack: [String] = []
        for record in await backend.heldSends(conversation: conversation) {
            let index = outgoing.firstIndex { $0.clientId == record.clientId }
            if let index, outgoing[index].sendId == nil { outgoing[index].sendId = record.sendId }
            switch record.end {
            case nil: keepHeld(record, at: index)
            case .sent?: markSent(record, at: index)
            case .denied?, .expired?, .failed?:
                if giveBack(record, at: index) { givenBack.append(record.clientId) }
            case .unknown?: markUnknown(record, at: index)
            }
        }
        // The record goes only after the draft is on disk: if the app dies in between, the next launch
        // gives the text back again. Showing it twice is better than losing it.
        if !givenBack.isEmpty {
            await settle()
            forgetSettled(givenBack)
        }
        reconcileOutgoing()
    }

    private func keepHeld(_ record: HeldSendRecord, at index: Int?) {
        if let index {
            if outgoing[index].phase == .queued || outgoing[index].phase == .sending {
                outgoing[index].phase = .held
            }
        } else {
            append(record, phase: .held)
        }
    }

    private func markSent(_ record: HeldSendRecord, at index: Int?) {
        guard let index else {
            // Its turn comes with the transcript: nothing to show, nothing to keep.
            forgetSettled([record.clientId])
            return
        }
        outgoing[index].phase = .sent
    }

    private func markUnknown(_ record: HeldSendRecord, at index: Int?) {
        if let index { outgoing[index].phase = .unknown } else { append(record, phase: .unknown) }
    }

    /// Denied, expired or failed: the agent never got it. The text goes back to the draft, before any
    /// text already there, so neither is lost.
    private func giveBack(_ record: HeldSendRecord, at index: Int?) -> Bool {
        guard returnedSends.insert(record.sendId).inserted else { return false }
        if let index { outgoing.remove(at: index) }
        // After a crash the draft is exactly the text, or the text, a blank line and the older draft:
        // then it is already back. Anything else gets it added; twice is better than lost.
        if draft != record.text, !draft.hasPrefix(record.text + "\n\n") {
            draft = draft.isEmpty ? record.text : record.text + "\n\n" + draft
        }
        notice = Self.sendEndText(record.end)
        return true
    }

    private func append(_ record: HeldSendRecord, phase: OutgoingMessage.Phase) {
        outgoing.append(
            OutgoingMessage(
                clientId: record.clientId, text: record.text, phase: phase, knownTurns: knownUserTurns(),
                sendId: record.sendId, createdAt: record.since))
    }

    /// The short reason shown with the draft.
    static func sendEndText(_ end: HeldSendRecord.End?) -> String {
        switch end {
        case .denied?: "Denied on your Mac. Your message is back in the draft."
        case .expired?: "Not answered on your Mac in time. Your message is back in the draft."
        default: "Your Mac could not send it. Your message is back in the draft."
        }
    }
}
