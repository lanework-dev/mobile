import Foundation
import LaneworkProtocol
import SwiftUI

/// Makes the preview of an approval card safe to read. Control characters, bidi overrides, invisible
/// and look-alike characters and tricky spaces would let a command read differently from what it
/// does; each one is shown as a visible `⟨U+XXXX⟩` escape instead. Pure, so it can be tested.
enum PreviewSanitizer {
    struct Result: Equatable {
        /// The text to draw.
        let text: String
        /// True when at least one character was replaced by an escape.
        let altered: Bool
    }

    static func sanitize(_ input: String) -> Result {
        var out = ""
        var altered = false
        // Look-alike letters only count when they share a word with Latin letters.
        for word in tokens(of: input) {
            let mixed = word.contains { isASCIILetter($0) }
            for scalar in word.unicodeScalars {
                if shouldEscape(scalar, mixedWithLatin: mixed) {
                    out += escape(scalar)
                    altered = true
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return Result(text: out, altered: altered)
    }

    static func text(_ input: String) -> String { sanitize(input).text }

    // MARK: - Rules

    private static func shouldEscape(_ scalar: Unicode.Scalar, mixedWithLatin: Bool) -> Bool {
        let value = scalar.value
        if scalar == "\n" || scalar == "\t" || scalar == " " { return false }
        if hidden.contains(where: { $0.contains(value) }) { return true }
        if hiddenSingles.contains(value) { return true }
        // Cyrillic and Greek letters that look Latin, inside a word that has Latin letters.
        return mixedWithLatin && lookalikes.contains(value)
    }

    /// Controls, bidi, zero-width and invisible, tag and variation, separators, odd spaces, full-width.
    private static let hidden: [ClosedRange<UInt32>] = [
        0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069, 0x200B...0x200D,
        0x2061...0x2064, 0xE0000...0xE007F, 0xFE00...0xFE0F, 0xE0100...0xE01EF, 0x2000...0x200A,
        0xFF01...0xFF5E,
    ]

    private static let hiddenSingles: Set<UInt32> = [
        0x200E, 0x200F, 0x061C, 0x2060, 0xFEFF, 0x00AD, 0x034F, 0x180E, 0x3164, 0xFFA0, 0x115F,
        0x1160, 0x2028, 0x2029, 0x00A0, 0x1680, 0x202F, 0x205F, 0x3000,
    ]

    private static func escape(_ scalar: Unicode.Scalar) -> String {
        let hex = String(scalar.value, radix: 16, uppercase: true)
        return "⟨U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "⟩"
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter
    }

    /// Splits on plain space, tab and newline, keeping them, so each word is judged by itself.
    private static func tokens(of input: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in input {
            if character == " " || character == "\t" || character == "\n" || character == "\r\n" {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                result.append(String(character))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static let lookalikes: Set<UInt32> = [
        // Cyrillic
        0x0410, 0x0412, 0x0415, 0x041A, 0x041C, 0x041D, 0x041E, 0x0420, 0x0421, 0x0422, 0x0425,
        0x0430, 0x0435, 0x043E, 0x0440, 0x0441, 0x0443, 0x0445, 0x0455, 0x0456, 0x0458, 0x04BB,
        // Greek
        0x0391, 0x0392, 0x0395, 0x0396, 0x0397, 0x0399, 0x039A, 0x039C, 0x039D, 0x039F, 0x03A1,
        0x03A4, 0x03A5, 0x03A7, 0x03BF, 0x03BD, 0x03C1,
    ]
}

/// What the answer buttons may do for a card. Pure, so the rules are tested without a view.
enum ApprovalGate {
    /// How long the answer buttons stay off after a card appears or its content changes.
    static let settleDelay: Duration = .milliseconds(500)

    /// A cut-short preview hides part of what would run: Allow once is off, Deny stays.
    static func allowOnceBlocked(_ card: PermissionCardView) -> Bool {
        card.truncated && !card.isQuestion
    }

    /// Changes when the card at a position is another card or its text changed.
    static func settleKey(_ card: PermissionCardView) -> String {
        "\(card.project)|\(card.conversation)|\(card.id)|\(card.tool)|\(card.preview)|\(card.truncated)"
    }

    static func isSettled(since appeared: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Bool {
        now - appeared >= settleDelay
    }
}

/// Keeps the buttons below it off for a moment whenever `key` changes, and on first appearance.
private struct SettleGate: ViewModifier {
    let key: String
    @State private var settled = false

    func body(content: Content) -> some View {
        content
            .disabled(!settled)
            .task(id: key) {
                settled = false
                try? await Task.sleep(for: ApprovalGate.settleDelay)
                if !Task.isCancelled { settled = true }
            }
    }
}

extension View {
    /// Tap-jacking guard: the answer controls only work once the card has stayed the same for a moment.
    func answerSettleGate(for card: PermissionCardView) -> some View {
        modifier(SettleGate(key: ApprovalGate.settleKey(card)))
    }
}
