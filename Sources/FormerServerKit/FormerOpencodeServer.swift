import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// `opencode serve`, the server opencode had of its own before a bridge hosted it.
///
/// Read for the move alone (``FormerServer``). A 2.x server answers `/api/info`, lists every
/// conversation it holds in one request and lends terminals (`/api/pty`); a 1.x server answers
/// `/global/health`, lists the conversations of the project it was started in and lends none.
/// Which of the two it is is asked afresh each time, because a server that was 1.x an hour ago
/// may have been updated since.
public struct FormerOpencodeServer: FormerServer {
    enum Generation: Sendable, Equatable {
        case one
        case two
    }

    let client: OpencodeServerClient

    public init(config: ServerConfig, http: HTTPClient? = nil) {
        client = OpencodeServerClient(config: config, http: http)
    }

    public func answers() async -> Bool {
        await generation() != nil
    }

    public func newestChats(_ limit: Int) async throws -> [String] {
        let chats: [OpencodeChat]
        do {
            chats = try await client.chatsOfTwo(limit: limit)
        } catch let error as AgentError {
            guard case .http(let status, _) = error, status == 404 else { throw error }
            chats = try await client.chatsOfOne()
        }
        return chats.filter { $0.parentID == nil }
            .sorted { ($0.time?.updated ?? 0) > ($1.time?.updated ?? 0) }
            .prefix(limit).map(\.id)
    }

    public func terminals() async -> (any TerminalHost)? {
        await generation() == .two ? self : nil
    }

    func generation() async -> Generation? {
        if (try? await client.info()) != nil { return .two }
        if (try? await client.healthOfOne()) != nil { return .one }
        return nil
    }
}

/// The few routes of opencode's own server the move reads.
struct OpencodeServerClient: Sendable {
    let builder: RequestBuilder
    let http: HTTPClient

    init(config: ServerConfig, http: HTTPClient? = nil) {
        builder = RequestBuilder(config: config)
        self.http = http ?? HTTPClient(policy: config.policy, logger: AgentLog.logger("opencode-former"))
    }

    func info() async throws -> OpencodeInfo {
        try decode(await http.send(builder.request(.get, "/api/info")))
    }

    func healthOfOne() async throws {
        _ = try await http.send(builder.request(.get, "/global/health"))
    }

    /// A 2.x server's conversations across every workspace, newest first: `parentID` of `"null"`
    /// leaves out the sessions a spawned agent ran in.
    func chatsOfTwo(limit: Int) async throws -> [OpencodeChat] {
        let query = [
            URLQueryItem(name: "limit", value: "\(limit)"), URLQueryItem(name: "parentID", value: "null"),
        ]
        let page: OpencodeEnvelope<[OpencodeChat]> = try decode(
            await http.send(builder.request(.get, "/api/session", query: query)))
        return page.data
    }

    func chatsOfOne() async throws -> [OpencodeChat] {
        try decode(await http.send(builder.request(.get, "/session")))
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONCoding.decoder.decode(T.self, from: data)
        } catch {
            throw AgentError.decoding("\(T.self): \(error)")
        }
    }
}

struct OpencodeEnvelope<Payload: Decodable & Sendable>: Decodable, Sendable {
    let data: Payload
}

struct OpencodeInfo: Decodable, Sendable {
    let version: String
}

struct OpencodeChat: Decodable, Sendable {
    struct Time: Decodable, Sendable {
        let updated: Double?
    }

    let id: String
    let parentID: String?
    let time: Time?
}

struct OpencodePty: Decodable, Sendable, Equatable {
    let id: String
    let title: String?
    let command: String?
    let cwd: String?
    let status: String?
    let exitCode: Int?

    var hasExited: Bool { status == "exited" }
}
