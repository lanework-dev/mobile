import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import SwiftUI

/// Settings: the paired desktop, the connection and Unpair.
public struct SettingsView: View {
    private let desktop: PinnedDesktop
    private let model: AppModel
    @State private var confirmingUnpair = false

    public init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
    }

    public var body: some View {
        NavigationStack {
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
                }
                Section {
                    Button("Unpair", role: .destructive) { confirmingUnpair = true }
                    if model.unpairFailed {
                        Text("Could not remove everything. Try again.")
                            .font(LaneworkFont.secondary)
                            .foregroundStyle(Tone.critical.color)
                    }
                } footer: {
                    Text(
                        "This removes the saved data and the pairing from this iPhone. "
                            + "A Mac with the latest Lanework also removes this phone from its Devices list. "
                            + "Otherwise, remove it from the Devices list on your Mac."
                    )
                }
            }
            .navigationTitle("Settings")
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
    }
}
