import Foundation
import LaneworkTransport

extension TranscriptModel {
    /// A token: the state takes it without telling the views, and the stream bubble shows it. The
    /// first token of a turn does notify, once, so the transcript mounts that bubble.
    func applyStreamed(_ sequenced: AppliedEvent, last: String) {
        let first = stream.turnID != last
        if first {
            state.apply(event: sequenced.event)
            state.advance(to: sequenced.seq)
        } else {
            storedState.apply(event: sequenced.event)
            storedState.advance(to: sequenced.seq)
        }
        stream.update(turnID: last, text: storedState.turns.last?.text ?? "")
        if first { reconcileOutgoing() }
    }
}
