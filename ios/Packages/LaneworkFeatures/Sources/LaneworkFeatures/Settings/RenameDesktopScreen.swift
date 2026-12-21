import LaneworkDesign
import LaneworkPairing
import SwiftUI

/// Name: the desktop's name in one field, pushed from the Name row of Current desktop. The field
/// opens focused with the keyboard up; the check (or Return) saves through `AppModel.rename` and
/// pops back, so the title of Current desktop changes at once. Not an alert.
struct RenameDesktopScreen: View {
    let desktop: PinnedDesktop
    let model: AppModel
    @State private var name: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(desktop: PinnedDesktop, model: AppModel) {
        self.desktop = desktop
        self.model = model
        _name = State(initialValue: desktop.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("Name", text: $name)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(save)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Color(.systemBackground), in: Capsule())
                .accessibilityIdentifier("desktop.name.field")
            Spacer(minLength: 0)
        }
        .padding(Space.l)
        .navigationTitle("Name")
        .navigationBarTitleDisplayMode(.inline)
        .pageChrome()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark", action: save)
                    .labelStyle(.iconOnly)
                    .disabled(!canSave)
                    .accessibilityIdentifier("desktop.name.save")
            }
        }
        .onAppear { focused = true }
    }

    /// Empty after trimming, or the same name as now, has nothing to save.
    private var canSave: Bool {
        let next = DesktopDirectory.normalizedName(name)
        return !next.isEmpty && next != desktop.name
    }

    private func save() {
        guard canSave else { return }
        Task {
            await model.rename(desktop, to: name)
            dismiss()
        }
    }
}
