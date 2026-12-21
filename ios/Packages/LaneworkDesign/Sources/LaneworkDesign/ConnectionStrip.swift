import SwiftUI

/// A thin status strip with two lines: transport health and data freshness. It knows nothing of
/// the connection model: the caller says what each line reads and whether the strip shows.
public struct ConnectionStrip: View {
    /// One status line: an icon, its tone and the text.
    public struct Line {
        public let systemImage: String
        public let tone: Tone
        public let text: Text

        public init(systemImage: String, tone: Tone, text: Text) {
            self.systemImage = systemImage
            self.tone = tone
            self.text = text
        }
    }

    private let isVisible: Bool
    private let transport: Line
    private let freshness: Line
    @ScaledMetric(relativeTo: .caption) private var iconWidth: CGFloat = 16

    public init(isVisible: Bool, transport: Line, freshness: Line) {
        self.isVisible = isVisible
        self.transport = transport
        self.freshness = freshness
    }

    public var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: Space.xs) {
                statusLine(transport)
                statusLine(freshness)
            }
            .font(LaneworkFont.caption)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .laneGlass(
                in: RoundedRectangle(cornerRadius: Radius.m),
                fallback: AnyShapeStyle(Palette.secondarySurface),
                decorated: false
            )
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }

    private func statusLine(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: line.systemImage)
                .foregroundStyle(line.tone.color)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            line.text.foregroundStyle(Palette.secondaryText)
        }
    }
}

#Preview("Connection strip, light") {
    ConnectionStripPreview().preferredColorScheme(.light)
}

#Preview("Connection strip, dark") {
    ConnectionStripPreview().preferredColorScheme(.dark)
}

private struct ConnectionStripPreview: View {
    var body: some View {
        VStack(spacing: Space.s) {
            ConnectionStrip(
                isVisible: true,
                transport: .init(
                    systemImage: "arrow.triangle.2.circlepath", tone: .warning,
                    text: Text("Reconnecting")),
                freshness: .init(
                    systemImage: "clock.arrow.circlepath", tone: .warning,
                    text: Text("Saved data, updated 5 min ago")))
            ConnectionStrip(
                isVisible: true,
                transport: .init(
                    systemImage: "wifi.slash", tone: .critical, text: Text("Desktop unreachable")),
                freshness: .init(systemImage: "tray", tone: .neutral, text: Text("No data yet")))
            ConnectionStrip(
                isVisible: false,
                transport: .init(systemImage: "checkmark.circle", tone: .success, text: Text("Connected")),
                freshness: .init(systemImage: "checkmark.circle", tone: .success, text: Text("Up to date")))
        }
        .padding(Space.m)
    }
}
