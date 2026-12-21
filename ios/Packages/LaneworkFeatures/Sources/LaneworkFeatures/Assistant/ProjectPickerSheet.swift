import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// Filtering for the project picker: by name, ignoring case and diacritics (so "dinh" finds "Đình").
enum ProjectFilter {
    static func filter(_ projects: [ProjectItem], query: String) -> [ProjectItem] {
        let needle = fold(query)
        guard !needle.isEmpty else { return projects }
        return projects.filter { fold($0.name).contains(needle) }
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "đ", with: "d")
    }
}

/// The project picker as a page sheet (like Settings and Approvals): a searchable list, the selected
/// project marked with a checkmark. Choosing one closes the sheet and switches to it.
struct ProjectPickerSheet: View {
    let projects: [ProjectItem]
    let selectedId: String?
    let onSelect: (String) -> Void
    @Environment(ShellModel.self) private var shell: ShellModel?
    @State private var query = ""

    private var results: [ProjectItem] {
        ProjectFilter.filter(projects, query: query)
    }

    var body: some View {
        NavigationStack {
            List(results) { project in
                Button {
                    shell?.closeProjectPicker()
                    onSelect(project.id)
                } label: {
                    HStack {
                        Text(project.name)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Spacer()
                        if project.id == selectedId {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("project.row.\(project.id)")
                .accessibilityAddTraits(project.id == selectedId ? .isSelected : [])
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .overlay {
                if results.isEmpty {
                    EmptyState(
                        systemImage: "magnifyingglass", title: "No projects",
                        message: "Nothing matches \u{201C}\(query)\u{201D}.")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .accessibilityIdentifier("project.search")
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .pageChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { shell?.closeProjectPicker() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("project.close")
                }
            }
        }
        .accessibilityIdentifier("project.picker")
    }
}
