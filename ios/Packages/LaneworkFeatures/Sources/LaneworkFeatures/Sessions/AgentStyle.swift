import Foundation
import SwiftUI

/// How an agent looks: its brand mark when the catalog has one, else a letter in a
/// tinted circle.
struct AgentStyle: Equatable {
    let name: String
    let letter: String
    let tint: Color
    /// The brand mark in LaneworkDesign's asset catalog, if there is one.
    let asset: String?

    init(agent: String) {
        let key = agent.lowercased()
        switch key {
        case "claude", "claude-code": self.init("Claude", "C", .orange, asset: "agent-claude")
        case "codex": self.init("Codex", "X", .green, asset: "agent-codex")
        case "opencode": self.init("OpenCode", "O", .teal, asset: "agent-opencode")
        case "antigravity": self.init("Antigravity", "A", .purple, asset: "agent-antigravity")
        default:
            let shown = agent.isEmpty ? "Agent" : agent.prefix(1).uppercased() + agent.dropFirst()
            self.init(shown, shown.prefix(1).uppercased(), .gray)
        }
    }

    private init(_ name: String, _ letter: String, _ tint: Color, asset: String? = nil) {
        self.asset = asset
        self.name = name
        self.letter = letter
        self.tint = tint
    }
}
