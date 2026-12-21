import LaneworkDesign
import SwiftUI
import UIKit

/// What a chip icon is drawn for. A bitmap does not follow light and dark or Dynamic Type by
/// itself, so `AssistantMarkdown` recreates its markdown when any of these change.
struct FileChipStyle: Hashable {
    var colorScheme: ColorScheme
    var typeSize: DynamicTypeSize
    var scale: CGFloat
}

/// The icon in front of a file path, as a small bitmap that goes inside the line of text.
enum FileChipImage {
    @MainActor private static var cache: [String: Image] = [:]

    /// Never fails: if rendering does, a plain document glyph.
    @MainActor static func image(for chip: FileChip, style: FileChipStyle) -> Image {
        let key = "\(style.hashValue)|\(chip.path)"
        if let cached = cache[key] { return cached }
        let content = FileIconView(icon: FileIcon.icon(for: chip))
            .environment(\.colorScheme, style.colorScheme)
            .environment(\.dynamicTypeSize, style.typeSize)
        let renderer = ImageRenderer(content: content)
        renderer.scale = style.scale
        guard let bitmap = renderer.uiImage else { return Image(systemName: "doc") }
        let image = Image(uiImage: bitmap).renderingMode(.original)
        if cache.count > 200 { cache.removeAll() }
        cache[key] = image
        return image
    }
}
