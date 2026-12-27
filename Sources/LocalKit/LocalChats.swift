import AgentCore
import Foundation
import TranscriptKit

/// One folder of Claude Code chats, watched for everybody who looks at it.
///
/// The list, every open chat and their agents share one look at the disk, however many of them are
/// on screen: a second apart while anything moves, three when nothing has for a while, and none at
/// all when nobody is watching. What each look finds is compared with what the watchers were last
/// told, and only the difference goes out.
actor LocalChats {
    nonisolated let folder: URL
    /// Whether files a chat only names are read where they are, and the programs running here are asked
    /// which chats are theirs. Off, nothing outside ``folder`` is ever touched, which is all an app that
    /// was handed that folder may do.
    nonisolated let readsNamedFiles: Bool
    private let index: TranscriptIndex

    private var lists: [UUID: AsyncStream<SessionListChange>.Continuation] = [:]
    private var readers: [UUID: Reader] = [:]
    private var agentWatchers: [UUID: AgentWatcher] = [:]
    private var watching: Task<Void, Never>?
    private var looks = 0
    private var listed: [String: AgentSession] = [:]
    private var lastMoved: ContinuousClock.Instant?
    private var held: [String: Held] = [:]
    private var handedOver: [String: (end: Int, at: ContinuousClock.Instant)] = [:]

    private struct Reader {
        let sessionID: String
        let events: AsyncThrowingStream<BackendEvent, Error>.Continuation
        /// How far into the transcript this reader has been told about.
        var read: Int
        var running: Bool?
        var goal: SessionGoal??
    }

    private struct AgentWatcher {
        let sessionID: String
        let changes: AsyncStream<[SubagentSummary]>.Continuation
        var live: [SubagentSummary] = []
    }

    private struct Held {
        var messages: [MappedMessage]
        var usedAt: ContinuousClock.Instant
    }

    /// How long a conversation may take between reading a transcript and following it.
    private static let attachesWithin: Duration = .seconds(30)
    static let pace: Duration = .seconds(1)
    static let restingPace: Duration = .seconds(3)
    /// How long after the last movement the folder is still looked at every second.
    static let restsAfter: Duration = .seconds(180)
    /// Agents are walked on every third look: reading what each is doing is the dear part of one.
    private static let agentLooks = 3
    private static let tidyLooks = 60

    init(folder: URL, readsNamedFiles: Bool) {
        self.folder = folder
        self.readsNamedFiles = readsNamedFiles
        index = TranscriptIndex(
            root: folder, findsMadeFiles: readsNamedFiles, ledger: WorkedLedger(file: Self.workedFile(for: folder)),
            owners: { readsNamedFiles ? LiveCLI.sessionsServed() : nil })
    }

    /// Where the hours counted in a folder are kept: the app's caches, since they can be counted again.
    private static func workedFile(for folder: URL) -> URL? {
        let folderKey = folder.path.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tailscode/worked-\(String(folderKey, radix: 16)).json")
    }

    nonisolated func checkReadable() throws {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw LocalFolderUnreadable(path: folder.path)
        }
    }

    func sessions() async throws -> [AgentSession] {
        try checkReadable()
        return await index.rows().map(\.session)
    }

    func transcript(_ sessionID: String) async throws -> TranscriptSnapshot {
        let written = await index.path(for: sessionID).flatMap(TranscriptIndex.statSize)
        guard let conversation = await index.conversation(sessionID) else { throw missing() }
        if let written { tellOfTakingBack(sessionID, to: written) }
        handedOver[sessionID] = written.map { ($0, .now) }
        async let running = index.hasOpenTurn(sessionID)
        async let goal = index.goal(for: sessionID)
        let messages = await mapped(sessionID, conversation.messages)
        if !isWatched { await letGoOfTheUnread() }
        return TranscriptSnapshot(
            messages: messages.map(\.chat), status: await running ? .running : .idle,
            sidecar: TranscriptSidecar(goal: await goal?.client))
    }

    /// The end of a long conversation nothing has read yet, off the end of its file; nil when it is
    /// held or short, and the read of the whole is as quick.
    func recentTranscript(_ sessionID: String) async -> TranscriptSnapshot? {
        guard held[sessionID] == nil, let end = await index.recentConversation(sessionID) else {
            return nil
        }
        let running = await index.hasOpenTurn(sessionID)
        let messages = await Task.detached(priority: .userInitiated) {
            end.messages.map { MappedMessage($0).chat }
        }.value
        return TranscriptSnapshot(messages: messages, status: running ? .running : .idle)
    }

    func revision(_ sessionID: String) async -> SessionRevision? {
        guard let updatedAt = await index.updatedAt(for: sessionID) else { return nil }
        return SessionRevision(updatedAt: updatedAt, running: await index.hasOpenTurn(sessionID))
    }

    func goal(_ sessionID: String) async -> SessionGoal? {
        await index.goal(for: sessionID)?.client
    }

    func agents(_ sessionID: String) async -> [SubagentSummary] {
        await index.sidecarAgents(for: sessionID).map(\.summary)
    }

    func agentMessages(_ sessionID: String, agentID: String) async throws -> [ChatMessage] {
        guard let messages = await index.subagentMessages(sessionID: sessionID, agentID: agentID)
        else { throw missing() }
        return await Task.detached(priority: .userInitiated) {
            messages.map { MappedMessage($0).chat }
        }.value
    }

    func search(_ words: String, limit: Int) async -> TranscriptSearchResult {
        let found = await TranscriptSearch.run(root: folder, query: words, limit: limit)
        let names = Dictionary(
            await index.rows().map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return TranscriptSearchResult(
            hits: found.hits.map { hit in
                TranscriptSearchHit(
                    sessionID: hit.sessionID, title: names[hit.sessionID] ?? hit.title,
                    directory: hit.directory, updatedAt: hit.updatedAt,
                    matches: hit.matches.map {
                        TranscriptMatch(
                            kind: $0.kind, role: $0.role == .assistant ? .assistant : .user,
                            text: $0.text, at: $0.at)
                    }, total: hit.total)
            }, scanned: found.scanned, truncated: found.truncated)
    }

    /// The bytes of a picture: the file itself where this reader may look at it and it is still the
    /// one the call read, and otherwise the copy the transcript keeps of what the model was shown.
    func bytes(of file: FileReference) async throws -> Data {
        let query = file.url.flatMap { URLComponents(string: $0) }?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        var kept: (data: Data, mime: String, at: Date?)?
        if let tool = value("tool"), let session = value("session") {
            kept = await index.imageBytes(session: session, toolID: tool)
        }
        if readsNamedFiles, let path = ServerFile.path(of: file) ?? file.path,
            kept?.at.map({ !MadeMedia.changed(path, after: $0) }) ?? true,
            let size = TranscriptIndex.statSize(path), size <= Self.wholeFileLimit,
            let data = FileManager.default.contents(atPath: path)
        {
            return data
        }
        if let kept { return kept.data }
        throw missing()
    }

    static let wholeFileLimit = 40 * 1024 * 1024

    nonisolated private func missing() -> AgentError { .http(status: 404, body: "") }

    private func mapped(
        _ sessionID: String, _ messages: [TranscriptKit.Message]
    ) async -> [MappedMessage] {
        let before = held[sessionID]?.messages ?? []
        let now = await Task.detached(priority: .userInitiated) {
            MappedMessage.mapping(messages, after: before)
        }.value
        held[sessionID] = Held(messages: now, usedAt: .now)
        return now
    }
}

extension LocalChats {
    /// The list is counted before the watcher is told to read it, so nothing that changes in between
    /// goes unsaid.
    func watchList(_ id: UUID, _ changes: AsyncStream<SessionListChange>.Continuation) async {
        if lists.isEmpty { listed = byID(await index.rows()) }
        guard !Task.isCancelled else { return }
        lists[id] = changes
        changes.yield(.invalidated)
        watch()
    }

    func read(
        _ sessionID: String, _ id: UUID,
        _ events: AsyncThrowingStream<BackendEvent, Error>.Continuation
    ) async {
        let path = await index.path(for: sessionID)
        guard !Task.isCancelled else { return }
        readers[id] = Reader(
            sessionID: sessionID, events: events,
            read: startOfReading(sessionID, written: path.flatMap(TranscriptIndex.statSize) ?? 0))
        events.yield(.attached)
        watch()
    }

    /// A conversation reads its transcript and follows it in two calls that arrive in either order.
    /// Following from the end of the file would lose what was written between them, so it goes on from
    /// where a transcript handed over a moment ago ended.
    private func startOfReading(_ sessionID: String, written: Int) -> Int {
        guard let last = handedOver.removeValue(forKey: sessionID), .now - last.at < Self.attachesWithin
        else { return written }
        return min(last.end, written)
    }

    func watchAgents(
        of sessionID: String, _ id: UUID, _ changes: AsyncStream<[SubagentSummary]>.Continuation
    ) {
        guard !Task.isCancelled else { return }
        agentWatchers[id] = AgentWatcher(sessionID: sessionID, changes: changes)
        watch()
    }

    func leave(_ id: UUID) {
        lists[id] = nil
        readers[id] = nil
        agentWatchers[id] = nil
    }

    private var isWatched: Bool { !lists.isEmpty || !readers.isEmpty || !agentWatchers.isEmpty }

    private func watch() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while let pause = await self?.look() {
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// One look at the folder, and how long to wait for the next; nil once nobody is watching.
    private func look() async -> Duration? {
        guard isWatched else {
            watching = nil
            return nil
        }
        looks += 1
        let rows = await index.rows()
        tellLists(of: rows)
        for sessionID in Set(readers.values.map(\.sessionID)) { await tellReaders(of: sessionID) }
        if looks % Self.agentLooks == 1 { await tellAgentWatchers(moving: rows) }
        if looks % Self.tidyLooks == 0 { await letGoOfTheUnread() }
        if rows.contains(where: \.active) { lastMoved = .now }
        return lastMoved.map { .now - $0 < Self.restsAfter } ?? false ? Self.pace : Self.restingPace
    }

    private func byID(_ rows: [TranscriptRow]) -> [String: AgentSession] {
        Dictionary(rows.map { ($0.id, $0.session) }, uniquingKeysWith: { first, _ in first })
    }

    private func tellLists(of rows: [TranscriptRow]) {
        guard !lists.isEmpty else { return }
        let now = byID(rows)
        for row in rows {
            guard let session = now[row.id], session != listed[row.id] else { continue }
            lastMoved = .now
            for list in lists.values { list.yield(.upsert(session)) }
        }
        for gone in listed.keys where now[gone] == nil {
            for list in lists.values { list.yield(.remove(gone)) }
        }
        listed = now
    }

    /// What the bytes past each reader's place changed, then whether a turn is open: the words
    /// always land before the turn that wrote them is called over, so one that ended with words written
    /// since this look waits for the next.
    private func tellReaders(of sessionID: String) async {
        guard let path = await index.path(for: sessionID), let size = TranscriptIndex.statSize(path)
        else { return sayOver(sessionID) }
        tellOfTakingBack(sessionID, to: size)
        for (id, reader) in readers where reader.sessionID == sessionID {
            if size > reader.read {
                lastMoved = .now
                await tell(id, reader, whatGrewIn: path, to: size)
            }
            guard size > reader.read || reader.running != false else { continue }
            let running = await index.hasOpenTurn(sessionID)
            guard readers[id] != nil, running != reader.running,
                running || TranscriptIndex.statSize(path) == size
            else { continue }
            readers[id]?.running = running
            reader.events.yield(.status(running ? .running : .idle))
        }
    }

    /// Whoever had read further than the transcript reaches now holds words that were taken back. Said by
    /// whichever read finds it first, because the transcript may be longer than ever by the next look.
    private func tellOfTakingBack(_ sessionID: String, to size: Int) {
        for (id, reader) in readers where reader.sessionID == sessionID && size < reader.read {
            readers[id]?.read = size
            reader.events.yield(.resync)
        }
    }

    /// A transcript that was deleted or moved has no turn left to follow.
    private func sayOver(_ sessionID: String) {
        for (id, reader) in readers where reader.sessionID == sessionID && reader.running != false {
            readers[id]?.running = false
            reader.events.yield(.status(.idle))
        }
    }

    private func tell(_ id: UUID, _ reader: Reader, whatGrewIn path: String, to size: Int) async {
        guard
            let grown = await index.advanceReportingChanges(atPath: path, since: reader.read),
            readers[id]?.read == reader.read
        else { return }
        readers[id]?.read = size
        guard !grown.isRewritten else {
            reader.events.yield(.resync)
            return
        }
        if !grown.changed.isEmpty {
            for message in await mapped(reader.sessionID, grown.messages)
            where grown.changed.contains(message.source.id) {
                reader.events.yield(.messageUpserted(message.chat, replaceParts: true))
            }
        }
        let goal = await index.goal(atPath: path)?.client
        guard readers[id] != nil, reader.goal != .some(goal) else { return }
        readers[id]?.goal = .some(goal)
        reader.events.yield(.goal(goal))
    }

    private func tellAgentWatchers(moving rows: [TranscriptRow]) async {
        guard !agentWatchers.isEmpty else { return }
        let moving = Set(rows.lazy.filter(\.active).map(\.id))
        for (id, watcher) in agentWatchers
        where moving.contains(watcher.sessionID) || !watcher.live.isEmpty {
            let agents = await agents(watcher.sessionID)
            let live = agents.filter(\.isActive)
            guard agentWatchers[id] != nil, live != watcher.live else { continue }
            agentWatchers[id]?.live = live
            watcher.changes.yield(agents)
        }
    }

    /// A long conversation held in memory is tens of megabytes; one nobody has read for ten minutes
    /// is cheaper to read again than to keep. Asked by the look at the folder now and then, and by the
    /// next read of a chat while nobody is watching it.
    private func letGoOfTheUnread() async {
        await index.dropIdleFolds()
        let open = Set(readers.values.map(\.sessionID))
        held = held.filter { open.contains($0.key) || .now - $0.value.usedAt < TranscriptIndex.foldIdle }
        handedOver = handedOver.filter { .now - $0.value.at < Self.attachesWithin }
    }
}
