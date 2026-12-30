import LaneworkDesign
import MarkdownUI
import SwiftUI

/// The assistant's markdown, in the app's own tokens: system colours and Dynamic Type, quiet in
/// light and dark. Code blocks and tables scroll sideways instead of wrapping. Images are never
/// fetched: they show as a placeholder naming their host.
struct AssistantMarkdown: View {
    let text: String
    /// The body size at the current Dynamic Type setting; the theme's sizes are relative to it.
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = ChatMetrics.bodyPointSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    /// The link action from above (`safeLinks()`), for every link that is not a file path.
    @Environment(\.openURL) private var outerOpenURL
    @State private var copies = 0

    var body: some View {
        let style = FileChipStyle(colorScheme: colorScheme, typeSize: typeSize, scale: displayScale)
        // Inline code that names a file becomes an icon and a bold link that copies the path;
        // see FilePathChip.swift. The icon is a bitmap, so the view is recreated when the look it
        // was drawn for changes.
        Markdown(FilePathChip.linkify(text))
            .markdownTheme(.lanework(bodySize: bodySize))
            // Agent text never loads a remote image; see SafeMarkdownProviders.swift.
            .safeMarkdownImages(chipStyle: style)
            .id(style)
            .textSelection(.enabled)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if let chip = FilePathChip.chip(from: url, scheme: FilePathChip.copyScheme) {
                        SafePasteboard.copy(chip.path)
                        copies += 1
                    } else {
                        outerOpenURL(url)
                    }
                    return .handled
                }
            )
            .sensoryFeedback(.success, trigger: copies)
    }
}

/// Fills for the conversation. System colours, so light and dark both work.
enum QuietFill {
    /// Code and table stripes inside a bubble: a light veil of the text colour.
    static let inset = Color.primary.opacity(0.08)
}

@MainActor
extension Theme {
    static func lanework(bodySize: CGFloat) -> Theme {
        Theme()
            .inline(bodySize: bodySize)
            .headings()
            .textBlocks()
            .blocks()
    }

    private func inline(bodySize: CGFloat) -> Theme {
        self
            .text {
                FontSize(bodySize)
                ForegroundColor(.primary)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(ChatMetrics.codeSizeRatio))
                BackgroundColor(QuietFill.inset)
            }
            // A file path is a bold link (FilePathChip.linkify): the link makes it tappable and
            // the bold text takes the plain text colour, so it is not link blue.
            .strong {
                FontWeight(.semibold)
                ForegroundColor(.primary)
            }
            .emphasis { FontStyle(.italic) }
            .link { ForegroundColor(.accentColor) }
    }

    private func headings() -> Theme {
        self
            .heading1 { Theme.heading($0, size: 1.3) }
            .heading2 { Theme.heading($0, size: 1.2) }
            .heading3 { Theme.heading($0, size: 1.1) }
            .heading4 { Theme.heading($0, size: 1.0) }
            .heading5 { Theme.heading($0, size: 1.0) }
            .heading6 { Theme.heading($0, size: 1.0, secondary: true) }
    }

    private func textBlocks() -> Theme {
        self
            .paragraph { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(ChatMetrics.lineSpacing)
                    .markdownMargin(top: 0, bottom: ChatMetrics.blockSpacing)
            }
            .blockquote { configuration in
                configuration.label
                    .markdownTextStyle { ForegroundColor(.secondary) }
                    .padding(.leading, ChatMetrics.blockSpacing)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color(uiColor: .separator)).frame(width: 3)
                    }
                    .markdownMargin(top: 0, bottom: ChatMetrics.blockSpacing)
            }
            .list { $0.label.markdownMargin(top: 0, bottom: ChatMetrics.blockSpacing) }
            .listItem { $0.label.markdownMargin(top: ChatMetrics.listItemSpacing) }
            .thematicBreak {
                Divider().markdownMargin(top: ChatMetrics.blockSpacing, bottom: ChatMetrics.blockSpacing)
            }
    }

    private func blocks() -> Theme {
        self
            .codeBlock { configuration in
                ScrollView(.horizontal, showsIndicators: false) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: true)
                        .lineSpacing(ChatMetrics.lineSpacing)
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(ChatMetrics.codeSizeRatio))
                        }
                        .padding(ChatMetrics.codeBlockPadding)
                }
                .background(QuietFill.inset)
                .clipShape(RoundedRectangle(cornerRadius: Radius.m))
                .markdownMargin(top: 0, bottom: ChatMetrics.blockSpacing)
            }
            .table { configuration in
                ScrollView(.horizontal, showsIndicators: false) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: true)
                        .markdownTableBorderStyle(.init(color: Color(uiColor: .separator)))
                        .markdownTableBackgroundStyle(
                            .alternatingRows(Color.clear, QuietFill.inset))
                }
                .markdownMargin(top: 0, bottom: ChatMetrics.blockSpacing)
            }
            .tableCell { configuration in
                configuration.label
                    .markdownTextStyle {
                        if configuration.row == 0 { FontWeight(.semibold) }
                        FontSize(.em(ChatMetrics.codeSizeRatio))
                    }
                    .padding(.vertical, ChatMetrics.listItemSpacing)
                    .padding(.horizontal, ChatMetrics.codeBlockPadding)
            }
    }

    private static func heading(
        _ configuration: BlockConfiguration, size: CGFloat, secondary: Bool = false
    ) -> some View {
        configuration.label
            .markdownTextStyle {
                FontWeight(.semibold)
                FontSize(.em(size))
                if secondary { ForegroundColor(.secondary) }
            }
            .markdownMargin(top: ChatMetrics.blockSpacing, bottom: ChatMetrics.headingSpacingBelow)
    }
}
