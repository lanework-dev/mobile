import LaneworkDesign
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

extension ConnectionStrip {
    /// The strip for the model's two states.
    public init(_ state: ConnectionBannerState) {
        let freshnessText: Text =
            if case .cached(let date) = state.freshness {
                Text("\(state.freshness.title), updated \(date, format: .relative(presentation: .named))")
            } else {
                Text(state.freshness.title)
            }
        self.init(
            isVisible: state.isVisible,
            transport: Line(
                systemImage: state.transport.systemImage, tone: state.transport.tone,
                text: Text(state.transport.title)),
            freshness: Line(
                systemImage: state.freshness.systemImage, tone: state.freshness.tone, text: freshnessText))
    }
}
