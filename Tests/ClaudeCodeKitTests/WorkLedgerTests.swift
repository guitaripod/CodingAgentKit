import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import ClaudeCodeKit

/// A stand-in bridge for `/work`: one that has the route, and one from before it.
final class WorkBridgeProtocol: URLProtocol {
    nonisolated(unsafe) static var lastQuery: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let old = url.host == "old.test"
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value
        }
        Self.lastQuery = query
        let body = old
            ? "Not Found"
            : """
            {"commits":[{"hash":"a48f882b00","short":"a48f882b","subject":"Take a party slot through the provider it names","at":"2026-11-29T06:25:00Z","root":"/home/m/Tailscode","sessionID":"s1","title":"the model selector","directory":"/home/m/Tailscode","files":31,"paths":["Core/ModelDial.swift"],"pushed":true,"release":"v1.84","sure":true},{"hash":"ffff","sessionID":"s2"}],"scanned":3675,"complete":false,"later":"a key from a newer bridge"}
            """
        let response = HTTPURLResponse(
            url: url, statusCode: old ? 404 : 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Which conversation made which commit", .serialized)
struct WorkLedgerTests {
    private func backend(_ host: String) -> ClaudeCodeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WorkBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
        return ClaudeCodeBackend(config: config, agentType: .claudeCode, http: http)
    }

    @Test("the bridge's answer is read whole, and a row it wrote sparsely still reads")
    func reads() async throws {
        let ledger = try #require(
            try await backend("new.test").work(
                since: Date(timeIntervalSince1970: 1_800_000_000), limit: 50, sessionID: "s1",
                hash: "a48f"))
        #expect(WorkBridgeProtocol.lastQuery == [
            "limit": "50", "since": "1800000000", "session": "s1", "hash": "a48f",
        ])
        #expect(ledger.scanned == 3675)
        #expect(!ledger.complete)
        #expect(ledger.commits.count == 2)
        let first = ledger.commits[0]
        #expect(first.short == "a48f882b")
        #expect(first.project == "Tailscode")
        #expect(first.files == 31)
        #expect(first.pushed == true)
        #expect(first.release == "v1.84")
        let sparse = ledger.commits[1]
        #expect(sparse.short == "ffff")
        #expect(sparse.pushed == nil)
        #expect(sparse.sure)
        #expect(sparse.files == 0)
    }

    @Test("a bridge from before the route cannot say, which is not the same as nothing made")
    func olderBridge() async throws {
        #expect(try await backend("old.test").work() == nil)
    }
}
