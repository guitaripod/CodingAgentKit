import Foundation

/// USD per million tokens for one model, with the cache multipliers the API bills against the base
/// input rate. A Max/Pro subscription is a flat fee, so none of this is what the person pays. It is
/// what the same tokens would have cost on the metered API, which makes one conversation comparable
/// to another, and it is what a subscription's own limits count in: a week's percent follows these
/// prices to within its rounding. Every surface that shows it says "estimate".
public struct Rate: Sendable, Equatable {
    /// What a call costs once its prompt, cache reads and writes included, is past ``threshold``.
    public struct LongPrompt: Sendable, Equatable {
        public var threshold: Int
        public var input: Double
        public var output: Double
    }

    public var input: Double
    public var output: Double
    /// What a token read from the cache costs, as a share of a fresh one.
    public var cacheRead: Double
    public var longPrompt: LongPrompt?

    public static let cacheWrite5m = 1.25
    public static let cacheWrite1h = 2.0

    public init(input: Double, output: Double, cacheRead: Double = 0.1, longPrompt: LongPrompt? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.longPrompt = longPrompt
    }

    /// The price of one API call. A sum of several calls is priced call by call and then added up,
    /// because a model with a ``longPrompt`` tier prices each by the length of its own prompt.
    public func cost(of tokens: TokenCounts) -> Double {
        var (input, output) = (input, output)
        if let longPrompt, tokens.input + tokens.cacheRead + tokens.cacheWrite > longPrompt.threshold {
            (input, output) = (longPrompt.input, longPrompt.output)
        }
        func per(_ count: Int, _ rate: Double) -> Double { Double(count) / 1_000_000 * rate }
        return per(tokens.input, input)
            + per(tokens.output, output)
            + per(tokens.cacheWrite5m, input * Self.cacheWrite5m)
            + per(tokens.cacheWrite1h, input * Self.cacheWrite1h)
            + per(tokens.cacheRead, input * cacheRead)
    }

    /// The list price of a model by its family and version, from the pricing page as it stood on
    /// 2026-12-29. A version newer than the table is priced as the newest one in it, and a model of
    /// no known family as the flagship rather than dropped: a turn missing from a total is a worse
    /// lie than a turn priced one tier off.
    public static func forModel(_ model: String) -> Rate {
        let id = model.lowercased()
        func version(_ family: String) -> Double? {
            TranscriptParser.says(family, id) ? Self.version(of: id, family: family) : nil
        }
        if let version = version("fable") ?? version("mythos") {
            if version < 5.1 { return Rate(input: 10, output: 50) }
            if version < 5.2 { return Rate(input: 10, output: 50, cacheRead: 0.025) }
            return Rate(input: 8, output: 40, cacheRead: 0.025)
        }
        if let version = version("haiku") {
            if version < 5.5 { return Rate(input: 1, output: 5) }
            return Rate(
                input: 0.1, output: 0.5,
                longPrompt: LongPrompt(threshold: 100_000, input: 0.5, output: 2.5))
        }
        if let version = version("sonnet") {
            if version < 5 { return Rate(input: 3, output: 15) }
            return Rate(input: 2, output: 10, cacheRead: version < 5.5 ? 0.1 : 0.05)
        }
        let opus = version("opus") ?? .infinity
        if opus < 4.5 { return Rate(input: 15, output: 75) }
        if opus < 5.5 { return Rate(input: 5, output: 25) }
        return Rate(input: 4, output: 20, cacheRead: 0.05)
    }

    /// The version an id names, `5.6` for `claude-opus-5-6` and `4.5` for `claude-haiku-4-5-20251001`,
    /// read after the family's name and before it for the ids that led with it (`claude-3-5-sonnet`).
    /// An id with none, `opus` alone, means the newest.
    static func version(of id: String, family: String) -> Double {
        guard let name = id.range(of: family) else { return .infinity }
        func number(_ words: [Substring]) -> Double? {
            let digits = words.prefix { $0.count <= 2 && $0.allSatisfy(\.isNumber) }.compactMap { Int($0) }
            guard let major = digits.first else { return nil }
            return Double(major) + (digits.count > 1 ? Double(digits[1]) / 10 : 0)
        }
        func words(_ text: Substring) -> [Substring] { text.split { !$0.isLetter && !$0.isNumber } }
        let after = number(words(id[name.upperBound...]))
        let before = words(id[..<name.lowerBound]).drop { !$0.allSatisfy(\.isNumber) }
        return after ?? number(Array(before)) ?? .infinity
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
