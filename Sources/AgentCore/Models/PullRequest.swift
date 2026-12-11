import Foundation

/// A pull request a conversation opened, as the server that hosts the conversation last heard
/// from GitHub about it.
///
/// A word this client does not know reads as the quietest one it does: a state as closed, a check
/// or a review as unsaid. So a server that learns a new word never puts a chat somewhere it does
/// not belong.
public struct PullRequest: Sendable, Hashable, Codable, Identifiable {
    public enum State: String, Sendable, Hashable, Codable {
        case open
        case merged
        case closed
    }

    /// Every check the pull request runs, as one word: a failure outweighs a run still going,
    /// which outweighs the passes.
    public enum Checks: String, Sendable, Hashable, Codable {
        case passing
        case failing
        case pending
    }

    public enum Review: String, Sendable, Hashable, Codable {
        case approved
        case changes
        case required
    }

    public var url: String
    /// `owner/repo`.
    public var repository: String
    public var number: Int
    public var title: String?
    public var state: State
    public var draft: Bool
    /// Nil where the pull request runs no checks.
    public var checks: Checks?
    /// Nil where nobody's review is asked for.
    public var review: Review?

    public var id: String { url }
    public var isOpen: Bool { state == .open }

    public init(
        url: String, repository: String, number: Int, title: String? = nil, state: State,
        draft: Bool = false, checks: Checks? = nil, review: Review? = nil
    ) {
        self.url = url
        self.repository = repository
        self.number = number
        self.title = title
        self.state = state
        self.draft = draft
        self.checks = checks
        self.review = review
    }

    private enum CodingKeys: String, CodingKey {
        case url, repository, number, title, state, draft, checks, review
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        repository = try container.decodeIfPresent(String.self, forKey: .repository) ?? ""
        number = try container.decode(Int.self, forKey: .number)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        state = Self.word(container, .state).flatMap(State.init(rawValue:)) ?? .closed
        draft = (try? container.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        checks = Self.word(container, .checks).flatMap(Checks.init(rawValue:))
        review = Self.word(container, .review).flatMap(Review.init(rawValue:))
    }

    private static func word(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url, forKey: .url)
        try container.encode(repository, forKey: .repository)
        try container.encode(number, forKey: .number)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encode(state, forKey: .state)
        if draft { try container.encode(true, forKey: .draft) }
        try container.encodeIfPresent(checks, forKey: .checks)
        try container.encodeIfPresent(review, forKey: .review)
    }
}

extension AgentSession {
    /// The pull request a list shows the chat by: the newest one still open.
    public var openPullRequest: PullRequest? {
        pullRequests?.last(where: \.isOpen)
    }
}
