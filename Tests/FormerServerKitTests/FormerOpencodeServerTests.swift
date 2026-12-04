import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import FormerServerKit

/// A stand-in `opencode serve` that answers from a table and writes down what it was asked.
private final class ScriptedOpencode: @unchecked Sendable {
    static let shared = ScriptedOpencode()

    private let lock = NSLock()
    private var answers: [String: (Int, String)] = [:]
    private var asked: [String] = []

    func become(_ answers: [String: (Int, String)]) {
        lock.withLock {
            self.answers = answers
            asked = []
        }
    }

    func take(_ request: String) -> (Int, String) {
        lock.withLock {
            asked.append(request)
            return answers[request] ?? (404, "{}")
        }
    }

    var requests: [String] { lock.withLock { asked } }
}

private final class ScriptedOpencodeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let query = url.query.map { "?\($0)" } ?? ""
        let (status, body) = ScriptedOpencode.shared.take("\(request.httpMethod ?? "GET") \(url.path)\(query)")
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("opencode's own server, read for the move", .serialized)
struct FormerOpencodeServerTests {
    private func server() -> FormerOpencodeServer {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedOpencodeProtocol.self]
        return FormerOpencodeServer(
            config: ServerConfig(baseURL: URL(string: "http://desk.test:4096")!),
            http: HTTPClient(session: URLSession(configuration: configuration)))
    }

    static let twoChats = """
        {"data":[
          {"id":"ses_old","time":{"updated":100}},
          {"id":"ses_new","time":{"updated":300}},
          {"id":"ses_child","parentID":"ses_new","time":{"updated":400}},
          {"id":"ses_mid","time":{"updated":200}}
        ]}
        """

    @Test("A 2.x server answers, lists its newest conversations without a subagent's and lends terminals")
    func two() async throws {
        ScriptedOpencode.shared.become([
            "GET /api/info": (200, #"{"version":"2.0.32"}"#),
            "GET /api/session?limit=3&parentID=null": (200, Self.twoChats),
        ])
        let server = server()
        #expect(await server.answers())
        #expect(await server.generation() == .two)
        #expect(try await server.newestChats(3) == ["ses_new", "ses_mid", "ses_old"])
        #expect(await server.terminals() != nil)
    }

    @Test("A 1.x server answers, lists what it holds and lends no terminal")
    func one() async throws {
        ScriptedOpencode.shared.become([
            "GET /global/health": (200, #"{"healthy":true,"version":"1.4.2"}"#),
            "GET /session": (
                200,
                #"[{"id":"ses_a","time":{"updated":5}},{"id":"ses_b","time":{"updated":9}},{"id":"ses_c","parentID":"ses_b","time":{"updated":12}}]"#
            ),
        ])
        let server = server()
        #expect(await server.answers())
        #expect(await server.generation() == .one)
        #expect(try await server.newestChats(40) == ["ses_b", "ses_a"])
        #expect(await server.terminals() == nil)
    }

    @Test("A server that answers neither way does not answer, and listing it throws")
    func neither() async {
        ScriptedOpencode.shared.become([:])
        let server = server()
        #expect(await server.answers() == false)
        #expect(await server.terminals() == nil)
        await #expect(throws: AgentError.self) { try await server.newestChats(40) }
    }

    @Test("A server that wants a password this device does not hold does not answer")
    func locked() async {
        ScriptedOpencode.shared.become([
            "GET /api/info": (401, "{}"), "GET /global/health": (401, "{}"),
            "GET /api/session?limit=40&parentID=null": (401, "{}"),
        ])
        let server = server()
        #expect(await server.answers() == false)
        await #expect(throws: AgentError.self) { try await server.newestChats(40) }
    }
}
