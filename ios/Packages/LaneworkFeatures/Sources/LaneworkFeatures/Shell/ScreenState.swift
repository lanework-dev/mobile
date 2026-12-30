import LaneworkDesign
import SwiftUI

/// What a screen shows in place of its content. One matrix for Assistant, Sessions, Approvals and
/// Desktops, so loading, empty, error and offline read the same everywhere.
///
/// | has content | loading | failure | shows                                   |
/// |-------------|---------|---------|-----------------------------------------|
/// | yes         | any     | any     | the content (a strip says if offline)   |
/// | no          | yes     | any     | loading                                 |
/// | no          | no      | yes     | the error (Reload sits in the top bar)  |
/// | no          | no      | no      | the empty state (a strip says if offline) |
enum ScreenPhase: Equatable {
    case loading
    case empty
    case failed(String)
    case content

    static func resolve(hasContent: Bool, isLoading: Bool, failure: String?) -> ScreenPhase {
        if hasContent { return .content }
        if isLoading { return .loading }
        if let failure { return .failed(failure) }
        return .empty
    }

    /// The connection strip stays out of loading (the link is still coming up) and out of the
    /// error (which already says what is wrong).
    var allowsStrip: Bool {
        switch self {
        case .empty, .content: true
        case .loading, .failed: false
        }
    }

    /// The top bar offers Reload when there is nothing else to look at.
    var offersReload: Bool {
        switch self {
        case .empty, .failed: true
        case .loading, .content: false
        }
    }
}

/// The one Reload control: `arrow.clockwise` in the top bar, a spinner and disabled while it runs.
/// Empty and error screens use it instead of a button in the middle of the page. `round` is the
/// Home header's 44 pt glass circle.
struct ReloadButton: View {
    let action: () async -> Void
    var round = false
    @State private var isReloading = false

    var body: some View {
        Button {
            guard !isReloading else { return }
            isReloading = true
            Task {
                await action()
                isReloading = false
            }
        } label: {
            glyph
        }
        .buttonStyle(.plain)
        .disabled(isReloading)
        .accessibilityLabel("Reload")
        .accessibilityValue(isReloading ? "Loading" : "")
    }

    @ViewBuilder private var glyph: some View {
        let icon = Group {
            if isReloading {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise").font(.body.weight(.semibold))
            }
        }
        .foregroundStyle(Color.primary)
        if round {
            icon.roundSlot()
        } else {
            icon.frame(minWidth: Hit.minimum, minHeight: Hit.minimum)
        }
    }
}

extension ConnectionBannerState {
    /// The strip for a screen that only knows whether its link is up and when it last read.
    init(isLive: Bool, asOf: Date?) {
        if isLive {
            self.init(transport: .connected, freshness: .live)
        } else {
            self.init(transport: .offline, freshness: asOf.map { .cached(asOf: $0) } ?? .unavailable)
        }
    }
}

/// The words and icon of an empty state.
struct EmptyContent {
    let systemImage: String
    let title: String
    let message: String
}

/// Loading, empty, error and offline-with-cache for one screen, with the content in between.
struct StatefulScreen<Content: View>: View {
    let phase: ScreenPhase
    let empty: EmptyContent
    var errorTitle = "Something went wrong"
    var link: ConnectionBannerState?
    /// Reloads the screen; the top bar shows it while the screen is empty or failed.
    var reload: (() async -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            switch phase {
            case .loading:
                LoadingState()
            case .empty:
                EmptyState(systemImage: empty.systemImage, title: empty.title, message: empty.message)
            case .failed(let message):
                ErrorState(systemImage: "wifi.slash", title: errorTitle, message: message)
            case .content:
                content()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if phase.allowsStrip, let link, link.isVisible {
                ConnectionStrip(link)
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
            }
        }
        .toolbar {
            if phase.offersReload, let reload {
                ToolbarItem(placement: .topBarTrailing) { ReloadButton(action: reload) }
            }
        }
    }

}

/// Spoken announcements for changes the user cannot see while they use VoiceOver.
enum Announcements {
    /// The card ids that are new compared to the last time.
    static func newIds(old: [String], new: [String]) -> [String] {
        let known = Set(old)
        return new.filter { !known.contains($0) }
    }

    static func approval(tools: [String]) -> String? {
        switch tools.count {
        case 0: nil
        case 1: "Needs you: \(tools[0])"
        default: "\(tools.count) approvals need you"
        }
    }

    static func connection(_ health: TransportHealth) -> String {
        switch health {
        case .connected: "Connected to your desktop"
        case .connecting: "Connecting to your desktop"
        case .reconnecting: "Reconnecting to your desktop"
        case .offline: "Desktop unreachable"
        }
    }

    @MainActor static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
