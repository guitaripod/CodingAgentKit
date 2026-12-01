import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import OpenCodeKit

/// A stand-in opencode 2 server for the routes a suffix read touches: the message list paged from
/// a cursor, the one-record lookup that settles an empty page, and the session record, inbox and
/// running set that go out beside them.
final class SuffixServerProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let (status, body) = SuffixServer.shared.answer(url)
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
        SuffixServer.shared.note(request.url)
    }

    override func stopLoading() {}
}

final class SuffixServer: @unchecked Sendable {
    static let shared = SuffixServer()

    private let lock = NSLock()
    private var pages: [[String]] = []
    private var anchorHeld = true
    private var recorded: [URL] = []

    static let sessionID = "ses_S"
    static let anchor = "msg_A"

    func reset() {
        lock.withLock {
            pages = []
            anchorHeld = true
            recorded = []
        }
    }

    /// The records each page after the anchor answers, in order. A page that is not the last is
    /// made long enough to be followed, the way a full page is.
    func serve(_ pages: [[String]], anchorHeld: Bool = true) {
        lock.withLock {
            self.pages = pages
            self.anchorHeld = anchorHeld
        }
    }

    /// Every request the client made, in order, so a test can read the query it built.
    var asked: [URL] { lock.withLock { recorded } }

    func note(_ url: URL?) {
        guard let url else { return }
        lock.withLock { recorded.append(url) }
    }

    func answer(_ url: URL) -> (Int, String) {
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let favour = { (name: String) in query.first { $0.name == name }?.value }

        if path == "/api/session/\(Self.sessionID)/message", let cursor = favour("cursor") {
            let index = Self.pageIndex(of: cursor)
            let served = lock.withLock { pages }
            guard index < served.count else {
                return (200, #"{"data":[],"cursor":{"next":null,"previous":null}}"#)
            }
            let next = index + 1 < served.count ? "\"\(Self.cursor(index + 1))\"" : "null"
            return (
                200,
                #"{"data":[\#(served[index].joined(separator: ","))],"cursor":{"next":\#(next),"previous":null}}"#
            )
        }
        if path == "/api/session/\(Self.sessionID)/message/\(Self.anchor)" {
            let held = lock.withLock { anchorHeld }
            return held
                ? (200, #"{"data":{"id":"\#(Self.anchor)","type":"user","text":"hi"}}"#)
                : (404, #"{"_tag":"MessageNotFoundError","message":"Message not found"}"#)
        }
        if path == "/api/session/active" { return (200, #"{"data":{}}"#) }
        if path == "/api/session/\(Self.sessionID)/inbox" { return (200, #"{"data":[]}"#) }
        if path == "/api/session/\(Self.sessionID)" {
            return (200, #"{"data":{"id":"\#(Self.sessionID)"}}"#)
        }
        return (404, #"{"_tag":"NotFoundError","message":"no route"}"#)
    }

    /// The cursor this client builds names the anchor, its order and the side of it to read, and
    /// `pageIndex` reads those back out of it rather than trusting a token the server never made.
    static func decode(_ cursor: String) -> [String: String] {
        var base64 = cursor.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
            let object = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return object
    }

    private static func pageIndex(of cursor: String) -> Int {
        if let index = decode(cursor)["page"].flatMap(Int.init) { return index }
        return 0
    }

    /// A page the client will follow has to come back at the size it asked for; the server's own
    /// cursors carry where the page landed, so this one does too.
    static func records(_ count: Int, named prefix: String) -> [String] {
        (0..<count).map { #"{"id":"msg_\#(prefix)\#($0)","type":"user","text":"said \#($0)","time":{"created":\#($0 + 1)}}"# }
    }

    static func cursor(_ page: Int) -> String {
        let json = #"{"id":"\#(anchor)","order":"asc","direction":"next","page":"\#(page)"}"#
        return Data(json.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

@Suite(.serialized) struct OpenCodeV2SuffixTests {
    private static func backend() -> OpenCodeV2Backend {
        SuffixServer.shared.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SuffixServerProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://suffix-oc2.test:4096")!)
        return OpenCodeV2Backend(client: OpenCodeV2Client(config: config, http: http))
    }

    @Test func theAnchorIsNamedInACursorAndNeverBesideAnOrder() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([SuffixServer.records(2, named: "n")])

        _ = try await backend.transcript(for: SuffixServer.sessionID, after: SuffixServer.anchor)

        let messageRequests = SuffixServer.shared.asked.filter {
            $0.path == "/api/session/\(SuffixServer.sessionID)/message"
        }
        #expect(messageRequests.count == 1)
        let query = URLComponents(url: try #require(messageRequests.first), resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        #expect(query.contains { $0.name == "limit" && $0.value == "50" })
        #expect(!query.contains { $0.name == "order" }, "an order beside a cursor is refused by the server")
        let cursor = try #require(query.first { $0.name == "cursor" }?.value)
        let decoded = SuffixServer.decode(cursor)
        #expect(decoded["id"] == SuffixServer.anchor)
        #expect(decoded["order"] == "asc")
        #expect(decoded["direction"] == "next")
    }

    @Test func whatFollowsTheAnchorComesBackOldestFirst() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([SuffixServer.records(2, named: "n")])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot?.messages.map(\.id) == ["msg_n0", "msg_n1"])
    }

    @Test func nothingNewWithTheAnchorStillHeldIsUpToDateNotAWholeRead() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot != nil)
        #expect(snapshot?.messages.isEmpty == true)
    }

    @Test func anAnchorTheServerHasForgottenIsNoAnswer() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([], anchorHeld: false)

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot == nil, "a rewritten transcript must be read whole, not shown as up to date")
    }

    @Test func aFullPageIsFollowedUntilTheServerStops() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([
            SuffixServer.records(50, named: "a"),
            SuffixServer.records(2, named: "b"),
        ])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot?.messages.count == 52)
    }
}
