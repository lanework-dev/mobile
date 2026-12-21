import LaneworkDesign
import LaneworkPairing
import SwiftUI

/// The Settings page sheet over Home, native and Telegram-like: its own `NavigationStack` with an
/// inline title and a Close (X) on the left, over an inset-grouped `List` on the page colour. A card
/// for the selected Mac, then one group of rows, each with a colour icon tile, a title and a chevron.
/// Every row (and the card) pushes a `SettingsRoute` inside this stack, so back and the back-swipe
/// return here and the sheet stays open.
struct ShellSettingsView: View {
    let desktop: PinnedDesktop
    let model: AppModel
    @Environment(ShellModel.self) private var shell: ShellModel?
    @State private var path: [SettingsRoute] = []
    @AppStorage(AppLockSettings.requireFaceIDKey)
    private var requireFaceID = AppLockSettings.requireFaceIDDefault

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    link(.desktop, profileRow, id: "menu.desktop")
                }
                .compactSettingsRows()
                Section {
                    link(
                        .desktops,
                        row("Desktops", "desktopcomputer", .indigo, value: "\(model.desktops.count)"),
                        id: "menu.desktops")
                    link(
                        .security, row("Security", "lock.fill", .gray, value: requireFaceID ? "On" : "Off"),
                        id: "menu.security")
                }
                .compactSettingsRows()
            }
            .compactSettingsList()
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .pageChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { shell?.closeSettings() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("menu.close")
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .desktops: DesktopsScreen(model: model)
                case .security: SecurityScreen()
                case .desktop: DesktopInfoScreen(desktop: desktop, model: model)
                case .renameDesktop: RenameDesktopScreen(desktop: desktop, model: model)
                case .unpair: UnpairScreen(desktop: desktop, model: model)
                case .addDesktop:
                    PairingView(model: model.pairing, embedded: true)
                        // Not on every appear: coming back from the scanner must keep the phase.
                        .task { if !model.isAddingDesktop { model.beginAddingDesktop() } }
                }
            }
        }
        // Back from the pairing screen, or the sheet swiped down over it, cancels adding a desktop.
        .onChange(of: path) { _, path in
            if model.isAddingDesktop, !path.contains(.addDesktop) { model.cancelAddingDesktop() }
        }
        .onDisappear { if model.isAddingDesktop { model.cancelAddingDesktop() } }
        // A finished pairing selects the new desktop (which rebuilds the root stack, not this sheet):
        // leave the pairing screen for the list it came from.
        .onChange(of: model.isAddingDesktop) { wasAdding, isAdding in
            guard wasAdding, !isAdding, case .paired = model.pairing.phase,
                let index = path.lastIndex(of: .addDesktop)
            else { return }
            path.removeSubrange(index...)
        }
    }

    private func link(_ route: SettingsRoute, _ row: some View, id: String) -> some View {
        NavigationLink(value: route) { row }
            .accessibilityIdentifier(id)
    }

    private func row(_ title: String, _ icon: String, _ tone: TileTone, value: String? = nil) -> some View {
        SettingsRow(title, systemImage: icon, tone: tone, value: value, showsChevron: false)
    }

    /// The selected Mac: its name in the primary colour (`Color.primary`: `.primary` as a style
    /// would resolve to the accent inside a Button), its link state and the way to its detail.
    private var profileRow: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "desktopcomputer")
                .font(.title3)
                .foregroundStyle(Color.primary)
                .frame(width: SettingsMetrics.profileIcon, height: SettingsMetrics.profileIcon)
                .background(Palette.secondarySurface, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(desktop.name).font(.headline).foregroundStyle(Color.primary)
                Text(model.banner.transport.title)
                    .font(LaneworkFont.footnote)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: Space.s)
        }
        .frame(minHeight: SettingsMetrics.profileHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this desktop")
    }
}
