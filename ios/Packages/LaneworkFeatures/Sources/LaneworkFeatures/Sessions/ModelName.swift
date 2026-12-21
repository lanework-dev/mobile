import Foundation

/// A model id cut down to what a person says out loud: "claude-sonnet-4-5" is "Sonnet".
enum ModelName {
    private static let families = ["opus", "sonnet", "haiku", "fable"]

    static func short(_ model: String) -> String? {
        let tokens = model.lowercased()
            .split(whereSeparator: { "-_ /:".contains($0) })
            .map(String.init)
            .filter { $0 != "claude" && $0 != "anthropic" }
        guard let first = tokens.first else { return nil }
        let word = tokens.first(where: families.contains) ?? first
        return word.count <= 3 ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
    }
}
