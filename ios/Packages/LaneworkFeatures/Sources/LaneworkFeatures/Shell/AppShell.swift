import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import SwiftUI

/// The root shell once a desktop is paired: Assistant Home in a `NavigationStack` pushing
/// `Menu` (Sessions, Desktops, Settings) and `Approvals`.
public struct AppShell: View {
    private let desktop: PinnedDesktop
    private let model: AppModel
    @State private var shell = ShellModel()
    @Environment(\.scenePhase) private var scenePhase

    public init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
    }

    public var body: some View {
        NavigationStack(path: $shell.path) {
            home
                .navigationDestination(for: ShellRoute.self) { destination in
                    destinationView(for: destination)
                }
        }
        .id(desktop.desktopId)
        .task(id: desktop.desktopId) { await model.sessions?.run() }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.sessions?.keepFresh() }
        }
    }

    @ViewBuilder private var home: some View {
        if let assistant = model.assistant {
            AssistantView(
                model: assistant,
                approvals: model.sessions?.approvals,
                desktopName: desktop.name,
                onOpenMenu: { shell.openMenu() },
                onOpenApprovals: { shell.openApprovals() }
            )
        } else {
            EmptyState(
                systemImage: "sparkles",
                title: "Open Assistant once on your Mac",
                message: "After that, the Assistant shows up here.")
        }
    }

    @ViewBuilder private func destinationView(for destination: ShellRoute) -> some View {
        switch destination {
        case .menu:
            ShellMenuView()
        case .sessions:
            if let sessions = model.sessions {
                SessionsView(model: sessions, desktops: model)
            } else {
                EmptyState(
                    systemImage: "terminal",
                    title: "No sessions yet",
                    message: "Sessions from your desktop show up here.")
            }
        case .approvals:
            if let approvals = model.sessions?.approvals {
                ApprovalsView(model: approvals)
            } else {
                EmptyState(
                    systemImage: "checkmark.shield",
                    title: "Nothing to approve",
                    message: "When your Mac asks for permission, it shows up here.")
            }
        case .desktops:
            DesktopsScreen(model: model)
        case .settings:
            SettingsView(desktop: desktop, model: model)
        }
    }
}

private struct ShellMenuView: View {
    var body: some View {
        List {
            Section {
                NavigationLink(value: ShellRoute.sessions) {
                    Label("Sessions", systemImage: "terminal")
                }
                NavigationLink(value: ShellRoute.desktops) {
                    Label("Desktops", systemImage: "desktopcomputer")
                }
                NavigationLink(value: ShellRoute.settings) {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Menu")
        .navigationBarTitleDisplayMode(.inline)
    }
}
