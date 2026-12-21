import LaneworkDesign
import LaneworkProtocol
import SwiftUI

/// The Sessions tab: the list, and a transcript for the row you open.
public struct SessionsView: View {
    private let model: SessionsListModel
    @Environment(\.scenePhase) private var scenePhase

    public init(model: SessionsListModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle("Sessions")
                .toolbar {
                    if let approvals = model.approvals {
                        ToolbarItem(placement: .topBarTrailing) { ApprovalsButton(model: approvals) }
                    }
                }
                .navigationDestination(for: SessionRow.self) { row in
                    TranscriptScreen(model: model.makeTranscript(for: row), approvals: model.approvals)
                }
        }
        .task { await model.run() }
        // Foreground and visible: read the list now and then every half minute.
        .task(id: scenePhase) { if scenePhase == .active { await model.keepFresh() } }
        .task { await model.approvals?.run() }
    }

    @ViewBuilder private var content: some View {
        if model.rows.isEmpty {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                EmptyState(systemImage: "wifi.slash", title: "Could not load sessions", message: message) {
                    Button("Try again") { Task { await model.refresh() } }.buttonStyle(.bordered)
                }
            case .loaded:
                EmptyState(
                    systemImage: "terminal", title: "No sessions yet",
                    message: "Sessions from your desktop show up here.")
            }
        } else {
            List {
                ForEach(model.rows) { row in
                    NavigationLink(value: row) { SessionRowView(row: row) }
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                        // The line starts under the title, after the avatar.
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 72 }
                }
                if let label = FreshnessLabel.text(live: model.isLive, asOf: model.confirmedAt) {
                    Section {
                    } footer: {
                        Text(label)
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await model.refresh() }
        }
    }
}

/// A row like the Messages list: the agent on the left, a bold title, the time on the right, a
/// quiet line or two under the title, and a blue dot when the session needs you.
struct SessionRowView: View {
    let row: SessionRow
    var now: Date = .now

    private var agent: AgentStyle { AgentStyle(agent: row.item.agent) }
    private var needsYou: Bool { row.item.status == .waiting || row.item.waitingCount > 0 }

    var body: some View {
        HStack(spacing: Space.s) {
            AgentAvatar(agent: agent, conductor: row.item.managed)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(SessionPreview.text(row.item.title))
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text(SessionTime.text(iso: row.item.updatedAt, now: now))
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, Space.xs)
        // The dot hangs in the left margin, so it takes no room from the avatar.
        .overlay(alignment: .leading) {
            if needsYou {
                Circle().fill(Color.accentColor).frame(width: 10, height: 10)
                    .offset(x: -15)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(needsYou ? "Needs you" : "")
    }

    /// The project, who runs it, and the state when it is not simply idle.
    var detail: String {
        var parts: [String] = []
        if let name = row.projectName { parts.append(name) }
        parts.append(row.item.managed ? "Conductor, \(agent.name)" : agent.name)
        switch row.item.status {
        case .working, .waiting, .failed: parts.append(row.item.status.label)
        case .idle, .terminal, .unknown: break
        }
        return parts.joined(separator: ", ")
    }
}

/// The agent's brand mark, or a letter in a tinted circle; a conductor session carries a small badge.
struct AgentAvatar: View {
    let agent: AgentStyle
    let conductor: Bool

    var body: some View {
        AgentIcon(asset: agent.asset) {
            Text(agent.letter)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .foregroundStyle(agent.tint)
                .frame(width: 44, height: 44)
                .background(agent.tint.opacity(0.18), in: Circle())
        }
            .overlay(alignment: .bottomTrailing) {
                if conductor {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Color.accentColor, in: Circle())
                        .overlay { Circle().stroke(Palette.background, lineWidth: 1.5) }
                        .offset(x: 3, y: 3)
                        .accessibilityLabel("Conductor")
                }
            }
            .accessibilityHidden(true)
    }
}

extension SessionStatus {
    var label: String {
        switch self {
        case .working: "Running"
        case .waiting: "Needs you"
        case .idle: "Idle"
        case .failed: "Failed"
        case .terminal: "Terminal"
        case .unknown(let raw): raw.capitalized
        }
    }

    var systemImage: String? {
        switch self {
        case .working: "play.fill"
        case .waiting: "hand.raised"
        case .failed: "xmark"
        case .idle, .terminal, .unknown: nil
        }
    }

    var tone: Tone {
        switch self {
        case .working: .info
        case .waiting: .warning
        case .failed: .critical
        case .idle, .terminal, .unknown: .neutral
        }
    }
}
