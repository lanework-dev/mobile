import Foundation

/// What a turn from the desktop shows: the human's text as plain bubbles, and each machine block
/// (`<lanework_summary>`, `<lanework_sessions>`, `<lanework_proposal>`, ...) as one small card.
///
/// Pure. Only known wrappers are read: any other tag stays plain text. A wrapper that is never
/// closed makes the whole text raw (one text block, unchanged). Markdown code is never parsed.
/// Nothing is dropped: what a card does not show is in its `raw`, and the leftovers of a wrapper go
/// to one `.context` card at the end.
struct LaneworkEnvelope: Equatable, Sendable {
    enum Role: Sendable {
        case user, assistant
    }

    enum Block: Equatable, Sendable {
        case text(String)
        case card(LaneworkCard)
    }

    let blocks: [Block]

    /// All the human text, joined. Empty when there is none.
    var body: String {
        blocks.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n\n")
    }

    var cards: [LaneworkCard] {
        blocks.compactMap { if case .card(let card) = $0 { card } else { nil } }
    }

    static func parse(_ text: String, role: Role = .user) -> LaneworkEnvelope {
        let raw = LaneworkEnvelope(blocks: text.isEmpty ? [] : [.text(text)])
        guard text.contains("<") else { return raw }
        var scanners = [MarkupScanner(text, protectingCode: true)]
        // A code fence that never closes can hide a real end tag: then read it as plain text.
        if scanners[0].hasCode { scanners.append(MarkupScanner(text, protectingCode: false)) }
        for scanner in scanners {
            do {
                return try Builder.build(text, role: role, scanner: scanner) ?? raw
            } catch {
                continue
            }
        }
        return raw
    }
}

// MARK: Builder

private struct Builder {
    let scanner: MarkupScanner
    let role: LaneworkEnvelope.Role
    var blocks: [LaneworkEnvelope.Block] = []
    var contexts: [String] = []

    /// The envelope, or nil when the text holds no known wrapper.
    static func build(
        _ text: String, role: LaneworkEnvelope.Role, scanner: MarkupScanner
    ) throws -> LaneworkEnvelope? {
        var builder = Builder(scanner: scanner, role: role)
        var cursor = text.startIndex
        var matched = false
        while true {
            let search = try scanner.next(
                from: cursor, end: text.endIndex, matching: { builder.isKnown($0) })
            guard let element = search else { break }
            matched = true
            builder.addText(text[cursor..<element.outer.lowerBound])
            try builder.add(element)
            cursor = element.outer.upperBound
        }
        guard matched else { return nil }
        builder.addText(text[cursor...])
        let context = builder.contexts.map(trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !context.isEmpty {
            builder.blocks.append(
                .card(
                    .init(
                        kind: .context, title: "Lanework context", subtitle: nil, detail: context,
                        raw: nil)))
        }
        return LaneworkEnvelope(blocks: builder.blocks)
    }

    private init(scanner: MarkupScanner, role: LaneworkEnvelope.Role) {
        self.scanner = scanner
        self.role = role
    }

    /// `lanework-handoff` and `lanework_handoff` are one family: a hyphen after `lanework` reads as
    /// an underscore. Other tags keep their name.
    static func key(_ name: String) -> String {
        name.hasPrefix("lanework-") ? "lanework_" + name.dropFirst("lanework-".count) : name
    }

    func isKnown(_ name: String) -> Bool {
        let name = Self.key(name)
        switch role {
        case .assistant: return name == "lanework_proposal"
        case .user:
            return name == "user_request" || name == "session_reply" || name == "system-reminder"
                || name == "task-notification" || name.hasPrefix("lanework_")
        }
    }

    // MARK: Pieces

    private mutating func addText(_ piece: Substring) {
        let value = Self.trimmed(String(piece))
        guard !value.isEmpty else { return }
        if case .text(let before)? = blocks.last {
            blocks[blocks.count - 1] = .text(before + "\n\n" + value)
        } else {
            blocks.append(.text(value))
        }
    }

    private mutating func add(_ element: MarkupElement) throws {
        let inner = scanner.text[element.inner]
        switch Self.key(element.name) {
        case "user_request":
            addText(inner)
        case "system-reminder":
            contexts.append(String(inner))
        case "lanework_summary":
            blocks.append(.card(LaneworkCards.handoff(String(inner))))
        case "lanework_handoff":
            blocks.append(
                .card(
                    LaneworkCards.handoff(
                        String(inner), from: scanner.attribute("from", of: element))))
        case "lanework_proposal":
            blocks.append(.card(LaneworkCards.proposal(String(inner))))
        case "session_reply":
            blocks.append(.card(LaneworkCards.reply(String(inner))))
        case "task-notification":
            blocks.append(.card(LaneworkCards.backgroundTask(scanner: scanner, range: element.inner)))
        case "lanework_sessions":
            let cards = try LaneworkCards.sessions(scanner: scanner, range: element.inner)
            blocks.append(contentsOf: cards.map { .card($0) })
        default:
            try addWrapper(element)
        }
    }

    /// `<lanework_conductor>` and any other `lanework_` wrapper: its `<user_request>` is the human's
    /// text, the rest is context.
    private mutating func addWrapper(_ element: MarkupElement) throws {
        var cursor = element.inner.lowerBound
        let end = element.inner.upperBound
        let text = scanner.text
        while let request = try scanner.next(from: cursor, end: end, matching: { $0 == "user_request" }) {
            contexts.append(String(text[cursor..<request.outer.lowerBound]))
            addText(text[request.inner])
            cursor = request.outer.upperBound
        }
        contexts.append(String(text[cursor..<end]))
    }

    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
