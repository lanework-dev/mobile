import LaneworkDesign
import MarkdownUI
import SwiftUI

/// The assistant's markdown, in the app's own tokens: system colours and Dynamic Type, quiet in
/// light and dark. Code blocks and tables scroll sideways instead of wrapping. Images are never
/// fetched: they show as a placeholder naming their host.
struct AssistantMarkdown: View {
    let text: String
    /// The body size at the current Dynamic Type setting; the theme's sizes are relative to it.
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = LaneworkFont.chatSize

    var body: some View {
        Markdown(text)
            .markdownTheme(.lanework(bodySize: bodySize))
            // Agent text never loads a remote image; see SafeMarkdownProviders.swift.
            .safeMarkdownImages()
            .textSelection(.enabled)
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
                FontSize(.em(0.88))
                BackgroundColor(QuietFill.inset)
            }
            .strong { FontWeight(.semibold) }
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
                    .relativeLineSpacing(.em(0.15))
                    .markdownMargin(top: 0, bottom: Space.s + Space.xs)
            }
            .blockquote { configuration in
                configuration.label
                    .markdownTextStyle { ForegroundColor(.secondary) }
                    .padding(.leading, Space.s + Space.xs)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color(uiColor: .separator)).frame(width: 3)
                    }
                    .markdownMargin(top: 0, bottom: Space.s + Space.xs)
            }
            .list { $0.label.markdownMargin(top: 0, bottom: Space.s + Space.xs) }
            .listItem { $0.label.markdownMargin(top: .em(0.2)) }
            .thematicBreak {
                Divider().markdownMargin(top: Space.s, bottom: Space.s)
            }
    }

    private func blocks() -> Theme {
        self
            .codeBlock { configuration in
                ScrollView(.horizontal, showsIndicators: false) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: true)
                        .relativeLineSpacing(.em(0.15))
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(0.85))
                        }
                        .padding(Space.s + Space.xs)
                }
                .background(QuietFill.inset)
                .clipShape(RoundedRectangle(cornerRadius: Radius.m))
                .markdownMargin(top: 0, bottom: Space.s + Space.xs)
            }
            .table { configuration in
                ScrollView(.horizontal, showsIndicators: false) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: true)
                        .markdownTableBorderStyle(.init(color: Color(uiColor: .separator)))
                        .markdownTableBackgroundStyle(
                            .alternatingRows(Color.clear, QuietFill.inset))
                }
                .markdownMargin(top: 0, bottom: Space.s + Space.xs)
            }
            .tableCell { configuration in
                configuration.label
                    .markdownTextStyle {
                        if configuration.row == 0 { FontWeight(.semibold) }
                        FontSize(.em(0.9))
                    }
                    .padding(.vertical, Space.xs + 1)
                    .padding(.horizontal, Space.s + Space.xs)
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
            .markdownMargin(top: Space.s, bottom: Space.s)
    }
}
