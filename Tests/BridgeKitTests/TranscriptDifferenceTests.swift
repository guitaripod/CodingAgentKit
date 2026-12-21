import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

/// A bridge that answers a session read the way 1.81.0 does: what changed when it is asked for a
/// difference from the tag it last gave, the end when asked for `last`, and the whole otherwise.
final class DifferenceBridgeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let answer = DifferenceBridge.shared.answer(request)
        let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class DifferenceBridge: @unchecked Sendable {
    struct Answer {
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var body: String
    }

    static let shared = DifferenceBridge()

    private let lock = NSLock()
    private var status: [String: String] = [:]
    private var whole: [String: (tag: String, body: String)] = [:]
    private var difference: [String: (from: String, body: String)] = [:]
    private var seen: [String: [String]] = [:]

    func publish(status json: String, host: String) { lock.withLock { status[host] = json } }

    func publish(whole body: String, tag: String, difference: (from: String, body: String)? = nil, host: String) {
        lock.withLock {
            whole[host] = (tag, body)
            self.difference[host] = difference
        }
    }

    func reads(_ host: String) -> [String] { lock.withLock { seen[host] ?? [] } }

    func answer(_ request: URLRequest) -> Answer {
        let host = request.url?.host ?? ""
        return lock.withLock {
            if request.url?.path == "/status" { return Answer(body: status[host] ?? "{}") }
            let (tag, body) = whole[host] ?? ("", "{}")
            if request.url?.query?.contains("last=") == true {
                seen[host, default: []].append("tail")
                return Answer(body: body)
            }
            let sent = request.value(forHTTPHeaderField: "If-None-Match")
            if sent == tag {
                seen[host, default: []].append("unchanged")
                return Answer(status: 304, headers: ["ETag": tag], body: "")
            }
            if let change = difference[host], change.from == sent,
                request.value(forHTTPHeaderField: "A-IM") == "tailscode-messages"
            {
                seen[host, default: []].append("difference")
                return Answer(
                    status: 226,
                    headers: ["Content-Type": "application/json", "ETag": tag, "IM": "tailscode-messages"],
                    body: change.body)
            }
            seen[host, default: []].append("whole")
            return Answer(headers: ["Content-Type": "application/json", "ETag": tag], body: body)
        }
    }
}

@Suite struct TranscriptDifferenceTests {
    private static func backend(_ host: String) -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DifferenceBridgeProtocol.self]
        return BridgeBackend(
            config: ServerConfig(baseURL: URL(string: "http://\(host):4098")!),
            http: HTTPClient(session: URLSession(configuration: configuration)))
    }

    private static func message(_ id: String, _ text: String) -> String {
        #"{"id":"\#(id)","role":"assistant","createdAt":"2026-12-21T00:00:00Z","parts":[{"kind":"text","text":"\#(text)"}]}"#
    }

    private static func session(_ messages: [String], delta: String = "", goal: String = "") -> String {
        #"{"id":"c1","title":"t","turnOpen":false,\#(goal)\#(delta)"messages":[\#(messages.joined(separator: ","))]}"#
    }

    private static func words(_ snapshot: TranscriptSnapshot) -> [String] {
        snapshot.messages.map { "\($0.id)=\($0.parts.compactMap(\.text).joined())" }
    }

    private static let status = #"{"queue":1,"detail":1,"tail":1}"#

    @Test func aDifferenceBringsTheHeldCopyToWhatAWholeReadWouldSay() async throws {
        let host = "difference.test"
        let bridge = DifferenceBridge.shared
        bridge.publish(status: Self.status, host: host)
        bridge.publish(
            whole: Self.session([Self.message("a", "one"), Self.message("b", "two"), Self.message("c", "half")]),
            tag: "\"1\"", host: host)
        let backend = Self.backend(host)
        _ = try await backend.transcript(for: "c1")

        bridge.publish(
            whole: Self.session(
                [Self.message("a", "ONE"), Self.message("b", "two"), Self.message("d", "new")]),
            tag: "\"2\"",
            difference: (
                "\"1\"",
                Self.session(
                    [Self.message("d", "new")],
                    delta: #""delta":{"through":"b","rewritten":[\#(Self.message("a", "ONE"))],"bytes":4096},"#,
                    goal: #""goal":{"condition":"green","met":false},"#)
            ), host: host)
        let merged = try await backend.transcript(for: "c1")
        let again = try await backend.transcript(for: "c1")

        #expect(Self.words(merged) == ["a=ONE", "b=two", "d=new"])
        #expect(merged.sidecar?.goal?.condition == "green")
        #expect(Self.words(again) == Self.words(merged))
        #expect(bridge.reads(host) == ["whole", "difference", "unchanged"])
        #expect(backend.capabilities.transcriptReadsDifferences)
    }

    /// A difference from a copy this process does not have, or one it cannot read, must never be
    /// guessed at: the conversation is read whole.
    @Test(arguments: [
        ("unknown.test", #""delta":{"through":"zz","rewritten":[],"bytes":1},"#),
        ("rewritten.test", #""delta":{"through":"a","rewritten":[{"id":"a","role":"assistant"}],"bytes":1},"#),
        ("absent.test", ""),
    ])
    func aDifferenceThatDoesNotFitIsReadWhole(host: String, delta: String) async throws {
        let bridge = DifferenceBridge.shared
        bridge.publish(status: Self.status, host: host)
        bridge.publish(whole: Self.session([Self.message("a", "one")]), tag: "\"1\"", host: host)
        let backend = Self.backend(host)
        _ = try await backend.transcript(for: "c1")

        bridge.publish(
            whole: Self.session([Self.message("a", "one"), Self.message("b", "two")]), tag: "\"2\"",
            difference: ("\"1\"", Self.session([Self.message("b", "two")], delta: delta)), host: host)
        let read = try await backend.transcript(for: "c1")

        #expect(Self.words(read) == ["a=one", "b=two"])
        #expect(bridge.reads(host) == ["whole", "difference", "whole"])
    }

    @Test func theEndIsAskedForOnlyWhereNothingIsHeldAndTheBridgeCanAnswerIt() async throws {
        let bridge = DifferenceBridge.shared
        bridge.publish(status: Self.status, host: "tail.test")
        bridge.publish(whole: Self.session([Self.message("a", "one")]), tag: "\"1\"", host: "tail.test")
        let backend = Self.backend("tail.test")
        let end = try await backend.recentTranscript(for: "c1", limit: 30)
        #expect(end.map(Self.words) == ["a=one"])
        #expect(end?.status == .idle)
        #expect(end?.sidecar == nil)
        _ = try await backend.transcript(for: "c1")
        #expect(try await backend.recentTranscript(for: "c1", limit: 30)?.messages == nil)
        #expect(bridge.reads("tail.test") == ["tail", "whole"])

        bridge.publish(status: #"{"queue":1,"detail":1}"#, host: "older.test")
        let older = Self.backend("older.test")
        #expect(try await older.recentTranscript(for: "c1", limit: 30)?.messages == nil)
        #expect(bridge.reads("older.test").isEmpty)
        #expect(!older.capabilities.transcriptReadsDifferences)
    }
}
