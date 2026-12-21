import Foundation
import LaneworkProtocol

extension PermissionCardView {
    var isQuestion: Bool { questions?.isEmpty == false }
}

/// Holds the user's in-progress selections and custom text for an `AskUserQuestion` card.
public struct QuestionDraft: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var selectedOptions: Set<String> = []
        public var usesCustomText = false
        public var customText = ""

        public init(
            selectedOptions: Set<String> = [], usesCustomText: Bool = false, customText: String = ""
        ) {
            self.selectedOptions = selectedOptions
            self.usesCustomText = usesCustomText
            self.customText = customText
        }
    }

    public private(set) var entries: [Int: Entry] = [:]

    public init() {}

    public func entry(at index: Int) -> Entry {
        entries[index] ?? Entry()
    }

    public mutating func toggleOption(_ label: String, at index: Int, multiSelect: Bool) {
        var current = entry(at: index)
        if multiSelect {
            if !current.selectedOptions.insert(label).inserted {
                current.selectedOptions.remove(label)
            }
        } else {
            current.selectedOptions = [label]
            current.usesCustomText = false
            current.customText = ""
        }
        entries[index] = current
    }

    public mutating func selectCustom(at index: Int, multiSelect: Bool) {
        var current = entry(at: index)
        if multiSelect {
            current.usesCustomText.toggle()
        } else {
            current.selectedOptions.removeAll()
            current.usesCustomText = true
        }
        entries[index] = current
    }

    public mutating func setCustomText(_ text: String, at index: Int, multiSelect: Bool) {
        var current = entry(at: index)
        current.customText = String(text.prefix(MobileLimits.answerChars))
        let hasText = !current.customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasText {
            current.usesCustomText = true
            if !multiSelect { current.selectedOptions.removeAll() }
        } else if !multiSelect {
            current.usesCustomText = false
        }
        entries[index] = current
    }

    /// The formatted answer for one question, or nil when nothing valid is chosen.
    public func answer(for question: QuestionView, at index: Int) -> String? {
        let current = entry(at: index)
        let custom = current.customText.trimmingCharacters(in: .whitespacesAndNewlines)
        if question.multiSelect {
            var parts = question.options.map(\.label).filter { current.selectedOptions.contains($0) }
            if current.usesCustomText, !custom.isEmpty {
                parts.append(custom)
            }
            guard !parts.isEmpty else { return nil }
            let joined = parts.joined(separator: ", ")
            return joined.count <= MobileLimits.answerChars
                ? joined : String(joined.prefix(MobileLimits.answerChars))
        } else {
            if current.usesCustomText {
                return custom.isEmpty ? nil : custom
            }
            return current.selectedOptions.first
        }
    }

    /// Answers keyed by each question's `question` text, or nil until every question has one.
    public func answers(for questions: [QuestionView]) -> [String: String]? {
        guard !questions.isEmpty, questions.count <= MobileLimits.answers else { return nil }
        var result: [String: String] = [:]
        for (index, question) in questions.enumerated() {
            guard let value = answer(for: question, at: index) else { return nil }
            result[question.question] = value
        }
        return result
    }

    public func canContinue(for questions: [QuestionView]) -> Bool {
        answers(for: questions) != nil
    }
}
