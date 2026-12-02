import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct OpenCodeClient: Sendable {
    let builder: RequestBuilder
    let http: HTTPClient

    public init(config: ServerConfig, http: HTTPClient? = nil) {
        self.builder = RequestBuilder(config: config)
        self.http = http ?? HTTPClient(policy: config.policy, logger: AgentLog.logger("opencode"))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONCoding.decoder.decode(T.self, from: data)
        } catch {
            throw AgentError.decoding("\(T.self): \(error)")
        }
    }

    func health() async throws -> OCHealth {
        try decode(await http.send(builder.request(.get, "/global/health")))
    }

    func listSessions() async throws -> [OCSession] {
        try decode(await http.send(builder.request(.get, "/session")))
    }

    /// `/session` answers only for the project the server was launched in unless
    /// a worktree is named, so account-wide history has to be walked project by
    /// project.
    /// Every session the server holds, newest first, up to `limit`. The route's own default is
    /// a hundred, which is a fortnight of ordinary use and half a month of heavy use, so a ledger
    /// that means to cover a window has to ask for its own ceiling.
    func listSessions(limit: Int) async throws -> [OCSession] {
        try decode(
            await http.send(
                builder.request(
                    .get, "/session", query: [URLQueryItem(name: "limit", value: "\(limit)")])))
    }

    func listSessions(directory: String) async throws -> [OCSession] {
        try decode(
            await http.send(builder.request(.get, "/session", query: directoryQuery(directory))))
    }

    func projects() async throws -> [OCProject] {
        try decode(await http.send(builder.request(.get, "/project")))
    }

    /// Which of this workspace's sessions have a turn open. Scoped to one directory exactly the
    /// way `/session` is — an unscoped ask answers for the server's own launch directory and is
    /// silent about every chat that lives anywhere else — and it lists only what is running, so an
    /// id that is absent from a map that answered is a session with nothing in flight.
    func sessionStatuses(directory: String?) async throws -> [String: OCSessionStatus] {
        try decode(
            await http.send(
                builder.request(.get, "/session/status", query: directoryQuery(directory))))
    }

    /// The working directory is a QUERY parameter on opencode's session
    /// routes — a `directory` body field is silently ignored and the session
    /// lands in the server's own cwd. The title, by contrast, is a BODY field
    /// on `POST /session`; when omitted the server auto-titles the session.
    func createSession(title: String?, directory: String?) async throws -> OCSession {
        let body = try JSONCoding.encoder.encode(OCSessionCreateRequest(title: title))
        return try decode(
            await http.send(
                builder.request(
                    .post, "/session", query: directoryQuery(directory), body: body)))
    }

    /// Question routes are directory-scoped like `/event`: the request id is
    /// only resolvable in the workspace the session runs in.
    func answerQuestion(requestID: String, directory: String?, answers: [[String]]) async throws {
        let body = try JSONEncoder().encode(["answers": answers])
        try await http.send(
            builder.request(
                .post, "/question/\(requestID)/reply",
                query: directoryQuery(directory), body: body))
    }

    func rejectQuestion(requestID: String, directory: String?) async throws {
        try await http.send(
            builder.request(
                .post, "/question/\(requestID)/reject",
                query: directoryQuery(directory), body: Data("{}".utf8)))
    }

    func pendingQuestions(directory: String?) async throws -> [OCQuestionRequestDTO] {
        try decode(
            await http.send(
                builder.request(.get, "/question", query: directoryQuery(directory))))
    }

    private func directoryQuery(_ directory: String?) -> [URLQueryItem] {
        directory.map { [URLQueryItem(name: "directory", value: $0)] } ?? []
    }

    func deleteSession(_ sessionID: String) async throws {
        try await http.send(builder.request(.delete, "/session/\(sessionID)"))
    }

    /// A single session by id. Used when the default project listing does not include it (e.g. a
    /// chat rooted at `$HOME` while the server was launched from a repo) so the event stream can
    /// still learn its workspace directory.
    func session(_ sessionID: String) async throws -> OCSession {
        try decode(await http.send(builder.request(.get, "/session/\(sessionID)")))
    }

    func messages(sessionID: String) async throws -> [OCMessageEnvelope] {
        try decode(
            await http.sendLarge(
                builder.request(.get, "/session/\(sessionID)/message"),
                timeout: ConnectionPolicy.transcriptTimeout))
    }

    func promptAsync(sessionID: String, request: OCPromptRequest) async throws {
        let body = try JSONCoding.encoder.encode(request)
        try await http.send(
            builder.request(.post, "/session/\(sessionID)/prompt_async", body: body))
    }

    /// The catalog is scoped like every other session route: a command file under the project's
    /// own `.opencode/command` exists only for a request that names that directory, so a catalog
    /// asked for without one is the server's launch directory rather than the chat's.
    func commands(directory: String?) async throws -> [OCCommand] {
        try decode(
            await http.send(
                builder.request(.get, "/command", query: directoryQuery(directory))))
    }

    /// Unlike `prompt_async`, opencode has no non-blocking command route: this returns only once
    /// the turn it starts has finished. A turn can run for many minutes, so the call carries its
    /// own long deadline rather than the transport's idle budget.
    func runCommand(sessionID: String, directory: String?, request: OCCommandRequest) async throws {
        let body = try JSONCoding.encoder.encode(request)
        try await http.send(
            builder.request(
                .post, "/session/\(sessionID)/command", query: directoryQuery(directory),
                body: body),
            timeout: ConnectionPolicy.blockingTurn)
    }

    func abort(sessionID: String) async throws {
        try await http.send(
            builder.request(.post, "/session/\(sessionID)/abort", body: Data("{}".utf8)))
    }

    /// Compacts a session: the server summarizes the conversation and carries the summary forward.
    /// The route returns no bytes until the whole compaction turn has ended — minutes on a long
    /// history — so it is dispatched rather than awaited by callers that must not sit behind it,
    /// and carries its own long deadline rather than the transport's idle one.
    func summarize(
        sessionID: String, directory: String?, providerID: String, modelID: String
    ) async throws {
        struct Body: Encodable {
            let providerID: String
            let modelID: String
        }
        let body = try JSONCoding.encoder.encode(Body(providerID: providerID, modelID: modelID))
        try await http.send(
            builder.request(
                .post, "/session/\(sessionID)/summarize", query: directoryQuery(directory),
                body: body),
            timeout: ConnectionPolicy.blockingTurn)
    }

    func respondPermission(sessionID: String, permissionID: String, response: String) async throws {
        let body = try JSONCoding.encoder.encode(["response": response])
        try await http.send(
            builder.request(.post, "/session/\(sessionID)/permissions/\(permissionID)", body: body))
    }

    func diff(sessionID: String) async throws -> [OCDiff] {
        try decode(await http.send(builder.request(.get, "/session/\(sessionID)/diff")))
    }

    func files(path: String) async throws -> [OCFileNode] {
        try decode(
            await http.send(
                builder.request(.get, "/file", query: [URLQueryItem(name: "path", value: path)])))
    }

    func fileContent(path: String) async throws -> OCFileContent {
        try decode(
            await http.send(
                builder.request(
                    .get, "/file/content", query: [URLQueryItem(name: "path", value: path)])))
    }

    func find(pattern: String) async throws -> [OCFindMatch] {
        try decode(
            await http.send(
                builder.request(
                    .get, "/find", query: [URLQueryItem(name: "pattern", value: pattern)])))
    }

    func providers() async throws -> OCProvidersResponse {
        try decode(await http.send(builder.request(.get, "/config/providers")))
    }

    /// Runs one command on the server's own machine, in a pty the server owns, and answers with
    /// the pty's id. The pty outlives the command — a process that exited is still listed — which
    /// is what lets a caller tell a command that ran from a server that is no longer there.
    func spawn(command: String, args: [String] = [], title: String) async throws -> String {
        let body = try JSONCoding.encoder.encode(
            OCPtyRequest(command: command, args: args, title: title))
        let envelope: OCPtyEnvelope<OCPty> = try decode(
            await http.send(builder.request(.post, "/api/pty", body: body)))
        return envelope.data.id
    }

    /// The ptys this process is holding. They belong to the process rather than to the machine, so
    /// an empty answer — or no answer at all — is what a server that has just restarted looks like.
    func ptyIDs() async throws -> [String] {
        let envelope: OCPtyEnvelope<[OCPty]> = try decode(
            await http.send(builder.request(.get, "/api/pty")))
        return envelope.data.map(\.id)
    }

    /// `/event` is directory-scoped: a session created in another workspace
    /// emits nothing on the unscoped stream, so subscribers must pass the
    /// session's directory.
    func eventStream(directory: String?) -> AsyncThrowingStream<SSEvent, Error> {
        do {
            return http.serverSentEvents(
                try builder.eventStreamRequest("/event", query: directoryQuery(directory)))
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }

    /// Every workspace's events on one connection. `/event` is scoped to a single directory, so a
    /// chat list that spans projects has to read this instead — the frames carry the workspace they
    /// came from beside the payload.
    func globalEventStream() -> AsyncThrowingStream<SSEvent, Error> {
        do {
            return http.serverSentEvents(try builder.eventStreamRequest("/global/event"))
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }
}
