import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import SwiftUI

/// The tab bar shown once a desktop is paired.
public struct AppShell: View {
    /// Assistant and Board are placeholders until card FE-05 is done. Turn this on to show them.
    static let showUnfinishedTabs = false

    private let desktop: PinnedDesktop
    private let model: AppModel

    public init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
    }

    public var body: some View {
        TabView {
            Tab("Sessions", systemImage: "terminal") {
                if let sessions = model.sessions {
                    SessionsView(model: sessions)
                } else {
                    EmptyState(
                        systemImage: "terminal", title: "No sessions yet",
                        message: "Sessions from your desktop show up here.")
                }
            }
            if Self.showUnfinishedTabs {
                Tab("Assistant", systemImage: "sparkles") {
                    EmptyState(
                        systemImage: "sparkles", title: "Open Assistant once on your Mac",
                        message: "After that, the Assistant shows up here.")
                }
                Tab("Board", systemImage: "square.grid.3x2") {
                    EmptyState(
                        systemImage: "square.grid.3x2", title: "No board yet",
                        message: "Your boards show up here.")
                }
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView(desktop: desktop, model: model)
            }
        }
    }
}
