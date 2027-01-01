import AgentCore
import Foundation
import Testing

@testable import BridgeKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@Suite struct AdditionalUsageTests {
    /// The bridge answers the first route last, so the order of the cards cannot come from who was quickest,
    /// and no route answers before all of them were asked.
    @Test func everyProviderIsAskedAtOnceAndStandsInItsOwnPlace() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UsageBridgeProtocol.self]
        configuration.httpMaximumConnectionsPerHost = 8
        let backend = BridgeBackend(
            config: ServerConfig(baseURL: URL(string: "http://usage.test")!),
            http: HTTPClient(session: URLSession(configuration: configuration)))
        let quotas = try await backend.additionalUsageQuotas()
        #expect(quotas.map(\.providerName) == ["/usage/grok", "/usage/openrouter", "/usage/ollama-cloud"])
        #expect(quotas.last?.error == "asleep")
        #expect(UsageBridge.shared.mostAtOnce == 5)
    }
}

/// A bridge that holds every answer until five routes were asked, or two seconds went by. It serves no
/// `/usage/opencode`, and its DeepSeek snapshot says nothing.
private final class UsageBridge: @unchecked Sendable {
    static let shared = UsageBridge()

    private let lock = NSLock()
    private var waiting: [(path: String, answer: () -> Void)] = []
    private var most = 0

    var mostAtOnce: Int { lock.withLock { most } }

    func asked(_ path: String, answer: @escaping () -> Void) {
        let ready: [(path: String, answer: () -> Void)] = lock.withLock {
            waiting.append((path, answer))
            most = max(most, waiting.count)
            guard waiting.count == 5 else { return [] }
            defer { waiting = [] }
            return waiting
        }
        for request in ready.sorted(by: { $0.path > $1.path }) { request.answer() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
            let late = lock.withLock {
                defer { waiting = [] }
                return waiting
            }
            for request in late { request.answer() }
        }
    }

    static func body(_ path: String) -> String? {
        switch path {
        case "/usage/opencode": nil
        case "/usage/deepseek": snapshot(path, gauges: "[]")
        case "/usage/ollama-cloud": snapshot(path, gauges: "[]", error: "asleep")
        default:
            snapshot(path, gauges: #"[{"key":"balance","label":"Balance","fraction":0,"trustedReset":false}]"#)
        }
    }

    private static func snapshot(_ name: String, gauges: String, error: String? = nil) -> String {
        let said = error.map { #","error":"\#($0)""# } ?? ""
        return #"{"providerName":"\#(name)","subtitle":"","source":"","live":true,"gauges":\#(gauges),"details":[]\#(said)}"#
    }
}

private final class UsageBridgeProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        UsageBridge.shared.asked(url.path) { [self] in
            let body = UsageBridge.body(url.path)
            let response = HTTPURLResponse(
                url: url, statusCode: body == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data((body ?? "").utf8))
            client.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
