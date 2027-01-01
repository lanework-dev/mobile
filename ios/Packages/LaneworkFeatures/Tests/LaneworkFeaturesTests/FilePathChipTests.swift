import Foundation
import Testing

@testable import LaneworkFeatures

@Suite("File path chips", .timeLimit(.minutes(3)))
struct FilePathChipTests {
    @Test(arguments: [
        (".agents/artifacts/plan.md", FileChip.Kind.markdown),
        ("README.md", .markdown),
        ("Package.swift", .code),
        ("src/app/main.ts", .code),
        ("config/app.json", .config),
        ("Assets/logo.png", .image),
        ("./build.sh", .code),
        ("../notes/todo.txt", .other),
        ("~/Library/log.log", .other),
        ("docs/", .folder),
        ("/usr/local/bin", .other),
        ("src/app/main", .other),
    ])
    func accepts(_ code: String, kind: FileChip.Kind) {
        let chip = FilePathChip.parse(code)
        #expect(chip?.path == code)
        #expect(chip?.kind == kind)
    }

    @Test func keepsLineAndColumnInTheText() {
        #expect(FilePathChip.parse("Sources/App.swift:12")?.path == "Sources/App.swift:12")
        #expect(FilePathChip.parse("Sources/App.swift:12:3")?.kind == .code)
        #expect(FilePathChip.parse("App.swift:12:3")?.path == "App.swift:12:3")
    }

    @Test(arguments: [
        "", "https://example.com/a.md", "file://a/b.md", "1.5", "v1.2.3", "a/b", "and/or", "viewModel.state",
        "example.com", "e.g", "has space.md", "a b/c.md", "foo(bar).swift", "<tag>.md", "a=b.json", "{x}.md",
        "...", "/", "name@host.md", "Foo.bar", "#fff", "10:30",
    ])
    func rejects(_ code: String) {
        #expect(FilePathChip.parse(code) == nil)
    }

    @Test func rewritesOnlyPathsOutsideCodeBlocks() {
        let source = "See `a/b.md` and `x.y`.\n```\n`c/d.md`\n```\n`e/f.md`"
        let out = FilePathChip.linkify(source)
        #expect(out.contains("![](<lanework-icon://chip?p=a/b.md>)\u{2060}\u{00A0}"))
        #expect(out.contains("[**a/b.md**](<lanework-copy://chip?p=a/b.md>)"))
        #expect(out.contains("`x.y`") && !out.contains("`a/b.md`"))
        #expect(out.contains("\n`c/d.md`\n"))
        #expect(out.hasSuffix("[**e/f.md**](<lanework-copy://chip?p=e/f.md>)"))
    }

    @Test func markdownPunctuationInAPathIsEscaped() {
        let out = FilePathChip.linkify("`src/__init__.py` `~/a_b/c.md`")
        #expect(out.contains("[**src/\\_\\_init\\_\\_.py**]"))
        #expect(out.contains("[**\\~/a\\_b/c.md**]"))
    }

    @Test func twoChipsInOneLineBothGetAnIcon() {
        let out = FilePathChip.linkify("`a/b.md` và `c/d.swift`")
        #expect(out.components(separatedBy: "![](").count == 3)
    }

    @Test func leavesLinkedCodeAndPlainTextAlone() {
        let linked = "[`a/b.md`](https://example.com)"
        #expect(FilePathChip.linkify(linked) == linked)
        #expect(FilePathChip.linkify("no code here") == "no code here")
    }

    @Test func linkURLsRoundTripAndOnlyCarryAPath() throws {
        let copy = try #require(FilePathChip.url(FilePathChip.copyScheme, "docs/a.md:3"))
        #expect(FilePathChip.chip(from: copy, scheme: FilePathChip.copyScheme)?.path == "docs/a.md:3")
        #expect(FilePathChip.chip(from: copy, scheme: FilePathChip.iconScheme) == nil)
        let forged = try #require(URL(string: "lanework-copy://chip?p=not%20a%20path"))
        #expect(FilePathChip.chip(from: forged, scheme: FilePathChip.copyScheme) == nil)
        let web = try #require(URL(string: "https://a.example/b.md"))
        #expect(FilePathChip.chip(from: web, scheme: FilePathChip.copyScheme) == nil)
    }

    private func icon(_ code: String) throws -> FileIcon {
        FileIcon.icon(for: try #require(FilePathChip.parse(code)))
    }

    @Test(arguments: [
        ("a/README.md", "M↓"), ("a/x.mdx", "M↓"), ("a/App.swift", "Sw"), ("a/x.js", "JS"), ("a/x.jsx", "JS"),
        ("a/x.mjs", "JS"), ("a/x.cjs", "JS"), ("a/x.ts", "TS"), ("a/x.tsx", "TS"), ("a/x.py", "Py"),
        ("a/x.rb", "Rb"), ("a/x.go", "Go"), ("a/x.rs", "Rs"), ("a/x.java", "Jv"), ("a/x.kt", "Kt"),
        ("a/x.c", "C"), ("a/x.h", "C"), ("a/x.cpp", "C+"), ("a/x.hpp", "C+"), ("a/x.cs", "C#"),
        ("a/x.php", "Ph"), ("a/x.sh", "$"), ("a/x.zsh", "$"), ("a/x.bash", "$"), ("a/x.html", "<>"),
        ("a/x.css", "#"), ("a/x.scss", "#"), ("a/x.json", "{}"), ("a/x.yaml", "Y"), ("a/x.yml", "Y"),
        ("a/x.toml", "T"), ("a/x.xml", "<>"), ("a/x.sql", "SQL"), ("a/x.lua", "Lu"), ("a/x.txt", "Tx"),
    ])
    func languagesGetTheirBadge(_ code: String, label: String) throws {
        guard case .badge(let badge) = try icon(code) else {
            Issue.record("\(code) has no badge")
            return
        }
        #expect(badge.label == label)
    }

    @Test func extensionsAreCaseInsensitiveAndIgnoreTheLocation() throws {
        #expect(try icon("Docs/README.MD") == icon("docs/readme.md"))
        #expect(try icon("Sources/App.Swift:12:3") == icon("a/b.swift"))
    }

    @Test func imagesFoldersAndStrangersUseSymbols() throws {
        for code in ["a/x.png", "a/x.JPG", "a/x.gif", "a/x.svg", "a/x.webp"] {
            #expect(try icon(code) == .symbol("photo"))
        }
        #expect(try icon("docs/") == .symbol("folder"))
        #expect(try icon("a/file.xyz") == .symbol("doc"))
        #expect(try icon("src/app/main") == .symbol("doc"))
    }

    @Test func everyBadgeExtensionCanStandAloneAsAChip() {
        for ext in FileIcon.badges.keys { #expect(FilePathChip.parse("name.\(ext)") != nil, "\(ext)") }
    }
}
