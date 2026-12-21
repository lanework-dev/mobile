import Foundation

/// The one line a session list row shows for a text that may hold Lanework markup. Pure.
enum SessionPreview {
    /// The human's words when there are any (from `<user_request>` or plain text), else a short
    /// name for the first machine block ("Handoff", "Session finished"). Raw XML never shows.
    static func text(_ raw: String) -> String {
        let envelope = LaneworkEnvelope.parse(raw, role: .user)
        let body = collapse(envelope.body)
        if envelope.cards.isEmpty { return plain(body.isEmpty ? raw : body) }
        if !body.isEmpty { return body }
        return envelope.cards.first(where: { $0.kind != .context })?.title ?? envelope.cards[0].title
    }

    /// Text that is not an envelope: tags that did not parse are cut out, an unfinished one (a title
    /// the desktop shortened in the middle of a tag) to the end.
    private static func plain(_ value: String) -> String {
        let cleaned = collapse(value.replacing(#/<\/?[A-Za-z_][^>]*(>|$)/#, with: ""))
        if !cleaned.isEmpty { return cleaned }
        return value.lowercased().contains("handoff") ? "Handoff" : "Message"
    }

    private static func collapse(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
