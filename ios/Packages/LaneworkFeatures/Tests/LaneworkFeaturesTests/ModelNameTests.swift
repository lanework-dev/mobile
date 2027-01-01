import Testing

@testable import LaneworkFeatures

@Suite("Model names", .timeLimit(.minutes(3)))
struct ModelNameTests {
    @Test func familiesAreShortened() {
        #expect(ModelName.short("claude-sonnet-4-5") == "Sonnet")
        #expect(ModelName.short("claude-opus-4-1-20250805") == "Opus")
        #expect(ModelName.short("anthropic/claude-haiku-4") == "Haiku")
    }

    @Test func otherModelsKeepTheirFirstWord() {
        #expect(ModelName.short("gpt-5-codex") == "GPT")
        #expect(ModelName.short("gemini-2.5-pro") == "Gemini")
    }

    @Test func emptyHasNoName() {
        #expect(ModelName.short("") == nil)
        #expect(ModelName.short("claude") == nil)
    }
}
