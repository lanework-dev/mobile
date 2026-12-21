import LaneworkDesign
import LaneworkPairing
import SwiftUI

/// The desktop switcher: a plain system list pushed onto a navigation stack, never a sheet.
/// A row per paired desktop with a tick on the selected one, an "Add Desktop" section, and the
/// standard Edit mode to remove (rename by the pencil, the context menu or swipe).
/// Pushed from the Sessions header and from Settings.
public struct DesktopsScreen: View {
    private let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: PinnedDesktop?
    @State private var newName = ""
    @State private var removing: PinnedDesktop?

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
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
                Button("Add Desktop", systemImage: "plus") { model.beginAddingDesktop() }
                    .accessibilityIdentifier("desktops.add")
            } footer: {
                if model.unpairFailed {
                    Text("Could not remove everything. Try again.").foregroundStyle(Tone.critical.color)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Desktops")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { EditButton().disabled(model.desktops.isEmpty) }
        }
        .task { await model.refreshDesktopDetails() }
        .navigationDestination(
            isPresented: Binding(
                get: { model.isAddingDesktop }, set: { if !$0 { model.cancelAddingDesktop() } })
        ) {
            PairingView(model: model.pairing, embedded: true)
        }
        .modifier(DesktopDialogs(model: model, renaming: $renaming, newName: $newName, removing: $removing))
        .onChange(of: model.isAddingDesktop) { wasAdding, isAdding in
            // A finished pairing selects the new desktop and pops the pairing screens: leave this one too.
            if wasAdding, !isAdding, case .paired = model.pairing.phase { dismiss() }
        }
    }

    private func subtitle(for desktop: PinnedDesktop) -> String {
        DesktopRowText.subtitle(
            for: desktop, lastSeen: model.lastSeen[desktop.desktopId],
            isSelected: model.selectedDesktop?.desktopId == desktop.desktopId)
    }

    private func select(_ desktop: PinnedDesktop) {
        Task {
            await model.select(desktop)
            dismiss()
        }
    }

    private func rename(_ desktop: PinnedDesktop) {
        newName = desktop.name
        renaming = desktop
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
            .alert("Rename desktop", isPresented: renamingBinding) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let desktop = renaming { Task { await model.rename(desktop, to: newName) } }
                }
            }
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

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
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
                        .foregroundStyle(.secondary)
                        .frame(minWidth: Space.l)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(desktop.name).foregroundStyle(.primary)
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(isEditing ? "Rename" : "Switch to this desktop")
    }
}
