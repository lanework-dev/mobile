import Foundation

/// An element found in a text: `<name ...>inner</name>`.
struct MarkupElement {
    let name: String
    let outer: Range<String.Index>
    let inner: Range<String.Index>
}

/// A tag that is opened and never closed, or a start tag that never ends.
struct MarkupMalformed: Error {}

/// Finds `<name>...</name>` elements in a text by position, without building a tree.
///
/// Elements of the same name nest. With `protectingCode`, a `<` inside a markdown code fence or an
/// inline code span is just text: a message that shows XML as code is not parsed. Nothing is
/// copied: every result is a range of the original string.
struct MarkupScanner {
    let text: String
    /// Code regions, sorted and disjoint. Empty when the text has none (or protection is off).
    private let protected: [Range<String.Index>]

    init(_ text: String, protectingCode: Bool) {
        self.text = text
        protected = protectingCode ? Self.codeRanges(in: text) : []
    }

    var hasCode: Bool { !protected.isEmpty }

    /// The next element in `from..<end` whose name passes `matching`, closed by its own end tag.
    /// Throws when it is opened and never closed. Other tags are skipped one `<` at a time.
    func next(
        from start: String.Index, end: String.Index, matching: (String) -> Bool
    ) throws -> MarkupElement? {
        var search = start
        while let tagStart = nextAngle(from: search, end: end) {
            search = text.index(after: tagStart)
            guard let name = openName(at: tagStart), matching(name) else { continue }
            guard let tagEnd = startTagEnd(from: tagStart, end: end) else { throw MarkupMalformed() }
            let close = "</" + name + ">"
            var depth = 1
            var scan = tagEnd
            while depth > 0 {
                guard let angle = nextAngle(from: scan, end: end) else { throw MarkupMalformed() }
                scan = text.index(after: angle)
                if text[angle...].hasPrefix(close) {
                    depth -= 1
                    if depth == 0 {
                        let closeEnd = text.index(angle, offsetBy: close.count)
                        return MarkupElement(name: name, outer: tagStart..<closeEnd, inner: tagEnd..<angle)
                    }
                } else if openName(at: angle) == name {
                    depth += 1
                }
            }
        }
        return nil
    }

    /// The first element named `name` directly searchable in `range`, trimmed; nil when absent.
    func child(named name: String, in range: Range<String.Index>) -> String? {
        guard let found = try? next(from: range.lowerBound, end: range.upperBound, matching: { $0 == name })
        else { return nil }
        let value = text[found.inner].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// The value of attribute `name` on the start tag of `element` (`from="claude"`), trimmed; nil
    /// when absent or empty. Single and double quotes are read; a bare value ends at a space.
    func attribute(_ name: String, of element: MarkupElement) -> String? {
        let tag = text[element.outer.lowerBound..<element.inner.lowerBound]
        let marker = name + "="
        guard let found = tag.range(of: " " + marker) ?? tag.range(of: "\n" + marker) else { return nil }
        var rest = tag[found.upperBound...]
        var value = ""
        if let quote = rest.first, quote == "\"" || quote == "'" {
            rest = rest.dropFirst()
            value = String(rest.prefix { $0 != quote })
        } else {
            value = String(rest.prefix { !$0.isWhitespace && $0 != ">" })
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    // MARK: Tags

    /// The next `<` in `from..<end` that is not in code.
    private func nextAngle(from start: String.Index, end: String.Index) -> String.Index? {
        var search = start
        while search < end, let angle = text[search..<end].firstIndex(of: "<") {
            guard let region = protectedRegion(containing: angle) else { return angle }
            search = region.upperBound
        }
        return nil
    }

    private func protectedRegion(containing index: String.Index) -> Range<String.Index>? {
        guard !protected.isEmpty else { return nil }
        var low = 0
        var high = protected.count
        while low < high {
            let mid = (low + high) / 2
            if protected[mid].lowerBound <= index { low = mid + 1 } else { high = mid }
        }
        guard low > 0, index < protected[low - 1].upperBound else { return nil }
        return protected[low - 1]
    }

    /// The name of an opening tag at `index` (a `<`), or nil for an end tag or anything else.
    private func openName(at index: String.Index) -> String? {
        var cursor = text.index(after: index)
        var name = ""
        while cursor < text.endIndex {
            let char = text[cursor]
            let word = char.isASCII && (char.isLetter || char.isNumber || char == "_")
            guard word || (char == "-" && !name.isEmpty) else { break }
            name.append(char)
            cursor = text.index(after: cursor)
        }
        guard let first = name.first, first.isLetter || first == "_" else { return nil }
        // The name ends at a space or the end of the tag.
        if cursor < text.endIndex, !(text[cursor] == ">" || text[cursor].isWhitespace) { return nil }
        return name
    }

    /// The index after the `>` that ends the start tag at `tagStart`; quotes in attributes are honoured.
    private func startTagEnd(from tagStart: String.Index, end: String.Index) -> String.Index? {
        var quote: Character?
        var cursor = text.index(after: tagStart)
        while cursor < end {
            let char = text[cursor]
            if let open = quote {
                if char == open { quote = nil }
            } else if char == "\"" || char == "'" {
                quote = char
            } else if char == ">" {
                return text.index(after: cursor)
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}

// MARK: Code regions

extension MarkupScanner {
    private struct Fence {
        let start: String.Index
        let marker: Character
        let length: Int
    }

    /// Fenced blocks (``` or ~~~, an unclosed one runs to the end) and inline code spans.
    static func codeRanges(in text: String) -> [Range<String.Index>] {
        guard text.contains("`") || text.contains("~~~") else { return [] }
        var ranges: [Range<String.Index>] = []
        var fence: Fence?
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(where: \.isNewline) ?? text.endIndex
            let next = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
            let line = text[lineStart..<lineEnd]
            if let open = fence {
                if isFenceClose(line, marker: open.marker, length: open.length) {
                    ranges.append(open.start..<lineEnd)
                    fence = nil
                }
            } else if let opened = fenceOpen(line) {
                fence = Fence(start: lineStart, marker: opened.marker, length: opened.length)
            } else if line.contains("`") {
                ranges.append(contentsOf: inlineCode(in: text, line: lineStart..<lineEnd))
            }
            lineStart = next
        }
        if let open = fence { ranges.append(open.start..<text.endIndex) }
        return ranges
    }

    private static func fenceOpen(_ line: Substring) -> (marker: Character, length: Int)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, let marker = trimmed.first, marker == "`" || marker == "~"
        else { return nil }
        let run = trimmed.prefix { $0 == marker }.count
        guard run >= 3 else { return nil }
        // A backtick fence's info string cannot hold a backtick: that is inline code.
        if marker == "`", trimmed.dropFirst(run).contains("`") { return nil }
        return (marker, run)
    }

    private static func isFenceClose(_ line: Substring, marker: Character, length: Int) -> Bool {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return false }
        let run = trimmed.prefix { $0 == marker }.count
        return run >= length && trimmed.dropFirst(run).allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// `` `code` `` and ``` ``co`de`` ``` on one line: a run of n backticks to the next run of n.
    private static func inlineCode(in text: String, line: Range<String.Index>) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var cursor = line.lowerBound
        while cursor < line.upperBound {
            guard text[cursor] == "`" else {
                cursor = text.index(after: cursor)
                continue
            }
            let open = backtickRun(in: text, from: cursor, end: line.upperBound)
            var probe = open.end
            var closed: String.Index?
            while probe < line.upperBound {
                guard text[probe] == "`" else {
                    probe = text.index(after: probe)
                    continue
                }
                let run = backtickRun(in: text, from: probe, end: line.upperBound)
                if run.count == open.count {
                    closed = run.end
                    break
                }
                probe = run.end
            }
            if let closed {
                found.append(cursor..<closed)
                cursor = closed
            } else {
                cursor = open.end
            }
        }
        return found
    }

    private static func backtickRun(
        in text: String, from start: String.Index, end: String.Index
    ) -> (count: Int, end: String.Index) {
        var count = 0
        var cursor = start
        while cursor < end, text[cursor] == "`" {
            count += 1
            cursor = text.index(after: cursor)
        }
        return (count, cursor)
    }
}
