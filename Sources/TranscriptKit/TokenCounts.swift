import Foundation

/// USD per million tokens for one model tier, with the cache multipliers the API bills against the
/// base input rate. A Max/Pro subscription is a flat fee, so none of this is what the person pays —
/// it is what the same tokens would have cost on the metered API, which is the only number that
/// makes one conversation comparable to another. Every surface that shows it says "estimate".
public struct Rate: Sendable {
    public var input: Double
    public var output: Double

    public static let cacheWrite5m = 1.25
    public static let cacheWrite1h = 2.0
    public static let cacheRead = 0.1

    public func cost(of tokens: TokenCounts) -> Double {
        func per(_ count: Int, _ rate: Double) -> Double { Double(count) / 1_000_000 * rate }
        return per(tokens.input, input)
            + per(tokens.output, output)
            + per(tokens.cacheWrite5m, input * Self.cacheWrite5m)
            + per(tokens.cacheWrite1h, input * Self.cacheWrite1h)
            + per(tokens.cacheRead, input * Self.cacheRead)
    }

    /// Loose matching on the model id so a point release keeps its price, and an unrecognised
    /// Claude model is priced as the flagship rather than dropped — a turn missing from a total
    /// is a worse lie than a turn priced one tier too high.
    public static func forModel(_ model: String) -> Rate {
        let id = model.lowercased()
        func names(_ tier: String) -> Bool { TranscriptParser.says(tier, id) }
        if names("fable") || names("mythos") { return Rate(input: 10, output: 50) }
        if names("haiku") { return Rate(input: 1, output: 5) }
        if names("sonnet") { return Rate(input: 3, output: 15) }
        return Rate(input: 5, output: 25)
    }
}

/// The token tiers that price differently. `cacheWrite5m` / `cacheWrite1h` split the single
/// `cache_creation_input_tokens` field when the finer `cache_creation.ephemeral_*` breakdown is
/// present; without it every cache write falls into the cheaper five-minute tier.
public struct TokenCounts: Codable, Sendable, Equatable {
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheWrite5m = 0
    public var cacheWrite1h = 0

    public init(
        input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite5m: Int = 0,
        cacheWrite1h: Int = 0
    ) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
    }

    /// The tiers out of one API call's `usage` block, as the CLI writes it on each line of the call.
    public init(usage: [String: Any]) {
        input = WrittenNumber.count(usage["input_tokens"]) ?? 0
        output = WrittenNumber.count(usage["output_tokens"]) ?? 0
        cacheRead = WrittenNumber.count(usage["cache_read_input_tokens"]) ?? 0
        let written = WrittenNumber.count(usage["cache_creation_input_tokens"]) ?? 0
        guard let split = usage["cache_creation"] as? [String: Any] else {
            cacheWrite5m = written
            return
        }
        cacheWrite5m = WrittenNumber.count(split["ephemeral_5m_input_tokens"]) ?? 0
        cacheWrite1h = WrittenNumber.count(split["ephemeral_1h_input_tokens"]) ?? 0
        cacheWrite5m += max(0, written - cacheWrite5m - cacheWrite1h)
    }

    public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
    public var total: Int { input + output + cacheRead + cacheWrite }

    public static func + (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: lhs.input + rhs.input, output: lhs.output + rhs.output,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h)
    }
}
