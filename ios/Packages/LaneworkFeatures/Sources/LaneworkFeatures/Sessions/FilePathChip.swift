import Foundation

/// An inline code span that names a file or folder, as the desktop app shows it: a small kind icon
/// and the path. Pure: no views, so the rules are easy to test.
struct FileChip: Equatable {
    /// What the icon shows. Grouped by extension.
    enum Kind: String, Equatable, CaseIterable {
        case markdown, code, config, image, folder, other

        /// The SF Symbol for the group (iOS 18 has `text.document`, the closest to "M↓").
        var symbol: String {
            switch self {
            case .markdown: "text.document"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .config: "curlybraces"
            case .image: "photo"
            case .folder: "folder"
            case .other: "doc"
            }
        }
    }

    /// The text exactly as written, `:12:3` included. This is what is shown and what is copied.
    let path: String
    let kind: Kind

    /// The lower-case extension of the file name, without `:line:col`; nil for a folder or none.
    var fileExtension: String? {
        let core = FilePathChip.strippingLocation(path)
        let name = core.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return FilePathChip.fileExtension(of: name)?.lowercased()
    }
}

enum FilePathChip {
    static let iconScheme = "lanework-icon"
    static let copyScheme = "lanework-copy"

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdx"]
    private static let codeExtensions: Set<String> = [
        "swift", "js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "rs", "go", "java", "kt", "kts", "c", "h",
        "cc", "cpp", "hpp", "m", "mm", "rb", "sh", "zsh", "bash", "php", "cs", "lua", "sql", "html",
        "css", "scss", "vue", "svelte", "dart", "gradle",
    ]
    private static let configExtensions: Set<String> = [
        "json", "jsonc", "json5", "yaml", "yml", "toml", "plist", "xml", "ini", "xcconfig", "entitlements",
        "env", "conf", "cfg",
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "ico", "tiff", "bmp",
    ]
    private static let otherExtensions: Set<String> = [
        "txt", "log", "csv", "tsv", "pdf", "lock", "zip", "tar", "gz", "mov", "mp4", "mp3", "wav",
        "xcodeproj", "xcworkspace", "app", "ipa", "patch", "diff", "resolved",
    ]
    private static let knownExtensions =
        markdownExtensions.union(codeExtensions).union(configExtensions).union(imageExtensions)
        .union(otherExtensions).union(Set(FileIcon.badges.keys))
    /// Domain endings that would otherwise read as file extensions (`example.com`).
    private static let domainEndings: Set<String> = ["com", "org", "net", "io", "dev", "edu", "gov"]
    private static let forbidden = Set("<>(){}[]=`\\|\"',;*?!#$^&%")
    private static let maxLength = 200

    /// Whether an inline code span is a path worth a chip, and of which kind.
    ///
    /// Rules: no whitespace, none of `<>(){}[]=`\|"',;*?!#$^&%`, no `://`, no `@` outside a path with
    /// a `/`. An optional `:line` or `:line:column` ends it and stays in the text. The rest must be
    /// a folder (ends with `/`), or a file name whose extension has 1-8 letters or digits and at
    /// least one letter (`1.5` and `v1.2.3` are not files). With no `/` the extension must be a
    /// known one, so `self.state` or `example.com` stay plain code. Without an extension, a path
    /// needs a start (`/`, `./`, `../`, `~/`) or two `/` (`src/app/main`); `a/b` and `and/or`
    /// stay plain code.
    static func parse(_ code: String) -> FileChip? {
        guard !code.isEmpty, code.count <= maxLength, !code.contains("://") else { return nil }
        guard !hasForbiddenCharacter(code) else { return nil }
        let core = strippingLocation(code)
        guard core.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        let hasSlash = core.contains("/")
        if core.contains("@") && !hasSlash { return nil }
        if core.hasSuffix("/") { return FileChip(path: code, kind: .folder) }

        let name = String(core.split(separator: "/", omittingEmptySubsequences: false).last ?? "")
        guard !name.isEmpty, name != ".", name != "..", !["e.g", "i.e"].contains(name.lowercased()) else {
            return nil
        }
        if let ext = fileExtension(of: name) {
            guard let kind = kind(ofExtension: ext, hasSlash: hasSlash) else { return nil }
            return FileChip(path: code, kind: kind)
        }
        // No extension: a path needs a start or two separators.
        let anchored = ["/", "./", "../", "~/"].contains { core.hasPrefix($0) }
        guard anchored || core.filter({ $0 == "/" }).count >= 2 else { return nil }
        return FileChip(path: code, kind: .other)
    }

    private static func hasForbiddenCharacter(_ code: String) -> Bool {
        let blocked = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        return code.unicodeScalars.contains { blocked.contains($0) }
            || code.contains { forbidden.contains($0) }
    }

    /// The group for an extension, or nil if it is not one (see `parse`).
    private static func kind(ofExtension ext: String, hasSlash: Bool) -> FileChip.Kind? {
        let valid =
            (1...8).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard valid, ext.contains(where: \.isLetter) else { return nil }
        let lowered = ext.lowercased()
        if !hasSlash && (!knownExtensions.contains(lowered) || domainEndings.contains(lowered)) { return nil }
        return kind(forExtension: lowered)
    }

    /// The path without a trailing `:12` or `:12:3`.
    static func strippingLocation(_ code: String) -> String {
        var parts = code.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var removed = 0
        while parts.count > 1, removed < 2, isNumber(parts[parts.count - 1]) {
            parts.removeLast()
            removed += 1
        }
        return parts.joined(separator: ":")
    }

    private static func isNumber(_ part: String) -> Bool {
        !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func fileExtension(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.endIndex else { return nil }
        let ext = String(name[name.index(after: dot)...])
        return ext.isEmpty ? nil : ext
    }

    private static func kind(forExtension ext: String) -> FileChip.Kind {
        if markdownExtensions.contains(ext) { return .markdown }
        if codeExtensions.contains(ext) { return .code }
        if configExtensions.contains(ext) { return .config }
        if imageExtensions.contains(ext) { return .image }
        return .other
    }

    // MARK: Markdown rewrite

    /// Rewrites each inline code span that is a path into one inline image whose URL carries the
    /// path (`FileChipImage` draws the whole chip), outside fenced code blocks. A span already
    /// inside a link is left alone.
    static func linkify(_ markdown: String) -> String {
        guard markdown.contains("`") else { return markdown }
        var output: [Substring] = []
        var fence: Character?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let marker = fenceMarker(of: trimmed) {
                if fence == nil {
                    fence = marker
                } else if fence == marker {
                    fence = nil
                }
                output.append(line)
                continue
            }
            output.append(fence == nil ? Substring(rewrite(line: String(line))) : line)
        }
        return output.joined(separator: "\n")
    }

    private static func fenceMarker(of line: Substring) -> Character? {
        guard let marker = line.first, marker == "`" || marker == "~" else { return nil }
        return line.prefix(3).allSatisfy { $0 == marker } && line.prefix(3).count == 3 ? marker : nil
    }

    private static let span = try? NSRegularExpression(pattern: "(?<![`\\\\\\[])`([^`\\n]+)`(?![`]|\\]\\()")

    private static func rewrite(line: String) -> String {
        guard let span, line.contains("`") else { return line }
        let range = NSRange(line.startIndex..., in: line)
        var result = ""
        var cursor = line.startIndex
        for match in span.matches(in: line, range: range) {
            guard let whole = Range(match.range, in: line), let inner = Range(match.range(at: 1), in: line),
                let chip = parse(String(line[inner])), let icon = url(iconScheme, chip.path),
                let copy = url(copyScheme, chip.path)
            else { continue }
            result += line[cursor..<whole.lowerBound]
            // Icon, a non-breaking space that no line break may split from it, then the path as a
            // bold link: MarkdownUI styles it as chip text (`Theme.lanework`) and the tap copies it.
            result += "![](<\(icon.absoluteString)>)\u{2060}\u{00A0}"
            result += "[**\(escaped(chip.path))**](<\(copy.absoluteString)>)"
            cursor = whole.upperBound
        }
        result += line[cursor...]
        return result
    }

    /// Markdown would read a leading or doubled `_` or a `~` in a path as emphasis.
    private static func escaped(_ path: String) -> String {
        path.replacingOccurrences(of: "_", with: "\\_").replacingOccurrences(of: "~", with: "\\~")
    }

    // MARK: Icon and copy URLs

    static func url(_ scheme: String, _ path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "chip"
        components.queryItems = [URLQueryItem(name: "p", value: path)]
        return components.url
    }

    /// The chip behind a URL written by `linkify`. The payload is parsed again, so text the agent
    /// writes itself can only ever draw an icon for, or copy, something that is a path.
    static func chip(from url: URL, scheme: String) -> FileChip? {
        guard url.scheme == scheme,
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let path = items.first(where: { $0.name == "p" })?.value
        else { return nil }
        return parse(path)
    }
}
