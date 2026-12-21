import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import LocalAuthentication
import SwiftUI

/// Settings: the paired desktop, the connection, the app lock and Unpair.
public struct SettingsView: View {
    private let desktop: PinnedDesktop
    private let model: AppModel
    @State private var confirmingUnpair = false
    @AppStorage(AppLockSettings.requireFaceIDKey)
    private var requireFaceID = AppLockSettings.requireFaceIDDefault

    public init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
    }

    public var body: some View {
        Form {
            Section("Connection") {
                if case .stopped(let reason) = model.connection, reason.isRemoval {
                    // Removed is not unreachable: no banner, no freshness row, no retry.
                    Label(StopReason.removedTitle, systemImage: "iphone")
                        .font(LaneworkFont.body)
                    Text(reason.message)
                        .font(LaneworkFont.secondary)
                        .foregroundStyle(Palette.secondaryText)
                    Button("Pair again") { confirmingUnpair = true }
                } else {
                    ConnectionBanner(model.banner)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    if case .stopped(let reason) = model.connection {
                        Text(reason.message)
                            .font(LaneworkFont.secondary)
                            .foregroundStyle(Tone.critical.color)
                        if reason.canRetry {
                            Button("Try again") { Task { await model.retryConnection() } }
                        }
                    }
                }
            }
            Section("Desktop") {
                LabeledContent("Name", value: desktop.name)
                LabeledContent("Address", value: "\(desktop.host):\(desktop.port)")
                if let dns = desktop.dnsName {
                    LabeledContent("Network name", value: dns)
                }
                NavigationLink {
                    DesktopsScreen(model: model)
                } label: {
                    Text(model.desktops.count > 1 ? "Switch or add desktop" : "Add another desktop")
                }
            }
            Section {
                Toggle("Require Face ID to open", isOn: requireFaceIDBinding)
            } header: {
                Text("Security")
            } footer: {
                Text("Lanework locks when it goes to the background and asks for Face ID when you open it.")
            }
            Section {
                Button("Unpair this desktop", role: .destructive) { confirmingUnpair = true }
                if model.unpairFailed {
                    Text("Could not remove everything. Try again.")
                        .font(LaneworkFont.secondary)
                        .foregroundStyle(Tone.critical.color)
                }
            } footer: {
                Text(
                    "This removes this desktop's saved data and pairing from this iPhone. "
                        + "Other desktops stay paired. "
                        + "A Mac with the latest Lanework also removes this phone from its Devices list. "
                        + "Otherwise, remove it from the Devices list on your Mac."
                )
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Unpair from \(desktop.name)?", isPresented: $confirmingUnpair, titleVisibility: .visible
        ) {
            Button("Unpair", role: .destructive) { Task { await model.unpair() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Saved sessions and queued messages on this iPhone are deleted. "
                    + "If your Mac is connected and up to date, it removes this phone from its "
                    + "Devices list too. "
                    + "Otherwise, remove it from the Devices list on your Mac, or it stays listed. "
                    + "You can pair again later."
            )
        }
    }

    /// Turning the lock off asks Face ID first, so someone holding the open phone cannot.
    private var requireFaceIDBinding: Binding<Bool> {
        Binding(
            get: { requireFaceID },
            set: { wanted in
                if wanted {
                    requireFaceID = true
                } else {
                    Task { if await Self.confirmOwner() { requireFaceID = false } }
                }
            })
    }

    private static func confirmOwner() async -> Bool {
        let context = LAContext()
        defer { context.invalidate() }
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode: the lock cannot ask anything anyway.
            return true
        }
        return
            (try? await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: "Turn off Face ID to open")) ?? false
    }
}
