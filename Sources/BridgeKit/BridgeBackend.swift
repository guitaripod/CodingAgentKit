import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct BridgeBackend: CodingAgentBackend {
    public var agentType: AgentType { .claudeCode }

    /// What the bridge this backend speaks to can do, as far as it has said.
    public var capabilities: BackendCapabilities {
        var value = Self.baseline
        value.compactionRunsAsTurn = true
        value.supportsServerQueue = queueSupport.isSupported
        value.supportsQueueEdit = queueSupport.isSupported
        value.supportsQueueEffortEdit = queueSupport.isSupported
        value.supportsSchedules = machineFacts.keepsSchedules
        value.supportsMachineAgents = machineFacts.hostsAgents
        value.listsAgentSessions = machineFacts.listsAgentSessions
        value.supportsPermissions = machineFacts.holdsPermissions
        value.supportsExperts = machineFacts.keepsExperts
        value.supportsTerminals = machineFacts.holdsTerminals
        value.transcriptCarriesSidecar = detailSupport.isSupported
        value.supportsPeers = peerSupport.isSupported
        value.supportsChatLinks = chatLinkSupport.isSupported
        value.supportsGuests = guestSupport.isSupported
        value.transcriptReadsDifferences = tailSupport.isSupported
        value.supportsLiveEffort = effortSupport.isSupported
        value.supportsUploads = uploadSupport.isSupported
        return value
    }

    private static let baseline = BackendCapabilities(
        supportsFileBrowsing: true,
        supportsDiffs: false,
        supportsPermissions: false,
        supportsMultipleSessions: true,
        supportsModelSelection: true,
        supportsAttachments: true,
        supportsReasoningEffort: true,
        supportsClearing: true,
        supportsForking: true,
        supportsAbort: true,
        supportsSessionUsage: true,
        supportsUsageAnalytics: true,
        supportsQuestions: true,
        answersQuestionsByMessage: true,
        supportsRenaming: true,
        supportsSavedChats: true,
        supportsSessionMarks: true,
        supportsSubagents: true,
        supportsCommands: true,
        supportsGoals: true,
        supportsCompaction: true,
        supportsCompactionInstructions: true,
        reportsMessageCompletion: false,
        reportsInterruptions: true,
        supportsTranscriptSearch: true,
        supportsBackgroundStop: true
    )

    private static let vision = ModelCapabilities(
        attachment: true, imageInput: true, pdfInput: true)

    /// The bridge serves no catalog of its own, so this table is the client's whole answer about
    /// a model's window. The current generation runs a million-token window (`claude-fable-5`,
    /// `claude-opus-4.6+`, `claude-sonnet-5`), and the aliases route to it; only the dated 4.x
    /// predecessors and haiku stay at two hundred thousand.
    public static let models: [ModelInfo] = [
        ModelInfo(
            id: "fable", name: "Fable", providerID: "anthropic", capabilities: vision,
            contextWindow: 1_000_000),
        ModelInfo(
            id: "opus", name: "Opus", providerID: "anthropic", capabilities: vision,
            contextWindow: 1_000_000),
        ModelInfo(
            id: "opus[1m]", name: "Opus 1M", providerID: "anthropic", capabilities: vision,
            contextWindow: 1_000_000),
        ModelInfo(
            id: "sonnet", name: "Sonnet", providerID: "anthropic", capabilities: vision,
            contextWindow: 1_000_000),
        ModelInfo(
            id: "haiku", name: "Haiku", providerID: "anthropic", capabilities: vision,
            contextWindow: 200_000),
    ]

    /// The levels Claude Code takes for a model its catalog cannot describe. `ultracode` is a
    /// mode more than a level: the bridge maps it to xhigh effort plus standing multi-agent
    /// workflow orchestration for the session. A hosted agent's models carry their own levels.
    public var reasoningEffortOptions: [String] {
        ["low", "medium", "high", "xhigh", "max", "ultracode"]
    }

    let builder: RequestBuilder
    let http: HTTPClient
    let queueSupport: BridgeQueueSupport
    /// Whether this bridge's session read carries the goal and the cut-off turn (`detail`).
    let detailSupport: BridgeQueueSupport
    let peerSupport: BridgeQueueSupport
    /// Whether this bridge takes a chat that is already there in a roster (`peers` 2).
    let chatLinkSupport: BridgeQueueSupport
    /// Whether a message to this bridge may be spoken to another model (`peers` 3).
    let guestSupport: BridgeQueueSupport
    /// Whether this bridge answers part of a session read (`tail`): the end of it, and what
    /// changed since the copy a client holds.
    let tailSupport: BridgeQueueSupport
    /// Whether this bridge takes a level without a message (`POST /sessions/:id/effort`).
    let effortSupport: BridgeQueueSupport
    /// Whether this bridge takes a large file ahead of its message (`/uploads`).
    let uploadSupport: BridgeQueueSupport
    let machineFacts: BridgeMachineFacts
    private let stream: BridgeStream
    private let transcripts: BridgeTranscripts
    private let waitSupport = BridgeWaitSupport()

    public init(config: ServerConfig) {
        self.init(
            config: config, http: HTTPClient(policy: config.policy, logger: AgentLog.logger("tailscode-server")))
    }

    init(config: ServerConfig, http: HTTPClient) {
        let agentType = AgentType.claudeCode
        let builder = RequestBuilder(config: config)
        self.builder = builder
        self.http = http
        self.stream = BridgeStreamRegistry.stream(config: config, builder: builder, http: http)
        self.stream.agentType = agentType
        self.transcripts = BridgeTranscriptRegistry.transcripts(config: config, agentType: agentType)
        self.queueSupport = BridgeQueueRegistry.support(config: config, agentType: agentType)
        self.detailSupport = BridgeQueueRegistry.support(
            config: config, agentType: agentType, fact: "detail")
        self.peerSupport = BridgeQueueRegistry.support(config: config, agentType: agentType, fact: "peers")
        self.chatLinkSupport = BridgeQueueRegistry.support(
            config: config, agentType: agentType, fact: "chat-links")
        self.guestSupport = BridgeQueueRegistry.support(config: config, agentType: agentType, fact: "guests")
        self.tailSupport = BridgeQueueRegistry.support(config: config, agentType: agentType, fact: "tail")
        self.effortSupport = BridgeQueueRegistry.support(
            config: config, agentType: agentType, fact: "effort")
        self.uploadSupport = BridgeQueueRegistry.support(config: config, agentType: agentType, fact: "uploads")
        self.machineFacts = BridgeMachineRegistry.facts(config: config, agentType: agentType)
    }

    /// `/status` doubles as the liveness check: it costs the same round trip as `/health` and
    /// carries the bridge's version, which is what a client shows and compares against a release.
    public func health() async throws -> ServerHealth {
        guard let data = try? await http.send(builder.request(.get, "/status")),
            let status = try? BridgeCoding.decoder.decode(BRStatus.self, from: data)
        else {
            _ = try await http.send(builder.request(.get, "/health"))
            machineFacts.recordSilence()
            return ServerHealth(healthy: true, version: nil)
        }
        queueSupport.record((status.queue ?? 0) >= 1)
        detailSupport.record((status.detail ?? 0) >= 1)
        peerSupport.record((status.peers ?? 0) >= 1)
        chatLinkSupport.record((status.peers ?? 0) >= 2)
        guestSupport.record((status.peers ?? 0) >= 3)
        tailSupport.record((status.tail ?? 0) >= 1)
        effortSupport.record((status.effort ?? 0) >= 1)
        uploadSupport.record((status.uploads ?? 0) >= 1)
        machineFacts.record(
            schedules: (status.schedules ?? 0) >= 1, agents: (status.agents ?? 0) >= 1,
            experts: (status.experts ?? 0) >= 1, terminals: (status.terminals ?? 0) >= 1,
            agentSessions: (status.agentSessions ?? 0) >= 1,
            permissions: (status.permissions ?? 0) >= 1, claude: status.claudeInstalled ?? true)
        return ServerHealth(
            healthy: true, version: status.version, access: status.access,
            hasClaudeCode: status.claudeInstalled ?? true, phones: status.phones)
    }

    /// Read conditionally, like a transcript: a bridge whose list has not moved since this process
    /// last read it answers 304, and the rows read then are handed back as they were.
    public func listSessions() async throws -> [AgentSession] {
        let held = transcripts.heldList
        switch try await http.sendConditional(
            builder.request(.get, "/sessions"), ifNoneMatch: held?.etag)
        {
        case .notModified:
            if let held { return held.sessions }
            transcripts.holdList(etag: nil, sessions: [])
            return try await listSessions()
        case .modified(let data, let etag), .difference(let data, let etag):
            let sessions = try BridgeCoding.decoder.decode([BRLenient<BRSummary>].self, from: data)
                .compactMap(\.value).map { $0.session(agentType: agentType) }
            transcripts.holdList(etag: etag, sessions: sessions)
            return sessions
        }
    }

    public func createSession(title: String?, directory: String?) async throws -> AgentSession {
        let body = try BridgeCoding.encoder.encode(
            BRCreate(title: title, directory: directory, model: nil, effort: nil))
        let data = try await http.send(builder.request(.post, "/sessions", body: body))
        return try BridgeCoding.decoder.decode(BRSession.self, from: data).session(agentType: agentType)
    }

    public func deleteSession(_ sessionID: String) async throws {
        _ = try await http.send(builder.request(.delete, "/sessions/\(sessionID)"))
    }

    public func abort(sessionID: String) async throws {
        try await stopTurn(sessionID, builder.request(.post, "/sessions/\(sessionID)/abort"))
    }

    /// Asks for a stop until the bridge has heard it. A bridge with nothing to stop answers 409,
    /// which is what the press wanted when the turn has just ended or an earlier attempt already
    /// ended it, and a refusal only when the session's turn is running somewhere the bridge cannot
    /// reach.
    func stopTurn(_ sessionID: String, _ request: URLRequest) async throws {
        do {
            _ = try await http.sendUrgently(request)
        } catch let error as AgentError {
            guard case .http(status: 409, _) = error,
                let reading = try? await revision(for: sessionID), reading.running == false
            else { throw error }
        }
    }

    /// The bridge refuses with a sentence in the body when there is nothing it can end, and a
    /// bridge too old for the route answers 404; both reach the person as words, not numbers.
    public func stopBackgroundWork(sessionID: String) async throws {
        do {
            _ = try await http.send(
                builder.request(.post, "/sessions/\(sessionID)/background/stop"))
        } catch AgentError.http(let status, let body) where status == 409 || status == 404 {
            if status == 404 {
                throw AgentError.server("This server is too old to stop background work; update it.")
            }
            throw AgentError.server(Self.refusal(in: body) ?? "The server would not stop it.")
        }
    }

    private static func refusal(in body: String) -> String? {
        guard let data = body.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? String, !error.isEmpty
        else { return nil }
        return error
    }

    public func subagents(for sessionID: String) async throws -> [SubagentSummary] {
        let data = try await http.send(builder.request(.get, "/sessions/\(sessionID)/agents"))
        return try BridgeCoding.decoder.decode([BRSubagent].self, from: data).map(\.summary)
    }

    public func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage] {
        let data = try await http.send(
            builder.request(.get, "/sessions/\(sessionID)/agents/\(agentID)"))
        return try BridgeCoding.decoder.decode(BRSubagentTranscript.self, from: data)
            .messages.map { $0.chat(agentType: agentType) }
    }

    public func renameSession(_ sessionID: String, title: String) async throws {
        let body = try BridgeCoding.encoder.encode(BRPatch(title: title, saved: nil))
        _ = try await http.send(builder.request(.patch, "/sessions/\(sessionID)", body: body))
    }

    /// A bridge too old for the field answers 400 to a patch that names no title, which the
    /// caller reads as a server that cannot keep bookmarks rather than as a failure to save.
    public func setSessionSaved(_ sessionID: String, saved: Bool) async throws {
        let body = try BridgeCoding.encoder.encode(BRPatch(title: nil, saved: saved))
        _ = try await http.send(builder.request(.patch, "/sessions/\(sessionID)", body: body))
    }

    /// One patch for however many marks the press touched. A bridge older than marks answers 400
    /// to a patch that names none of the fields it knows, which the caller reads as a server that
    /// keeps no marks rather than as a failure.
    public func setSessionMarks(_ sessionID: String, _ change: SessionMarkChange) async throws {
        let body = try BridgeCoding.encoder.encode(
            BRPatch(
                title: nil, saved: change.saved, pinned: change.pinned, archived: change.archived,
                read: change.read?.rawValue, at: change.at, updatedAt: change.updatedAt))
        _ = try await http.send(builder.request(.patch, "/sessions/\(sessionID)", body: body))
    }

    public func forkSession(_ sessionID: String) async throws -> AgentSession {
        let data = try await http.send(builder.request(.post, "/sessions/\(sessionID)/fork"))
        return try BridgeCoding.decoder.decode(BRSession.self, from: data).session(agentType: agentType)
    }

    public func clearConversation(_ sessionID: String) async throws {
        _ = try await http.send(builder.request(.post, "/sessions/\(sessionID)/clear"))
    }

    /// Winds a conversation with a hosted agent that can back to one of the person's messages.
    /// The bridge answers `409` while a turn holds the conversation and says in words why any
    /// other revert was refused; one too old for the route never says a conversation can be
    /// wound back (``TranscriptSnapshot/canRevert``), so nothing offers it there.
    public func revert(sessionID: String, to messageID: String) async throws -> SessionRevert {
        let body = try BridgeCoding.encoder.encode(["messageID": messageID])
        let data = try await http.send(
            builder.request(.post, "/sessions/\(sessionID)/revert", body: body))
        return try BridgeCoding.decoder.decode(BRRevert.self, from: data).revert
    }

    public func restoreRevert(sessionID: String) async throws {
        _ = try await http.send(builder.request(.delete, "/sessions/\(sessionID)/revert"))
    }

    public func messages(for sessionID: String) async throws -> [ChatMessage] {
        try await transcript(for: sessionID).messages
    }

    /// The conversation and, from a bridge that reports it, whether a turn is open in it. The
    /// bridge never stamps a message complete, so its transcript alone cannot say when a turn
    /// ended — this word is the only thing that can settle a `running` the stream left behind, or
    /// raise one for a turn another device started. An older bridge says nothing and leaves it
    /// nil; a bridge that reports both the turn and the wider "something is moving" reading is
    /// read on the turn, since agents still working after the conversation settled keep a list
    /// row live but are not a turn a client should show as running.
    ///
    /// Read conditionally: the copy this process last read goes out as its validator, and a bridge
    /// that has nothing newer answers 304 in place of the whole conversation, which is handed back
    /// exactly as it was read. A bridge too old to validate simply answers in full every time. A
    /// copy read before this process learned that the bridge carries the sidecar has none, and is
    /// read again whole rather than handed back without its goal.
    ///
    /// A bridge from 1.81.0 that still remembers the answer the held copy came from sends only what
    /// changed since, and the copy is brought up to date here. A difference that does not fit what
    /// is held is thrown away and the conversation is read whole.
    public func transcript(for sessionID: String) async throws -> TranscriptSnapshot {
        let held = transcripts.held(sessionID)
        async let learned: Void = learnQueueSupport()
        let reply = try await http.sendConditional(
            builder.request(.get, "/sessions/\(sessionID)"), ifNoneMatch: held?.etag,
            accepting: BRTranscriptDelta.manipulation)
        await learned
        switch reply {
        case .notModified:
            if let held, held.snapshot.sidecar != nil || !detailSupport.isSupported {
                return held.snapshot
            }
            transcripts.forget(sessionID)
            return try await transcript(for: sessionID)
        case .difference(let data, let etag):
            guard let held, let session = try? BridgeCoding.decoder.decode(BRSession.self, from: data),
                let delta = session.delta,
                let messages = delta.applied(
                    to: held.snapshot.messages, adding: messages(in: session), agentType: agentType)
            else {
                transcripts.forget(sessionID)
                return try await transcript(for: sessionID)
            }
            let snapshot = snapshot(of: session, asked: sessionID, messages: messages)
            transcripts.hold(sessionID, etag: etag, snapshot: snapshot, bytes: delta.bytes ?? held.bytes)
            return snapshot
        case .modified(let data, let etag):
            let session = try BridgeCoding.decoder.decode(BRSession.self, from: data)
            let snapshot = snapshot(of: session, asked: sessionID, messages: messages(in: session))
            transcripts.hold(sessionID, etag: etag, snapshot: snapshot, bytes: data.count)
            return snapshot
        }
    }

    /// The end of a conversation this process holds no copy of, so a chat opened for the first time
    /// is on screen before the whole of it has been read. One already held needs none: the read of
    /// the whole costs only what changed. A bridge that cannot answer an end would send everything
    /// twice, so it is not asked.
    public func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot? {
        guard transcripts.held(sessionID) == nil else { return nil }
        await learnQueueSupport()
        guard tailSupport.isSupported else { return nil }
        let data = try await http.send(
            builder.request(
                .get, "/sessions/\(sessionID)",
                query: [URLQueryItem(name: "last", value: String(limit))]))
        let session = try BridgeCoding.decoder.decode(BRSession.self, from: data)
        var tail = snapshot(of: session, asked: sessionID, messages: messages(in: session))
        tail.sidecar = nil
        return tail
    }

    private func messages(in session: BRSession) -> [ChatMessage] {
        session.messages.compactMap(\.value).map { $0.chat(agentType: agentType) }
    }

    private func snapshot(
        of session: BRSession, asked sessionID: String, messages: [ChatMessage]
    ) -> TranscriptSnapshot {
        TranscriptSnapshot(
            messages: messages,
            status: (session.turnOpen ?? session.active).map { $0 ? .running : .idle },
            backgroundWork: BackgroundWork.reported(
                tasks: session.backgroundTasks, task: session.backgroundTask,
                since: session.backgroundSince, stalled: session.backgroundStalled),
            retry: session.retry?.retry,
            revert: session.revert?.value?.revert,
            canRevert: session.canRevert,
            queue: session.queue.map {
                QueueSnapshot(items: BRQueueItem.items($0), paused: session.queuePaused ?? false)
            },
            sidecar: detailSupport.isSupported
                ? TranscriptSidecar(
                    goal: session.goal?.goal, interruption: session.interruption?.interruption)
                : nil,
            chapters: session.chapters?.compactMap(\.value),
            chaptersRevision: session.chaptersRevision ?? 0,
            permissions: machineFacts.holdsPermissions
                ? (session.permissions ?? []).compactMap(\.value).map { $0.request(sessionID: sessionID) }
                : nil)
    }

    /// Where the bridge's record of the session stands, in one small answer: when it last moved,
    /// and whether a turn is open. Served by the bridge from what its observer computed within the
    /// last second, so a conversation may ask on a clock. A bridge too old for the route answers
    /// 404, which is *cannot say* rather than *nothing changed*.
    public func revision(for sessionID: String) async throws -> SessionRevision? {
        let data: Data
        do {
            data = try await http.send(builder.request(.get, "/sessions/\(sessionID)/revision"))
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
        let revision = try BridgeCoding.decoder.decode(BRRevision.self, from: data)
        return SessionRevision(
            updatedAt: revision.updatedAt, running: revision.turnOpen ?? revision.active,
            backgroundWork: BackgroundWork.reported(
                tasks: revision.backgroundTasks, task: revision.backgroundTask,
                since: revision.backgroundSince, stalled: revision.backgroundStalled))
    }

    /// Bridges predating the command catalog answer 404, which decodes to an empty list rather
    /// than an error — the app then shows only its own actions.
    public func availableCommands(directory: String?) async throws -> [AgentCommand] {
        let query = directory.map { [URLQueryItem(name: "directory", value: $0)] } ?? []
        return await commands(try? builder.request(.get, "/commands", query: query))
    }

    /// A hosted agent's conversation takes the agent's own commands (`GET /agents/:id/commands`,
    /// tailscode-server 1.46.0), never Claude Code's. A bridge older than the route answers 404,
    /// which reads as none.
    public func availableCommands(directory: String?, agentID: String?) async throws -> [AgentCommand] {
        guard let agentID, !agentID.isEmpty else { return try await availableCommands(directory: directory) }
        return await commands(try? builder.request(.get, "/agents/\(agentID)/commands"))
    }

    private func commands(_ request: URLRequest?) async -> [AgentCommand] {
        guard let request, let data = try? await http.send(request),
            let commands = try? BridgeCoding.decoder.decode([BRLenient<AgentCommand>].self, from: data)
        else { return [] }
        return commands.compactMap(\.value)
    }

    /// Answers leave a hosted agent asked for (tailscode-server 1.46.0). An ask the bridge no longer
    /// holds was answered from another device or ended with its turn, and is answered either way.
    public func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws {
        let body = try BridgeCoding.encoder.encode(BRPermissionAnswer(decision: decision.rawValue))
        do {
            _ = try await http.send(
                builder.request(
                    .post, "/sessions/\(permission.sessionID)/permissions/\(permission.id)", body: body))
        } catch AgentError.http(let status, let reply) where status == 404 && reply.contains("asking") {
            return
        }
    }

    /// The bridge reads the CLI's own transcripts, which are already on disk and already the truth
    /// about what happened, so search runs where the words are rather than over anything this
    /// client had to fetch first. A bridge too old to have the route answers 404 and is reported as
    /// a server that cannot search — never as one that found nothing.
    public func searchTranscripts(_ query: String, limit: Int) async throws
        -> TranscriptSearchResult
    {
        let data = try await http.send(
            builder.request(
                .get, "/search",
                query: [
                    URLQueryItem(name: "q", value: query),
                    URLQueryItem(name: "limit", value: String(limit)),
                ]))
        let response = try BridgeCoding.decoder.decode(BRSearch.self, from: data)
        return TranscriptSearchResult(
            hits: response.hits.map {
                TranscriptSearchHit(
                    sessionID: $0.sessionID, title: $0.title, directory: $0.directory,
                    updatedAt: $0.updatedAt,
                    matches: $0.matches.map {
                        TranscriptMatch(
                            kind: $0.kind, role: $0.role == "assistant" ? .assistant : .user,
                            text: $0.text, at: $0.at)
                    },
                    total: $0.total)
            },
            scanned: response.scanned, truncated: response.truncated)
    }

    /// Read through the same validated read as the transcript, so a conversation already held is
    /// answered with a 304 rather than downloaded again whole for one field of it.
    public func goal(for sessionID: String) async throws -> SessionGoal? {
        await learnQueueSupport()
        if detailSupport.isSupported, let sidecar = try await transcript(for: sessionID).sidecar {
            return sidecar.goal
        }
        let data = try await http.send(builder.request(.get, "/sessions/\(sessionID)"))
        return try BridgeCoding.decoder.decode(BRSession.self, from: data).goal?.goal
    }

    /// A bridge too old for the route answers 404, which reaches here as an error rather than as
    /// `nil` — and that is the point: it means *this server cannot say*, not that nothing was
    /// interrupted, so the caller leaves the question unanswered instead of drawing a conclusion.
    public func interruption(for sessionID: String) async throws -> TurnInterruption? {
        let data = try await http.send(
            builder.request(.get, "/sessions/\(sessionID)/interruption"))
        return try BridgeCoding.decoder.decode(BRInterruptionEnvelope.self, from: data)
            .interruption?.interruption
    }

    /// The route the bridge has served since the record existed. Posting anywhere else answers 404
    /// on every bridge ever shipped, and a 404 is read here as a server too old for the route — so
    /// a wrong path turns every press into the re-send fallback and the conflict the server meant
    /// to report is never seen by anyone.
    public func resumeInterruption(sessionID: String) async throws {
        _ = try await http.send(builder.request(.post, "/sessions/\(sessionID)/resume"))
    }

    public func dismissInterruption(sessionID: String) async throws {
        _ = try await http.send(
            builder.request(.post, "/sessions/\(sessionID)/interruption/dismiss"))
    }

    public func send(_ prompt: SendPrompt, to sessionID: String) async throws {
        _ = try await posting(prompt.attachments, to: "/sessions/\(sessionID)/message") { attachments in
            BRSend(
                text: prompt.text, model: prompt.model.map(wireModel), effort: prompt.reasoningEffort,
                mode: prompt.agent, attachments: attachments,
                replyStyle: prompt.replyStyle ?? ReplyStyleSource.style(for: sessionID),
                peers: (prompt.peers?.isEmpty ?? true) ? nil : prompt.peers)
        }
    }

    /// How a model is named on the wire: Claude's by its own id, and a hosted agent's (opencode,
    /// Oh My Pi, Hermes) as `<agent id>/<model id>`, which is how the bridge knows which agent a
    /// turn is for.
    func wireModel(_ selection: ModelSelection) -> String {
        Self.wireModel(selection, isAgent: machineFacts.isAgent(selection.providerID))
    }

    static func wireModel(_ selection: ModelSelection, isAgent: Bool) -> String {
        isAgent ? "\(selection.providerID)/\(selection.modelID)" : selection.modelID
    }

    /// Claude asks through the `AskUserQuestion` tool, which blocks on its own
    /// tool result rather than on a bridge request, so the pending ask lives in
    /// the transcript: the newest one still without a result is the one waiting
    /// on the user. Only the newest — an older unanswered ask has been overtaken
    /// by the conversation and must not bury the current one.
    public func pendingQuestions(
        in messages: [ChatMessage], sessionID: String
    ) -> [QuestionRequest] {
        QuestionRequest.awaitingAnswer(in: messages, sessionID: sessionID)
    }

    /// The bridge runs Claude headlessly, one process per turn, so there is no
    /// channel back into the pending tool call — the answer is delivered as the
    /// next user message, which is exactly how a person would answer anyway.
    public func answerQuestion(_ request: QuestionRequest, answers: [[String]]) async throws {
        let text = request.answerMessage(answers)
        guard !text.isEmpty else { return }
        try await send(SendPrompt(text: text), to: request.sessionID)
    }

    /// Dismissal is local: nothing is sent, so the agent is left exactly as it
    /// was and the user can still answer later from the transcript.
    public func rejectQuestion(_ request: QuestionRequest) async throws {}

    /// One multiplexed `/stream` socket per server when the bridge speaks proto 2 — every open
    /// conversation and list shares it, and a reconnect replays rather than refetches. An older
    /// bridge gets the per-session `/events` route it has always had.
    public func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error> {
        let shared = stream
        return AsyncThrowingStream { continuation in
            let task = Task {
                if await shared.supportsStream() {
                    do {
                        for try await event in await shared.sessionEvents(sessionID) {
                            continuation.yield(event)
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                    return
                }
                await Self.legacyEvents(
                    for: sessionID, builder: self.builder, http: self.http,
                    agentType: self.agentType, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func legacyEvents(
        for sessionID: String, builder: RequestBuilder, http: HTTPClient,
        agentType flavor: AgentType,
        continuation: AsyncThrowingStream<BackendEvent, Error>.Continuation
    ) async {
        let stream: AsyncThrowingStream<SSEvent, Error>
        do {
            stream = http.serverSentEvents(
                try builder.eventStreamRequest("/sessions/\(sessionID)/events"))
        } catch {
            continuation.finish(throwing: error)
            return
        }
        var decoder = BridgeEventDecoder(agentType: flavor)
        do {
            // Every frame off this socket, whatever it decodes to, is the socket proving itself —
            // an old bridge sends no hello, and an idle conversation would otherwise never say it
            // is connected.
            for try await sse in stream {
                continuation.yield(.attached)
                for event in decoder.events(sse, sessionID: sessionID) { continuation.yield(event) }
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    /// Claude's shortlist and, where the machine hosts other agents, what each of them lists.
    /// What a machine hosts is asked of it before the first answer, and a machine that cannot
    /// be asked throws instead of answering with the shortlist alone: a list that lost an agent's
    /// models because the machine was asleep would be remembered as what the machine runs.
    public func availableModels() async throws -> [ModelInfo] {
        if !machineFacts.isKnown { _ = try await health() }
        guard machineFacts.hostsAgents else { return Self.models }
        return (machineFacts.hasClaude ? Self.models : []) + (try await agentModels())
    }

    public func defaultModel() async throws -> ModelSelection? {
        if !machineFacts.hasClaude {
            return (try? await availableModels())?.first?.selection
        }
        return Self.models.first.map { ModelSelection(providerID: $0.providerID, modelID: $0.id) }
    }

    /// Newer bridges expose a two-field usage route; older ones require
    /// decoding the whole session transcript for the same numbers.
    public func sessionUsage(_ sessionID: String) async throws -> AgentUsage? {
        if let data = try? await http.send(
            builder.request(.get, "/sessions/\(sessionID)/usage")),
            let summary = try? BridgeCoding.decoder.decode(BRUsageSummary.self, from: data)
        {
            guard summary.costUSD != nil || summary.tokens != nil else { return nil }
            return AgentUsage(costUSD: summary.costUSD, tokens: summary.tokens)
        }
        let data = try await http.send(builder.request(.get, "/sessions/\(sessionID)"))
        let session = try BridgeCoding.decoder.decode(BRSession.self, from: data)
        guard session.lastCostUSD != nil || session.lastTokens != nil else { return nil }
        return AgentUsage(costUSD: session.lastCostUSD, tokens: session.lastTokens)
    }

    /// What the whole conversation cost, read by the bridge out of the CLI's own transcript. A
    /// bridge too old to have the route simply has nothing to say, and the client falls back to
    /// the last turn.
    public func sessionSpend(_ sessionID: String) async throws -> SessionSpendReport? {
        guard let data = try? await http.send(
            builder.request(.get, "/sessions/\(sessionID)/spend"))
        else { return nil }
        return try? BridgeCoding.decoder.decode(SessionSpendReport.self, from: data)
    }

    /// The machine's whole ledger, aggregated by the bridge from every transcript it holds. Only
    /// a 404 reads as nil — a bridge too old for the route, which has nothing to say and is
    /// never zero. A transport failure throws, because an unreachable server must not be
    /// mistaken for an old one, and so does a body this Kit cannot read: a bridge answering
    /// 200 in a schema of its own was being reported as a machine too old to have the route,
    /// which sent the person looking for an update that did not exist.
    public func usageAnalytics(days: Int) async throws -> UsageAnalyticsReport? {
        let data: Data
        do {
            data = try await http.send(
                builder.request(
                    .get, "/analytics", query: [URLQueryItem(name: "days", value: "\(days)")]))
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
        do {
            return try BridgeCoding.decoder.decode(UsageAnalyticsReport.self, from: data)
        } catch {
            throw AgentError.decoding("analytics: \(error)")
        }
    }

    public func usageQuota() async throws -> UsageQuota? {
        let data = try await http.send(builder.request(.get, "/usage"))
        let snapshot = try BridgeCoding.decoder.decode(BRUsage.self, from: data)
        guard !snapshot.gauges.isEmpty || snapshot.error != nil else { return nil }
        return UsageQuota(
            providerName: snapshot.providerName,
            subtitle: snapshot.subtitle,
            source: snapshot.source,
            live: snapshot.live,
            gauges: snapshot.gauges.map {
                UsageQuota.Gauge(
                    key: $0.key, label: $0.label, fraction: $0.fraction,
                    resetsAt: $0.resetsAt, trustedReset: $0.trustedReset,
                    usedUSD: $0.usedUSD, limitUSD: $0.limitUSD, currency: $0.currency,
                    startsAt: $0.startsAt,
                    refused: $0.refused, spentUSD: $0.spentUSD, spentSince: $0.spentSince)
            },
            details: snapshot.details.map { UsageQuota.Detail(key: $0.key, value: $0.value) },
            error: snapshot.error,
            errorCode: snapshot.errorCode,
            accountID: snapshot.accountID,
            schema: snapshot.schema, spentBy: snapshot.spentBy, spend: snapshot.spend)
    }

    /// Every other provider this machine holds an account for, one bridge route each. Older
    /// bridges don't serve these routes; any failure or non-live snapshot reads as absence.
    public func additionalUsageQuotas() async throws -> [UsageQuota] {
        var quotas: [UsageQuota] = []
        for route in ["/usage/grok", "/usage/opencode", "/usage/openrouter", "/usage/deepseek", "/usage/ollama-cloud"] {
            guard let data = try? await http.send(builder.request(.get, route)),
                let snapshot = try? BridgeCoding.decoder.decode(BRUsage.self, from: data),
                !snapshot.gauges.isEmpty || snapshot.error != nil
            else { continue }
            quotas.append(
                UsageQuota(
                    providerName: snapshot.providerName,
                    subtitle: snapshot.subtitle,
                    source: snapshot.source,
                    live: snapshot.live,
                    gauges: snapshot.gauges.map {
                        UsageQuota.Gauge(
                            key: $0.key, label: $0.label, fraction: $0.fraction,
                            resetsAt: $0.resetsAt, trustedReset: $0.trustedReset,
                            usedUSD: $0.usedUSD, limitUSD: $0.limitUSD, currency: $0.currency,
                            startsAt: $0.startsAt,
                            refused: $0.refused, spentUSD: $0.spentUSD, spentSince: $0.spentSince)
                    },
                    details: snapshot.details.map { UsageQuota.Detail(key: $0.key, value: $0.value) },
                    error: snapshot.error,
                    errorCode: snapshot.errorCode,
                    accountID: snapshot.accountID,
                    schema: snapshot.schema, spentBy: snapshot.spentBy, spend: snapshot.spend))
        }
        return quotas
    }
}

private struct BRSearch: Decodable {
    struct Match: Decodable {
        let role: String
        let kind: String
        let text: String
        let at: Date?
    }

    struct Hit: Decodable {
        let sessionID: String
        let title: String
        let directory: String?
        let updatedAt: Date
        let matches: [Match]
        let total: Int
    }

    let hits: [Hit]
    let scanned: Int
    let truncated: Bool
}

struct BRUsage: Decodable {
    struct Gauge: Decodable {
        let key: String
        let label: String
        let fraction: Double
        let startsAt: Date?
        let resetsAt: Date?
        let trustedReset: Bool
        let usedUSD: Double?
        let limitUSD: Double?
        let currency: String?
        let refused: Bool?
        let spentUSD: Double?
        let spentSince: Date?
    }
    struct Detail: Decodable {
        let key: String
        let value: String
    }
    let providerName: String
    let subtitle: String
    let source: String
    let live: Bool
    let gauges: [Gauge]
    let details: [Detail]
    let error: String?
    let errorCode: String?
    let accountID: String?
    let schema: Int?
    let spentBy: String?
    let spend: [UsageQuota.Spend]?
}

enum BridgeCoding {
    /// A date the way the bridge writes one into a loose JSON object rather than a typed row.
    /// A formatter per call, because the events that carry one are rare and the formatter is
    /// not something two threads may share.
    static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

/// Session metadata fields (`model`, `effort`, timestamps) are optional with fallbacks so a
/// single version-skewed field from an older or newer bridge can't fail the whole session list.
struct BRSummary: Decodable {
    let id: String
    let title: String
    let directory: String?
    let model: String?
    let effort: String?
    let createdAt: Date?
    let updatedAt: Date?
    let active: Bool?
    /// The conversation's own turn is open, narrower than `active`.
    let turnOpen: Bool?
    let agents: Int?
    let agentTask: String?
    let saved: Bool?
    let pinned: Bool?
    let pinnedAt: Date?
    let archived: Bool?
    let readAt: Date?
    let backgroundTasks: Int?
    let backgroundTask: String?
    let backgroundSince: Date?
    let backgroundStalled: Bool?
    let agent: String?
    let agentName: String?
    let scheduled: Bool?
    let lastWords: String?
    let expert: String?
    let imported: Bool?
    /// Each on its own, so one this client cannot read is left out rather than the row.
    let pullRequests: [BRLenient<PullRequest>]?
    let askedBy: BRLenient<PeerAskedBy>?
    /// The latest turn ran at ultracode, from a bridge that says so (1.83.0).
    let ultracode: Bool?
    /// The question a terminal chat has stopped at, from a bridge that says so (1.87.0).
    let asks: BRLenient<AskedQuestion>?
    /// How long the agent has worked in it, from a bridge that counts (1.92.0).
    let workedSeconds: Double?
    let turnStartedAt: Date?
    /// The project a chat with no folder worked in, from a bridge that works it out (1.101.0).
    let workedIn: BRLenient<WorkedPlace>?
    let projectIcon: String?
    /// Work ended to free memory that goes on later, from a bridge that sets it aside (1.104.0).
    let pending: BRLenient<PendingWork>?

    func session(agentType: AgentType) -> AgentSession {
        let named = BridgeModelName.split(model)
        return AgentSession(
            id: id, agentType: agentType, title: title, directory: directory,
            createdAt: createdAt ?? updatedAt ?? .distantPast,
            updatedAt: updatedAt ?? createdAt ?? .distantPast, isActive: active,
            model: named.modelID, modelProviderID: named.providerID,
            reasoningEffort: (effort?.isEmpty ?? true) ? nil : effort,
            activeAgents: agents, agentTask: agentTask, saved: saved,
            backgroundWork: BackgroundWork.reported(
                tasks: backgroundTasks, task: backgroundTask, since: backgroundSince,
                stalled: backgroundStalled),
            pinned: pinned, pinnedAt: pinnedAt, archived: archived, readAt: readAt,
            agentID: agent, agentName: agentName, isScheduled: scheduled,
            lastWords: (lastWords?.isEmpty ?? true) ? nil : lastWords, turnOpen: turnOpen,
            expertID: (expert?.isEmpty ?? true) ? nil : expert, isImported: imported,
            pullRequests: pullRequests.map { $0.compactMap(\.value) }.flatMap { $0.isEmpty ? nil : $0 },
            askedBy: askedBy?.value, ranUltracode: ultracode, asks: asks?.value,
            workedIn: workedIn?.value, projectIcon: projectIcon,
            workedSeconds: workedSeconds, turnStartedAt: turnStartedAt, pending: pending?.value)
    }
}

/// How a bridge names the model a session or an answer ran on: "opus" for Claude's own, and
/// `<agent id>/<model id>` for a hosted agent's, whose model id may carry slashes of its own.
package enum BridgeModelName {
    package static func split(_ model: String?) -> (providerID: String?, modelID: String?) {
        guard let model, !model.isEmpty else { return (nil, nil) }
        guard let slash = model.firstIndex(of: "/"), slash != model.startIndex else { return (nil, model) }
        return (String(model[..<slash]), String(model[model.index(after: slash)...]))
    }
}

/// Decodes to `nil` instead of throwing when a single array element is malformed, so one
/// undecodable session summary is skipped rather than failing the entire `/sessions` decode.
struct BRLenient<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: Decoder) throws {
        value = try? Wrapped(from: decoder)
    }
}
struct BRSession: Decodable {
    let id: String
    let title: String
    let directory: String?
    let model: String?
    let effort: String?
    let createdAt: Date?
    let updatedAt: Date?
    let claudeSessionID: String?
    /// Each message on its own: one this client cannot read is left out rather than failing every
    /// read of the conversation it belongs to.
    let messages: [BRLenient<BRMessage>]
    /// How ``messages`` joins the copy already held, when the bridge sent only what changed.
    let delta: BRTranscriptDelta?
    let lastCostUSD: Double?
    let lastTokens: Int?
    let goal: BRGoal?
    let interruption: BRInterruption?
    /// The wait between attempts the open turn is in, from a bridge that reports one.
    let retry: BRRetry?
    /// The shared queue, absent on a bridge that holds none.
    let queue: [BRLenient<BRQueueItem>]?
    let queuePaused: Bool?
    /// Something is moving in this conversation — its own turn, or agents still working for it.
    let active: Bool?
    /// The conversation's own turn is open. Narrower than `active`, and the reading a client
    /// shows as running.
    let turnOpen: Bool?
    /// Work the conversation's process is carrying with no turn open, and what it is when one.
    let backgroundTasks: Int?
    let backgroundTask: String?
    let backgroundSince: Date?
    let backgroundStalled: Bool?
    let agent: String?
    let agentName: String?
    let scheduleID: String?
    let expertID: String?
    let imported: Bool?
    /// The conversation's chapters, from a bridge that keeps them; each on its own, so one this
    /// client cannot read is left out rather than losing the rest.
    let chapters: [BRLenient<ConversationChapter>]?
    let chaptersRevision: Int?
    /// What the open turn's agent is waiting on the person's leave for; absent when nothing is.
    let permissions: [BRLenient<BRPermissionAsk>]?
    /// The revert standing on the conversation, and whether its agent can wind it back at all;
    /// both absent from a bridge before 1.49 and for an agent that cannot.
    let revert: BRLenient<BRRevert>?
    let canRevert: Bool?
    let askedBy: BRLenient<PeerAskedBy>?
    let ultracode: Bool?

    func session(agentType: AgentType) -> AgentSession {
        let named = BridgeModelName.split(model)
        return AgentSession(
            id: id, agentType: agentType, title: title, directory: directory,
            createdAt: createdAt ?? updatedAt ?? .distantPast,
            updatedAt: updatedAt ?? createdAt ?? .distantPast,
            model: named.modelID, modelProviderID: named.providerID,
            reasoningEffort: (effort?.isEmpty ?? true) ? nil : effort,
            agentID: agent, agentName: agentName, isScheduled: scheduleID == nil ? nil : true,
            expertID: (expertID?.isEmpty ?? true) ? nil : expertID, isImported: imported,
            askedBy: askedBy?.value, ranUltracode: ultracode)
    }
}

/// How the messages of a partial session read join the ones a client already holds: everything up
/// to and including ``through`` stands, save the messages ``rewritten`` replaces, and the read's own
/// messages follow it.
struct BRTranscriptDelta: Decodable {
    static let manipulation = "tailscode-messages"

    let through: String
    let rewritten: [BRLenient<BRMessage>]?
    /// What the whole conversation weighs, which is what a held copy is budgeted by.
    let bytes: Int?

    /// The conversation as a whole read would have given it, or nil when this difference does not
    /// fit the copy held: a message it names is not there, or one it carries cannot be read.
    func applied(
        to held: [ChatMessage], adding: [ChatMessage], agentType: AgentType
    ) -> [ChatMessage]? {
        guard let joint = held.lastIndex(where: { $0.id == through }) else { return nil }
        var messages = Array(held[...joint])
        for raw in rewritten ?? [] {
            guard let message = raw.value?.chat(agentType: agentType),
                let index = messages.lastIndex(where: { $0.id == message.id })
            else { return nil }
            messages[index] = message
        }
        return messages + adding
    }
}

/// A revert as the bridge says it, in a session read, in the answer to making one and on the
/// stream. A file it words in a way this client does not know reads as one put back.
struct BRRevert: Decodable {
    struct File: Decodable {
        let path: String
        let change: String?
        let additions: Int?
        let deletions: Int?
        let patch: String?
    }

    let messageID: String
    let files: [BRLenient<File>]?

    var revert: SessionRevert {
        SessionRevert(
            messageID: messageID,
            files: (files ?? []).compactMap(\.value).map { file in
                SessionRevert.File(
                    path: file.path,
                    change: file.change.flatMap(SessionRevert.File.Change.init(rawValue:)) ?? .modified,
                    additions: file.additions ?? 0, deletions: file.deletions ?? 0, patch: file.patch)
            })
    }
}

/// `GET /sessions/:id/revision`: the bridge's record in one small answer.
struct BRRevision: Decodable {
    let updatedAt: Date?
    let active: Bool?
    let turnOpen: Bool?
    let backgroundTasks: Int?
    let backgroundTask: String?
    let backgroundSince: Date?
    let backgroundStalled: Bool?
}

/// The route answers `{"interruption": …}` with the key present and null when nothing was cut off,
/// so that a server which *can* answer is distinguishable from one that cannot.
/// A turn waiting on its provider between attempts, as both bridges send it on the stream and on
/// the session read.
struct BRRetry: Decodable {
    let attempt: Int?
    let maxRetries: Int?
    let reason: String?
    let status: Int?
    let nextAttemptAt: Date?

    var retry: TurnRetry {
        TurnRetry(
            attempt: max(1, attempt ?? 1),
            reason: reason ?? "",
            nextAttemptAt: nextAttemptAt)
    }
}

struct BRInterruptionEnvelope: Decodable {
    let interruption: BRInterruption?
}

struct BRInterruption: Decodable {
    let turnID: String
    let prompt: String
    let startedAt: Date
    let detectedAt: Date
    let progress: BRInterruptionProgress?
    let queued: [String]?
    let resumedAt: Date?
    /// Why the turn was cut off, what it held and whether it goes on by itself, when a bridge cut
    /// it off itself (1.104.0).
    let cause: String?
    let bytes: Int64?
    let picksUp: Bool?

    var interruption: TurnInterruption {
        TurnInterruption(
            turnID: turnID, prompt: prompt, startedAt: startedAt, detectedAt: detectedAt,
            progress: progress?.progress ?? TurnInterruption.Progress(),
            queued: queued ?? [], resumedAt: resumedAt,
            pending: cause.map {
                PendingWork(
                    since: detectedAt, reason: PendingWork.Reason(rawValue: $0) ?? .other, bytes: bytes,
                    picksUp: picksUp ?? false)
            })
    }
}

struct BRInterruptionProgress: Decodable {
    let toolCount: Int?
    let lastTool: String?
    let filesTouched: [String]?
    let commands: [String]?
    let partialAnswer: String?

    var progress: TurnInterruption.Progress {
        TurnInterruption.Progress(
            toolCount: toolCount ?? 0, lastTool: lastTool, filesTouched: filesTouched ?? [],
            commands: commands ?? [], partialAnswer: partialAnswer)
    }
}

struct BRGoal: Decodable {
    let condition: String
    let met: Bool?
    let failed: Bool?
    let reason: String?
    let iterations: Int?
    let durationMs: Double?
    let tokens: Int?
    let updatedAt: Date?

    var goal: SessionGoal {
        SessionGoal(
            condition: condition, isMet: met ?? false, didFail: failed ?? false, reason: reason,
            iterations: iterations, duration: durationMs.map { $0 / 1000 }, tokens: tokens,
            updatedAt: updatedAt)
    }
}

/// The token tiers as the bridge splits them, which is one field finer than ``MessageUsage``: it
/// keeps the two cache-write lifetimes apart because they are priced apart. Nothing above the Kit
/// prices anything, so they are added back together on the way in.
struct BRTokens: Decodable {
    let input: Int?
    let output: Int?
    let cacheRead: Int?
    let cacheWrite5m: Int?
    let cacheWrite1h: Int?

    var usage: MessageUsage {
        MessageUsage(
            input: input ?? 0, output: output ?? 0, reasoning: 0, cacheRead: cacheRead ?? 0,
            cacheWrite: (cacheWrite5m ?? 0) + (cacheWrite1h ?? 0), cacheLifetime: cacheLifetime)
    }

    /// The longest lifetime among the writes this request made: an hour when any of them was
    /// written for an hour, five minutes when that is all there was, nothing when nothing was
    /// written. A request that only read the cache says nothing about how long it lives.
    private var cacheLifetime: TimeInterval? {
        if (cacheWrite1h ?? 0) > 0 { return 3600 }
        if (cacheWrite5m ?? 0) > 0 { return 300 }
        return nil
    }
}

struct BRMessage: Decodable {
    let id: String
    let role: String
    let parts: [BRPart]
    let createdAt: Date
    let seconds: Double?
    let model: String?
    let usage: BRTokens?
    let context: BRTokens?
    let costUSD: Double?
    /// The effort level the turn ran at, from a bridge that reads it off the agent's transcript.
    let effort: String?
    /// Why the turn this answer belongs to failed, from a bridge that keeps it on the message, so
    /// a client that opens the chat afterwards still sees the failed turn rather than a prompt
    /// that was never answered.
    let error: String?
    /// What the message is when nobody typed it: the harness reporting that work the agent left
    /// running has ended. A bridge that says so sends it beside the sentence it always sent.
    let notice: BRNotice?
    /// Who said it, when that is a guest and not the conversation's own model.
    let speaker: BRLenient<ChatSpeaker>?
    let addressed: [BRLenient<ChatSpeaker>]?

    /// Duplicate part ids (the bridge assigns text parts the fixed id "text")
    /// get an index suffix so `messageID:partID` row identifiers stay unique. The
    /// suffix scheme ("text", "text-1", …) is the same one `MessageReducer` numbers a newly
    /// opened text block by, so streamed tokens and full-message upserts converge on the same part.
    func chat(agentType: AgentType) -> ChatMessage {
        if let note = notice?.note {
            return ChatMessage(
                id: id, role: .system, agentType: agentType,
                parts: [MessagePart(id: "\(id)/note", kind: .note(note))], createdAt: createdAt,
                completedAt: createdAt, speaker: speaker?.value)
        }
        var counts: [String: Int] = [:]
        let uniqueParts = parts.map { raw -> MessagePart in
            let part = raw.part
            let seen = counts[part.id, default: 0]
            counts[part.id] = seen + 1
            return seen == 0 ? part : MessagePart(id: "\(part.id)-\(seen)", kind: part.kind)
        }
        let tiers = usage?.usage
        let named = BridgeModelName.split(model)
        return ChatMessage(
            id: id, role: MessageRole(rawValue: role) ?? .assistant, agentType: agentType,
            parts: uniqueParts, createdAt: createdAt,
            error: (error?.isEmpty ?? true) ? nil : error, costUSD: costUSD,
            providerID: named.providerID, modelID: named.modelID,
            reasoningEffort: (effort?.isEmpty ?? true) ? nil : effort,
            totalTokens: tiers.map(\.total), usage: tiers, context: context?.usage,
            duration: seconds, speaker: speaker?.value, addressed: spokenTo)
    }

    private var spokenTo: [ChatSpeaker]? {
        let models = (addressed ?? []).compactMap(\.value)
        return models.isEmpty ? nil : models
    }
}

/// The harness's own line as a bridge names it: which kind of work came back, how it ended and
/// what it was called. A word this Kit does not know is no notice at all, and the message reads
/// as the sentence it carries, the way it always has.
struct BRNotice: Decodable {
    let work: String
    let outcome: String
    let title: String

    var note: TranscriptNote? {
        guard let work = TranscriptNote.Work(rawValue: work), !title.isEmpty else { return nil }
        let ended: TranscriptNote.Outcome
        switch outcome {
        case "completed": ended = .completed
        case "stopped": ended = .cancelled
        case "failed": ended = .failed
        default: return nil
        }
        return TranscriptNote(.workFinished(title, work: work, outcome: ended))
    }
}

struct BRPart: Decodable {
    let kind: String
    let text: String?
    let tool: BRTool?
    let file: BRFile?
    let compaction: BRCompaction?

    var part: MessagePart {
        switch kind {
        case "tool":
            if let tool { return MessagePart(id: tool.id, kind: .tool(tool.toolCall)) }
        case "reasoning":
            return MessagePart(id: "reasoning", kind: .reasoning(text ?? ""))
        case "file":
            if let file { return MessagePart(id: "file", kind: .file(file.reference)) }
        case "compaction":
            if let compaction {
                return MessagePart(id: "compaction", kind: .compaction(compaction.compaction))
            }
        default:
            break
        }
        return MessagePart(id: "text", kind: .text(text ?? ""))
    }
}

struct BRCompaction: Decodable {
    let trigger: String?
    let tokensBefore: Int?
    let tokensAfter: Int?
    let durationMs: Double?
    let preservedMessages: Int?
    let summary: String?

    var compaction: Compaction {
        Compaction(
            trigger: trigger.flatMap(Compaction.Trigger.init(rawValue:)),
            tokensBefore: tokensBefore, tokensAfter: tokensAfter,
            duration: durationMs.map { $0 / 1000 },
            preservedMessageCount: preservedMessages,
            summary: summary?.isEmpty == true ? nil : summary)
    }
}

struct BRFile: Decodable {
    let path: String?
    let mime: String?
    let filename: String?
    let url: String?

    var reference: FileReference {
        FileReference(path: path, mime: mime, url: url, filename: filename)
    }
}

struct BRTool: Decodable {
    let id: String
    let name: String
    let input: String
    let output: String?
    let status: String
    let background: BRBackground?
    let made: [BRFile]?
    let launchedAt: Date?

    var toolCall: ToolCall {
        var parsed: JSONValue?
        if let data = input.data(using: .utf8) {
            parsed = try? JSONDecoder().decode(JSONValue.self, from: data)
        }
        return ToolCall(
            id: id, name: name, status: ToolStatus(rawValue: status) ?? .stopped,
            input: parsed, output: output, title: name, background: background?.outcome,
            made: made.map { $0.map(\.reference) }, launchedAt: launchedAt)
    }
}

struct BRBackground: Decodable {
    let taskID: String?
    let status: String
    let summary: String?
    let result: String?
    let reportedAt: Date?

    /// A status word this client does not know is a report that the work ended without saying it
    /// succeeded, which is a failure — never a success, and never nothing.
    var outcome: BackgroundOutcome {
        BackgroundOutcome(
            taskID: taskID, status: BackgroundOutcome.Status(rawValue: status) ?? .failed,
            summary: summary, result: result, reportedAt: reportedAt)
    }
}

struct BRCreate: Encodable {
    let title: String?
    let directory: String?
    let model: String?
    let effort: String?
}

struct BRUsageSummary: Decodable {
    let costUSD: Double?
    let tokens: Int?
}

struct BRSubagent: Decodable {
    let id: String
    let title: String
    let agentType: String?
    let toolUseID: String?
    let updatedAt: Date
    let active: Bool
    let completed: Bool?
    let startedAt: Date?
    let toolCount: Int?
    let currentTool: String?
    let todosDone: Int?
    let todosTotal: Int?
    let currentTodo: String?
    let runID: String?
    let peer: PeerRun?

    var summary: SubagentSummary {
        SubagentSummary(
            id: id, title: title, agentType: agentType, toolUseID: toolUseID,
            updatedAt: updatedAt, isActive: active, isCompleted: completed ?? false,
            startedAt: startedAt, toolCount: toolCount, currentTool: currentTool,
            todosDone: todosDone, todosTotal: todosTotal, currentTodo: currentTodo,
            workflowRunID: runID, peer: peer)
    }
}

struct BRSubagentTranscript: Decodable {
    let id: String
    let messages: [BRMessage]
}

struct BRPatch: Encodable {
    let title: String?
    let saved: Bool?
    var pinned: Bool?
    var archived: Bool?
    var read: String?
    var at: Date?
    var updatedAt: Date?
}

/// Leave a hosted agent asked for, as the bridge holds it.
struct BRPermissionAsk: Decodable {
    let id: String
    let title: String?
    let tool: String?

    func request(sessionID: String) -> PermissionRequest {
        PermissionRequest(id: id, sessionID: sessionID, title: title, toolName: tool)
    }
}

struct BRPermissionAnswer: Encodable {
    let decision: String
}

struct BRSend: Encodable {
    let text: String
    let model: String?
    let effort: String?
    /// The way of working a hosted agent's conversation goes on in (opencode's `plan`, `build`).
    let mode: String?
    let attachments: [BRSendAttachment]?
    /// How long the person wants replies (tailscode-server 1.63.0); an older server ignores it.
    let replyStyle: String?
    /// The models the person @-mentioned (tailscode-server 1.72); an older server ignores them.
    let peers: [PeerRosterEntry]?
}

struct BRSendAttachment: Encodable {
    let mime: String
    let filename: String?
    var dataBase64: String?
    /// The upload that holds the file, in place of its bytes (tailscode-server 1.94).
    var upload: String?
    var words: [SpokenLine]?
}

/// Decodes tailscode-server SSE payloads into `BackendEvent`s.
///
/// The bridge streams each assistant text block as a run of `delta` frames that name only the
/// message, so a delta is emitted with no part id at all and the reducer holding the real
/// transcript decides which block it lands in. Inventing the id here instead used to mean the
/// decoder had to have watched the message from its first token: a decoder started mid-turn — a
/// chat opened while an answer was running, or a stream gap that reset the per-session decoders —
/// numbered from zero and wrote the live answer into the message's first paragraph.
/// Public so recorded bridge fixtures can be replayed through the real decoder in tests.
extension BridgeBackend: SessionListStreaming, SubagentStreaming {
    /// Never nil: a bridge that cannot push yet is waited on, not written off. The moment the
    /// server starts speaking proto 2 — an upgrade mid-flight — subscribers get `.invalidated`
    /// (refetch what you render) and then live changes, with no relaunch anywhere.
    public func sessionListChanges() async -> AsyncStream<SessionListChange>? {
        let shared = stream
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    guard await shared.supportsStream() else {
                        try? await Task.sleep(for: .seconds(65))
                        continue
                    }
                    continuation.yield(.invalidated)
                    for await change in await shared.listEvents() {
                        switch change {
                        case .upsert(let session):
                            guard !session.isSubagent else { continue }
                            continuation.yield(.upsert(session))
                        case .remove(let id): continuation.yield(.remove(id))
                        case .invalidated: continuation.yield(.invalidated)
                        }
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func subagentChanges(for sessionID: String) async -> AsyncStream<[SubagentSummary]>? {
        let shared = stream
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    guard await shared.supportsStream() else {
                        try? await Task.sleep(for: .seconds(65))
                        continue
                    }
                    for await agents in await shared.agentEvents(sessionID) {
                        continuation.yield(agents)
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension BridgeBackend: MachineStreaming {
    /// Topics the bridge says changed, on the same socket as the list. A bridge that cannot
    /// push yet is waited on, so an upgrade mid-flight reaches an app that is already open.
    public func machineEvents() async -> AsyncStream<String>? {
        let shared = stream
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    guard await shared.supportsStream() else {
                        try? await Task.sleep(for: .seconds(65))
                        continue
                    }
                    for await topic in await shared.machineTopics() {
                        continuation.yield(topic)
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

public struct BridgeEventDecoder {
    public let agentType: AgentType
    /// The asks for leave last heard of, so the next whole list reads as the ones that came and
    /// the ones that went.
    private var heldAsks: [String] = []

    public init(agentType: AgentType = .claudeCode) {
        self.agentType = agentType
    }

    /// Everything one frame says. A frame is one event, except the list of what an agent waits
    /// on the person's leave for (`permissions`, always whole): that is told as each ask that
    /// appeared and each that is no longer asked.
    public mutating func events(_ event: SSEvent, sessionID: String) -> [BackendEvent] {
        guard let asks = Self.permissionAsks(in: event) else { return decode(event).map { [$0] } ?? [] }
        let known = Set(heldAsks)
        let asked = Set(asks.map(\.id))
        heldAsks = asks.map(\.id)
        return known.subtracting(asked).sorted().map { .permissionResolved(requestID: $0) }
            + asks.filter { !known.contains($0.id) }.map { .permission($0.request(sessionID: sessionID)) }
    }

    private static func permissionAsks(in event: SSEvent) -> [BRPermissionAsk]? {
        guard event.data.contains("\"permissions\""), let data = event.data.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["type"] as? String == "permissions", let raw = object["permissions"] as? [Any],
            let list = try? JSONSerialization.data(withJSONObject: raw),
            let asks = try? BridgeCoding.decoder.decode([BRLenient<BRPermissionAsk>].self, from: list)
        else { return nil }
        return asks.compactMap(\.value)
    }

    public mutating func decode(_ event: SSEvent) -> BackendEvent? {
        guard let data = event.data.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        switch object["type"] as? String {
        case "message":
            guard
                let messageData = try? JSONSerialization.data(
                    withJSONObject: object["message"] ?? [:]),
                let message = try? BridgeCoding.decoder.decode(BRMessage.self, from: messageData)
            else { return nil }
            return .messageUpserted(message.chat(agentType: agentType), replaceParts: true)
        case "delta":
            guard let messageID = object["messageID"] as? String,
                let delta = object["delta"] as? String
            else { return nil }
            return .partTextDelta(messageID: messageID, partID: nil, delta: delta)
        case "tool":
            guard let messageID = object["messageID"] as? String,
                let toolData = try? JSONSerialization.data(withJSONObject: object["tool"] ?? [:]),
                let tool = try? BridgeCoding.decoder.decode(BRTool.self, from: toolData)
            else { return nil }
            return .partUpserted(
                messageID: messageID, MessagePart(id: tool.id, kind: .tool(tool.toolCall)))
        case "status":
            switch object["status"] as? String {
            case "running": return .status(.running)
            default: return .status(.idle)
            }
        case "compaction":
            switch object["phase"] as? String {
            case "started": return .compaction(CompactionActivity(startedAt: Date()))
            case "failed":
                return .compaction(
                    CompactionActivity(
                        startedAt: Date(),
                        failure: object["error"] as? String
                            ?? CompactionActivity.unexplainedFailure))
            default: return .compaction(nil)
            }
        case "goal":
            guard let raw = object["goal"] else { return .goal(nil) }
            guard let goalData = try? JSONSerialization.data(withJSONObject: raw),
                let goal = try? BridgeCoding.decoder.decode(BRGoal.self, from: goalData)
            else { return .goal(nil) }
            return .goal(goal.goal)
        case "interrupted":
            guard let raw = object["interruption"] else { return .interruption(nil) }
            guard let data = try? JSONSerialization.data(withJSONObject: raw),
                let cutOff = try? BridgeCoding.decoder.decode(BRInterruption.self, from: data)
            else { return .interruption(nil) }
            return .interruption(cutOff.interruption)
        case "background":
            return .backgroundWork(
                BackgroundWork.reported(
                    tasks: (object["tasks"] as? NSNumber)?.intValue,
                    task: object["task"] as? String,
                    since: (object["since"] as? String).flatMap(BridgeCoding.date),
                    stalled: object["stalled"] as? Bool))
        case "retry":
            guard let raw = object["retry"] else { return .retry(nil) }
            guard let data = try? JSONSerialization.data(withJSONObject: raw),
                let wait = try? BridgeCoding.decoder.decode(BRRetry.self, from: data)
            else { return .retry(nil) }
            return .retry(wait.retry)
        case "chapters":
            guard let raw = object["chapters"] as? [Any],
                let data = try? JSONSerialization.data(withJSONObject: raw),
                let list = try? BridgeCoding.decoder.decode(
                    [BRLenient<ConversationChapter>].self, from: data)
            else { return nil }
            return .chapters(
                list.compactMap(\.value), revision: (object["revision"] as? NSNumber)?.intValue ?? 0)
        case "revert":
            guard let raw = object["revert"] else { return .revert(nil) }
            guard let data = try? JSONSerialization.data(withJSONObject: raw),
                let standing = try? BridgeCoding.decoder.decode(BRRevert.self, from: data)
            else { return nil }
            return .revert(standing.revert)
        case "revertCommitted":
            guard let messageID = object["messageID"] as? String else { return nil }
            return .revertCommitted(messageID: messageID)
        case "queue", "hello":
            return Self.queueEvent(object)
        case "error":
            return .failure(BackendFailure(message: object["error"] as? String ?? "error"))
        default:
            return nil
        }
    }

    /// A frame that carries the whole queue: the `queue` frame itself, and the hello a new
    /// subscriber is greeted with when there is something waiting or held. A frame with no queue
    /// array in it says nothing about the queue, and is never read as an empty one.
    private static func queueEvent(_ object: [String: Any]) -> BackendEvent? {
        guard let raw = object["queue"] as? [Any],
            let data = try? JSONSerialization.data(withJSONObject: raw),
            let items = try? BridgeCoding.decoder.decode([BRLenient<BRQueueItem>].self, from: data)
        else { return nil }
        return .queue(
            QueueSnapshot(
                items: BRQueueItem.items(items), paused: object["paused"] as? Bool ?? false))
    }

}

/// The bridge serves the server user's home directory over `/files`, which
/// powers the app's directory picker and file browser for Claude sessions.
/// Diffs, find, and providers have no bridge equivalent yet.
extension BridgeBackend: FileBrowsingBackend {
    public func listFiles(path: String?) async throws -> [FileNode] {
        let data = try await http.send(
            builder.request(
                .get, "/files", query: [URLQueryItem(name: "path", value: path ?? ".")]))
        return try BridgeCoding.decoder.decode([BRFileEntry].self, from: data)
            .map { FileNode(path: $0.path, name: $0.name, isDirectory: $0.isDirectory) }
    }

    /// Attachment bytes ride the bridge's own auth, so a private tailnet URL
    /// the client could not open directly still renders inline.
    public func attachmentData(_ file: FileReference) async throws -> Data {
        guard let url = file.url, url.hasPrefix("/") else {
            throw AgentError.unsupported("attachment without a bridge url")
        }
        let components = URLComponents(string: url)
        return try await http.send(
            builder.request(
                .get, components?.path ?? url, query: components?.queryItems ?? []))
    }

    public func fileContent(path: String) async throws -> String {
        let data = try await http.send(
            builder.request(
                .get, "/files/content", query: [URLQueryItem(name: "path", value: path)]))
        return try BridgeCoding.decoder.decode(BRFileContent.self, from: data).content
    }

    public func diff(sessionID: String) async throws -> [FileDiff] { [] }
    public func find(pattern: String) async throws -> [String] { [] }
    public func providers() async throws -> [Provider] { [] }
}

/// The bridge reads the repository the conversation is working in and reports it; nothing here
/// changes it. A bridge too old for the routes answers 404, which is not an error to show anyone —
/// it means this server cannot say, and the client stays quiet about git entirely.
extension BridgeBackend: GitObservingBackend {
    public func gitSnapshot(directory: String?, sessionID: String?) async throws -> GitSnapshot? {
        try await gitRead(
            "/git", GitSnapshot.self, directory: directory, sessionID: sessionID, extra: [])
    }

    public func gitPatch(directory: String?, sessionID: String?, path: String, staged: Bool)
        async throws -> GitPatch?
    {
        try await gitRead(
            "/git/diff", GitPatch.self, directory: directory, sessionID: sessionID,
            extra: [
                URLQueryItem(name: "path", value: path),
                URLQueryItem(name: "staged", value: staged ? "true" : "false"),
            ])
    }

    public func gitCommit(directory: String?, sessionID: String?, hash: String) async throws
        -> GitCommitDetail?
    {
        try await gitRead(
            "/git/commit", GitCommitDetail.self, directory: directory, sessionID: sessionID,
            extra: [URLQueryItem(name: "hash", value: hash)])
    }

    private func gitRead<T: Decodable>(
        _ path: String, _ type: T.Type, directory: String?, sessionID: String?,
        extra: [URLQueryItem]
    ) async throws -> T? {
        var query = extra
        if let directory, !directory.isEmpty {
            query.append(URLQueryItem(name: "dir", value: directory))
        } else if let sessionID, !sessionID.isEmpty {
            query.append(URLQueryItem(name: "session", value: sessionID))
        } else {
            return nil
        }
        do {
            let data = try await http.send(builder.request(.get, path, query: query))
            return try BridgeCoding.decoder.decode(T.self, from: data)
        } catch let error as AgentError {
            if case .http(let status, _) = error, status == 404 || status == 400 { return nil }
            throw error
        }
    }
}

extension BridgeBackend: WorkObservingBackend {
    /// `GET /work`. A bridge from before the route answers 404, which is "cannot say" and never
    /// "made nothing".
    public func work(since: Date?, limit: Int, sessionID: String?, hash: String?) async throws
        -> WorkLedger?
    {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let since {
            query.append(
                URLQueryItem(name: "since", value: String(Int(since.timeIntervalSince1970))))
        }
        if let sessionID, !sessionID.isEmpty {
            query.append(URLQueryItem(name: "session", value: sessionID))
        }
        if let hash, !hash.isEmpty { query.append(URLQueryItem(name: "hash", value: hash)) }
        do {
            let data = try await http.send(builder.request(.get, "/work", query: query))
            return try BridgeCoding.decoder.decode(WorkLedger.self, from: data)
        } catch let error as AgentError {
            if case .http(let status, _) = error, status == 404 || status == 400 { return nil }
            throw error
        }
    }
}

extension BridgeBackend: ProjectIconBackend {
    public func projectIcon(_ id: String) async throws -> Data? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        do {
            return try await http.send(builder.request(.get, "/projects/icon/\(id)"))
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
    }
}

extension BridgeBackend: ComposerPredictionBackend {
    public func composerPrediction(sessionID: String) async throws -> String? {
        struct Answer: Decodable {
            let suggestion: String?
        }
        do {
            let data = try await http.send(
                builder.request(.post, "/sessions/\(sessionID)/prediction"))
            let answer = try BridgeCoding.decoder.decode(Answer.self, from: data)
            return answer.suggestion.flatMap { $0.isEmpty ? nil : $0 }
        } catch let error as AgentError {
            if case .http(let status, _) = error, status == 404 || status == 400 { return nil }
            throw error
        }
    }
}

struct BRStatus: Decodable {
    let agent: String?
    let model: String?
    let version: String?
    let access: ServerAccess?
    /// The protocol version of `GET /sessions/:id/wait`, absent on a bridge built before the
    /// route existed — read as "too old for it" rather than as version zero.
    let turnWait: Int?
    /// The version of the shared queue, absent on a bridge built before it.
    let queue: Int?
    /// The versions of the schedules a machine keeps and of the other agents it hosts, absent on
    /// a bridge that has neither.
    let schedules: Int?
    let agents: Int?
    /// The version of the listing of the conversations the hosted agents hold themselves, absent
    /// on a bridge that lists only its own.
    let agentSessions: Int?
    /// The version of the cards a bridge holds for leave a hosted agent asks for, absent on a
    /// bridge that gives every leave itself.
    let permissions: Int?
    /// The version of the experts a machine keeps, absent on a bridge that keeps none.
    let experts: Int?
    /// The version of the terminals a bridge holds for its clients, absent on a bridge that holds
    /// none.
    let terminals: Int?
    /// The version of the session read's sidecar: from 1, `GET /sessions/:id` carries the goal and
    /// the cut-off turn as the whole answer about each, so a refresh needs no separate lookups.
    let detail: Int?
    /// Whether Claude Code is on the machine, absent on a bridge that takes it to be.
    let claudeInstalled: Bool?
    /// The version of model peers, absent on a bridge before 1.72. From 2 (1.96) a roster names
    /// chats too.
    let peers: Int?
    /// The version of the partial session reads, absent on a bridge before 1.81.
    let tail: Int?
    /// The version of a level sent without a message, absent on a bridge before 1.82.
    let effort: Int?
    /// The version of `/uploads`, absent on a bridge before 1.94.
    let uploads: Int?
    /// How many phones and iPads registered for pushes in the last 30 days, absent on a bridge
    /// before 1.76.
    let phones: Int?
}

struct BRFileEntry: Decodable {
    let path: String
    let name: String
    let isDirectory: Bool
}

struct BRFileContent: Decodable {
    let path: String
    let content: String
}

/// The CLI's sign-in is a terminal program; the bridge runs it on a pseudo-terminal and relays the
/// two halves a person has to supply — opening a link, and returning the code it produces.
extension BridgeBackend: AuthenticatingBackend {
    public func authStatus() async throws -> ServerAuth {
        try await decodeAuth(http.send(builder.request(.get, "/auth")))
    }

    public func beginSignIn() async throws -> ServerAuth {
        try await decodeAuth(http.send(builder.request(.post, "/auth/login")))
    }

    public func submitSignInCode(_ code: String) async throws -> ServerAuth {
        let body = try BridgeCoding.encoder.encode(BRAuthCode(code: code))
        return try await decodeAuth(http.send(builder.request(.post, "/auth/code", body: body)))
    }

    public func cancelSignIn() async throws {
        _ = try? await http.send(builder.request(.post, "/auth/cancel"))
    }

    private func decodeAuth(_ data: Data) throws -> ServerAuth {
        try BridgeCoding.decoder.decode(ServerAuth.self, from: data)
    }
}

/// The bridge reads its own grants by opening the privacy database from a child process, which
/// only Full Disk Access allows and which never raises a prompt; asking for one opens System
/// Settings at that list on the Mac and shows the binary in Finder beside it.
extension BridgeBackend: PermissionReportingBackend {
    public func machinePermissions() async throws -> MachinePermissions? {
        do {
            return try decodePermissions(await http.send(builder.request(.get, "/permissions")))
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
    }

    public func requestMachinePermission(_ kind: MachinePermissions.Grant.Kind) async throws
        -> MachinePermissions?
    {
        let body = try BridgeCoding.encoder.encode(BRPermissionRequest(id: kind.rawValue))
        do {
            return try decodePermissions(
                await http.send(builder.request(.post, "/permissions/request", body: body)))
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
    }

    private func decodePermissions(_ data: Data) throws -> MachinePermissions {
        try BridgeCoding.decoder.decode(MachinePermissions.self, from: data)
    }
}

/// The server can leave the fast cores of a hybrid processor to the person at the machine, and
/// time each core so the choice is made on that machine's own numbers.
extension BridgeBackend: CoreYieldingBackend {
    public func machineCores() async throws -> MachineCores? {
        try await cores { try await http.send(builder.request(.get, "/cores")) }
    }

    public func setCoreYield(_ enabled: Bool) async throws -> MachineCores? {
        let body = try BridgeCoding.encoder.encode(BRCoreYield(enabled: enabled, lend: nil))
        return try await cores { try await http.send(builder.request(.post, "/cores/yield", body: body)) }
    }

    public func probeCores() async throws -> MachineCores? {
        try await cores { try await http.send(builder.request(.post, "/cores/probe")) }
    }

    public func setCoreLend(_ cores: Int) async throws -> MachineCores? {
        let body = try BridgeCoding.encoder.encode(BRCoreYield(enabled: nil, lend: cores))
        return try await self.cores { try await http.send(builder.request(.post, "/cores/yield", body: body)) }
    }

    public func setCoreAway(enabled: Bool?, after: Int?, onLock: Bool?, holds: Bool?) async throws -> MachineCores? {
        let body = try BridgeCoding.encoder.encode(BRCoreAway(enabled: enabled, after: after, onLock: onLock, holds: holds))
        return try await cores { try await http.send(builder.request(.post, "/cores/away", body: body)) }
    }

    public func setCoreGame(_ enabled: Bool) async throws -> MachineCores? {
        let body = try BridgeCoding.encoder.encode(BRCoreGame(enabled: enabled))
        return try await cores { try await http.send(builder.request(.post, "/cores/game", body: body)) }
    }

    private func cores(_ send: () async throws -> Data) async throws -> MachineCores? {
        do {
            return try BridgeCoding.decoder.decode(MachineCores.self, from: await send())
        } catch AgentError.http(let status, _) where status == 404 {
            return nil
        }
    }
}

struct BRCoreYield: Encodable {
    let enabled: Bool?
    let lend: Int?
}

struct BRCoreGame: Encodable {
    let enabled: Bool
}

struct BRCoreAway: Encodable {
    let enabled: Bool?
    let after: Int?
    let onLock: Bool?
    let holds: Bool?
}

struct BRPermissionRequest: Encodable {
    let id: String
}

struct BRAuthCode: Encodable {
    let code: String
}

struct BRAutoUpdate: Encodable {
    let enabled: Bool
}

/// The bridge is installed from source and can pull, rebuild and restart itself, so a client can
/// keep a server current without anyone opening a terminal on the machine it runs on.
extension BridgeBackend: SelfUpdatingBackend {
    public func updateStatus(checkingRemote: Bool) async throws -> ServerUpdate {
        let data = try await http.send(
            builder.request(
                .get, "/update",
                query: checkingRemote ? [] : [URLQueryItem(name: "check", value: "false")]))
        return try BridgeCoding.decoder.decode(ServerUpdate.self, from: data)
    }

    public func updateStatusFetchingNow() async throws -> ServerUpdate {
        let data = try await http.send(
            builder.request(.get, "/update", query: [URLQueryItem(name: "check", value: "now")]))
        return try BridgeCoding.decoder.decode(ServerUpdate.self, from: data)
    }

    public func startUpdate() async throws -> ServerUpdate {
        try await accepted("/update", refusal: "update itself")
    }

    /// Asks the route that restarts with or without a build waiting. A bridge from before it only
    /// knows the one that loads a waiting build, and answers `404` to this, so it is asked that
    /// instead and says in its own words when nothing is waiting.
    public func restartServer() async throws -> ServerUpdate {
        do {
            return try await accepted("/restart", refusal: "restart itself")
        } catch AgentError.http(let status, _) where status == 404 {
            return try await accepted("/update/restart", refusal: "restart itself")
        }
    }

    /// Asks the route that restarts without waiting for quiet (tailscode-server 1.56.0). A bridge
    /// from before it answers `404`, and is never asked the waiting route in its place: a press
    /// that says now and then waits for hours would be a press that lies.
    public func restartServerNow() async throws -> ServerUpdate {
        do {
            return try await accepted("/restart/now", refusal: "restart itself")
        } catch AgentError.http(let status, _) where status == 404 {
            throw AgentError.unsupported(
                "This server restarts only once nothing is running on it. Update it to restart it now.")
        }
    }

    public func setAutoUpdate(_ enabled: Bool) async throws -> ServerUpdate {
        let body = try BridgeCoding.encoder.encode(BRAutoUpdate(enabled: enabled))
        let data = try await http.send(builder.request(.post, "/update/auto", body: body))
        return try BridgeCoding.decoder.decode(ServerUpdate.self, from: data)
    }

    /// A refusal carries the status that explains it, so the reason a press did nothing is the
    /// machine's own words rather than an HTTP code.
    private func accepted(_ path: String, refusal: String) async throws -> ServerUpdate {
        do {
            return try BridgeCoding.decoder.decode(
                ServerUpdate.self, from: try await http.send(builder.request(.post, path)))
        } catch AgentError.http(let status, let body) where status == 409 {
            guard let data = body.data(using: .utf8),
                let refused = try? BridgeCoding.decoder.decode(ServerUpdate.self, from: data)
            else { throw AgentError.unsupported("The server refused to \(refusal).") }
            return refused
        }
    }
}

extension BridgeBackend {
    public func registerLiveActivity(
        _ registration: LiveActivityRegistration, for sessionID: String
    ) async throws {
        let body = try BridgeCoding.encoder.encode(registration)
        _ = try await http.send(
            builder.request(.post, "/sessions/\(sessionID)/live-activity", body: body))
    }

    /// `POST /sessions/:id/live-activity/board` of tailscode-server 1.75.0. A server from before
    /// it answers 404, which reads as a server that does not push boards.
    public func registerLiveActivityRow(
        _ registration: LiveActivityRegistration, for sessionID: String
    ) async throws -> Bool {
        let body = try BridgeCoding.encoder.encode(registration)
        do {
            _ = try await http.send(
                builder.request(.post, "/sessions/\(sessionID)/live-activity/board", body: body))
            return true
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return false
        }
    }
}

extension BridgeBackend {
    public func registerDeviceToken(_ registration: DevicePushRegistration) async throws {
        let body = try BridgeCoding.encoder.encode(registration)
        _ = try await http.send(builder.request(.post, "/push/device", body: body))
    }

    public func unregisterDeviceToken(_ registration: DevicePushRegistration) async throws {
        let body = try BridgeCoding.encoder.encode(registration)
        _ = try await http.send(builder.request(.post, "/push/device/unregister", body: body))
    }

    /// The bridge answers `{"ok":true}` whether or not it holds an APNs key at all — accepting a
    /// token is not the same as being able to push it anywhere — so `delivers` is read from the
    /// same response rather than inferred from the call having succeeded. `nil` from a bridge
    /// built before it said either way.
    public func registerDeviceTokenReceipt(
        _ registration: DevicePushRegistration
    ) async throws -> DevicePushRegistration.Receipt {
        let body = try BridgeCoding.encoder.encode(registration)
        let data = try await http.send(builder.request(.post, "/push/device", body: body))
        let response = try? BridgeCoding.decoder.decode(BRPushReceipt.self, from: data)
        return DevicePushRegistration.Receipt(
            delivers: response?.delivers, startsCards: response?.startsCards)
    }

    /// `POST /push/device/badge` of tailscode-server 1.62.0. A server from before it answers 404,
    /// and one that does not know the token answers `known: false`: both read as nil.
    public func reportStandingNotices(_ report: StandingNotices) async throws -> StandingNotices.Answer? {
        let body = try BridgeCoding.encoder.encode(report)
        let data: Data
        do {
            data = try await http.send(builder.request(.post, "/push/device/badge", body: body))
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return nil
        }
        let answer = try? BridgeCoding.decoder.decode(BRStanding.self, from: data)
        guard answer?.known == true else { return nil }
        return StandingNotices.Answer(withdraw: answer?.withdraw ?? [])
    }
}

struct BRStanding: Decodable {
    let known: Bool?
    let withdraw: [String]?
}

/// `POST /presence`, `GET /presence` and `GET /presence/wait`: the desks a bridge keeps, the same
/// routes on tailscode-server and omp-bridge. A bridge built before them answers 404, which reads as
/// "keeps no desks" rather than as a failure.
extension BridgeBackend {
    public func reportDesk(_ report: DeskReport) async throws -> Bool {
        let body = try BridgeCoding.encoder.encode(report)
        do {
            _ = try await http.send(builder.request(.post, "/presence", body: body))
            return true
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return false
        }
    }

    public func deskPresence() async throws -> DeskPresence? {
        do {
            let data = try await http.send(builder.request(.get, "/presence"))
            return try DeskPresence.decode(status: 200, body: data)
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return nil
        }
    }

    public func holdNotice(_ notice: DeskHeldNotice) async throws -> Bool {
        let body = try BridgeCoding.encoder.encode(notice)
        do {
            let data = try await http.send(builder.request(.post, "/push/hold", body: body))
            return (try? BridgeCoding.decoder.decode(BRHeld.self, from: data))?.held ?? false
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return false
        }
    }

    public func deskAwayRequest(awayAfter: TimeInterval) async throws -> TurnWaitRequest? {
        let seconds = max(1, Int(awayAfter.rounded()))
        return TurnWaitRequest(
            request: try builder.request(
                .get, "/presence/wait",
                query: [URLQueryItem(name: "awayAfter", value: String(seconds))]),
            uploadsEmptyBody: false)
    }
}

/// `GET /renders/wait` of tailscode-server 1.90.0.
extension BridgeBackend {
    public func renderWaitRequest(for ids: [String], port: Int) async throws -> TurnWaitRequest? {
        guard !ids.isEmpty else { return nil }
        return TurnWaitRequest(
            request: try builder.request(
                .get, "/renders/wait",
                query: [
                    URLQueryItem(name: "ids", value: ids.joined(separator: ",")),
                    URLQueryItem(name: "port", value: String(port)),
                ]),
            uploadsEmptyBody: false)
    }
}

struct BRHeld: Decodable {
    let held: Bool?
}

struct BRPushReceipt: Decodable {
    let ok: Bool?
    let delivers: Bool?
    let startsCards: Bool?
}

/// Whether this bridge answers the turn-wait route at all, remembered for a while so arming a wait
/// does not cost a fresh `/status` round trip every time — but only a definite answer, and only
/// for ten minutes rather than this instance's whole life: a bridge can be updated and restarted
/// while this process still holds it, unlike an opencode server's generation, which never changes
/// mid-process.
actor BridgeWaitSupport {
    private static let ttl: TimeInterval = 600

    private var value: TurnWaitSupport?
    private var recordedAt: Date?

    func cached() -> TurnWaitSupport? {
        guard let value, let recordedAt, Date().timeIntervalSince(recordedAt) < Self.ttl else {
            return nil
        }
        return value
    }

    func record(_ support: TurnWaitSupport) {
        guard support == .supported || support == .serverTooOld else { return }
        value = support
        recordedAt = Date()
    }
}

/// `GET /sessions/:id/wait`: a long-held request that answers only once the session's turn ends or
/// needs the person, identical on tailscode-server and omp-bridge — both agent types share this one
/// implementation.
extension BridgeBackend {
    public func turnWaitRequest(for sessionID: String) async throws -> TurnWaitRequest? {
        try await turnWaitRequest(for: sessionID, until: .turnEnds)
    }

    /// `until=settled` asks the bridge to hold the answer until nothing is running, carried or
    /// queued; a bridge that predates it ignores the query and answers at the turn's end, which its
    /// answer says by leaving `settled` out.
    public func turnWaitRequest(
        for sessionID: String, until: TurnWaitUntil
    ) async throws -> TurnWaitRequest? {
        guard await turnWaitSupport() == .supported else { return nil }
        let query = until == .workSettles ? [URLQueryItem(name: "until", value: "settled")] : []
        return TurnWaitRequest(
            request: try builder.request(.get, "/sessions/\(sessionID)/wait", query: query),
            uploadsEmptyBody: false)
    }

    /// `/status`'s `turnWait` is this route's own protocol version; a bridge built before the
    /// route existed leaves the field out entirely, which this reads as too old rather than as a
    /// version of zero. A definite answer is held for a while — arming a wait costs a round trip
    /// nobody wants to pay per session — but a bridge that could not even be asked right now (a
    /// dropped connection, a challenge, a stray status) says nothing about its age and is asked
    /// again next time instead of being latched as either.
    public func turnWaitSupport() async -> TurnWaitSupport {
        if let cached = await waitSupport.cached() { return cached }
        let support = await probeWaitSupport()
        await waitSupport.record(support)
        return support
    }

    private func probeWaitSupport() async -> TurnWaitSupport {
        let data: Data
        do {
            data = try await http.send(builder.request(.get, "/status"))
        } catch {
            return .undetermined
        }
        guard let status = try? BridgeCoding.decoder.decode(BRStatus.self, from: data),
            let turnWait = status.turnWait, turnWait >= 1
        else { return .serverTooOld }
        return .supported
    }

    /// The bridge always answers this route `200` with a JSON body, however long it held the
    /// connection open — the heartbeats it wrote first are blank lines the decoder skips as
    /// insignificant whitespace. Anything else is a status this backend has no reading for.
    public func turnWaitResult(
        status: Int, headers: [String: String], body: Data, sessionID: String
    ) async throws -> TurnWaitResult {
        guard (200..<300).contains(status) else {
            throw AgentError.http(status: status, body: String(data: body, encoding: .utf8) ?? "")
        }
        do {
            return try BridgeCoding.decoder.decode(TurnWaitResult.self, from: body)
        } catch {
            throw AgentError.decoding("turn wait: \(error)")
        }
    }
}
