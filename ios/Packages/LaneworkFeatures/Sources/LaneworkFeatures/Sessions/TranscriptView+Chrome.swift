import LaneworkDesign
import SwiftUI

extension TranscriptView {
    /// The agent's mark, in the bar at the height of the back and (i) buttons (44pt, the size of
    /// the bar's own round buttons, so its top lines up with theirs and it stays out of the status bar).
    var avatarView: some View {
        Button { showsDetails = true } label: {
            AgentIcon(asset: agentAsset, size: Self.avatarSize) {
                Text(String(agentName.prefix(1))).font(.title3.weight(.semibold))
                    .frame(width: Self.avatarSize, height: Self.avatarSize)
                    .background(Palette.agentBubble, in: Circle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(headerLabel)
        .accessibilityHint("Shows the conversation's details")
    }

    /// The glass pill right under the avatar: the model (short, bold) with a chevron, and the
    /// project in grey. A compact two lines.
    var modelPill: some View {
        Button { showsDetails = true } label: {
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text(ModelName.short(model.row.item.model) ?? agentName)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.secondaryText)
                }
                if let project = model.row.projectName {
                    Text(project).font(.caption2).foregroundStyle(Palette.secondaryText)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, Space.m).padding(.vertical, 3)
            .frame(maxWidth: 220)
            .laneworkGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .accessibilityLabel(headerLabel)
        .accessibilityHint("Shows the conversation's details")
    }

    private var headerLabel: String {
        [ModelName.short(model.row.item.model) ?? agentName, model.row.projectName]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The (i) button. On iOS 26 the bar already draws it as glass; before that it gets a material.
    var infoButton: some View {
        Button { showsDetails = true } label: {
            if #available(iOS 26, *) {
                Image(systemName: "info.circle")
            } else {
                Image(systemName: "info.circle").frame(width: 34, height: 34)
                    .laneworkGlass(in: Circle())
            }
        }
        .accessibilityLabel("Conversation details")
    }

    /// The details screen pushed from the (i) button and the pill.
    var detailsScreen: some View {
        TranscriptDetails(
            model: model, agentName: agentName, agentAsset: agentAsset, stateName: stateName,
            showsAllTasks: $showsAllTasks, showsAllContext: $showsAllContext)
    }

    var stateName: String {
        if model.row.isReadOnly { return "Read only" }
        if model.state.isWaitingOnYou { return "Needs you" }
        return model.state.isRunning ? "Working" : "Idle"
    }

    var agentName: String { AgentStyle(agent: model.row.item.agent).name }
    var agentAsset: String? { AgentStyle(agent: model.row.item.agent).asset }

    static let fieldShape = RoundedRectangle(
        cornerRadius: GlassTokens.composerRadius, style: .continuous)

    /// A tall capsule of frosted glass: the field in the middle, a round tinted button on the
    /// right that shows a bold arrow when there is something to send. There is nothing to attach
    /// yet, so there is no "+", and no microphone.
    var composer: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            TextField("Message", text: $model.draft, axis: .vertical)
                .focused($composing)
                .lineLimit(1...5)
                .tint(.accentColor)
                .padding(.leading, Space.s)
                .padding(.vertical, 15)
            // Only when there is something to send and sending is possible.
            if model.canSend {
                Button {
                    Task { await model.send() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: GlassTokens.circle, height: GlassTokens.circle)
                        .background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
                .accessibilityLabel("Send")
                .transition(SendButtonMotion.transition(reduceMotion: reduceMotion))
            }
        }
        .animation(SendButtonMotion.animation(reduceMotion: reduceMotion), value: model.canSend)
        .padding(.leading, Space.m)
        .padding(.trailing, model.canSend ? 8 : Space.m)
        .frame(minHeight: GlassTokens.composerMinHeight)
        .laneworkGlass(in: Self.fieldShape, heavy: true)
    }
}
