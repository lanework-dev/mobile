import Foundation

/// What each wrapper becomes: a headline, a line under it, and what opens when tapped.
enum LaneworkCards {
    typealias Card = LaneworkCard

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstLine(_ value: String) -> String? {
        value.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// `<lanework-handoff from="claude">`: a session handed to another agent. The row says who from
    /// when the tag says it; the body opens on tap.
    static func handoff(_ inner: String, from: String?) -> Card {
        let body = trimmed(inner)
        guard let from else { return handoff(inner) }
        return Card(
            kind: .handoff, title: "Handoff", subtitle: "From \(from.capitalized)",
            detail: body.isEmpty ? nil : body, raw: nil)
    }

    /// `<lanework_summary>`: the one-line title the desktop gives a handoff.
    static func handoff(_ inner: String) -> Card {
        let title = trimmed(inner)
        let single = !title.contains(where: \.isNewline) && title.count <= 60
        return Card(
            kind: .handoff, title: "Handoff", subtitle: title.isEmpty ? nil : title,
            detail: single ? nil : title, raw: nil)
    }

    /// `<lanework_proposal>`: a plan the desktop draws as a card to approve. The wire format of its
    /// body is not documented, so the row shows a JSON `title` when there is one, else the first line.
    static func proposal(_ inner: String) -> Card {
        let body = trimmed(inner)
        return Card(
            kind: .proposal, title: "Proposal", subtitle: proposalTitle(body),
            detail: body.isEmpty ? nil : body, raw: nil)
    }

    private static func proposalTitle(_ body: String) -> String? {
        if let title = jsonTitle(body) { return title }
        guard let line = firstLine(body) else { return nil }
        let plain = trimmed(String(line.drop { $0 == "#" }))
        return plain.isEmpty ? nil : plain
    }

    private static func jsonTitle(_ body: String) -> String? {
        guard body.hasPrefix("{"), let data = body.data(using: .utf8) else { return nil }
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let title = (object?["title"] as? String).map(trimmed)
        return title?.isEmpty == false ? title : nil
    }

    /// A `<session_reply>` outside a `<lanework_sessions>` note.
    static func reply(_ inner: String) -> Card {
        let body = trimmed(inner)
        return Card(
            kind: .session, title: "Session reply", subtitle: firstLine(body),
            detail: body.isEmpty ? nil : body, raw: nil)
    }

    /// `<task-notification>` (Claude Code): a background task or subagent ended.
    static func backgroundTask(scanner: MarkupScanner, range: Range<String.Index>) -> Card {
        let status = scanner.child(named: "status", in: range)
        let summary = scanner.child(named: "summary", in: range)
        let result = scanner.child(named: "result", in: range)
        let inner = trimmed(String(scanner.text[range]))
        return Card(
            kind: .backgroundTask, title: status.map { "Background task \($0)" } ?? "Background task",
            subtitle: summary.flatMap(firstLine), detail: result ?? summary ?? inner,
            raw: result == nil && summary == nil ? nil : inner)
    }

    // MARK: Sessions

    private struct Entry {
        let title: String
        let status: String
    }

    /// `<lanework_sessions>`: the desktop tells the conductor that sessions it started stopped. One
    /// card per session listed (`- <id> "<title>": <status>`), with its `<session_reply>` inside; the
    /// note's own prose is in `raw`.
    static func sessions(scanner: MarkupScanner, range: Range<String.Index>) throws -> [Card] {
        let text = scanner.text
        var replies: [String] = []
        var prose: [String] = []
        var cursor = range.lowerBound
        while true {
            let search = try scanner.next(
                from: cursor, end: range.upperBound, matching: { $0 == "session_reply" })
            guard let reply = search else { break }
            prose.append(String(text[cursor..<reply.outer.lowerBound]))
            replies.append(trimmed(String(text[reply.inner])))
            cursor = reply.outer.upperBound
        }
        prose.append(String(text[cursor..<range.upperBound]))
        let note = trimmed(String(text[range]))
        let entries = prose.joined(separator: "\n").split(whereSeparator: \.isNewline).compactMap {
            entry(String($0))
        }
        guard !entries.isEmpty, replies.isEmpty || replies.count == entries.count else {
            // Not the shape we know: one card, everything inside.
            let joined = replies.filter { !$0.isEmpty }.joined(separator: "\n\n")
            return [
                Card(
                    kind: .session, title: "Session update", subtitle: nil,
                    detail: joined.isEmpty ? note : joined, raw: joined.isEmpty ? nil : note)
            ]
        }
        return entries.enumerated().map { index, entry in
            let reply = replies.isEmpty || replies[index].isEmpty ? nil : replies[index]
            return Card(
                kind: .session, title: headline(entry.status), subtitle: entry.title,
                detail: reply ?? entry.status, raw: note)
        }
    }

    private static func headline(_ status: String) -> String {
        let lower = status.lowercased()
        if lower.contains("finished") { return "Session finished" }
        if lower.contains("permission") { return "Session needs a permission" }
        if lower.contains("question") { return "Session has a question" }
        return "Session update"
    }

    /// `- <id> "<title>": <status>`
    private static func entry(_ line: String) -> Entry? {
        let line = trimmed(line)
        guard line.hasPrefix("- "), let space = line.dropFirst(2).firstIndex(of: " ") else { return nil }
        let rest = line[line.index(after: space)...]
        guard rest.hasPrefix("\""), let close = rest.range(of: "\": ") else { return nil }
        let title = String(rest[rest.index(after: rest.startIndex)..<close.lowerBound])
        let status = trimmed(String(rest[close.upperBound...]))
        return status.isEmpty ? nil : Entry(title: title, status: status)
    }
}
