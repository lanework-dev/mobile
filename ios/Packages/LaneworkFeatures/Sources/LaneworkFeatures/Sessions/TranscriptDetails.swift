import LaneworkDesign
import SwiftUI

/// What is known about the conversation, with Stop while the agent is running. Pushed from the
/// (i) button or the model pill in the header; the tab bar stays hidden as in the chat.
struct TranscriptDetails: View {
    let model: TranscriptModel
    let agentName: String
    let agentAsset: String?
    let stateName: String
    @Binding var showsAllTasks: Bool
    @Binding var showsAllContext: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Text(SessionPreview.text(model.row.item.title))
                    .font(.headline)
            }
            Section("Details") {
                LabeledContent("Agent") {
                    HStack(spacing: Space.xs) {
                        if AgentIcon<EmptyView>.hasIcon(agentAsset) {
                            AgentIcon(asset: agentAsset, size: 22) { EmptyView() }
                        }
                        Text(agentName)
                    }
                }
                if !model.row.item.model.isEmpty {
                    LabeledContent("Model", value: model.row.item.model)
                }
                if let project = model.row.projectName {
                    LabeledContent("Project", value: project)
                }
                LabeledContent("State", value: stateName)
                if let age = model.freshnessLabel {
                    LabeledContent("Data", value: age)
                }
            }
            Section("Messages") {
                Toggle("Show tasks", isOn: $showsAllTasks.animation(.snappy))
                Toggle("Show Lanework context", isOn: $showsAllContext.animation(.snappy))
            }
            if model.state.isRunning, !model.row.isReadOnly {
                Section {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) {
                        Task { await model.stop() }
                        dismiss()
                    }
                    .disabled(!model.canStop)
                }
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}
