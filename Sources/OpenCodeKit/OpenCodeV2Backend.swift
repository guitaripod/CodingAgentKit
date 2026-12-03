import AgentCore
import Foundation

/// opencode 2.x, spoken natively. The API is one namespace under `/api`, a session list that
/// covers every workspace the server holds in one request, a process-wide map of the turns in
/// flight, a transcript stored as records with their content inline, and a single event stream
/// whose frames name the session they belong to — so most of what the 1.x backend had to walk,
/// scope and infer, this one simply asks.
public struct OpenCodeV2Backend: OpenCodeGeneration {
    public let agentType: AgentType = .openCode
    public let capabilities = BackendCapabilities(
        supportsFileBrowsing: true,
        supportsDiffs: true,
        supportsPermissions: true,
        supportsMultipleSessions: true,
        supportsModelSelection: true,
        supportsAttachments: true,
        supportsReasoningEffort: true,
        supportsForking: true,
        supportsAbort: true,
        supportsSessionUsage: true,
        supportsUsageAnalytics: true,
        supportsQuestions: true,
        supportsRenaming: true,
        supportsSubagents: true,
        supportsCommands: true,
        supportsCompaction: true,
        reportsRunningCompaction: true,
        reportsInterruptions: true,
        transcriptCarriesSidecar: true,
        supportsRevert: true,
        supportsServerQueue: true,
        supportsQueueEdit: true,
        supportsTerminals: true
    )

    let client: OpenCodeV2Client
    /// The server's one event connection, shared with every other backend watching it.
    var events: OpenCodeV2EventHub { OpenCodeV2EventHubRegistry.hub(for: client) }
    let compactions = CompactionWatch()
    let directories = DirectoryCache()
    let local = OpenCodeLocalEvents()
    let cutOffs = CutOffWatch()
    let waitSupport = WaitSupportCache()

    public init(config: ServerConfig) {
        self.client = OpenCodeV2Client(config: config)
    }

    public init(client: OpenCodeV2Client) {
        self.client = client
    }

    /// What each session's last transcript read said about a compaction in flight, so the answer
    /// is free at the moment the conversation asks for it.
    actor CompactionWatch {
        private var startedAt: [String: Date] = [:]

        func record(_ moment: Date?, for sessionID: String) { startedAt[sessionID] = moment }

        func value(for sessionID: String) -> Date? { startedAt[sessionID] }
    }

    /// What each session's last transcript read said about a turn left unfinished, so asking right
    /// after a read costs nothing; a read that is older than a moment is asked afresh.
    actor CutOffWatch {
        private var readings: [String: (turn: TurnInterruption?, at: Date)] = [:]

        func record(_ turn: TurnInterruption?, for sessionID: String) {
            readings[sessionID] = (turn, Date())
        }

        func fresh(for sessionID: String, within: TimeInterval) -> TurnInterruption?? {
            guard let reading = readings[sessionID], Date().timeIntervalSince(reading.at) < within
            else { return nil }
            return .some(reading.turn)
        }
    }

    /// Whether this server answers the experimental wait route at all, found out once by probing
    /// it and remembered for the life of this backend — a server does not gain or lose the route
    /// mid-process, and the probe itself costs a round trip nobody wants to pay per session.
    actor WaitSupportCache {
        private var value: TurnWaitSupport?

        func cached() -> TurnWaitSupport? { value }

        func record(_ support: TurnWaitSupport) { value = support }
    }

    /// Where each session runs, read once off its record: the scoped routes — the command
    /// catalog, the file tree, a local git read — want the workspace the chat lives in.
    actor DirectoryCache {
        private var directories: [String: String] = [:]

        func record(sessionID: String, directory: String?) {
            guard let directory, !directory.isEmpty else { return }
            directories[sessionID] = directory
        }

        func directory(for sessionID: String, client: OpenCodeV2Client) async -> String? {
            if let cached = directories[sessionID] { return cached }
            guard let session = try? await client.session(sessionID),
                let directory = session.location?.directory, !directory.isEmpty
            else { return nil }
            directories[sessionID] = directory
            return directory
        }
    }

    /// How many sessions one listing asks for. The route's own default is the newest fifty,
    /// which is a busy week; a chat list wants the history.
    static let listCeiling = 500

    public func health() async throws -> ServerHealth {
        let info = try await client.info()
        return ServerHealth(healthy: true, version: info.version)
    }

    /// The turns in flight, read once for a whole listing. A map that could not be read leaves
    /// every session's liveness unknown rather than idle.
    private func liveness() async -> Set<String>? {
        guard let active = try? await client.activeSessions() else { return nil }
        return Set(active.filter { OpenCodeV2Mapping.isRunning($0.value) }.map(\.key))
    }

    private func sessions(_ records: [OC2Session], running: Set<String>?) async -> [AgentSession] {
        var agents: [String: Int] = [:]
        if let running {
            for record in records where running.contains(record.id) {
                guard let parent = record.parentID else { continue }
                agents[parent, default: 0] += 1
            }
        }
        var result: [AgentSession] = []
        for record in records {
            await directories.record(sessionID: record.id, directory: record.location?.directory)
            var session = OpenCodeV2Mapping.session(
                record, running: running.map { $0.contains(record.id) })
            session.activeAgents = agents[record.id]
            result.append(session)
        }
        return result
    }

    public func listSessions() async throws -> [AgentSession] {
        let records = try await client.listSessions(limit: Self.listCeiling)
        return await sessions(records, running: liveness())
    }

    /// One request answers for every workspace, so the walk 1.x needed is not needed here. The
    /// agents a conversation spawned are counted onto it and then dropped from the list.
    public func listAllSessions(knownDirectories: [String]) async throws -> [AgentSession] {
        let records = try await client.listSessions(limit: Self.listCeiling)
        return await sessions(records, running: liveness())
            .filter { !$0.isSubagent }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func projects() async throws -> [AgentProject] {
        try await client.projects().compactMap(OpenCodeV2Mapping.project)
    }

    public func listSessions(inWorktree worktree: String?) async throws -> [AgentSession] {
        guard let worktree else { return try await listSessions() }
        let records = try await client.listSessions(limit: Self.listCeiling, directory: worktree)
        return await sessions(records, running: liveness())
    }

    public func createSession(title: String?, directory: String?) async throws -> AgentSession {
        var record = try await client.createSession(directory: directory)
        if let title, !title.isEmpty {
            try await client.rename(record.id, title: title)
            record = (try? await client.session(record.id)) ?? record
        }
        await directories.record(sessionID: record.id, directory: record.location?.directory)
        return OpenCodeV2Mapping.session(record, running: false)
    }

    public func deleteSession(_ sessionID: String) async throws {
        try await client.deleteSession(sessionID)
    }

    public func renameSession(_ sessionID: String, title: String) async throws {
        try await client.rename(sessionID, title: title)
    }

    public func forkSession(_ sessionID: String) async throws -> AgentSession {
        let record = try await client.fork(sessionID)
        await directories.record(sessionID: record.id, directory: record.location?.directory)
        return OpenCodeV2Mapping.session(record, running: false)
    }

    public func messages(for sessionID: String) async throws -> [ChatMessage] {
        try await transcript(for: sessionID).messages
    }

    /// The session record, its inbox and the server's running set go out beside the messages
    /// rather than after them: asked in turn, a chat opened over a phone's network waited one
    /// round trip more than it had to, and a cut-off turn read the inbox a second time.
    public func transcript(for sessionID: String) async throws -> TranscriptSnapshot {
        async let record = try? client.session(sessionID)
        async let inbox = try? client.inbox(sessionID: sessionID)
        async let running = liveness()
        let records = try await client.messages(sessionID: sessionID)
        await compactions.record(OpenCodeV2Mapping.compactionInFlight(records), for: sessionID)
        let session = await record
        let waiting = await inbox
        let isRunning = await running.map { $0.contains(sessionID) }
        let cutOff = await settled(
            Self.cutOff(records, session: session, running: isRunning), sessionID, waiting: waiting)
        if isRunning != nil { await cutOffs.record(cutOff, for: sessionID) }
        return TranscriptSnapshot(
            messages: OpenCodeV2Mapping.transcript(records),
            status: isRunning.map { $0 ? .running : .idle },
            retry: isRunning == true ? OpenCodeV2Mapping.pendingRetry(records) : nil,
            revert: session?.revert.map(OpenCodeV2Mapping.revert),
            queue: waiting.map(OpenCodeV2Mapping.queue),
            sidecar: isRunning == nil ? nil : TranscriptSidecar(interruption: cutOff))
    }

    /// What the server wrote after `messageID`, for a client that holds the conversation up to it.
    ///
    /// A reopen, a reconnect and a record advance all used to read the whole conversation, from
    /// its first message, to learn that a turn had written two more — hundreds of megabytes on a
    /// long one, over a phone's link, to find out almost nothing happened. The route can be asked
    /// from a position, so the read starts at the anchor: one request, empty when nothing is new.
    ///
    /// An empty page is two different answers, and the difference matters: nothing has been
    /// written, or the anchor is not there any more because the transcript was rewritten under
    /// this client. Asking after the anchor itself is what tells them apart, and a rewritten
    /// transcript is answered with nil so the caller reads the whole of it.
    ///
    /// A suffix is not the conversation: the status, the queue and a standing revert still come
    /// from the server's own records, which go out beside it, and the cut-off reading is left to
    /// the whole read because deciding it needs the prompt that opened the turn.
    public func transcript(for sessionID: String, after messageID: String) async throws
        -> TranscriptSnapshot?
    {
        async let record = try? client.session(sessionID)
        async let inbox = try? client.inbox(sessionID: sessionID)
        async let running = liveness()
        let records = try await client.suffixMessages(sessionID: sessionID, after: messageID)
        if records.isEmpty {
            guard try await client.holdsMessage(sessionID: sessionID, messageID: messageID)
            else { return nil }
        } else {
            await compactions.record(
                OpenCodeV2Mapping.compactionInFlight(records), for: sessionID)
        }
        let session = await record
        let waiting = await inbox
        let isRunning = await running.map { $0.contains(sessionID) }
        let sidecar = await settledCutOff(
            records, session: session, running: isRunning, waiting: waiting, sessionID: sessionID)
        return TranscriptSnapshot(
            messages: OpenCodeV2Mapping.transcript(records, startsMidway: true),
            status: isRunning.map { $0 ? .running : .idle },
            retry: isRunning == true ? OpenCodeV2Mapping.pendingRetry(records) : nil,
            revert: session?.revert.map(OpenCodeV2Mapping.revert),
            queue: waiting.map(OpenCodeV2Mapping.queue),
            sidecar: sidecar)
    }

    /// The end of the conversation and whether a turn is running, two small reads that go out
    /// together, for a client that already holds the beginning. The records are mapped as the
    /// tail of a transcript, which has had its first prompt already.
    public func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot? {
        async let record = try? client.session(sessionID)
        async let inbox = try? client.inbox(sessionID: sessionID)
        async let running = liveness()
        let records = try await client.recentMessages(sessionID: sessionID, limit: limit)
        await compactions.record(OpenCodeV2Mapping.compactionInFlight(records), for: sessionID)
        let session = await record
        let waiting = await inbox
        let isRunning = await running.map { $0.contains(sessionID) }
        let sidecar = await settledCutOff(
            records, session: session, running: isRunning, waiting: waiting, sessionID: sessionID)
        return TranscriptSnapshot(
            messages: OpenCodeV2Mapping.transcript(records, startsMidway: true),
            status: isRunning.map { $0 ? .running : .idle },
            retry: isRunning == true ? OpenCodeV2Mapping.pendingRetry(records) : nil,
            sidecar: sidecar)
    }

    /// What the records of a read that did not begin at the conversation's first message can say
    /// about a turn the server left unfinished — recorded where ``interruption(for:)`` reaches it,
    /// so a client that has just read the end of a conversation never reads the whole of it to ask
    /// about a turn that read would have found nothing in.
    ///
    /// A read that cannot decide leaves no sidecar: a turn that ended is decided by its own last
    /// record, but one that did not needs the prompt that opened it, which a run of records
    /// starting below that prompt does not hold.
    private func settledCutOff(
        _ records: [OC2Message], session: OC2Session?, running: Bool?,
        waiting: [OC2InboxItem]?, sessionID: String
    ) async -> TranscriptSidecar? {
        guard let running else { return nil }
        guard !records.isEmpty else { return nil }
        if !running, !OpenCodeV2Mapping.cutOffAnswerable(records) { return nil }
        let turn = await settled(
            Self.cutOff(records, session: session, running: running), sessionID, waiting: waiting)
        await cutOffs.record(turn, for: sessionID)
        return TranscriptSidecar(interruption: turn)
    }

    /// The first message the conversation draws, asked for by the records at its start so the
    /// beginning can be checked without walking the conversation — which is what the whole read
    /// used to be for. The records before that message are notes a transcript does not draw, so the
    /// answer is the first one `transcript(_:)` keeps rather than the first record on the wire.
    public func transcriptStillBegins(with messageID: String, for sessionID: String) async throws
        -> Bool?
    {
        let opening = try await client.openingMessages(
            sessionID: sessionID, limit: Self.openingCheck)
        guard let first = OpenCodeV2Mapping.transcript(opening).first else { return nil }
        return first.id == messageID
    }

    /// How many records are read to find the first message a conversation draws: a bound on the
    /// notes that can precede it, not on anything a transcript holds.
    static let openingCheck = 10

    /// A turn is only cut off when nothing on this server is running it and it has been silent
    /// long enough that no other process is writing it either. A managed server picks such a turn
    /// back up by itself when it starts, and that first moment of a restart is inside the quiet.
    static func cutOff(_ records: [OC2Message], session: OC2Session?, running: Bool?)
        -> TurnInterruption?
    {
        guard running == false else { return nil }
        let now = Date()
        guard now.timeIntervalSince(OpenCodeV2Mapping.lastWritten(records, session: session))
            >= orphanQuiet
        else { return nil }
        return OpenCodeV2Mapping.cutOffTurn(records, detectedAt: now)
    }

    static let orphanQuiet: TimeInterval = 120

    public func interruption(for sessionID: String) async throws -> TurnInterruption? {
        if let held = await cutOffs.fresh(for: sessionID, within: 5) { return held }
        let running = try await client.activeSessions()
        let isRunning = running[sessionID].map(OpenCodeV2Mapping.isRunning) ?? false
        guard !isRunning else {
            await cutOffs.record(nil, for: sessionID)
            return nil
        }
        async let record = try? client.session(sessionID)
        let tail = try await client.recentMessages(sessionID: sessionID, limit: Self.cutOffTail)
        let records =
            OpenCodeV2Mapping.cutOffAnswerable(tail)
            ? tail : try await client.messages(sessionID: sessionID)
        let turn = await settled(
            Self.cutOff(records, session: await record, running: isRunning), sessionID)
        await cutOffs.record(turn, for: sessionID)
        return turn
    }

    /// How many records are read to settle a turn the server may have left unfinished. A turn is a
    /// prompt and what came of it, so its prompt is in the tail of a conversation that stopped in
    /// the middle of one; a conversation whose last turn is older than this is read whole, because
    /// the verdict has to be reached from the prompt that opened it.
    static let cutOffTail = 60

    /// A cut-off turn somebody already let go is not an offer any more. The line saying so waits in
    /// the session's inbox until the next turn delivers it, so the inbox is asked, though only when
    /// the records say a turn was cut off, which is rare, rather than on every read.
    private func settled(
        _ turn: TurnInterruption?, _ sessionID: String, waiting read: [OC2InboxItem]? = nil
    ) async -> TurnInterruption? {
        guard let turn else { return nil }
        let inbox: [OC2InboxItem]?
        if let read { inbox = read } else { inbox = try? await client.inbox(sessionID: sessionID) }
        guard let waiting = inbox else { return turn }
        return waiting.contains(where: OpenCodeV2Mapping.isDismissal) ? nil : turn
    }

    /// Picks a cut-off turn back up the way opencode's own restart does: a line that tells the
    /// model the server restarted and to carry on without repeating what is done, written into the
    /// session with the turn woken to act on it.
    public func resumeInterruption(sessionID: String) async throws {
        try await client.synthetic(
            sessionID: sessionID,
            request: OC2SyntheticRequest(
                text: Self.resumeText, description: OpenCodeV2Mapping.restartDescription,
                metadata: nil, resume: true))
        await cutOffs.record(nil, for: sessionID)
    }

    /// Lets a cut-off turn go. The line it writes is for the model, so the next turn knows the
    /// last one stopped short, and it settles the turn for every device without waking anything.
    public func dismissInterruption(sessionID: String) async throws {
        try await client.synthetic(
            sessionID: sessionID,
            request: OC2SyntheticRequest(
                text: Self.dismissText, description: nil,
                metadata: .object([
                    OpenCodeV2Mapping.dismissalKey: .string(OpenCodeV2Mapping.dismissalValue)
                ]),
                resume: false))
        await cutOffs.record(nil, for: sessionID)
    }

    static let resumeText =
        "The server restarted while you were working. Continue from where you left off without repeating completed work."
    static let dismissText =
        "The previous turn stopped when the server restarted, and the user chose not to continue it. Do not resume that work unless asked."

    public func sessionUsage(_ sessionID: String) async throws -> AgentUsage? {
        let record = try await client.session(sessionID)
        let tokens = OpenCodeV2Mapping.usage(record.tokens)
        guard record.cost != nil || tokens != nil else { return nil }
        return AgentUsage(costUSD: record.cost, tokens: tokens.map(\.total))
    }

    public func revert(sessionID: String, to messageID: String) async throws -> SessionRevert {
        OpenCodeV2Mapping.revert(try await client.stageRevert(sessionID: sessionID, messageID: messageID))
    }

    public func restoreRevert(sessionID: String) async throws {
        try await client.clearRevert(sessionID: sessionID)
    }

    public func revision(for sessionID: String) async throws -> SessionRevision? {
        async let running = liveness()
        let record = try await client.session(sessionID)
        await directories.record(sessionID: record.id, directory: record.location?.directory)
        return SessionRevision(
            updatedAt: OpenCodeV2Mapping.updatedAt(record),
            running: await running.map { $0.contains(sessionID) })
    }

    public func runningCompaction(for sessionID: String) async throws -> CompactionActivity? {
        await compactions.value(for: sessionID).map { CompactionActivity(startedAt: $0) }
    }

    public func subagents(for sessionID: String) async throws -> [SubagentSummary] {
        let children = try await client.listSessions(limit: Self.listCeiling, parentID: sessionID)
        let running = await liveness() ?? []
        return children
            .map { OpenCodeV2Mapping.subagent($0, running: running.contains($0.id)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage] {
        OpenCodeV2Mapping.transcript(try await client.messages(sessionID: agentID))
    }

    /// The model and the agent are standing settings on the session rather than fields on the
    /// prompt, so a prompt that names them sets them first. The effort travels as the model's
    /// variant. A level picked without a model still belongs to the session — a chat opened on
    /// one desk and continued on another runs on the model the session already carries, and its
    /// record has to say the level or the next client reads the server deciding.
    private func applySelection(
        model: ModelSelection?, effort: String?, agent: String?, to sessionID: String
    ) async throws {
        if let model {
            try await client.switchModel(
                sessionID: sessionID,
                model: OC2ModelRefInput(
                    id: model.modelID, providerID: model.providerID, variant: effort))
        } else if let effort, let current = try? await client.session(sessionID).model,
            let id = current.id, let providerID = current.providerID
        {
            try await client.switchModel(
                sessionID: sessionID,
                model: OC2ModelRefInput(id: id, providerID: providerID, variant: effort))
        }
        if let agent, !agent.isEmpty {
            try await client.switchAgent(sessionID: sessionID, agent: agent)
        }
    }

    /// A prompt that names a model sets it first, and the server announces that change a moment
    /// before the session record carries it. The title written for a fresh conversation is taken
    /// from that record as the prompt is promoted, so a prompt sent in the same breath as its own
    /// model raced the announcement and left the conversation with no title at all (opencode
    /// 2.0.15). Reading the record back until it agrees puts the selection where the title reader
    /// will find it, before the turn can start. The wait is bounded to a few round trips, and a
    /// level nobody named is never waited for: the server keeps whatever the session carries.
    private func settleSelection(
        model: ModelSelection?, effort: String?, of sessionID: String
    ) async {
        guard let model else { return }
        for attempt in 0..<5 {
            guard let record = try? await client.session(sessionID) else { return }
            let modelLanded =
                record.model?.providerID == model.providerID && record.model?.id == model.modelID
            let levelLanded =
                effort.map { (record.model?.variant ?? "default") == $0 } ?? true
            if modelLanded, levelLanded { return }
            if attempt < 4 { try? await Task.sleep(for: .milliseconds(60)) }
        }
    }

    public func send(_ prompt: SendPrompt, to sessionID: String) async throws {
        try await applySelection(
            model: prompt.model, effort: prompt.reasoningEffort, agent: prompt.agent, to: sessionID)
        await settleSelection(model: prompt.model, effort: prompt.reasoningEffort, of: sessionID)
        let files = prompt.attachments.compactMap { attachment -> OC2FileAttachment? in
            guard let uri = Self.attachmentURL(attachment) else { return nil }
            return OC2FileAttachment(uri: uri, name: attachment.filename)
        }
        try await client.prompt(
            sessionID: sessionID,
            request: OC2PromptRequest(text: prompt.text, files: files.isEmpty ? nil : files))
    }

    /// opencode takes every prompt into the session's inbox, and the session takes it up at once
    /// when idle or after the running turn when not, so a prompt sent now is a queued one exactly
    /// when something is running. The inbox is read either side of the send: what the send added
    /// to it is the queue's new tail, and when nothing was running the prompt is about to start,
    /// so the queue is what it was before. The server names the prompt itself, so the id offered
    /// here is not kept and a repeat is a second prompt; the conversation answers repeats from
    /// its own record.
    ///
    /// A command is a turn dispatched by name rather than a prompt, and has no place in the
    /// inbox to wait in: it throws ``AgentError/unsupported(_:)`` and the client keeps it on the
    /// device.
    public func enqueue(sessionID: String, prompt: EnqueuePrompt) async throws -> EnqueueResult {
        guard prompt.kind == .prompt else { throw AgentError.unsupported("queued command") }
        let before = (try? await client.inbox(sessionID: sessionID)) ?? []
        let running = await liveness().map { $0.contains(sessionID) }
        try await send(prompt.prompt, to: sessionID)
        guard running == true else {
            return EnqueueResult(started: true, queue: OpenCodeV2Mapping.queue(before))
        }
        let after = (try? await client.inbox(sessionID: sessionID)) ?? before
        return EnqueueResult(started: false, queue: OpenCodeV2Mapping.queue(after))
    }

    private static func attachmentURL(_ attachment: PromptAttachment) -> String? {
        if let url = attachment.url { return url }
        if let data = attachment.data {
            return "data:\(attachment.mime);base64,\(data.base64EncodedString())"
        }
        return nil
    }

    public func abort(sessionID: String) async throws {
        try await client.interrupt(sessionID: sessionID)
    }

    /// Takes a waiting prompt out of the inbox and answers the queue as it now stands. The server
    /// cancels an item it no longer holds without complaint, so the inbox is read first: an id it
    /// does not hold has already started, which is what the caller has to hear rather than a
    /// cancellation that quietly did nothing.
    public func cancelQueued(sessionID: String, id: String) async throws -> QueueSnapshot {
        let items = try await client.inbox(sessionID: sessionID)
        guard items.contains(where: { $0.id == id }) else { throw QueueError.alreadyStarted }
        try await client.cancelInbox(sessionID: sessionID, inboxID: id)
        return OpenCodeV2Mapping.queue(try await client.inbox(sessionID: sessionID))
    }

    /// Rewrites a waiting prompt. The inbox has no edit of its own, so the prompt and everything
    /// behind it are taken back and admitted again in the same order under the same ids, the
    /// rewritten one carrying the new words: the queue keeps its place and its identities. An
    /// edit never wakes the session — it changes the words of something already waiting, not the
    /// flow it waits in — so the running turn, or the Stop that paused the queue, still decides
    /// when the queue goes. Every item is admitted even when one of them is refused, so a blip
    /// costs the message it touched rather than the rest of the queue behind it.
    public func editQueued(sessionID: String, id: String, edit: QueuedPromptEdit) async throws
        -> QueueSnapshot
    {
        let items = try await client.inbox(sessionID: sessionID)
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].type == "user"
        else { throw QueueError.alreadyStarted }
        guard let text = edit.text else { return OpenCodeV2Mapping.queue(items) }
        let tail = Array(items[index...])
        for item in tail { try await client.cancelInbox(sessionID: sessionID, inboxID: item.id) }
        var refusal: (any Error)?
        for (offset, item) in tail.enumerated() {
            let body = Self.readmitted(item, text: offset == 0 ? text : nil)
            do { try await client.admit(sessionID: sessionID, body: body) } catch {
                refusal = refusal ?? error
            }
        }
        if let refusal { throw refusal }
        return OpenCodeV2Mapping.queue(try await client.inbox(sessionID: sessionID))
    }

    /// The input that puts a taken-back item where it was: everything it carried, its own id and
    /// delivery, and the new words when this is the one being rewritten.
    private static func readmitted(_ item: OC2InboxItem, text: String?) -> JSONValue {
        var body: [String: JSONValue] = [:]
        if case .object(let payload)? = item.payload { body = payload }
        if let text { body["text"] = .string(text) }
        if case .array(let files)? = body["files"] {
            let restored = files.compactMap(readmittedFile)
            body["files"] = restored.isEmpty ? nil : .array(restored)
        }
        body["id"] = .string(item.id)
        if let delivery = item.delivery { body["delivery"] = .string(delivery) }
        body["resume"] = .bool(false)
        return .object(body)
    }

    /// A file the inbox keeps as its bytes with the place they came from recorded beside them, and
    /// the prompt route takes one by where to read it from instead. Handing the stored shape back
    /// is a file with no `uri` and the server refuses the whole prompt over it, so a file taken out
    /// of the inbox to be put back is translated: the recorded source when there is one, and the
    /// bytes themselves as a data uri when the file only ever lived inline.
    private static func readmittedFile(_ file: JSONValue) -> JSONValue? {
        var body: [String: JSONValue] = [:]
        if let source = file["source"], source["type"]?.stringValue == "uri",
            let uri = source["uri"]?.stringValue
        {
            body["uri"] = .string(uri)
        } else if let data = file["data"]?.stringValue, let mime = file["mime"]?.stringValue {
            body["uri"] = .string("data:\(mime);base64,\(data)")
        } else {
            return nil
        }
        if let name = file["name"] { body["name"] = name }
        if let description = file["description"] { body["description"] = description }
        return .object(body)
    }

    public func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let token = await local.listen(sessionID, continuation)
                defer { Task { await self.local.drop(sessionID, token) } }
                var decoder = OpenCodeV2EventDecoder(sessionID: sessionID)
                do {
                    for try await sse in await events.subscribe() {
                        guard OpenCodeV2EventDecoder.mayConcern(sse, sessionID: sessionID) else { continue }
                        let frame = OpenCodeV2EventDecoder.frame(sse)
                        for event in frame.map({ decoder.decode($0) }) ?? [] {
                            continuation.yield(event)
                        }
                        if frame?.type == "server.connected",
                            let waiting = try? await client.inbox(sessionID: sessionID)
                        {
                            for event in decoder.seed(waiting) { continuation.yield(event) }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func availableCommands(directory: String?) async throws -> [AgentCommand] {
        let published = try await client.commands(directory: directory).map(OpenCodeV2Mapping.command)
        let claimed = Set(published.map(\.name))
        return published + OpenCodeCommon.builtins.filter { !claimed.contains($0.name) }
    }

    public var resolvesCommandsFromPromptText: Bool { false }

    /// A compaction is admitted to the session's inbox and answered at once, so it is awaited and
    /// a refusal reaches the caller as its own error. A command is a turn: it is dispatched like a
    /// prompt and the stream reports what became of it, and a dispatch that fails says so on the
    /// session's own stream, because a command that never ran has no other reply channel.
    public func runCommand(_ run: CommandRun, in sessionID: String) async throws {
        try await applySelection(
            model: run.model, effort: run.reasoningEffort, agent: run.agent, to: sessionID)
        await settleSelection(model: run.model, effort: run.reasoningEffort, of: sessionID)
        if OpenCodeCommon.isCompaction(run.command.name) {
            try await client.compact(sessionID: sessionID)
            return
        }
        let request = OC2CommandRequest(name: run.command.name, text: run.arguments ?? "")
        let client = self.client
        let local = self.local
        let name = run.command.name
        Task.detached {
            do {
                try await client.command(sessionID: sessionID, request: request)
            } catch {
                AgentLog.logger("opencode2").error("command /\(name) failed: \(error)")
                await local.send(
                    .failure(
                        BackendFailure(
                            message: "/\(name) didn't run.", retryable: true, detail: "\(error)")),
                    to: sessionID)
            }
        }
    }

    public func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws
    {
        try await client.replyPermission(
            sessionID: permission.sessionID, requestID: permission.id,
            decision: decision.rawValue)
    }

    /// The form is read back before it is answered: the answer is written in the form's own
    /// keys and values, which the question a client holds does not carry.
    private func form(_ request: QuestionRequest) async throws -> OC2Form {
        let forms = try await client.pendingForms(sessionID: request.sessionID)
        guard let form = forms.first(where: { $0.id == request.id }) else {
            throw AgentError.server("That question is no longer waiting for an answer.")
        }
        return form
    }

    public func answerQuestion(_ request: QuestionRequest, answers: [[String]]) async throws {
        let form = try await form(request)
        try await client.replyForm(
            sessionID: request.sessionID, formID: request.id,
            answer: OpenCodeV2Mapping.formAnswer(form, answers: answers))
    }

    public func rejectQuestion(_ request: QuestionRequest) async throws {
        try await client.cancelForm(sessionID: request.sessionID, formID: request.id)
    }

    public func pendingQuestions(for sessionID: String) async throws -> [QuestionRequest] {
        try await client.pendingForms(sessionID: sessionID).compactMap(OpenCodeV2Mapping.question)
    }

    /// opencode 2 lists a folder relative to the workspace it answered for — the home the server
    /// runs in — so `Dev/android/` under `/home/marcus` is not a path a client can open or ask
    /// again. The listing's own location is the root those entries hang from, and it is the only
    /// thing that makes a folder in the picker clickable.
    public func listFiles(path: String?) async throws -> [FileNode] {
        let listing = try await client.files(path: path ?? ".", directory: nil)
        return listing.data.map {
            OpenCodeV2Mapping.fileNode($0, root: listing.location?.directory)
        }
    }

    /// A read route takes the path as URL segments, so the leading slash is dropped and the file is
    /// asked of the root workspace instead — the one place a location still has to be named.
    private static let readRoot = "/"

    public func fileContent(path: String) async throws -> String {
        let bytes = try await client.fileBytes(
            path: path, directory: path.hasPrefix("/") ? Self.readRoot : nil)
        return String(decoding: bytes, as: UTF8.self)
    }

    /// A file the agent only named is read from the server's disk, every kind of it.
    public func attachmentData(_ file: FileReference) async throws -> Data {
        guard let path = ServerFile.path(of: file) else { return try OpenCodeCommon.attachmentData(file) }
        return try await client.fileBytes(
            path: path, directory: path.hasPrefix("/") ? Self.readRoot : nil)
    }

    public func diff(sessionID: String) async throws -> [FileDiff] {
        try await client.diff(sessionID: sessionID).map(OpenCodeV2Mapping.fileDiff)
    }

    public func find(pattern: String) async throws -> [String] {
        try await client.find(query: pattern, directory: nil).map(\.path)
    }

    public func providers() async throws -> [Provider] {
        async let named = client.providers()
        async let fallback = client.defaultModel()
        let client = self.client
        let models = try await OpenCodeV2ModelCatalogRegistry.catalog(for: client)
            .models { try await client.models() }
            .filter { $0.enabled ?? true }
        let names = Dictionary(
            (try? await named)?.map { ($0.id, $0.name ?? $0.id) } ?? [], uniquingKeysWith: { a, _ in a })
        let preferred = try? await fallback
        let grouped = Dictionary(grouping: models, by: \.providerID)
        return grouped.keys.sorted().map { providerID in
            let rows = (grouped[providerID] ?? []).map(OpenCodeV2Mapping.modelInfo)
                .sorted { $0.id < $1.id }
            return Provider(
                id: providerID,
                name: names[providerID] ?? providerID,
                models: rows,
                defaultModelID: preferred?.providerID == providerID
                    ? (preferred?.modelID ?? preferred?.id) : nil)
        }
    }

    public func availableModels() async throws -> [ModelInfo] {
        try await providers().flatMap(\.models)
    }

    public func defaultModel() async throws -> ModelSelection? {
        try await client.defaultModel().map(OpenCodeV2Mapping.modelSelection)
    }

    /// The agents a person can send a prompt as: the primary ones the server does not hide.
    public func availableAgents() async throws -> [String] {
        try await client.agents()
            .filter { $0.hidden != true && ($0.mode ?? "primary") != "subagent" }
            .map(\.id)
    }

    public func usageAnalytics(days: Int) async throws -> UsageAnalyticsReport? {
        let records = try await client.listSessions(limit: OpenCodeLedger.sessionCeiling)
        return OpenCodeLedger.report(records: records.map(OpenCodeLedger.Record.init), days: days)
    }
}

/// `POST /api/experimental/session/:id/wait` — new in 2.x, marked experimental and carrying no
/// backward-compat guarantee, so support is found out from the machine rather than assumed from
/// the generation: a session id that cannot exist tells the route apart from an old server's
/// catch-all, which answers an unmatched path with its own bundled web UI rather than a 404.
extension OpenCodeV2Backend {
    /// How many of the newest records the outcome is read from — enough to hold a turn's own
    /// prompt, its steps and its answer without walking a long conversation's whole history.
    static let waitTailLimit = 60

    public func turnWaitRequest(for sessionID: String) async throws -> TurnWaitRequest? {
        guard await turnWaitSupport() == .supported else { return nil }
        return TurnWaitRequest(
            request: try client.builder.request(
                .post, "/api/experimental/session/\(sessionID)/wait"),
            uploadsEmptyBody: true)
    }

    public func turnWaitSupport() async -> TurnWaitSupport {
        if let cached = await waitSupport.cached() { return cached }
        let probed = await probeWaitSupport()
        if probed == .supported || probed == .serverTooOld {
            await waitSupport.record(probed)
        }
        return probed
    }

    /// Asks the route itself, on a session id built so it cannot collide with a real one: the
    /// route answering a typed `404` about that missing session proves the route exists; an
    /// unmatched path on this same server answers `200` with the bundled web UI's HTML instead.
    /// Anything else — a refused connection, an auth challenge — is asked again next time rather
    /// than remembered as either. The id itself has to pass opencode's own session-id shape
    /// (`ses_` + lowercase alphanumerics) or the route answers a plain `400` before it ever looks
    /// the session up, which reads as this server lacking the route when it does not.
    private func probeWaitSupport() async -> TurnWaitSupport {
        let probeID = Self.probeSessionID()
        do {
            return Self.classifyWaitProbe(try await client.rawWait(sessionID: probeID))
        } catch {
            return .undetermined
        }
    }

    private static func probeSessionID() -> String {
        "ses_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// Only an answer that says something about the route decides anything: a `404` is read by
    /// its body, and a success status is the web UI standing in for a path this server lacks. An
    /// auth challenge, a throttle, a server error or any other refusal says nothing about the
    /// route, so it is `.undetermined` — never cached, asked again next time.
    static func classifyWaitProbe(_ raw: HTTPClient.RawResponse) -> TurnWaitSupport {
        guard raw.status == 404 else {
            return (200..<400).contains(raw.status) ? .serverTooOld : .undetermined
        }
        let contentType = (raw.headers["Content-Type"] ?? raw.headers["content-type"] ?? "")
            .lowercased()
        guard !contentType.contains("html") else { return .serverTooOld }
        guard (try? JSONSerialization.jsonObject(with: raw.data)) != nil else { return .serverTooOld }
        return .supported
    }

    /// Only a `204` means the agent loop went idle — any other status is a shape this backend has
    /// no reading for, including opencode's own `503` for a wait that outlived its own budget, and
    /// is thrown rather than guessed at. A pending form or permission outranks the transcript: the
    /// loop can be idle *because* it is waiting on the person, and that is `needsYou`, not `ended`.
    public func turnWaitResult(
        status: Int, headers: [String: String], body: Data, sessionID: String
    ) async throws -> TurnWaitResult {
        guard status == 204 else {
            throw AgentError.http(status: status, body: String(data: body, encoding: .utf8) ?? "")
        }
        let tail = (try? await client.recentMessages(
            sessionID: sessionID, limit: Self.waitTailLimit)) ?? []
        let outcome = OpenCodeV2Mapping.waitOutcome(
            raw: tail, tail: OpenCodeV2Mapping.transcript(tail))
        if let forms = try? await client.pendingForms(sessionID: sessionID), !forms.isEmpty {
            return TurnWaitResult(
                state: .needsYou, waited: true, ending: .question, prompt: outcome?.prompt)
        }
        if let permissions = try? await client.pendingPermissions(sessionID: sessionID),
            !permissions.isEmpty
        {
            return TurnWaitResult(
                state: .needsYou, waited: true, ending: .approval, prompt: outcome?.prompt)
        }
        guard let outcome else {
            return TurnWaitResult(state: .ended, waited: true, ending: .finished)
        }
        let title = try? await client.session(sessionID).title
        return TurnWaitResult(
            state: .ended, waited: true, ending: outcome.ending, title: title,
            toolCount: outcome.toolCount, duration: outcome.duration,
            lastMessageID: outcome.lastMessageID, endedAt: outcome.endedAt,
            text: outcome.text, prompt: outcome.prompt)
    }
}

extension OpenCodeLedger.Record {
    init(_ session: OC2Session) {
        self.init(
            id: session.id,
            title: session.title,
            parentID: session.parentID,
            directory: session.location?.directory,
            lastActive: OpenCodeV2Mapping.updatedAt(session),
            cost: session.cost,
            tokens: OpenCodeLedger.Tokens(
                input: Int(session.tokens?.input ?? 0),
                output: Int(session.tokens?.output ?? 0),
                reasoning: Int(session.tokens?.reasoning ?? 0),
                cacheRead: Int(session.tokens?.cache?.read ?? 0),
                cacheWrite: Int(session.tokens?.cache?.write ?? 0)),
            modelID: session.model?.id,
            providerID: session.model?.providerID)
    }
}

extension OpenCodeV2Backend: RestartableBackend {
    public func restart() async throws {
        try await OpenCodeCommon.restart(spawn: spawn, ptyIDs: ptyIDs)
    }

    var spawn: OpenCodeCommon.Spawn {
        let client = self.client
        return { command, args, _ in try await client.spawn(command: command, args: args) }
    }

    var ptyIDs: OpenCodeCommon.PtyIDs {
        let client = self.client
        return { try await client.ptyIDs() }
    }
}

extension OpenCodeV2Backend: ServeManagerBackend {
    public func installServeManager() async throws {
        try await OpenCodeCommon.installServeManager(spawn: spawn, ptyIDs: ptyIDs)
    }
}

/// opencode has no `/git` routes. When the conversation's directory is a path this process can
/// open — the desktop client sitting next to the checkout — the repository is read locally. A
/// remote phone talking to a remote opencode has no path here, so the band stays quiet about git
/// rather than inventing a failure.
extension OpenCodeV2Backend: GitObservingBackend {
    public func gitSnapshot(directory: String?, sessionID: String?) async throws -> GitSnapshot? {
        guard let directory = await resolveGitDirectory(directory, sessionID: sessionID)
        else { return nil }
        #if os(macOS) || os(Linux)
            return await Task.detached(priority: .utility) {
                LocalGit.snapshot(directory: directory)
            }.value
        #else
            return nil
        #endif
    }

    public func gitPatch(directory: String?, sessionID: String?, path: String, staged: Bool)
        async throws -> GitPatch?
    {
        guard let directory = await resolveGitDirectory(directory, sessionID: sessionID)
        else { return nil }
        #if os(macOS) || os(Linux)
            return await Task.detached(priority: .utility) {
                LocalGit.patch(directory: directory, path: path, staged: staged)
            }.value
        #else
            return nil
        #endif
    }

    public func gitCommit(directory: String?, sessionID: String?, hash: String) async throws
        -> GitCommitDetail?
    {
        guard let directory = await resolveGitDirectory(directory, sessionID: sessionID)
        else { return nil }
        #if os(macOS) || os(Linux)
            return await Task.detached(priority: .utility) {
                LocalGit.commit(directory: directory, hash: hash)
            }.value
        #else
            return nil
        #endif
    }

    private func resolveGitDirectory(_ directory: String?, sessionID: String?) async -> String? {
        if let directory, !directory.isEmpty, FileManager.default.fileExists(atPath: directory) {
            return directory
        }
        guard let sessionID, !sessionID.isEmpty,
            let resolved = await directories.directory(for: sessionID, client: client),
            FileManager.default.fileExists(atPath: resolved)
        else { return nil }
        return resolved
    }
}

/// The chat list, pushed rather than polled. opencode 2's one stream carries every session's
/// transitions with the session named on each frame: a turn opening and closing, a title
/// arriving, a session made or deleted.
extension OpenCodeV2Backend: SessionListStreaming {
    public func sessionListChanges() async -> AsyncStream<SessionListChange>? {
        AsyncStream { continuation in
            let task = Task {
                let memory = OpenCodeListMemory()
                while !Task.isCancelled {
                    continuation.yield(.invalidated)
                    do {
                        for try await sse in await events.subscribe() {
                            if Task.isCancelled { return }
                            for change in await self.changes(from: sse, memory: memory) {
                                continuation.yield(change)
                            }
                        }
                    } catch {
                        AgentLog.logger("opencode2").debug("event stream ended: \(error)")
                    }
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func changes(from event: SSEvent, memory: OpenCodeListMemory) async
        -> [SessionListChange]
    {
        guard OpenCodeV2EventDecoder.listsCare(about: event),
            let frame = OpenCodeV2EventDecoder.frame(event),
            let sessionID = frame.data?["sessionID"]?.stringValue
        else { return [] }

        switch frame.type {
        case "session.created", "session.renamed", "session.model.selected", "session.agent.selected",
            "session.forked":
            guard let record = try? await client.session(sessionID) else { return [] }
            await directories.record(sessionID: record.id, directory: record.location?.directory)
            let fresh = OpenCodeV2Mapping.session(record, running: nil)
            let merged = await memory.adopting(fresh)
            let changed = await memory.differs(merged)
            await memory.remember(merged)
            guard changed, !merged.isSubagent else { return [] }
            return [.upsert(merged)]

        case "session.deleted":
            await memory.forget(sessionID)
            return [.remove(sessionID)]

        case "session.execution.started", "session.execution.succeeded",
            "session.execution.failed", "session.execution.interrupted", "session.idle",
            "session.status":
            let running: Bool
            switch frame.type {
            case "session.execution.started": running = true
            case "session.status":
                running = (frame.data?["status"]?["type"]?.stringValue).map(
                    OpenCodeV2Mapping.isRunning) ?? false
            default: running = false
            }
            if await memory.session(sessionID) == nil {
                guard let record = try? await client.session(sessionID) else { return [] }
                await memory.remember(OpenCodeV2Mapping.session(record, running: nil))
            }
            return await memory.setRunning(running, for: sessionID)
                .filter { !$0.isSubagent }
                .map { .upsert($0) }

        default:
            return []
        }
    }
}

/// A file an agent named is streamed to disk from opencode's file route, so a film is never held
/// whole in a phone's memory on its way to a player.
extension OpenCodeV2Backend: MediaDownloadingBackend {
    public func download(_ file: FileReference, to destination: URL) async throws {
        guard let path = ServerFile.path(of: file) else {
            try OpenCodeCommon.attachmentData(file).write(to: destination, options: .atomic)
            return
        }
        let request = try client.fileRequest(
            path: path, directory: path.hasPrefix("/") ? Self.readRoot : nil)
        try await FileDownload.perform(request, to: destination)
    }
}
