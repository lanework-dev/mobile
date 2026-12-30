import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The Home screen: Gemini-style Assistant chat using the shared transcript UI.
public struct AssistantView: View {
    private let model: AssistantModel
    private let approvals: ApprovalsModel?
    private let desktopName: String?
    @Environment(\.scenePhase) private var scenePhase

    public init(
        model: AssistantModel,
        approvals: ApprovalsModel? = nil,
        desktopName: String? = nil
    ) {
        self.model = model
        self.approvals = approvals
        self.desktopName = desktopName
    }

    private var chrome: AssistantHomeChrome {
        AssistantHomeChrome(
            desktopName: desktopName,
            projects: model.projects,
            selectedProjectId: model.selectedProjectId,
            needsYouCount: approvals?.count ?? 0,
            isSwitchingProject: model.isSwitchingProject,
            onReload: canReload ? { await model.refresh() } : nil,
            commands: model.commands
        )
    }

    public var body: some View {
        content
            .task(id: ObjectIdentifier(model)) { await model.run() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.isLive {
                    Task { await model.refresh() }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if case .ready = model.phase, let transcript = model.transcript {
            TranscriptView(
                model: transcript,
                approvals: approvals,
                isAssistant: true,
                assistantChrome: chrome
            )
            // One view per conversation: its scroll state, opened messages and focus are not
            // carried over to the next chat the reader switches to.
            .id(ObjectIdentifier(transcript))
            .task(id: TranscriptKey(transcript)) { await transcript.run() }
            .task(id: ObjectIdentifier(model)) { await model.commands.listen() }
            .safeAreaInset(edge: .top, spacing: 0) {
                let link = ConnectionBannerState(isLive: model.isLive, asOf: transcript.confirmedAt)
                if link.isVisible {
                    ConnectionStrip(link)
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.s)
                }
                if let handoff = model.commands.handoff {
                    AssistantHandoffCard(summary: handoff) { model.commands.dismissHandoff() }
                        .padding(.horizontal, Space.m)
                        .padding(.bottom, Space.xs)
                }
            }
        } else if case .ready = model.phase {
            EmptyView()
        } else {
            screen
            .background { AssistantBackground() }
            .modifier(AssistantBarChrome(chrome: chrome))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private var screen: some View {
        if case .notOpenedOnMac = model.phase, model.canStart {
            startScreen
        } else {
            StatefulScreen(
                phase: statePhase,
                empty: emptyContent,
                errorTitle: "Could not open Assistant",
                link: ConnectionBannerState(isLive: model.isLive, asOf: nil)
            ) {
                EmptyView()
            }
        }
    }

    /// The Mac can create the Assistant: say so and offer the one button that does it.
    private var startScreen: some View {
        EmptyState(
            systemImage: "sparkles", title: "No Assistant yet",
            message: "Start it here. It opens on your Mac too."
        ) {
            VStack(spacing: Space.s) {
                Button {
                    Task { await model.startAssistant() }
                } label: {
                    Group {
                        if model.start == .starting {
                            ProgressView().tint(.white)
                        } else {
                            Text(model.start == .idle ? "Start Assistant" : "Retry")
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .frame(minHeight: Hit.minimum)
                    .laneGlass(
                        in: Capsule(), tint: Color.accentColor, interactive: true,
                        fallback: AnyShapeStyle(Color.accentColor), decorated: false)
                }
                .buttonStyle(.plain)
                .disabled(!model.isLive || model.start == .starting)
                .opacity(model.isLive ? 1 : 0.5)
                .accessibilityIdentifier("assistant.start")
                .accessibilityLabel(model.start == .starting ? "Starting Assistant" : "Start Assistant")
                if !model.isLive {
                    Text("Connect to your Mac to start")
                        .font(LaneworkFont.footnote)
                        .foregroundStyle(Palette.secondaryText)
                } else if case .failed(let message) = model.start {
                    Text(message)
                        .font(LaneworkFont.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    /// Loading and the two empty cases map onto the shared matrix; a failure carries its sentence.
    private var statePhase: ScreenPhase {
        switch model.phase {
        case .loading: .loading
        case .failed(let message): .failed(message)
        case .notOpenedOnMac, .unsupported: .empty
        case .ready: .content
        }
    }

    private var emptyContent: EmptyContent {
        switch model.phase {
        case .unsupported:
            EmptyContent(
                systemImage: "sparkles", title: "Assistant is not available",
                message: "Update your Mac or allow Assistant chat in Mobile settings.")
        default:
            EmptyContent(
                systemImage: "sparkles", title: "Open Assistant once on your Mac",
                message: "After that, the Assistant shows up here.")
        }
    }

    /// Reload sits in the Home header while the Assistant is not ready and a reload can help.
    private var canReload: Bool {
        switch model.phase {
        case .failed: true
        case .notOpenedOnMac: model.isLive
        default: false
        }
    }
}

/// The transcript's run task follows the model instance as well as its conversation.
private struct TranscriptKey: Equatable {
    let conversation: String
    let model: ObjectIdentifier

    @MainActor init(_ transcript: TranscriptModel) {
        conversation = transcript.conversation
        model = ObjectIdentifier(transcript)
    }
}
