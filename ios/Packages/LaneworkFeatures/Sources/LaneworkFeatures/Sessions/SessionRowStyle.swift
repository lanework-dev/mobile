import Foundation
import SwiftUI

/// How an agent looks in the list: its brand mark when the catalog has one, else a letter in a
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

/// The short time on the right of a row, as in Messages: the clock today, "Yesterday", the weekday
/// within a week, else the date.
enum SessionTime {
    static func date(from iso: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: iso) ?? fractional.date(from: iso)
    }

    static func text(
        iso: String, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let date = date(from: iso) else { return "" }
        var calendar = calendar
        calendar.locale = locale
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(style.hour().minute()) }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        if calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let from = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 { return date.formatted(style.weekday(.wide)) }
        return date.formatted(style.day().month(.abbreviated).year(.twoDigits))
    }
}
