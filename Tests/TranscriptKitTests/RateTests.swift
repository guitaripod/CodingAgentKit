import Testing

@testable import TranscriptKit

@Suite("What a model costs")
struct RateTests {
    @Test(
        "Each version has its own list price",
        arguments: [
            ("claude-opus-5-6", 4.0, 20.0, 0.2), ("claude-opus-5-5", 4, 20, 0.2),
            ("claude-opus-5", 5, 25, 0.5), ("claude-opus-4-8", 5, 25, 0.5),
            ("claude-opus-4-1-20250805", 15, 75, 1.5), ("claude-opus-4-20250514", 15, 75, 1.5),
            ("claude-sonnet-5-6", 2, 10, 0.1), ("claude-sonnet-5", 2, 10, 0.2),
            ("claude-sonnet-4-6", 3, 15, 0.3), ("claude-3-7-sonnet-20250219", 3, 15, 0.3),
            ("claude-haiku-5-5", 0.1, 0.5, 0.01), ("claude-haiku-4-5-20251001", 1, 5, 0.1),
            ("claude-fable-5-2", 8, 40, 0.2), ("claude-fable-5-1", 10, 50, 0.25),
            ("claude-fable-5", 10, 50, 1), ("claude-mythos-5-2", 8, 40, 0.2),
        ])
    func listPrices(_ id: String, _ input: Double, _ output: Double, _ cacheRead: Double) {
        let rate = Rate.forModel(id)
        #expect(rate.input == input)
        #expect(rate.output == output)
        #expect(abs(rate.input * rate.cacheRead - cacheRead) < 1e-9)
    }

    @Test("What the table does not know is priced as the newest, and as the flagship with no family")
    func unknownModels() {
        #expect(Rate.forModel("claude-opus-7") == Rate.forModel("claude-opus-5-6"))
        #expect(Rate.forModel("opus") == Rate.forModel("claude-opus-5-6"))
        #expect(Rate.forModel("claude-opus-5-6[1m]") == Rate.forModel("claude-opus-5-6"))
        #expect(Rate.forModel("something-new") == Rate.forModel("claude-opus-5-6"))
        #expect(Rate.forModel("claude-haiku-6") == Rate.forModel("claude-haiku-5-5"))
    }

    @Test("A Haiku call is priced by the length of its own prompt, cache reads included")
    func longPrompts() {
        let rate = Rate.forModel("claude-haiku-5-5")
        let short = TokenCounts(output: 1_000_000, cacheRead: 100_000)
        let long = TokenCounts(output: 1_000_000, cacheRead: 100_001)
        #expect(abs(rate.cost(of: short) - 0.501) < 1e-6)
        #expect(abs(rate.cost(of: long) - 2.505) < 1e-4)
    }
}
