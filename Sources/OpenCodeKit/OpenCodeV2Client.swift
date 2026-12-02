import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// opencode 2's HTTP API. Every route lives under `/api`; a route that reads or writes one
/// workspace is scoped by `location[directory]`, a session route is scoped by the session's own
/// record on the server, and the rest are process-wide.
public struct OpenCodeV2Client: Sendable {
    let builder: RequestBuilder
    let http: HTTPClient

    public init(config: ServerConfig, http: HTTPClient? = nil) {
        self.builder = RequestBuilder(config: config)
        self.http = http ?? HTTPClient(policy: config.policy, logger: AgentLog.logger("opencode2"))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONCoding.decoder.decode(T.self, from: data)
        } catch {
            throw AgentError.decoding("\(T.self): \(error)")
        }
    }

    private func unwrap<T: Decodable & Sendable>(_ data: Data) throws -> T {
        let envelope: OC2Envelope<T> = try decode(data)
        return envelope.data
    }

    /// `location[directory]` names the workspace a scoped route answers for. Sent as the query
    /// item opencode reads first, so a caller never depends on a header a proxy might drop.
    static func locationQuery(_ directory: String?) -> [URLQueryItem] {
        directory.map { [URLQueryItem(name: "location[directory]", value: $0)] } ?? []
    }

    private static let emptyBody = Data("{}".utf8)

    func info() async throws -> OC2ServerInfo {
        try decode(await http.send(builder.request(.get, "/api/info")))
    }

    /// Every session the server holds, across every workspace, newest first. `parentID` of
    /// `"null"` asks for the conversations alone — a spawned agent's transcript is parented to
    /// the chat that spawned it — and a session id there asks for that chat's agents.
    ///
    /// The route pages like the message route, so a machine with more sessions than one page
    /// holds is walked with the cursor; reading one page dropped the oldest conversations from
    /// every list without a word. The walk stops at ``sessionPages`` pages, which is history no
    /// list scrolls to.
    func listSessions(limit: Int, directory: String? = nil, parentID: String? = nil) async throws
        -> [OC2Session]
    {
        var collected: [OC2Session] = []
        var cursor: String?
        for _ in 0..<Self.sessionPages {
            var query = [URLQueryItem(name: "limit", value: "\(limit)")]
            if let directory { query.append(URLQueryItem(name: "directory", value: directory)) }
            if let parentID { query.append(URLQueryItem(name: "parentID", value: parentID)) }
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let page: OC2Page<OC2Session> = try decode(
                await http.send(builder.request(.get, "/api/session", query: query)))
            collected.append(contentsOf: page.data)
            guard page.data.count >= limit, let next = page.cursor?.next, next != cursor else { break }
            cursor = next
        }
        return collected
    }

    static let sessionPages = 10

    /// Which sessions have a turn open right now, process-wide.
    func activeSessions() async throws -> [String: OC2SessionStatus] {
        try unwrap(await http.send(builder.request(.get, "/api/session/active")))
    }

    func session(_ sessionID: String) async throws -> OC2Session {
        try unwrap(await http.send(builder.request(.get, "/api/session/\(sessionID)")))
    }

    func createSession(directory: String?) async throws -> OC2Session {
        let body = try JSONCoding.encoder.encode(
            OC2SessionCreateRequest(location: directory.map { .init(directory: $0) }))
        return try unwrap(await http.send(builder.request(.post, "/api/session", body: body)))
    }

    func deleteSession(_ sessionID: String) async throws {
        try await http.send(builder.request(.delete, "/api/session/\(sessionID)"))
    }

    func rename(_ sessionID: String, title: String) async throws {
        let body = try JSONCoding.encoder.encode(["title": title])
        try await http.send(builder.request(.patch, "/api/session/\(sessionID)", body: body))
    }

    func fork(_ sessionID: String) async throws -> OC2Session {
        try unwrap(
            await http.send(
                builder.request(.post, "/api/session/\(sessionID)/fork", body: Self.emptyBody)))
    }

    func projects() async throws -> [OC2Project] {
        try decode(await http.send(builder.request(.get, "/api/project")))
    }

    /// The whole transcript, oldest first. The route pages — newest first by default, fifty at a
    /// time — so it is walked with the cursor until a page comes back short. A cursor is only
    /// ever trusted beside a full page: the server hands one back on a page that already held
    /// everything, and following it would ask for the same page forever.
    func messages(sessionID: String) async throws -> [OC2Message] {
        var collected: [OC2Message] = []
        var cursor: String?
        while true {
            let page: OC2Page<OC2Message> = try decode(
                await http.sendLarge(
                    builder.request(
                        .get, "/api/session/\(sessionID)/message",
                        query: Self.messageQuery(cursor: cursor)),
                    timeout: ConnectionPolicy.transcriptTimeout))
            collected.append(contentsOf: page.data)
            guard page.data.count >= Self.messagePage, let next = page.cursor?.next, next != cursor
            else { break }
            cursor = next
        }
        return collected
    }

    static let messagePage = 200

    /// What is new after `messageID`, oldest first — the records the server wrote after the newest
    /// one a client already holds, asked for from that record by name rather than by walking the
    /// conversation from its first message to find out where the client got to.
    ///
    /// The route has no "after" parameter; its cursor carries the position, and the server builds
    /// one of exactly this shape itself: base64 of the id, the order of the page it came from and
    /// which side of that id the page continues on. A page after `messageID` is an ascending page
    /// continuing past it, which is this cursor, and the anchor is exclusive — the first record
    /// answered is the one immediately after it.
    ///
    /// A small page, because a record carries the output its tools read: the median is a few
    /// kilobytes and the largest in one real conversation is several megabytes. Only a page that
    /// came back full is followed, and the server hands a cursor back on a last page too, so the
    /// page's size is what says there may be more.
    static func suffixCursor(after messageID: String) -> String {
        let anchor = ["id": messageID, "order": "asc", "direction": "next"]
        let json = (try? JSONCoding.encoder.encode(anchor)) ?? Data()
        return json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static let suffixPage = 50

    func suffixMessages(sessionID: String, after messageID: String) async throws -> [OC2Message] {
        var collected: [OC2Message] = []
        var cursor: String? = Self.suffixCursor(after: messageID)
        while let pageCursor = cursor {
            let page: OC2Page<OC2Message> = try decode(
                await http.sendLarge(
                    builder.request(
                        .get, "/api/session/\(sessionID)/message",
                        query: [
                            URLQueryItem(name: "limit", value: "\(Self.suffixPage)"),
                            URLQueryItem(name: "cursor", value: pageCursor),
                        ]),
                    timeout: ConnectionPolicy.transcriptTimeout))
            collected.append(contentsOf: page.data)
            guard page.data.count >= Self.suffixPage, let next = page.cursor?.next, next != pageCursor
            else {
                cursor = nil
                continue
            }
            cursor = next
        }
        return collected
    }

    /// Whether the server still holds this record. An anchor it does not know is answered with an
    /// empty page, exactly like an anchor with nothing after it, so a suffix that came back empty
    /// has to be settled by asking about the anchor itself — 404 is a transcript that was rewritten
    /// under the client and needs reading whole, not a conversation with nothing new in it.
    func holdsMessage(sessionID: String, messageID: String) async throws -> Bool {
        do {
            try await http.send(
                builder.request(.get, "/api/session/\(sessionID)/message/\(messageID)"))
            return true
        } catch let AgentError.http(status, _) where status == 404 {
            return false
        }
    }

    /// The first records of the conversation, oldest first, asked for as one small page — the
    /// cheapest question that says whether what a device holds still begins where the server's
    /// conversation begins, and the whole walk `messages(sessionID:)` does is what it spares.
    ///
    /// A page rather than a record, because the first records of a conversation are not always
    /// messages: a model switched before the first prompt is a record the transcript does not draw,
    /// and the reader's first message is the one after it.
    func openingMessages(sessionID: String, limit: Int) async throws -> [OC2Message] {
        let page: OC2Page<OC2Message> = try decode(
            await http.send(
                builder.request(
                    .get, "/api/session/\(sessionID)/message",
                    query: [
                        URLQueryItem(name: "limit", value: "\(limit)"),
                        URLQueryItem(name: "order", value: "asc"),
                    ]),
                timeout: ConnectionPolicy.transcriptTimeout))
        return page.data
    }

    /// The first page names its order; every page after it names only the cursor, which carries
    /// the order inside it — the server refuses a cursor beside an order as a contradiction.
    static func messageQuery(cursor: String?) -> [URLQueryItem] {
        var query = [URLQueryItem(name: "limit", value: "\(messagePage)")]
        if let cursor {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        } else {
            query.append(URLQueryItem(name: "order", value: "asc"))
        }
        return query
    }

    func prompt(sessionID: String, request: OC2PromptRequest) async throws {
        let body = try JSONCoding.encoder.encode(request)
        try await http.send(builder.request(.post, "/api/session/\(sessionID)/prompt", body: body))
    }

    /// The model is a standing setting on the session rather than a field on the prompt.
    func switchModel(sessionID: String, model: OC2ModelRefInput) async throws {
        let body = try JSONCoding.encoder.encode(["model": model])
        try await http.send(builder.request(.post, "/api/session/\(sessionID)/model", body: body))
    }

    func switchAgent(sessionID: String, agent: String) async throws {
        let body = try JSONCoding.encoder.encode(["agent": agent])
        try await http.send(builder.request(.post, "/api/session/\(sessionID)/agent", body: body))
    }

    func command(sessionID: String, request: OC2CommandRequest) async throws {
        let body = try JSONCoding.encoder.encode(request)
        try await http.send(
            builder.request(.post, "/api/session/\(sessionID)/command", body: body),
            timeout: ConnectionPolicy.blockingTurn)
    }

    func interrupt(sessionID: String) async throws {
        try await http.send(
            builder.request(.post, "/api/session/\(sessionID)/interrupt", body: Self.emptyBody))
    }

    /// Sets aside `messageID` and everything after it, putting back the files changed since.
    func stageRevert(sessionID: String, messageID: String) async throws -> OC2Revert {
        let body = try JSONCoding.encoder.encode(OC2RevertRequest(messageID: messageID))
        return try unwrap(
            await http.send(
                builder.request(.post, "/api/session/\(sessionID)/revert/stage", body: body)))
    }

    func clearRevert(sessionID: String) async throws {
        try await http.send(builder.request(.delete, "/api/session/\(sessionID)/revert"))
    }

    func inbox(sessionID: String) async throws -> [OC2InboxItem] {
        try unwrap(await http.send(builder.request(.get, "/api/session/\(sessionID)/inbox")))
    }

    /// Takes a waiting item back out of the inbox. An item that already left is answered without
    /// complaint, so the caller reads the inbox first when a missing id means something.
    func cancelInbox(sessionID: String, inboxID: String) async throws {
        _ = try await http.send(
            builder.request(.delete, "/api/session/\(sessionID)/inbox/\(inboxID)"))
    }

    /// Admits one input as written — the words, what it carries, the id it keeps — and wakes the
    /// session to act on it only when `resume` says so.
    func admit(sessionID: String, body: JSONValue) async throws {
        _ = try await http.send(
            builder.request(
                .post, "/api/session/\(sessionID)/prompt",
                body: try JSONCoding.encoder.encode(body)))
    }

    /// The newest `limit` records rather than the whole transcript — `messages(sessionID:)` walks
    /// forward from the start until a short page, which on a long conversation means paging
    /// through everything just to reach the end. Asking for the first page in descending order
    /// gets the tail directly, in one request; the result is handed back oldest first, the order
    /// every mapping function expects.
    func recentMessages(sessionID: String, limit: Int) async throws -> [OC2Message] {
        let page: OC2Page<OC2Message> = try decode(
            await http.sendLarge(
                builder.request(
                    .get, "/api/session/\(sessionID)/message",
                    query: [
                        URLQueryItem(name: "limit", value: "\(limit)"),
                        URLQueryItem(name: "order", value: "desc"),
                    ]),
                timeout: ConnectionPolicy.transcriptTimeout))
        return page.data.reversed()
    }

    /// Waits for the session's agent loop to go idle, per `POST /api/experimental/session/:id/wait`
    /// — no body, and never thrown for the status the server actually answered with, since reading
    /// that status is the entire point of both a support probe and a result read.
    func rawWait(sessionID: String) async throws -> HTTPClient.RawResponse {
        try await http.sendRaw(builder.request(.post, "/api/experimental/session/\(sessionID)/wait"))
    }

    func synthetic(sessionID: String, request: OC2SyntheticRequest) async throws {
        let body = try JSONCoding.encoder.encode(request)
        try await http.send(
            builder.request(.post, "/api/session/\(sessionID)/synthetic", body: body))
    }

    /// Admits a compaction to the session's inbox and returns at once; the stream reports the
    /// start, the summary and the seam.
    func compact(sessionID: String) async throws {
        try await http.send(
            builder.request(.post, "/api/session/\(sessionID)/compact", body: Self.emptyBody))
    }

    func pendingPermissions(sessionID: String) async throws -> [OC2Permission] {
        try unwrap(await http.send(builder.request(.get, "/api/session/\(sessionID)/permission")))
    }

    func replyPermission(sessionID: String, requestID: String, decision: String) async throws {
        let body = try JSONCoding.encoder.encode(["decision": decision])
        try await http.send(
            builder.request(
                .post, "/api/session/\(sessionID)/permission/\(requestID)/reply", body: body))
    }

    func pendingForms(sessionID: String) async throws -> [OC2Form] {
        try unwrap(await http.send(builder.request(.get, "/api/session/\(sessionID)/form")))
    }

    func replyForm(sessionID: String, formID: String, answer: JSONValue) async throws {
        let body = try JSONCoding.encoder.encode(["answer": answer])
        try await http.send(
            builder.request(.post, "/api/session/\(sessionID)/form/\(formID)/reply", body: body))
    }

    func cancelForm(sessionID: String, formID: String) async throws {
        try await http.send(
            builder.request(.delete, "/api/session/\(sessionID)/form/\(formID)"))
    }

    func diff(sessionID: String) async throws -> [OC2Diff] {
        try unwrap(await http.send(builder.request(.get, "/api/session/\(sessionID)/diff")))
    }

    func files(path: String, directory: String?) async throws -> OC2FileListing {
        try decode(
            await http.send(
                builder.request(
                    .get, "/api/fs/list",
                    query: Self.locationQuery(directory) + [URLQueryItem(name: "path", value: path)]
                )))
    }

    /// The request a file's bytes are read with, for a download that writes them to disk as they come.
    func fileRequest(path: String, directory: String?) throws -> URLRequest {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return try builder.request(
            .get, "/api/fs/read/\(trimmed)", query: Self.locationQuery(directory))
    }

    func fileBytes(path: String, directory: String?) async throws -> Data {
        try await http.send(fileRequest(path: path, directory: directory))
    }

    func find(query: String, directory: String?) async throws -> [OC2FSEntry] {
        try unwrap(
            await http.send(
                builder.request(
                    .get, "/api/fs/find",
                    query: Self.locationQuery(directory) + [
                        URLQueryItem(name: "query", value: query),
                        URLQueryItem(name: "type", value: "file"),
                    ])))
    }

    func models() async throws -> [OC2Model] {
        try unwrap(await http.send(builder.request(.get, "/api/model")))
    }

    func defaultModel() async throws -> OC2Model? {
        try unwrap(await http.send(builder.request(.get, "/api/model/default")))
    }

    func providers() async throws -> [OC2Provider] {
        try unwrap(await http.send(builder.request(.get, "/api/provider")))
    }

    func agents() async throws -> [OC2Agent] {
        try unwrap(await http.send(builder.request(.get, "/api/agent")))
    }

    func commands(directory: String?) async throws -> [OC2Command] {
        try unwrap(
            await http.send(
                builder.request(.get, "/api/command", query: Self.locationQuery(directory))))
    }

    /// Runs one command on the server's own machine, in a pty the server owns, and answers with
    /// the pty's id. The pty outlives the command — a process that exited is still listed — which
    /// is what lets a caller tell a command that ran from a server that is no longer there.
    func spawn(command: String, args: [String]) async throws -> String {
        let body = try JSONCoding.encoder.encode(OC2PtyRequest(command: command, args: args))
        let pty: OC2Pty = try unwrap(await http.send(builder.request(.post, "/api/pty", body: body)))
        return pty.id
    }

    func ptyIDs() async throws -> [String] {
        let ptys: [OC2Pty] = try unwrap(await http.send(builder.request(.get, "/api/pty")))
        return ptys.map(\.id)
    }

    /// Every workspace's events on one connection; each frame names the session it belongs to.
    func eventStream() -> AsyncThrowingStream<SSEvent, Error> {
        do {
            return http.serverSentEvents(try builder.eventStreamRequest("/api/event"))
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }
}
