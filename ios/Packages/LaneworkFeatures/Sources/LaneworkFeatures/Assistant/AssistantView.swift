import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The Home screen: Gemini-style Assistant chat using the shared transcript UI.
public struct AssistantView: View {
    private let model: AssistantModel
    private let approvals: ApprovalsModel?
    private let desktopName: String?
    private let onOpenMenu: (() -> Void)?
    private let onOpenApprovals: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase

    public init(
        model: AssistantModel,
        approvals: ApprovalsModel? = nil,
        desktopName: String? = nil,
        onOpenMenu: (() -> Void)? = nil,
        onOpenApprovals: (() -> Void)? = nil
    ) {
        self.model = model
        self.approvals = approvals
        self.desktopName = desktopName
        self.onOpenMenu = onOpenMenu
        self.onOpenApprovals = onOpenApprovals
    }

    private var chrome: AssistantHomeChrome {
        AssistantHomeChrome(
            desktopName: desktopName,
            projects: model.projects,
            selectedProjectId: model.selectedProjectId,
            needsYouCount: approvals?.count ?? 0,
            onOpenMenu: onOpenMenu,
            onOpenApprovals: onOpenApprovals,
            onSelectProject: { projectId in
                Task { await model.selectProject(projectId) }
            }
        )
    }

    public var body: some View {
        content
            .task { await model.run() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.isLive {
                    Task { await model.refresh() }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { AssistantBackground() }
                .modifier(AssistantBarChrome(chrome: chrome))
                .navigationBarTitleDisplayMode(.inline)
        case .ready:
            if let transcript = model.transcript {
                TranscriptView(
                    model: transcript,
                    approvals: approvals,
                    isAssistant: true,
                    assistantChrome: chrome
                )
                .task(id: transcript.conversation) { await transcript.run() }
            }
        case .notOpenedOnMac:
            EmptyState(
                systemImage: "sparkles",
                title: "Open Assistant once on your Mac",
                message: "After that, the Assistant shows up here."
            ) {
                if model.isLive {
                    Button("Try again") { Task { await model.refresh() } }
                        .buttonStyle(.bordered)
                }
            }
            .background { AssistantBackground() }
            .modifier(AssistantBarChrome(chrome: chrome))
            .navigationBarTitleDisplayMode(.inline)
        case .unsupported:
            EmptyState(
                systemImage: "sparkles",
                title: "Assistant is not available",
                message: "Update your Mac or allow Assistant chat in Mobile settings."
            )
            .background { AssistantBackground() }
            .modifier(AssistantBarChrome(chrome: chrome))
            .navigationBarTitleDisplayMode(.inline)
        case .failed(let message):
            EmptyState(
                systemImage: "wifi.slash",
                title: "Could not open Assistant",
                message: message
            ) {
                Button("Try again") { Task { await model.refresh() } }
                    .buttonStyle(.bordered)
            }
            .background { AssistantBackground() }
            .modifier(AssistantBarChrome(chrome: chrome))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
