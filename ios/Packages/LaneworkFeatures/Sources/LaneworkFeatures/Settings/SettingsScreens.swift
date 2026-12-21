import LaneworkDesign
import LaneworkPairing
import LaneworkTransport
import LocalAuthentication
import SwiftUI

/// The screens Settings pushes on its own stack. Plain data, so each row is a native `NavigationLink`
/// and back (button or swipe) returns to Settings.
enum SettingsRoute: Hashable {
    case desktops
    case security
    case desktop
    case renameDesktop
    case unpair
    /// The pairing flow for another desktop ("Pair with your Mac"), pushed from the Desktops list.
    case addDesktop
}

extension View {
    /// The look every Settings screen shares: an inset-grouped list on the page colour, inline title.
    func settingsPage(_ title: String) -> some View {
        listStyle(.insetGrouped)
            .compactSettingsList()
            .scrollContentBackground(.hidden)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .pageChrome()
    }

    /// The confirmation before a desktop is unpaired.
    fileprivate func unpairDialog(
        isPresented: Binding<Bool>, desktop: PinnedDesktop, model: AppModel
    ) -> some View {
        confirmationDialog(
            "Unpair from \(desktop.name)?", isPresented: isPresented, titleVisibility: .visible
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

/// Security: the app lock.
struct SecurityScreen: View {
    @AppStorage(AppLockSettings.requireFaceIDKey)
    private var requireFaceID = AppLockSettings.requireFaceIDDefault

    var body: some View {
        List {
            Section {
                Toggle("Require Face ID to open", isOn: requireFaceIDBinding)
                    .accessibilityIdentifier("settings.faceid")
            } footer: {
                Text("Lanework locks when it goes to the background and asks for Face ID when you open it.")
            }
        }
        .settingsPage("Security")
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

/// Current desktop: the Mac this phone is connected to, its link (state, saved data, Reconnect) and
/// the actions on it. Switching or adding a desktop is the Desktops list, a screen of its own.
struct DesktopInfoScreen: View {
    let desktop: PinnedDesktop
    let model: AppModel
    @State private var confirmingUnpair = false

    var body: some View {
        List {
            if !isRemoved {
                Section {
                    NavigationLink(value: SettingsRoute.renameDesktop) {
                        LabeledContent("Name", value: title)
                    }
                    .accessibilityIdentifier("desktop.name.row")
                }
            }
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Image(systemName: model.banner.transport.systemImage)
                            .foregroundStyle(model.banner.transport.tone.color)
                            .accessibilityHidden(true)
                        Text(model.banner.transport.title)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.desktop.status")
                LabeledContent("Address", value: "\(desktop.host):\(desktop.port)")
                if let dns = desktop.dnsName {
                    LabeledContent("Network name", value: dns)
                }
            }
            connectionSection
            Section {
                if !isRemoved {
                    Button("Reconnect") { Task { await model.retryConnection() } }
                        .foregroundStyle(Color.primary)
                        .accessibilityIdentifier("settings.desktop.reconnect")
                }
                NavigationLink("Unpair", value: SettingsRoute.unpair)
                    .foregroundStyle(Tone.critical.color)
                    .accessibilityIdentifier("settings.desktop.unpair")
            }
        }
        .settingsPage(title)
        .unpairDialog(isPresented: $confirmingUnpair, desktop: desktop, model: model)
    }

    /// The desktop's name is the title, so the Name row is gone. Empty or blank falls back to "Desktop".
    private var title: String {
        let name = desktop.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Desktop" : name
    }

    private var isRemoved: Bool {
        if case .stopped(let reason) = model.connection { return reason.isRemoval }
        return false
    }

    /// Why the link is down and how fresh the saved data is. Shown only when there is something to
    /// say, so a healthy link adds no row.
    @ViewBuilder private var connectionSection: some View {
        let state = model.banner
        if case .stopped(let reason) = model.connection, reason.isRemoval {
            // Removed is not unreachable: no freshness row, no retry.
            Section {
                Label(StopReason.removedTitle, systemImage: "iphone").font(LaneworkFont.body)
                Text(reason.message)
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                Button("Pair again") { confirmingUnpair = true }
                    .foregroundStyle(Color.primary)
            }
        } else if case .stopped(let reason) = model.connection {
            Section {
                Text(reason.message)
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Tone.critical.color)
                savedDataRow(state)
            }
        } else if state.transport != .connected, state.freshness != .live {
            Section { savedDataRow(state) }
        }
    }

    /// The saved-data line only shows when the link is not up, so it never disagrees with Status.
    @ViewBuilder private func savedDataRow(_ state: ConnectionBannerState) -> some View {
        if state.transport != .connected, state.freshness != .live {
            Label {
                if case .cached(let date) = state.freshness {
                    Text("\(state.freshness.title), updated \(date, format: .relative(presentation: .named))")
                } else {
                    Text(state.freshness.title)
                }
            } icon: {
                Image(systemName: state.freshness.systemImage).foregroundStyle(state.freshness.tone.color)
            }
            .font(LaneworkFont.secondary)
            .foregroundStyle(Palette.secondaryText)
        }
    }
}

/// Unpair: the one destructive action, on a screen of its own.
struct UnpairScreen: View {
    let desktop: PinnedDesktop
    let model: AppModel
    @State private var confirming = false

    var body: some View {
        List {
            Section {
                Button("Unpair this desktop", role: .destructive) { confirming = true }
                    .accessibilityIdentifier("settings.unpair")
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
        .settingsPage("Unpair")
        .unpairDialog(isPresented: $confirming, desktop: desktop, model: model)
    }
}
