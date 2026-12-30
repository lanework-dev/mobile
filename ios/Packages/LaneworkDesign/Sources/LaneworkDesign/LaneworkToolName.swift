import Foundation

/// Lanework's own MCP tools under a short name, the same rules as the desktop
/// (`apps/desktop/shared/tool-names.ts`): `mcp__lanework_control__sessions_start` reads as
/// `SessionStart`. The Mac keeps sending the raw name; this is only how the phone draws it.
public enum LaneworkToolName {
    /// Lanework's servers, as their tools are prefixed. `\b` keeps a longer word from matching.
    private static let pattern =
        #"\bmcp__(?:lanework|lanework_control|lanework_kit|lanework-kit)__([A-Za-z0-9_]+)"#

    // swiftlint:disable:next force_try
    private static let regex = try! NSRegularExpression(pattern: pattern)

    /// A first word read as one thing: `sessions_start` starts a session.
    private static let singular: [String: String] = [
        "sessions": "session", "conversations": "conversation", "conductors": "conductor",
        "models": "model", "chains": "chain", "runs": "run", "rules": "rule", "reviews": "review",
        "boards": "board",
    ]

    /// `sessions_answer` becomes `SessionAnswer`; `find_files` becomes `FindFiles`.
    private static func pascal(_ name: String) -> String {
        var words = name.split(separator: "_").map(String.init)
        if words.count > 1, let one = singular[words[0]] { words[0] = one }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// The short name of one of Lanework's tools, or nil for any other tool. The whole name must
    /// match: a name that only starts like ours, or carries more after it, is not ours.
    public static func short(_ tool: String) -> String? {
        let whole = NSRange(tool.startIndex..., in: tool)
        guard let match = regex.firstMatch(in: tool, range: whole), match.range == whole,
            let name = Range(match.range(at: 1), in: tool)
        else { return nil }
        return pascal(String(tool[name]))
    }

    /// A tool's name for people: Lanework's short, any other as it is.
    public static func display(_ tool: String) -> String { short(tool) ?? tool }

    /// Text with every Lanework tool name in it shortened.
    public static func mask(_ text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let name = Range(match.range(at: 1), in: text)
            else { continue }
            result += text[cursor..<whole.lowerBound] + pascal(String(text[name]))
            cursor = whole.upperBound
        }
        return result + text[cursor...]
    }
}
