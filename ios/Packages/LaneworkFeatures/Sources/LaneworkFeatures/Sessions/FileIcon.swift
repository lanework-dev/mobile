import LaneworkDesign
import SwiftUI

/// A chip badge: one to three characters on a small coloured square, like a language mark.
struct FileBadge: Equatable {
    let label: String
    let color: Color
    /// The label colour; white, except on yellow.
    var onColor: Color = .white
}

/// The icon in front of a file chip. The one place that maps an extension to its look.
enum FileIcon: Equatable {
    case badge(FileBadge)
    case symbol(String)

    private static func ui(_ color: UIColor) -> Color { Color(uiColor: color) }

    /// Extension (lower case) to badge. Everything else falls back to `.symbol("doc")`; images and
    /// folders use a symbol too (`icon(for:)`).
    static let badges: [String: FileBadge] = {
        let markdown = FileBadge(label: "M↓", color: TileTone.green.color)
        let javascript = FileBadge(label: "JS", color: ui(.systemYellow), onColor: .black)
        let typescript = FileBadge(label: "TS", color: ui(.systemBlue))
        let cLang = FileBadge(label: "C", color: ui(.systemBlue))
        let cPlusPlus = FileBadge(label: "C+", color: ui(.systemBlue))
        let shell = FileBadge(label: "$", color: ui(.systemGray))
        let web = FileBadge(label: "<>", color: ui(.systemOrange))
        let styles = FileBadge(label: "#", color: ui(.systemIndigo))
        let yamlFile = FileBadge(label: "Y", color: ui(.systemRed))
        let xmlFile = FileBadge(label: "<>", color: ui(.systemTeal))
        var table: [String: FileBadge] = [
            "swift": FileBadge(label: "Sw", color: ui(.systemOrange)),
            "py": FileBadge(label: "Py", color: ui(.systemIndigo)),
            "rb": FileBadge(label: "Rb", color: ui(.systemRed)),
            "go": FileBadge(label: "Go", color: ui(.systemTeal)),
            "rs": FileBadge(label: "Rs", color: ui(.systemBrown)),
            "java": FileBadge(label: "Jv", color: ui(.systemBrown)),
            "kt": FileBadge(label: "Kt", color: ui(.systemPurple)),
            "cs": FileBadge(label: "C#", color: ui(.systemPurple)),
            "php": FileBadge(label: "Ph", color: ui(.systemIndigo)),
            "json": FileBadge(label: "{}", color: ui(.systemGray)),
            "toml": FileBadge(label: "T", color: ui(.systemGray)),
            "sql": FileBadge(label: "SQL", color: ui(.systemTeal)),
            "lua": FileBadge(label: "Lu", color: ui(.systemIndigo)),
            "txt": FileBadge(label: "Tx", color: ui(.systemGray)),
        ]
        for ext in ["md", "mdx", "markdown"] { table[ext] = markdown }
        for ext in ["js", "jsx", "mjs", "cjs"] { table[ext] = javascript }
        for ext in ["ts", "tsx"] { table[ext] = typescript }
        for ext in ["c", "h"] { table[ext] = cLang }
        for ext in ["cpp", "hpp", "cc"] { table[ext] = cPlusPlus }
        for ext in ["sh", "zsh", "bash"] { table[ext] = shell }
        for ext in ["html", "htm"] { table[ext] = web }
        for ext in ["css", "scss"] { table[ext] = styles }
        for ext in ["yaml", "yml"] { table[ext] = yamlFile }
        table["xml"] = xmlFile
        return table
    }()

    /// Folder and image chips get a symbol, a known extension its badge, anything else `doc`.
    static func icon(for chip: FileChip) -> FileIcon {
        switch chip.kind {
        case .folder: return .symbol("folder")
        case .image: return .symbol("photo")
        default:
            if let ext = chip.fileExtension, let badge = badges[ext] { return .badge(badge) }
            return .symbol("doc")
        }
    }
}

/// The icon at the size of a capital letter of the body text, so it sits on the line like a word.
struct FileIconView: View {
    let icon: FileIcon
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var labelSize: CGFloat = 8

    var body: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: labelSize * 1.3, weight: .semibold))
                .foregroundStyle(TileTone.green.color)
                .frame(width: side, height: side)
        case .badge(let badge):
            Text(badge.label)
                .font(.system(size: labelSize, weight: .heavy, design: .rounded))
                .foregroundStyle(badge.onColor)
                .lineLimit(1)
                .padding(.horizontal, 2)
                .frame(minWidth: side, minHeight: side)
                .background(badge.color, in: RoundedRectangle(cornerRadius: side * 0.25, style: .continuous))
        }
    }
}
