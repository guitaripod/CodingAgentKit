import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

/// A bridge whose first answers never come, the way a connection a phone's sleep killed behaves.
private final class SilentBridgeProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stops: [String: Int] = [:]

    static func stops(at host: String) -> Int { lock.withLock { stops[host] ?? 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        guard url.path.hasSuffix("/abort") else {
            return answer(url, 200, host.hasPrefix("elsewhere") ? #"{"active":true}"# : #"{"active":false}"#)
        }
        let count = Self.lock.withLock {
            Self.stops[host, default: 0] += 1
            return Self.stops[host] ?? 0
        }
        if host.hasPrefix("silent") {
            guard count > 1 else { return }
            return answer(url, 200, #"{"stopped":true,"discarded":0,"paused":false}"#)
        }
        answer(url, 409, #"{"error":"Nothing to stop from here"}"#)
    }

    private func answer(_ url: URL, _ status: Int, _ body: String) {
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("A stop reaches the bridge")
struct UrgentStopTests {
    private func backend(_ host: String) -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SilentBridgeProtocol.self]
        return BridgeBackend(
            config: ServerConfig(baseURL: URL(string: "http://\(host)")!),
            http: HTTPClient(session: URLSession(configuration: configuration)))
    }

    @Test("A connection that says nothing is given up on in seconds, and the stop goes again")
    func aDeadConnectionIsNotWaitedOut() async throws {
        let began = ContinuousClock.now
        try await backend("silent.stop.test").abort(sessionID: "s1")
        #expect(ContinuousClock.now - began < .seconds(6))
        #expect(SilentBridgeProtocol.stops(at: "silent.stop.test") == 2)
    }

    @Test("Nothing left to stop is what the press wanted")
    func aTurnThatJustEndedIsNoError() async throws {
        try await backend("ended.stop.test").abort(sessionID: "s1")
        #expect(SilentBridgeProtocol.stops(at: "ended.stop.test") == 1)
    }

    @Test("A turn the bridge cannot reach says so")
    func aTurnRunningElsewhereIsAnError() async throws {
        await #expect(throws: AgentError.self) {
            try await backend("elsewhere.stop.test").abort(sessionID: "s1")
        }
    }
}
