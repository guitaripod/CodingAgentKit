import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import ClaudeCodeKit

/// A stand-in bridge that writes down each request it is sent and answers from a table.
private final class RevertBridge: @unchecked Sendable {
    static let shared = RevertBridge()

    private let lock = NSLock()
    private var answers: [String: (Int, String)] = [:]
    private var requests: [String] = []

    func answer(_ request: String, _ status: Int, _ body: String) {
        lock.withLock { answers[request] = (status, body) }
    }

    func take(_ request: String, body: String) -> (Int, String) {
        lock.withLock {
            requests.append(body.isEmpty ? request : "\(request) \(body)")
            return answers[request] ?? (404, #"{"error":"not found"}"#)
        }
    }

    func drain() -> [String] {
        lock.withLock {
            defer { requests = [] }
            return requests
        }
    }
}

private final class RevertBridgeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let (status, body) = RevertBridge.shared.take(
            "\(request.httpMethod ?? "GET") \(url.path)", body: Self.sent(request))
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func sent(_ request: URLRequest) -> String {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

@Suite(.serialized) struct BridgeRevertTests {
    private static func backend() -> ClaudeCodeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RevertBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://revert.test:4098")!)
        return ClaudeCodeBackend(config: config, agentType: .claudeCode, http: http)
    }

    private static let standing = #"""
        {"messageID":"u2","agentMessageID":"msg_2","files":[
          {"path":"b.txt","change":"deleted","additions":0,"deletions":1,"patch":"-B"},
          {"path":"c.txt","change":"renamed"},
          {"change":"added"}]}
        """#

    @Test func aRevertIsAskedOfTheBridgeAndAnsweredWithWhatNowStands() async throws {
        let bridge = RevertBridge.shared
        bridge.answer("POST /sessions/s/revert", 200, Self.standing)
        _ = bridge.drain()

        let revert = try await Self.backend().revert(sessionID: "s", to: "u2")

        #expect(revert == SessionRevert(
            messageID: "u2",
            files: [
                SessionRevert.File(path: "b.txt", change: .deleted, additions: 0, deletions: 1, patch: "-B"),
                SessionRevert.File(path: "c.txt", change: .modified),
            ]))
        #expect(bridge.drain().filter { $0.hasPrefix("POST") } == [#"POST /sessions/s/revert {"messageID":"u2"}"#])
    }

    @Test func aRestoreDeletesTheRevert() async throws {
        let bridge = RevertBridge.shared
        bridge.answer("DELETE /sessions/s/revert", 200, #"{"ok":true}"#)
        _ = bridge.drain()

        try await Self.backend().restoreRevert(sessionID: "s")

        #expect(bridge.drain().filter { $0.hasPrefix("DELETE") } == ["DELETE /sessions/s/revert"])
    }

    @Test func aBusyConversationIsTheStatusAConversationAsksAgainOnAndARefusalCarriesItsWords() async {
        let bridge = RevertBridge.shared
        bridge.answer("POST /sessions/busy/revert", 409, #"{"error":"This conversation has a turn running. Stop it first."}"#)
        bridge.answer("POST /sessions/refused/revert", 422, #"{"error":"The agent holds no record of that message."}"#)

        func refusal(_ session: String) async -> (status: Int, body: String)? {
            do {
                _ = try await Self.backend().revert(sessionID: session, to: "u2")
            } catch AgentError.http(let status, let body) {
                return (status, body)
            } catch {}
            return nil
        }

        #expect(await refusal("busy")?.status == 409)
        let refused = await refusal("refused")
        #expect(refused?.status == 422)
        #expect(refused?.body.contains("holds no record") == true)
    }

    @Test func aSessionReadSaysWhetherItCanBeWoundBackAndWhatStands() async throws {
        let bridge = RevertBridge.shared
        bridge.answer(
            "GET /sessions/hosted", 200,
            #"{"id":"hosted","title":"t","messages":[],"agent":"opencode","canRevert":true,"revert":"# + Self.standing + "}")
        bridge.answer("GET /sessions/plain", 200, #"{"id":"plain","title":"t","messages":[]}"#)
        bridge.answer(
            "GET /sessions/garbled", 200,
            #"{"id":"garbled","title":"t","messages":[],"canRevert":true,"revert":{"files":7}}"#)
        let backend = Self.backend()

        let hosted = try await backend.transcript(for: "hosted")
        #expect(hosted.canRevert == true)
        #expect(hosted.revert?.messageID == "u2")
        #expect(hosted.revert?.files.map(\.path) == ["b.txt", "c.txt"])

        let plain = try await backend.transcript(for: "plain")
        #expect(plain.canRevert == nil)
        #expect(plain.revert == nil)

        let garbled = try await backend.transcript(for: "garbled")
        #expect(garbled.canRevert == true)
        #expect(garbled.revert == nil)
        #expect(!backend.capabilities.supportsRevert)
    }

    @Test func theStreamSaysARevertStandsWasUndoneAndWasMadeFinal() {
        var decoder = BridgeEventDecoder()
        func event(_ data: String) -> BackendEvent? {
            decoder.decode(SSEvent(id: nil, type: nil, data: data))
        }

        guard case .revert(let stood?)? = event(#"{"type":"revert","revert":"# + Self.standing + "}") else {
            Issue.record("expected a standing revert")
            return
        }
        #expect(stood.messageID == "u2")
        #expect(stood.files.first?.change == .deleted)

        guard case .revert(nil)? = event(#"{"type":"revert"}"#) else {
            Issue.record("expected a revert undone")
            return
        }
        guard case .revertCommitted(let boundary)? = event(#"{"type":"revertCommitted","messageID":"u2"}"#)
        else {
            Issue.record("expected a revert made final")
            return
        }
        #expect(boundary == "u2")
        #expect(event(#"{"type":"revert","revert":{"files":[]}}"#) == nil)
        #expect(event(#"{"type":"revertCommitted"}"#) == nil)
    }
}
