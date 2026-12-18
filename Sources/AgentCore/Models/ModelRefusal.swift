import Foundation

/// Why a model's provider would not answer lately, as tailscode-server 1.73.0 says it on a catalog
/// row and on a failed peer run: an empty balance, a rate limit, a missing key or sign-in, or a
/// model the agent does not run; 1.74.0 adds a spent free allowance. Added to, never renamed.
public struct ModelRefusal: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// The account's balance or plan limit is used up.
        case balance
        /// Too many requests for now; it passes on its own.
        case limit
        /// The provider has no key, or refused the one it has.
        case key
        /// The agent is not signed in to the provider.
        case signIn
        /// The agent does not run that model.
        case model
        /// The provider's free models are used up for now; its paid models may still answer.
        case free
        /// A kind a newer server knows and this reader does not.
        case other

        public init(from decoder: Decoder) throws {
            let word = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: word) ?? .other
        }
    }

    public var kind: Kind
    /// The provider as the model names it: `opencode-go`.
    public var provider: String?
    /// The provider as a person reads it: "OpenCode Go".
    public var providerName: String?
    /// When the provider said it takes requests again.
    public var resetsAt: Date?
    /// When the refusal was heard.
    public var at: Date
    /// The refusal as one plain English sentence, for a kind this reader cannot word.
    public var words: String

    public init(
        kind: Kind, provider: String? = nil, providerName: String? = nil, resetsAt: Date? = nil, at: Date,
        words: String
    ) {
        self.kind = kind
        self.provider = provider
        self.providerName = providerName
        self.resetsAt = resetsAt
        self.at = at
        self.words = words
    }

    /// Whether a send through the model should wait for the person: every kind but a rate limit,
    /// which passes on its own.
    public var blocks: Bool { kind != .limit }

    /// Whether the refusal still stands at `now`: until the reset it named, and a limit with none
    /// for two minutes.
    public func stands(at now: Date) -> Bool {
        if let resetsAt { return now < resetsAt }
        return kind != .limit || now.timeIntervalSince(at) < 120
    }
}
