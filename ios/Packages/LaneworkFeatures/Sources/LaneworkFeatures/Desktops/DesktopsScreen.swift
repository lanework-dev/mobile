import LaneworkDesign
import LaneworkPairing
import SwiftUI

/// The desktop switcher: a plain system list pushed onto a navigation stack, never a sheet.
/// A row per paired desktop with a tick on the selected one, an "Add Desktop" section, and the
/// standard Edit mode to remove (rename by the pencil, the context menu or swipe).
/// Shown inside the Settings sheet, pushed on its stack.
public struct DesktopsScreen: View {
    private let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: PinnedDesktop?
    @State private var newName = ""
    @State private var removing: PinnedDesktop?
    @State private var isSwitching = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        // The list is always content: its "Add desktop" row is what an empty list would offer.
        // No `link:` here: the connection state already sits on the Current desktop screen, so the
        // strip ("Connecting", "Showing saved data") would only repeat it above this list.
        StatefulScreen(
            phase: .content,
            empty: EmptyContent(
                systemImage: "desktopcomputer", title: "No desktops",
                message: "Pair a desktop to get started.")
        ) {
            list
        }
        .navigationTitle("Desktops")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { EditButton().disabled(model.desktops.isEmpty) }
        }
        .task { await model.refreshDesktopDetails() }
        .modifier(DesktopDialogs(model: model, renaming: $renaming, newName: $newName, removing: $removing))
    }

    private var list: some View {
        List {
            Section {
                ForEach(model.desktops, id: \.desktopId) { desktop in
                    DesktopRow(
                        desktop: desktop,
                        selected: model.selectedDesktop?.desktopId == desktop.desktopId,
                        subtitle: subtitle(for: desktop),
                        onSelect: { select(desktop) }, onRename: { rename(desktop) }
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Remove", role: .destructive) { removing = desktop }
                        Button("Rename") { rename(desktop) }.tint(.accentColor)
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { rename(desktop) }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = desktop }
                    }
                }
                .onDelete { offsets in removing = offsets.first.map { model.desktops[$0] } }
            }
            Section {
                // Pushed on the Settings stack: `ShellSettingsView` starts the pairing flow when it appears.
                NavigationLink(value: SettingsRoute.addDesktop) {
                    Label("Add desktop", systemImage: "plus")
                }
                .accessibilityIdentifier("desktops.add")
            } footer: {
                if model.unpairFailed {
                    Text("Could not remove everything. Try again.").foregroundStyle(Tone.critical.color)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func subtitle(for desktop: PinnedDesktop) -> String {
        DesktopRowText.subtitle(
            for: desktop, lastSeen: model.lastSeen[desktop.desktopId],
            isSelected: model.selectedDesktop?.desktopId == desktop.desktopId)
    }

    private func select(_ desktop: PinnedDesktop) {
        // One switch at a time: a second tap while the first connects would only queue behind it.
        guard !isSwitching else { return }
        isSwitching = true
        Task {
            await model.select(desktop)
            isSwitching = false
            dismiss()
        }
    }

    private func rename(_ desktop: PinnedDesktop) {
        newName = desktop.name
        renaming = desktop
    }
}

/// The rename alert, shared by the switcher and the desktop's detail screen. Sets `renaming` to the
/// desktop being named and `newName` to its current name; Save goes through `AppModel.rename`.
struct DesktopRenameAlert: ViewModifier {
    let model: AppModel
    @Binding var renaming: PinnedDesktop?
    @Binding var newName: String

    func body(content: Content) -> some View {
        content
            .alert("Rename desktop", isPresented: renamingBinding) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let desktop = renaming { Task { await model.rename(desktop, to: newName) } }
                }
            }
    }

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
}

/// The rename alert and the remove confirmation.
private struct DesktopDialogs: ViewModifier {
    let model: AppModel
    @Binding var renaming: PinnedDesktop?
    @Binding var newName: String
    @Binding var removing: PinnedDesktop?

    func body(content: Content) -> some View {
        content
            .modifier(DesktopRenameAlert(model: model, renaming: $renaming, newName: $newName))
            .confirmationDialog(
                "Remove \(removing?.name ?? "this desktop")?", isPresented: removingBinding,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let desktop = removing { Task { await model.remove(desktop) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This removes this iPhone from that Mac's Devices list when the Mac is reachable, and "
                        + "deletes its saved sessions and queued messages from this iPhone. "
                        + "Your other desktops stay paired."
                )
            }
    }

    private var removingBinding: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }
}

/// One desktop. Tapping selects it; in Edit mode a pencil renames it instead.
private struct DesktopRow: View {
    let desktop: PinnedDesktop
    let selected: Bool
    let subtitle: String
    let onSelect: () -> Void
    let onRename: () -> Void
    @Environment(\.editMode) private var editMode

    private var isEditing: Bool { editMode?.wrappedValue.isEditing == true }

    var body: some View {
        HStack {
            Button(action: isEditing ? onRename : onSelect) {
                HStack(spacing: Space.m) {
                    Image(systemName: "desktopcomputer")
                        .foregroundStyle(Palette.secondaryText)
                        .frame(minWidth: Space.l)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(desktop.name).font(LaneworkFont.body).foregroundStyle(.primary)
                        Text(subtitle).font(LaneworkFont.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    Spacer(minLength: Space.s)
                    if isEditing {
                        Image(systemName: "pencil").foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    } else if selected {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: Hit.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(isEditing ? "Rename" : "Switch to this desktop")
    }
}
