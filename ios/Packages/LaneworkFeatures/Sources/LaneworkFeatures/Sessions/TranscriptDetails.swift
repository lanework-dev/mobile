import LaneworkDesign
import SwiftUI

/// What is known about the conversation. A route (`ShellRoute.details`), pushed from the (i)
/// button or the model pill in the chat's header, or from Home's title menu. Stop is in the chat.
struct TranscriptDetails: View {
    @Bindable var model: TranscriptModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var snappy: Animation? { Motion.animation(.snappy, reduceMotion: reduceMotion) }

    var body: some View {
        List {
            Section {
                Text(SessionPreview.text(model.row.item.title))
                    .font(LaneworkFont.headline)
            }
            Section("Details") {
                LabeledContent("Agent") {
                    HStack(spacing: Space.xs) {
                        if AgentIcon<EmptyView>.hasIcon(model.agentAsset) {
                            AgentIcon(asset: model.agentAsset, size: 22) { EmptyView() }
                        }
                        Text(model.agentName)
                    }
                }
                if !model.row.item.model.isEmpty {
                    LabeledContent("Model", value: model.row.item.model)
                }
                if let project = model.row.projectName {
                    LabeledContent("Project", value: project)
                }
                LabeledContent("State", value: model.stateName)
                if let age = model.freshnessLabel {
                    LabeledContent("Data", value: age)
                }
            }
            Section("Messages") {
                Toggle("Show tasks", isOn: $model.showsAllTasks.animation(snappy))
                Toggle("Show Lanework context", isOn: $model.showsAllContext.animation(snappy))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension TranscriptModel {
    var agentName: String { AgentStyle(agent: row.item.agent).name }
    var agentAsset: String? { AgentStyle(agent: row.item.agent).asset }

    var stateName: String {
        if row.isReadOnly { return "Read only" }
        if state.isWaitingOnYou { return "Needs you" }
        return state.isRunning ? "Working" : "Idle"
    }
}
