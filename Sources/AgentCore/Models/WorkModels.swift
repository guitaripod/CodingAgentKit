import Foundation

/// One commit a conversation made, as the server that hosts the conversation read it.
///
/// A chat list names a conversation by its title and orders it by when it last moved; neither says
/// what it shipped. The repository does, so the server joins the two and this is one row of the
/// answer: a commit with the conversation that made it beside it.
public struct WorkCommit: Sendable, Hashable, Codable, Identifiable {
    public var hash: String
    public var short: String
    public var subject: String
    /// When the change was written, which a rebase keeps.
    public var at: Date
    /// The repository's top folder on the server.
    public var root: String
    public var sessionID: String
    public var title: String
    public var directory: String?
    /// How many paths the commit changed, which is usually more than `paths` carries.
    public var files: Int
    public var paths: [String]
    /// A remote has the commit. Nil for a repository with no remote, where the question has no
    /// answer rather than the answer no.
    public var pushed: Bool?
    /// The nearest tag that holds the commit, as the repository spells it.
    public var release: String?
    /// The conversation's own command names this commit's subject. False for a commit placed by
    /// its time alone.
    public var sure: Bool

    public var id: String { hash }

    public init(
        hash: String, short: String, subject: String, at: Date, root: String, sessionID: String,
        title: String, directory: String? = nil, files: Int = 0, paths: [String] = [],
        pushed: Bool? = nil, release: String? = nil, sure: Bool = true
    ) {
        self.hash = hash
        self.short = short
        self.subject = subject
        self.at = at
        self.root = root
        self.sessionID = sessionID
        self.title = title
        self.directory = directory
        self.files = files
        self.paths = paths
        self.pushed = pushed
        self.release = release
        self.sure = sure
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hash = try container.decode(String.self, forKey: .hash)
        short = try container.decodeIfPresent(String.self, forKey: .short) ?? String(hash.prefix(8))
        subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? ""
        at = try container.decodeIfPresent(Date.self, forKey: .at) ?? Date(timeIntervalSince1970: 0)
        root = try container.decodeIfPresent(String.self, forKey: .root) ?? ""
        sessionID = try container.decode(String.self, forKey: .sessionID)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        directory = try container.decodeIfPresent(String.self, forKey: .directory)
        paths = try container.decodeIfPresent([String].self, forKey: .paths) ?? []
        files = try container.decodeIfPresent(Int.self, forKey: .files) ?? paths.count
        pushed = try container.decodeIfPresent(Bool.self, forKey: .pushed)
        release = try container.decodeIfPresent(String.self, forKey: .release)
        sure = try container.decodeIfPresent(Bool.self, forKey: .sure) ?? true
    }

    /// The repository as a person would name it.
    public var project: String { (root as NSString).lastPathComponent }
}

/// Every commit a server's conversations are known to have made, newest first.
public struct WorkLedger: Sendable, Hashable, Codable {
    public var commits: [WorkCommit]
    /// Transcripts the server has read.
    public var scanned: Int
    /// The server has read every conversation it holds. False while its first pass over a
    /// machine's history is still running, so a commit with no conversation beside it reads as
    /// not known yet rather than as nobody's.
    public var complete: Bool

    public init(commits: [WorkCommit] = [], scanned: Int = 0, complete: Bool = true) {
        self.commits = commits
        self.scanned = scanned
        self.complete = complete
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commits = try container.decodeIfPresent([WorkCommit].self, forKey: .commits) ?? []
        scanned = try container.decodeIfPresent(Int.self, forKey: .scanned) ?? 0
        complete = try container.decodeIfPresent(Bool.self, forKey: .complete) ?? true
    }
}

/// A backend that can say which conversation made which commit. Reading only, like every git
/// question a client may ask: the server joins what its conversations ran with what its
/// repositories hold, and writes nothing into a repository to know the answer.
///
/// Nil means the server cannot say (a bridge from before the route, or a backend that never had
/// it), which a client tells apart from a server that answered with no commits.
public protocol WorkObservingBackend: CodingAgentBackend {
    /// - Parameters:
    ///   - since: nothing written before this is returned.
    ///   - limit: at most this many commits, newest first.
    ///   - sessionID: only this conversation's commits.
    ///   - hash: only the commit this is a prefix of, which asks who made it.
    func work(since: Date?, limit: Int, sessionID: String?, hash: String?) async throws
        -> WorkLedger?
}

extension WorkObservingBackend {
    public func work(since: Date? = nil, limit: Int = 600) async throws -> WorkLedger? {
        try await work(since: since, limit: limit, sessionID: nil, hash: nil)
    }
}
