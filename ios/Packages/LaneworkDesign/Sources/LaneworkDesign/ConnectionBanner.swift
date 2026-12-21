import SwiftUI

/// Health of the link to the desktop. Independent of how fresh the data is.
public enum TransportHealth: Sendable, Equatable {
    case connected
    case connecting
    case reconnecting
    case offline

    public var title: String {
        switch self {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .reconnecting: "Reconnecting"
        case .offline: "Desktop unreachable"
        }
    }

    public var systemImage: String {
        switch self {
        case .connected: "checkmark.circle"
        case .connecting, .reconnecting: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        }
    }

    public var tone: Tone {
        switch self {
        case .connected: .success
        case .connecting, .reconnecting: .warning
        case .offline: .critical
        }
    }
}

/// How current the data on screen is. Cached data stays readable offline.
public enum DataFreshness: Sendable, Equatable {
    case live
    case cached(asOf: Date)
    case unavailable

    public var title: String {
        switch self {
        case .live: "Up to date"
        case .cached: "Showing saved data"
        case .unavailable: "No data yet"
        }
    }

    public var systemImage: String {
        switch self {
        case .live: "bolt.horizontal"
        case .cached: "clock.arrow.circlepath"
        case .unavailable: "tray"
        }
    }

    public var tone: Tone {
        switch self {
        case .live: .success
        case .cached: .warning
        case .unavailable: .neutral
        }
    }
}

/// Maps the two states to what the banner shows. Pure, so it is easy to test.
public struct ConnectionBannerState: Sendable, Equatable {
    public var transport: TransportHealth
    public var freshness: DataFreshness

    public init(transport: TransportHealth, freshness: DataFreshness) {
        self.transport = transport
        self.freshness = freshness
    }

    /// The banner stays out of the way when the link is healthy and data is live.
    public var isVisible: Bool {
        transport != .connected || freshness != .live
    }
}

/// Shows transport health and data freshness as two separate states.
public struct ConnectionBanner: View {
    private let state: ConnectionBannerState

    public init(_ state: ConnectionBannerState) {
        self.state = state
    }

    public var body: some View {
        if state.isVisible {
            VStack(alignment: .leading, spacing: Space.s) {
                statusLine(
                    systemImage: state.transport.systemImage,
                    tone: state.transport.tone
                ) {
                    Text(state.transport.title)
                }
                statusLine(
                    systemImage: state.freshness.systemImage,
                    tone: state.freshness.tone
                ) {
                    freshnessText
                }
            }
            .font(LaneworkFont.secondary)
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.groupedBackground, in: RoundedRectangle(cornerRadius: Radius.m))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var freshnessText: some View {
        if case .cached(let date) = state.freshness {
            Text("\(state.freshness.title), updated \(date, format: .relative(presentation: .named))")
        } else {
            Text(state.freshness.title)
        }
    }

    private func statusLine<Label: View>(
        systemImage: String,
        tone: Tone,
        @ViewBuilder label: () -> Label
    ) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: systemImage)
                .foregroundStyle(tone.color)
                .frame(width: Space.l)
                .accessibilityHidden(true)
            label()
        }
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

    var body: some View {
        VStack(spacing: Space.m) {
            ConnectionBanner(.init(transport: .connected, freshness: .live))
            ConnectionBanner(.init(transport: .reconnecting, freshness: .cached(asOf: minutesAgo(5))))
            ConnectionBanner(.init(transport: .connected, freshness: .cached(asOf: minutesAgo(1))))
            ConnectionBanner(.init(transport: .offline, freshness: .unavailable))
        }
        .padding(Space.m)
    }
}
