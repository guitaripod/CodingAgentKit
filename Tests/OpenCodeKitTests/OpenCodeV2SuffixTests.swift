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
    private var tail: [[String]] = []
    private var first: [String] = []
    private var running = false

    static let sessionID = "ses_S"
    static let anchor = "msg_A"

    func reset() {
        lock.withLock {
            pages = []
            anchorHeld = true
            recorded = []
            tail = []
            first = []
            running = false
        }
    }

    /// What the newest records of the conversation answer when the end is read instead of the
    /// whole of it.
    func serveTail(_ records: [String]) {
        lock.withLock { tail = records.map { [$0] } }
    }

    /// Whether the server says a turn is in flight on the session.
    func serveRunning(_ isRunning: Bool) {
        lock.withLock { running = isRunning }
    }

    /// The records the conversation begins with, in the order the server wrote them, as the check
    /// that the beginning has not moved reads them.
    func serveBeginning(_ records: [String]) {
        lock.withLock { first = records }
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

    /// The reads that walked the conversation from its first message — the read every cheaper one
    /// here stands in for.
    var walks: [URL] {
        lock.withLock {
            recorded.filter { url in
                let query =
                    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                return url.path.hasSuffix("/message")
                    && query.contains { $0.name == "order" && $0.value == "asc" }
                    && query.contains { $0.name == "limit" && $0.value == "200" }
            }
        }
    }

    func note(_ url: URL?) {
        guard let url else { return }
        lock.withLock { recorded.append(url) }
    }

    func answer(_ url: URL) -> (Int, String) {
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let favour = { (name: String) in query.first { $0.name == name }?.value }

        if path == "/api/session/\(Self.sessionID)/message", favour("order") == "desc" {
            let limit = favour("limit").flatMap(Int.init) ?? 30
            let served = lock.withLock { tail.flatMap { $0 } }
            let shown = Array(served.reversed().prefix(limit))
            return (
                200,
                #"{"data":[\#(shown.joined(separator: ","))],"cursor":{"next":null,"previous":null}}"#
            )
        }
        if path == "/api/session/\(Self.sessionID)/message", favour("order") == "asc" {
            let served = lock.withLock { first }
            return (
                200,
                #"{"data":[\#(served.joined(separator: ","))],"cursor":{"next":null,"previous":null}}"#
            )
        }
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
        if path == "/api/session/active" {
            let busy = lock.withLock { running }
            return (
                200,
                busy ? #"{"data":{"\#(Self.sessionID)":{"type":"busy"}}}"# : #"{"data":{}}"#
            )
        }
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

    /// One record as the server writes a message: a prompt whose time is old enough that a turn
    /// built on it counts as quiet, and whose id is the whole of what a test asks about.
    static func record(_ id: String) -> String {
        #"{"id":"\#(id)","type":"user","text":"said \#(id)","time":{"created":1}}"#
    }

    /// A record a transcript does not draw: the model a session starts on is written before its
    /// first prompt, and the conversation's first message is the one after it.
    static func note(_ id: String) -> String {
        #"{"id":"\#(id)","type":"model-switched","text":"","time":{"created":1}}"#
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

    /// A read of what came after the anchor also settles the turn it found there, and says so
    /// beside the records it answered with. Without that, every refresh of a conversation holding a
    /// finished turn read the whole conversation again just to ask whether a turn was cut off.
    @Test func aSuffixAnswersTheCutOffQuestionBesideTheRecords() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([
            [
                #"{"id":"msg_done","type":"assistant","text":"done","time":{"created":5,"completed":6}}"#
            ]
        ])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot?.sidecar != nil, "the read left a settled turn to be asked about again")
        #expect(snapshot?.sidecar?.interruption == nil)

        _ = try? await backend.interruption(for: SuffixServer.sessionID)
        #expect(
            SuffixServer.shared.walks.isEmpty,
            "the conversation was read whole to ask about a turn the read had settled")
    }

    /// A turn the server is still running cannot have been cut off, so a read that finds one says
    /// so without needing the prompt that opened it. A read of a turn being written begins after
    /// that prompt by construction, so without this it could not answer, and every refresh of a
    /// streaming turn read the end of the conversation again to ask a question its own records had
    /// already answered.
    @Test func aTurnTheServerIsRunningAnswersWithoutItsPrompt() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveRunning(true)
        SuffixServer.shared.serve([[
            #"{"id":"msg_step","type":"assistant","text":"working","time":{"created":5,"streamed":6}}"#
        ]])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot?.sidecar != nil, "a running turn left its verdict to another read")
        #expect(snapshot?.sidecar?.interruption == nil)
    }

    /// The verdict is carried, not just the absence of one: a turn the server left unfinished is
    /// what the resume card is drawn from, and a suffix read that saw it says so beside the records.
    @Test func aSuffixCarriesTheTurnItFoundUnfinished() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serve([[
            SuffixServer.record("msg_prompt"),
            #"{"id":"msg_half","type":"assistant","text":"half an answer","time":{"created":5,"streamed":6}}"#,
        ]])

        let snapshot = try await backend.transcript(
            for: SuffixServer.sessionID, after: SuffixServer.anchor)

        #expect(snapshot?.sidecar?.interruption?.turnID == "msg_half")
    }

    /// A turn is settled from the end of the conversation when nothing has said so yet: a prompt
    /// and what came of it are the last records of a conversation that stopped in the middle of
    /// one, and the walk from the first message is only for a conversation whose last turn is
    /// older than that. The tail is handed back newest first, the way the route answers it, so a
    /// reader that kept that order would report the prompt as the turn.
    @Test func anInterruptionIsSettledFromTheEndOfTheConversation() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveTail([
            SuffixServer.record("msg_prompt"),
            #"{"id":"msg_half","type":"assistant","text":"half an answer","time":{"created":5,"streamed":6}}"#,
        ])

        let turn = try await backend.interruption(for: SuffixServer.sessionID)

        #expect(turn?.turnID == "msg_half")
        #expect(SuffixServer.shared.walks.isEmpty, "the whole conversation was read to ask the end")
    }

    /// Whether the conversation still begins where a device thinks it does is one page of records
    /// from the start, asked for in ascending order — not the walk from the first message it stands
    /// in for.
    @Test func theBeginningIsAskedForAsAPageFromTheStart() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveBeginning([SuffixServer.record(SuffixServer.anchor)])

        let begins = try await backend.transcriptStillBegins(
            with: SuffixServer.anchor, for: SuffixServer.sessionID)

        #expect(begins == true)
        let asks = SuffixServer.shared.asked.filter {
            $0.path == "/api/session/\(SuffixServer.sessionID)/message"
        }
        #expect(asks.count == 1)
        let query =
            URLComponents(url: try #require(asks.first), resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        #expect(query.contains { $0.name == "limit" && $0.value == "\(OpenCodeV2Backend.openingCheck)" })
        #expect(query.contains { $0.name == "order" && $0.value == "asc" })
    }

    @Test func aBeginningThatIsNoLongerThisRecordIsNotTheSameConversation() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveBeginning([SuffixServer.record("msg_elsewhere")])

        let begins = try await backend.transcriptStillBegins(
            with: SuffixServer.anchor, for: SuffixServer.sessionID)

        #expect(begins == false)
    }

    /// A session's model is written before its first prompt, and a transcript draws none of it. The
    /// check asks for the records at the start and compares the first message among them, so a
    /// conversation that opens on a note is still the conversation this device holds.
    @Test func theFirstMessageIsTheFirstOneTheTranscriptDraws() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveBeginning([
            SuffixServer.note("msg_note"), SuffixServer.record(SuffixServer.anchor),
        ])

        let begins = try await backend.transcriptStillBegins(
            with: SuffixServer.anchor, for: SuffixServer.sessionID)

        #expect(begins == true, "a note before the first prompt read as a rewritten conversation")
    }

    /// A conversation whose first records are all notes draws nothing yet, and a check that cannot
    /// find the message it was asked about leaves the whole read to answer.
    @Test func aBeginningOfNotesAloneCannotAnswer() async throws {
        let backend = Self.backend()
        SuffixServer.shared.serveBeginning([SuffixServer.note("msg_note")])

        let begins = try await backend.transcriptStillBegins(
            with: SuffixServer.anchor, for: SuffixServer.sessionID)

        #expect(begins == nil)
    }
}
