import SwiftUI

/// The existing banner API, kept for callers. It forwards to `ConnectionStrip`.
public struct ConnectionBanner: View {
    public typealias Line = ConnectionStrip.Line

    private let isVisible: Bool
    private let transport: Line
    private let freshness: Line

    public init(isVisible: Bool, transport: Line, freshness: Line) {
        self.isVisible = isVisible
        self.transport = transport
        self.freshness = freshness
    }

    public var body: some View {
        ConnectionStrip(isVisible: isVisible, transport: transport, freshness: freshness)
    }
}

#Preview("Connection banner, light") {
    ConnectionBannerPreview().preferredColorScheme(.light)
}

#Preview("Connection banner, dark") {
    ConnectionBannerPreview().preferredColorScheme(.dark)
}

private struct ConnectionBannerPreview: View {
    private func minutesAgo(_ minutes: Double) -> Date {
        Date.now.addingTimeInterval(-minutes * 60)
    }

    private func transport(_ title: String, _ image: String, _ tone: Tone) -> ConnectionBanner.Line {
        .init(systemImage: image, tone: tone, text: Text(title))
    }

    private func saved(minutes: Double) -> ConnectionBanner.Line {
        let date = minutesAgo(minutes)
        return .init(
            systemImage: "clock.arrow.circlepath", tone: .warning,
            text: Text("Showing saved data, updated \(date, format: .relative(presentation: .named))"))
    }

    var body: some View {
        VStack(spacing: Space.m) {
            ConnectionBanner(
                isVisible: true,
                transport: transport("Reconnecting", "arrow.triangle.2.circlepath", .warning),
                freshness: saved(minutes: 5))
            ConnectionBanner(
                isVisible: true, transport: transport("Connected", "checkmark.circle", .success),
                freshness: saved(minutes: 1))
            ConnectionBanner(
                isVisible: true, transport: transport("Desktop unreachable", "wifi.slash", .critical),
                freshness: .init(systemImage: "tray", tone: .neutral, text: Text("No data yet")))
        }
        .padding(Space.m)
    }
}
