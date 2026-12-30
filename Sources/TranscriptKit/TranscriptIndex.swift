import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Darwin)
    import Darwin
#endif

/// Read-only view over `~/.claude/projects`: every Claude Code CLI transcript on this machine
/// becomes a listable, resumable session. One `.jsonl` file is one session — the CLI keeps a
/// stable session id across `--resume` and appends turns to the same file.
///
/// The one reader of those files: `tailscode-server` lists and streams a machine's terminal chats
/// through it, and an app on that machine reads them through it with no server at all, so a chat
/// says the same thing, under the same id, either way.
public actor TranscriptIndex {
    struct Entry: Sendable {
        var id: String
        var title: String
        var titledBy = TitleGiver.firstPrompt
        var directory: String?
        var model: String?
        /// The reasoning effort the last answer actually ran at, read from the transcript — the
        /// CLI records it per line, and a `/effort` typed into a terminal never reaches any
        /// stored session record.
        var effort: String?
        var createdAt: Date
        var updatedAt: Date
        var path: String
        /// Another chat ran this one for an answer of its own, so no list names it.
        var isErrand = false
        /// What the answer that closed the last turn began with; nil while a turn is open.
        var lastWords: String?
        /// The question an open turn has stopped at.
        var asks: OpenQuestion?
    }

    private struct CacheSlot {
        var mtime: Date
        var size: Int
        var entry: Entry?
        var contentDate: Date?
        var turnClosed = false
        /// The name last read for the conversation. A long stretch of work can push the record of it
        /// out of the tail for a while, and a chat does not lose its name to that.
        var name: ChatName?
    }

    public struct FoldState: Sendable {
        public var fold: TranscriptFold
        public var offset: Int
        var includeSidechain: Bool
        /// Which messages each advance changed and how far into the file it had read by then. Any
        /// reader may advance a fold, so the observer asks what changed past the byte it last saw
        /// rather than what the last advance changed, which another reader's advance would hide.
        private(set) var changes: [(end: Int, ids: Set<String>)] = []
        private static let changesKept = 256
        /// How long the file was when it had to be read from its beginning again, because it did not go
        /// on from where it had been read.
        fileprivate(set) var restartedAt = 0

        mutating func note(_ ids: Set<String>) {
            guard !ids.isEmpty else { return }
            changes.append((offset, ids))
            if changes.count > Self.changesKept { changes.removeFirst(changes.count - Self.changesKept) }
        }

        func changed(since known: Int) -> Set<String> {
            let known = isRewritten(since: known) ? 0 : known
            return changes.reduce(into: []) { all, change in
                if change.end > known { all.formUnion(change.ids) }
            }
        }

        /// Whether what a reader knew of the file up to `known` is not what it holds there now.
        func isRewritten(since known: Int) -> Bool { known > 0 && known < restartedAt }
    }

    private let root: URL
    private let defaultModel: @Sendable () -> String?
    private let findsMadeFiles: Bool
    private let ledger: WorkedLedger?
    private var cache: [String: CacheSlot] = [:]
    private var pathByID: [String: String] = [:]
    private var folds: [String: FoldState] = [:]
    private var foldOrder: [String] = []
    private var foldTouchedAt: [String: ContinuousClock.Instant] = [:]
    private var foldTasks: [String: Task<FoldState?, Never>] = [:]
    private static let foldCacheLimit = 24
    private var goalReads: [String: GoalRead] = [:]
    private var goalTasks: [String: Task<GoalRead, Never>] = [:]
    private var lastScanAt: ContinuousClock.Instant?
    private static let scanDebounce: Duration = .seconds(2)

    /// - Parameters:
    ///   - root: the folder Claude Code keeps its projects in.
    ///   - defaultModel: the model a conversation nothing has answered yet would run on. Nil from a
    ///     reader that cannot know, and the conversation then names none.
    ///   - findsMadeFiles: whether the files a call made are proved on disk (``MadeMedia``), which
    ///     looks outside `root`. A reader that was given only that folder says no.
    ///   - ledger: counts how long each conversation was worked in. Without one no row says.
    ///   - owners: the sessions a live CLI is serving right now, or nil when the machine cannot
    ///     say. Defaults to cannot-say, so an index that was not handed the machine's word
    ///     concludes nothing from it.
    public init(
        root: URL, defaultModel: @escaping @Sendable () -> String? = { nil },
        findsMadeFiles: Bool = true, ledger: WorkedLedger? = nil,
        owners: @escaping @Sendable () -> Set<String>? = { nil }
    ) {
        self.root = root
        self.defaultModel = defaultModel
        self.findsMadeFiles = findsMadeFiles
        self.ledger = ledger
        self.owners = owners
    }

    /// Every conversation under the root but the ones named, newest first. One that two projects hold
    /// a transcript of, as when it was resumed from another folder, is the one written last. A run
    /// another chat made for itself (`claude -p` from its shell) is left out; asked for by id it
    /// still opens.
    public func rows(
        excluding claimed: Set<String> = [], hidden: Set<String> = []
    ) -> [TranscriptRow] {
        scan()
        var listed = Set<String>()
        return cache.values
            .compactMap { slot -> TranscriptRow? in
                guard let entry = slot.entry, !claimed.contains(entry.id),
                    !hidden.contains(entry.id), !entry.isErrand
                else { return nil }
                return row(for: entry, turnClosed: slot.turnClosed)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .filter { listed.insert($0.id).inserted }
    }

    public func contains(_ id: String) -> Bool {
        if pathByID[id] == nil { scan() }
        return pathByID[id] != nil
    }

    public func path(for id: String) -> String? {
        if pathByID[id] == nil { scan() }
        return pathByID[id]
    }

    public func updatedAt(for id: String) -> Date? {
        guard let path = path(for: id) else { return nil }
        return Self.statMtime(path) ?? cache[path]?.mtime
    }

    /// Session ids whose transcript (or subagent sidecar files) were written to
    /// within the window — "someone (this bridge or an interactive CLI) is
    /// working in this session right now". Subagent activity matters: while a
    /// session fans work out to agents, its main transcript can stay quiet for
    /// minutes even though it is very much live.
    public func activeIDs(within seconds: TimeInterval) -> Set<String> {
        scan()
        let threshold = Date().addingTimeInterval(-seconds)
        var ids = Set<String>()
        for (path, slot) in cache {
            guard let entry = slot.entry else { continue }
            let lastContent = slot.contentDate ?? slot.mtime
            let turnOpen = !slot.turnClosed && lastContent > threshold
            if turnOpen || isSidecarActive(transcriptPath: path, after: threshold)
                || openFanoutAgents(transcriptPath: path) > 0
            {
                ids.insert(entry.id)
            }
        }
        return ids
    }

    /// Machine-wide "someone is working" signal: any session with an open turn
    /// or subagent sidecar activity within the window.
    public func anyActivity(within seconds: TimeInterval) -> Bool {
        !activeIDs(within: seconds).isEmpty
    }

    /// What the agents of each fanned-out session are doing right now, keyed by
    /// session id. Only sessions whose sidecars were written to recently are
    /// described: a client needs this to say *why* a session with a silent
    /// transcript is live, and reading meta files for quiet sessions would cost
    /// a directory walk per session per poll for nothing.
    public func agentActivity() -> [String: AgentActivity] {
        scan()
        let threshold = Date().addingTimeInterval(-Self.subagentActivityWindow)
        var activity: [String: AgentActivity] = [:]
        for (path, slot) in cache {
            guard let entry = slot.entry,
                isSidecarActive(transcriptPath: path, after: threshold)
                    || openFanoutAgents(transcriptPath: path) > 0,
                let detail = agentActivity(transcriptPath: path)
            else { continue }
            activity[entry.id] = detail
        }
        return activity
    }

    /// Whether a session has agents working for it right now.
    public func hasWorkingAgents(_ id: String) -> Bool {
        guard let path = path(for: id) else { return false }
        return isSidecarActive(
            transcriptPath: path, after: Date().addingTimeInterval(-Self.subagentActivityWindow))
            || openFanoutAgents(transcriptPath: path) > 0
    }

    private func agentActivity(transcriptPath: String) -> AgentActivity? {
        let threshold = Date().addingTimeInterval(-Self.subagentActivityWindow)
        let runThreshold = Date().addingTimeInterval(-Self.fanoutRunWindow)
        let heard = answers(transcriptPath: transcriptPath)
        let working = Self.sidecarFolders(transcriptPath: transcriptPath)
            .flatMap {
                subagents(
                    in: $0, threshold: threshold, runThreshold: runThreshold, answers: heard,
                    writtenAfter: min(threshold, runThreshold))
            }
            .filter(\.active)
        guard !working.isEmpty else { return nil }
        return AgentActivity(
            count: working.count,
            task: working.count == 1 ? working[0].title : nil)
    }

    /// The session a transcript belongs to: its own file name, or — for a
    /// subagent sidecar under `<sessionID>/subagents/` — the session that spawned it.
    public nonisolated static func sessionID(forTranscriptPath path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let components = url.pathComponents
        if let index = components.lastIndex(of: "subagents"), index > 0 {
            return components[index - 1]
        }
        return url.deletingPathExtension().lastPathComponent
    }

    /// Directories that can hold subagent transcripts: the session's
    /// `subagents/` dir plus one `workflows/<runID>/` level beneath it.
    public nonisolated static func sidecarDirs(transcriptPath: String) -> [URL] {
        sidecarFolders(transcriptPath: transcriptPath).map {
            URL(fileURLWithPath: $0.path, isDirectory: true)
        }
    }

    /// One folder that can hold subagent transcripts, and the workflow run it belongs to if any.
    struct SidecarFolder: Sendable {
        var path: String
        var runID: String?

        /// The agents whose transcripts lie here, each with when its file was last written.
        func agents() -> [SidecarFile] {
            TranscriptIndex.names(in: path).compactMap { name in
                guard name.hasPrefix("agent-"), name.hasSuffix(".jsonl"),
                    case let file = path + "/" + name, let written = TranscriptIndex.statMtime(file)
                else { return nil }
                let id = name.dropFirst("agent-".count).dropLast(".jsonl".count)
                return SidecarFile(id: String(id), path: file, written: written)
            }
        }
    }

    struct SidecarFile: Sendable {
        var id: String
        var path: String
        var written: Date
    }

    nonisolated static func sidecarFolders(transcriptPath: String) -> [SidecarFolder] {
        let name = transcriptPath.hasSuffix(".jsonl") ? transcriptPath.dropLast(".jsonl".count) : transcriptPath[...]
        let root = name + "/subagents"
        return [SidecarFolder(path: String(root))]
            + names(in: root + "/workflows").map {
                SidecarFolder(path: root + "/workflows/" + $0, runID: $0)
            }
    }

    /// Subagent sidecars for a session: one summary per `agent-*.jsonl` under
    /// `<sessionID>/subagents/` (including workflow runs), described by the
    /// sibling `.meta.json` the CLI writes alongside.
    public func sidecarAgents(for id: String) -> [SidecarAgent] {
        guard let transcriptPath = path(for: id) else { return [] }
        let threshold = Date().addingTimeInterval(-Self.subagentActivityWindow)
        let runThreshold = Date().addingTimeInterval(-Self.fanoutRunWindow)
        let heard = answers(transcriptPath: transcriptPath)
        return Self.sidecarFolders(transcriptPath: transcriptPath).flatMap { folder in
            subagents(
                in: folder, threshold: threshold, runThreshold: runThreshold, answers: heard)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    public static let subagentActivityWindow: TimeInterval = 90

    /// How long a fan-out whose ledger says agents are still out may go quiet and still be called
    /// alive. Ninety seconds is a tool's scale, not a run's: measured across every workflow run
    /// recorded on a working machine, a third of them go quiet for longer than that between
    /// writes while demonstrably still alive, and the longest such silence was near half an hour.
    /// The bound exists at all because a harness that died leaves its ledger unbalanced forever.
    static let fanoutRunWindow: TimeInterval = 30 * 60

    private var answerCache: [String: (offset: Int, answers: TranscriptAnswers)] = [:]
    private var progressCache: [String: SubagentProgress] = [:]
    private var journalCache: [String: (offset: Int, started: Set<String>, completed: Set<String>)] =
        [:]

    private var lastPruneAt: ContinuousClock.Instant?
    private static let pruneInterval: Duration = .seconds(60)

    /// These are parse-avoidance for files that only grow, so they hold ids for every
    /// session and sidecar ever polled. A machine left running for weeks reaches thousands; the
    /// sweep drops the ones whose file is gone and, past a ceiling, everything — a cold cache
    /// costs one scan, and one scan is what the incremental readers were built to survive.
    private func pruneParseCaches() {
        let now = ContinuousClock.now
        if let last = lastPruneAt, now - last < Self.pruneInterval { return }
        lastPruneAt = now
        let ceiling = 4_000
        func isThere<Value>(_ slot: (key: String, value: Value)) -> Bool { Self.statSize(slot.key) != nil }
        answerCache = answerCache.filter(isThere)
        progressCache = progressCache.filter(isThere)
        journalCache = journalCache.filter(isThere)
        agentCards = agentCards.filter(isThere)
        lastLineStamps = lastLineStamps.filter(isThere)
        if answerCache.count > ceiling { answerCache = [:] }
        if agentCards.count > ceiling { agentCards = [:] }
        if lastLineStamps.count > ceiling { lastLineStamps = [:] }
        if progressCache.count > ceiling { progressCache = [:] }
        if journalCache.count > ceiling { journalCache = [:] }
    }

    /// Incremental like ``answers(transcriptPath:)``: only appended bytes are parsed, so polling a
    /// fan-out of forty sidecars every few seconds costs what changed, not forty full files.
    private func progress(atPath path: String) -> SubagentProgress {
        var cached = progressCache[path] ?? SubagentProgress()
        guard let size = Self.statSize(path), size != cached.offset else { return cached }
        if !TranscriptLines.continues(path: path, from: cached.offset, size: size) { cached = SubagentProgress() }
        cached.offset = TranscriptLines.read(path: path, from: cached.offset, upTo: size) { lines in
            TranscriptParser.accumulateProgress(&cached, bytes: lines)
            return true
        }
        progressCache[path] = cached
        return cached
    }

    /// Everything this session's own records say about when its agents were heard back from:
    /// the parent transcript, and every sidecar written inside the horizon — an agent an agent
    /// spawned reports to the agent that spawned it, never to the parent, so its answer is in a
    /// sidecar. A sidecar that answered a nested agent wrote that answer after the nested agent's
    /// last line, so any answer that matters to a recent agent is in a recent file.
    private func answers(transcriptPath: String) -> TranscriptAnswers {
        var all = fileAnswers(atPath: transcriptPath)
        let horizon = Date().addingTimeInterval(-Self.activityWindow * 2)
        for folder in Self.sidecarFolders(transcriptPath: transcriptPath) {
            for agent in folder.agents() where agent.written > horizon {
                all.merge(fileAnswers(atPath: agent.path))
            }
        }
        return all
    }

    /// When one transcript last heard back from each call and each background task, and which
    /// calls it launched into the background — see ``TranscriptAnswers``.
    ///
    /// Incremental: only complete lines appended since the last call are read, and only lines
    /// carrying a result or a task notification are parsed. A full-file parse of a growing
    /// transcript on every poll starves the actor for minutes.
    private func fileAnswers(atPath path: String) -> TranscriptAnswers {
        var (offset, answers) = answerCache[path] ?? (0, TranscriptAnswers())
        guard let size = Self.statSize(path), size != offset else { return answers }
        if !TranscriptLines.continues(path: path, from: offset, size: size) {
            (offset, answers) = (0, TranscriptAnswers())
        }
        offset = TranscriptLines.read(path: path, from: offset, upTo: size) { lines in
            answers.merge(TranscriptParser.answers(in: lines))
            return true
        }
        answerCache[path] = (offset, answers)
        return answers
    }

    /// What an agent's `.meta.json` says of it: what it was sent to do, what kind of agent it is and
    /// the call that sent it.
    private struct AgentCard {
        var written: Date?
        var title: String?
        var agentType: String?
        var toolUseID: String?
    }

    private var agentCards: [String: AgentCard] = [:]

    /// The card of the agent whose transcript is at `path`, read again only when the CLI has written
    /// it again. An agent whose card gives it no errand goes by the first line it was sent.
    private func card(forAgentAt path: String) -> AgentCard {
        let meta = String(path.dropLast(".jsonl".count)) + ".meta.json"
        let written = Self.statMtime(meta)
        if let known = agentCards[path], known.written == written, known.title != nil { return known }
        var card = AgentCard(written: written)
        if written != nil, let data = FileManager.default.contents(atPath: meta),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            card.title = (object["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            card.agentType = object["agentType"] as? String
            card.toolUseID = (object["toolUseId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        card.title = card.title ?? TranscriptParser.firstUserPromptLine(atPath: path)
        agentCards[path] = card
        return card
    }

    private var lastLineStamps: [String: (size: Int, stamp: Date?)] = [:]

    /// The CLI's own stamp on a sidecar's last line, re-read only when the file has grown. The
    /// answer that ends an agent is stamped by the same clock after that line is written, so the
    /// two order exactly; a file's mtime lands a few milliseconds after either and does not.
    private func lastLineStamp(atPath path: String) -> Date? {
        let size = Self.statSize(path) ?? 0
        if let known = lastLineStamps[path], known.size == size { return known.stamp }
        let stamp = TranscriptParser.lastContentDate(atPath: path)
        lastLineStamps[path] = (size, stamp)
        return stamp
    }

    /// Where the machine's word on which sessions a live CLI is serving comes from.
    private let owners: @Sendable () -> Set<String>?
    private var ownersRead: (at: ContinuousClock.Instant, ids: Set<String>?)?
    private static let ownersDebounce: Duration = .seconds(2)

    /// Whether no live CLI is serving this session, as far as the machine can say. Background
    /// agents and workflow runs live inside the CLI that launched them, so once no process holds
    /// the session they are gone — whatever their ledger still says and however recently they
    /// wrote. Nil from the source means the machine cannot say, and nothing is concluded from it.
    private func isOwnerless(_ sessionID: String) -> Bool {
        let now = ContinuousClock.now
        if ownersRead == nil || now - (ownersRead?.at ?? now) > Self.ownersDebounce {
            ownersRead = (now, owners())
        }
        guard let ids = ownersRead?.ids else { return false }
        return !ids.contains(sessionID)
    }

    /// Whether an agent that has not reported back is still out. It is not when the parent's
    /// answer came after its last line; it is not when it was a background agent or a fan-out's
    /// and no live CLI serves the session any more.
    private func isOut(
        _ agent: SidecarFile, inRun: Bool, lastWrite: Date, answers: TranscriptAnswers,
        sessionID: String
    ) -> Bool {
        let toolUseID = card(forAgentAt: agent.path).toolUseID
        if answers.answered(agentID: agent.id, toolUseID: toolUseID, since: lastWrite) {
            return false
        }
        let background = inRun || answers.launched(agentID: agent.id, toolUseID: toolUseID)
        return !(background && isOwnerless(sessionID))
    }

    /// The newest write across a session's sidecars, twice: every file, and only the agents
    /// still out. The first says whether the session is worth looking at closely; the second is
    /// the one that means work is out. Only files written inside the horizon are judged —
    /// anything older is past every window a caller asks about, and judging it would read a meta
    /// file per agent the session ever spawned.
    private func sidecarWrites(transcriptPath: String) -> (any: Date?, unanswered: Date?) {
        let horizon = Date().addingTimeInterval(-Self.activityWindow * 2)
        let sessionID = Self.sessionID(forTranscriptPath: transcriptPath)
        var any: Date?
        var unanswered: Date?
        var heard: TranscriptAnswers?
        for folder in Self.sidecarFolders(transcriptPath: transcriptPath) {
            var finished: Set<String>?
            for agent in folder.agents() {
                any = max(any ?? agent.written, agent.written)
                if agent.written > horizon {
                    finished = finished ?? journalLedger(in: folder.path).completed
                    if finished?.contains(agent.id) == true { continue }
                    heard = heard ?? answers(transcriptPath: transcriptPath)
                    let out = isOut(
                        agent, inRun: folder.runID != nil,
                        lastWrite: lastLineStamp(atPath: agent.path) ?? agent.written,
                        answers: heard ?? TranscriptAnswers(), sessionID: sessionID)
                    if !out { continue }
                }
                unanswered = max(unanswered ?? agent.written, agent.written)
            }
        }
        return (any, unanswered)
    }

    /// What a fan-out's own journal records: which agents it started, and which have reported a
    /// result. The difference is a timestamp-free proof that work is still out — the only one
    /// available for a workflow agent, which has no spawning Task tool call in the parent
    /// transcript to resolve against.
    ///
    /// Incremental like ``answers(transcriptPath:)``: a journal is append-only and this is asked
    /// for on every subagent poll, so only the bytes since the last look are parsed. A line
    /// already recorded stays recorded.
    private func journalLedger(in folder: String) -> (started: Set<String>, completed: Set<String>) {
        let path = folder + "/journal.jsonl"
        var (offset, started, completed) = journalCache[path] ?? (0, [], [])
        guard let size = Self.statSize(path) else { return (started, completed) }
        if size < offset { (offset, started, completed) = (0, [], []) }
        guard size > offset else { return (started, completed) }
        offset = TranscriptLines.read(path: path, from: offset, upTo: size, includingTail: true) { lines in
            TranscriptLines.forEach(in: lines) { line in
                guard let object = TranscriptLines.object(line), let agentID = object["agentId"] as? String
                else { return true }
                switch object["type"] as? String {
                case "started": started.insert(agentID)
                case "result": completed.insert(agentID)
                default: break
                }
                return true
            }
            return true
        }
        journalCache[path] = (offset, started, completed)
        return (started, completed)
    }

    /// The file the harness writes only once a run has ended. Its absence is a one-`stat` proof
    /// that the run has not.
    nonisolated static func completionMarker(transcriptPath: String, runID: String) -> String? {
        guard transcriptPath.hasSuffix(".jsonl") else { return nil }
        return String(transcriptPath.dropLast(".jsonl".count)) + "/workflows/\(runID).json"
    }

    /// How many agents a session's fan-outs still have out.
    ///
    /// A background run is the one kind of work whose parent turn genuinely closes at second one —
    /// the launch answers within milliseconds and the model stops speaking — so neither of the two
    /// mtime facts liveness was built on can see it: the parent's turn is closed, and a run whose
    /// agents are thinking writes nothing for minutes at a time. The run's own ledger can, and it
    /// says so without a clock. The window is only the bound on a harness that died mid-run.
    private func unfinishedFanoutAgents(transcriptPath: String) -> Int {
        let threshold = Date().addingTimeInterval(-Self.fanoutRunWindow)
        var open = 0
        for folder in Self.sidecarFolders(transcriptPath: transcriptPath) {
            guard let runID = folder.runID else { continue }
            if let marker = Self.completionMarker(transcriptPath: transcriptPath, runID: runID),
                Self.statMtime(marker) != nil
            {
                continue
            }
            let ledger = journalLedger(in: folder.path)
            let unfinished = ledger.started.subtracting(ledger.completed)
            guard !unfinished.isEmpty else { continue }
            guard let latest = Self.newestJSONL(in: folder.path), latest > threshold else { continue }
            guard !isOwnerless(Self.sessionID(forTranscriptPath: transcriptPath)) else { continue }
            open += unfinished.count
        }
        return open
    }

    nonisolated private static func newestJSONL(in folder: String) -> Date? {
        names(in: folder).filter { $0.hasSuffix(".jsonl") }.compactMap { statMtime(folder + "/" + $0) }.max()
    }

    /// The names in a folder but the hidden ones, by the calls a folder is read with. The scan asks
    /// this of every folder on the machine every couple of seconds, and a URL with its properties for
    /// each name is most of what that used to cost.
    nonisolated static func names(in folder: String) -> [String] {
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
            }
            if !name.hasPrefix(".") { names.append(name) }
        }
        return names
    }

    /// - Parameters:
    ///   - runThreshold: the scale a *fan-out's* agent is judged on. An agent the run's own journal
    ///     started and has no result for is out until the journal says otherwise, however long it
    ///     thinks; the tool-scale `threshold` is for the agents no ledger accounts for.
    ///   - writtenAfter: leaves out the agents whose files have not been written since, for a caller
    ///     that only wants the ones at work. No line in such a file is newer than the file.
    private func subagents(
        in folder: SidecarFolder, threshold: Date, runThreshold: Date, answers: TranscriptAnswers,
        writtenAfter: Date = .distantPast
    ) -> [SidecarAgent] {
        let agents = folder.agents().filter { $0.written > writtenAfter }
        guard !agents.isEmpty else { return [] }
        let ledger = journalLedger(in: folder.path)
        return agents.map { agent in
            let lastContent = lastLineStamp(atPath: agent.path) ?? agent.written
            let card = card(forAgentAt: agent.path)
            let completed =
                ledger.completed.contains(agent.id)
                || answers.answered(agentID: agent.id, toolUseID: card.toolUseID, since: lastContent)
            let active =
                !completed
                && lastContent > (ledger.started.contains(agent.id) ? runThreshold : threshold)
                && isOut(
                    agent, inRun: folder.runID != nil, lastWrite: lastContent, answers: answers,
                    sessionID: Self.sessionID(forTranscriptPath: agent.path))
            var summary = SidecarAgent(
                id: agent.id, title: card.title ?? "Agent", agentType: card.agentType,
                toolUseID: card.toolUseID, updatedAt: lastContent, active: active, completed: completed)
            summary.runID = folder.runID
            if active {
                let progress = progress(atPath: agent.path)
                summary.startedAt = progress.startedAt
                summary.toolCount = progress.toolCount > 0 ? progress.toolCount : nil
                summary.currentTool = progress.currentTool
                summary.todosDone = progress.todosTotal != nil ? progress.todosDone : nil
                summary.todosTotal = progress.todosTotal
                summary.currentTodo = progress.currentTodo
            }
            return summary
        }
    }

    public func subagentMessages(sessionID: String, agentID: String) async -> [Message]? {
        guard let transcriptPath = path(for: sessionID),
            agentID.allSatisfy({ $0.isLetter || $0.isNumber })
        else { return nil }
        for folder in Self.sidecarFolders(transcriptPath: transcriptPath) {
            let file = folder.path + "/agent-\(agentID).jsonl"
            if Self.statSize(file) != nil {
                return await foldedMessages(atPath: file, includeSidechain: true)
            }
        }
        return nil
    }

    /// The picture a tool call handed the model, recovered from the transcript when the file it
    /// read no longer exists — a screenshot written to `/tmp` rarely outlives the turn, and a
    /// conversation has to keep showing what it was talking about. Searches the session's own
    /// transcript first, then its subagent sidecars: a picture a subagent looked at is docked in
    /// the conversation that spawned it.
    ///
    /// It says when the model was shown it, so a file rewritten since can be told from the picture
    /// this call looked at.
    public func imageBytes(session: String, toolID: String) async -> (
        data: Data, mime: String, at: Date?
    )? {
        if pathByID[session] == nil { scan() }
        guard let path = pathByID[session] else { return nil }
        let size = fileSize(path)
        if let known = imageOffsets[session], let mark = known.offsets[toolID],
            let found = TranscriptImage.bytes(
                transcriptPath: mark.path, toolID: toolID, at: mark.offset)
        {
            return (found.data, found.mime, found.at)
        }
        if let known = imageOffsets[session], known.size == size { return nil }
        let sidecars = Self.sidecarFolders(transcriptPath: path)
        let mapped = await Task.detached(priority: .userInitiated) {
            var offsets: [String: (path: String, offset: UInt64)] = [:]
            for (id, offset) in TranscriptImage.index(transcriptPath: path) {
                offsets[id] = (path, offset)
            }
            for agent in sidecars.flatMap({ $0.agents() }) {
                for (id, offset) in TranscriptImage.index(transcriptPath: agent.path)
                where offsets[id] == nil {
                    offsets[id] = (agent.path, offset)
                }
            }
            return offsets
        }.value
        imageOffsets[session] = (size: size, offsets: mapped)
        pruneImageOffsets()
        guard let mark = mapped[toolID] else { return nil }
        return TranscriptImage.bytes(transcriptPath: mark.path, toolID: toolID, at: mark.offset)
            .map { ($0.data, $0.mime, $0.at) }
    }

    /// Where every picture of a conversation sits in the files that hold it. Built by one scan and
    /// spent by every later tap: a gallery is a walk through pictures the transcript already
    /// mentioned. A transcript only grows, so a picture found once is still where it was; a new turn's
    /// pictures are past the end of what was mapped, and asking for one maps it again.
    private var imageOffsets: [String: (size: UInt64, offsets: [String: (path: String, offset: UInt64)])] = [:]

    private func pruneImageOffsets() {
        guard imageOffsets.count > 24 else { return }
        imageOffsets = [:]
    }

    private func fileSize(_ path: String) -> UInt64 {
        UInt64(Self.statSize(path) ?? 0)
    }

    /// What each transcript's most recent answer ran with, for the stored sessions whose records
    /// were written when they were created and never hear about a `/model` typed into a terminal.
    public func transcriptSettings() -> [String: TranscriptSettings] {
        scan()
        var settings: [String: TranscriptSettings] = [:]
        for slot in cache.values {
            guard let entry = slot.entry, entry.model != nil || entry.effort != nil else { continue }
            settings[entry.id] = TranscriptSettings(model: entry.model, effort: entry.effort)
        }
        return settings
    }

    /// What each settled conversation's last answer began with, for the stored sessions whose
    /// records hold no words at all.
    public func transcriptLastWords() -> [String: String] {
        scan()
        var words: [String: String] = [:]
        for slot in cache.values {
            guard let entry = slot.entry, let said = entry.lastWords else { continue }
            words[entry.id] = said
        }
        return words
    }

    public func transcriptSettings(for id: String) -> TranscriptSettings? {
        guard let path = path(for: id), let entry = cache[path]?.entry else { return nil }
        guard entry.model != nil || entry.effort != nil else { return nil }
        return TranscriptSettings(model: entry.model, effort: entry.effort)
    }

    public struct AnalyticsSource: Sendable {
        public var path: String
        public var id: String
        public var title: String
        public var directory: String?
        public var createdAt: Date
        public var mtime: Date
        public var size: Int
    }

    /// Every transcript on the machine with just enough identity to aggregate it — the
    /// analytics walk decides for itself which files are worth opening.
    public func analyticsSources() -> [AnalyticsSource] {
        scan()
        return cache.compactMap { path, slot in
            guard let entry = slot.entry else { return nil }
            return AnalyticsSource(
                path: path, id: entry.id, title: entry.title, directory: entry.directory,
                createdAt: entry.createdAt, mtime: slot.mtime, size: slot.size)
        }
    }

    /// When each conversation last moved: its newest timestamped line, the date a discovered chat
    /// already wears, and never the file's. The CLI files its bookkeeping — `last-prompt`,
    /// `cost-state`, `mode` and the like, none of it timestamped — whenever a process leaves a
    /// session, so a process reaped half an hour after the last word moved its chat half an hour up
    /// the list, and a restart of this service moved every chat it had a process for to the top.
    public func transcriptDates() -> [String: Date] {
        scan()
        var dates: [String: Date] = [:]
        for slot in cache.values {
            guard let entry = slot.entry else { continue }
            dates[entry.id] = entry.updatedAt
        }
        return dates
    }

    /// Whether the conversation's own turn is open on disk: the transcript was written within the
    /// activity window and its last turn has not closed. Narrower than ``isWriting(_:within:)``,
    /// which also counts agents working for the session after its own turn settled.
    public func hasOpenTurn(_ id: String) -> Bool {
        guard let path = path(for: id) else { return false }
        let threshold = Date().addingTimeInterval(-Self.activityWindow)
        guard let content = TranscriptParser.lastContentDate(atPath: path), content > threshold
        else { return false }
        return !TranscriptParser.isTurnClosed(atPath: path)
    }

    /// True when the transcript (or its subagent sidecars) was written within
    /// the window — someone's process is actively working in the session. A caller that knows
    /// whose agents are writing the sidecars leaves them out with `countingSidecars: false`.
    public func isWriting(
        _ id: String, within seconds: TimeInterval, countingSidecars: Bool = true
    ) -> Bool {
        guard let path = path(for: id) else { return false }
        let threshold = Date().addingTimeInterval(-seconds)
        if let content = TranscriptParser.lastContentDate(atPath: path), content > threshold {
            return true
        }
        return countingSidecars && isSidecarActive(transcriptPath: path, after: threshold)
    }

    private func isSidecarActive(transcriptPath: String, after threshold: Date) -> Bool {
        guard let latest = sidecarLatest(transcriptPath: transcriptPath) else { return false }
        return latest > threshold
    }

    private struct SidecarProbe {
        /// The newest write by an agent the parent has not heard back from.
        var latest: Date?
        /// The newest write by any agent, answered or not — what keeps a session warm, because
        /// an answered agent that picks itself back up appends to a file it already has and
        /// stamps no directory.
        var written: Date?
        var openAgents: Int
        var dirStamps: [String: Date]
        var journalSizes: [String: Int]
        var checkedAt: ContinuousClock.Instant
        var walkedAt: ContinuousClock.Instant
    }

    private var sidecarProbes: [String: SidecarProbe] = [:]
    private static let sidecarProbeDebounce: Duration = .milliseconds(900)
    private static let sidecarColdRecheck: Duration = .seconds(120)

    /// Latest write by an agent the parent has not heard back from, memoized so the sweep's
    /// several askers per second cost one directory walk only where agents might actually be
    /// working. A repeat inside the debounce answers from the cache outright — the same sweep asks
    /// through `activeIDs`, the listing and the agent scan, and the answer cannot have changed
    /// between them. A session whose sidecars wrote recently is re-walked every time: those are
    /// few, and their file mtimes are the very signal being read. A cold session — most of the
    /// machine, forever — is trusted while its sidecar directories' own mtimes stand still,
    /// because a new agent means a new file and a new file stamps its directory. The slow recheck
    /// backstops the one write no directory mtime can betray (an old file appended with no new
    /// neighbour), so even that heals inside two minutes.
    private func sidecarLatest(transcriptPath: String) -> Date? {
        probe(transcriptPath: transcriptPath).latest
    }

    /// How many agents this session's fan-outs still have out, from the same memoized walk.
    private func openFanoutAgents(transcriptPath: String) -> Int {
        probe(transcriptPath: transcriptPath).openAgents
    }

    /// A journal that grew is work that happened, whatever the directory mtimes say: an agent
    /// appending to a file it already created stamps nothing, and a run whose last write was
    /// minutes ago is cold by the sidecar rule while still very much alive. Reading the ledgers'
    /// sizes costs one `stat` each and is what keeps a cold-trusted probe from outliving the truth.
    ///
    /// Read off the workflow run directories the stamps already found, one `stat` each: a
    /// transcript with no sidecar directory has no journal, and that is nearly every transcript on
    /// the machine, asked about every second.
    nonisolated private static func journalSizes(besides stamps: [String: Date]) -> [String: Int] {
        var sizes: [String: Int] = [:]
        for dir in stamps.keys where !dir.hasSuffix("/subagents") {
            let path = dir + "/journal.jsonl"
            if let size = statSize(path) { sizes[path] = size }
        }
        return sizes
    }

    private func probe(transcriptPath: String) -> SidecarProbe {
        let now = ContinuousClock.now
        if let probe = sidecarProbes[transcriptPath] {
            if now - probe.checkedAt < Self.sidecarProbeDebounce { return probe }
            let warm =
                probe.openAgents > 0
                || probe.written.map {
                    Date().timeIntervalSince($0) < Self.subagentActivityWindow * 3
                } ?? false
            if !warm, now - probe.walkedAt < Self.sidecarColdRecheck,
                case let stamps = Self.sidecarDirStamps(transcriptPath: transcriptPath),
                stamps == probe.dirStamps,
                Self.journalSizes(besides: stamps) == probe.journalSizes
            {
                sidecarProbes[transcriptPath]?.checkedAt = now
                return probe
            }
        }
        let stamps = Self.sidecarDirStamps(transcriptPath: transcriptPath)
        let writes: (any: Date?, unanswered: Date?) =
            stamps.isEmpty ? (nil, nil) : sidecarWrites(transcriptPath: transcriptPath)
        let fresh = SidecarProbe(
            latest: writes.unanswered, written: writes.any,
            openAgents: stamps.isEmpty ? 0 : unfinishedFanoutAgents(transcriptPath: transcriptPath),
            dirStamps: stamps,
            journalSizes: Self.journalSizes(besides: stamps),
            checkedAt: now, walkedAt: now)
        sidecarProbes[transcriptPath] = fresh
        return fresh
    }

    /// The sessions whose fan-outs still have agents out, keyed like the rest of the sweep. Read
    /// from the same memoized probe, so asking costs nothing the sweep was not already paying.
    public func openFanoutIDs() -> Set<String> {
        scan()
        var ids = Set<String>()
        for (id, path) in pathByID where openFanoutAgents(transcriptPath: path) > 0 {
            ids.insert(id)
        }
        return ids
    }

    /// The memoized probe for every known session at once, keyed by session id — one actor call
    /// for the observer's whole agent sweep instead of one uncached walk per session per tick.
    public func sidecarLatestsByID() -> [String: Date] {
        scan()
        var latests: [String: Date] = [:]
        for (id, path) in pathByID {
            if let latest = sidecarLatest(transcriptPath: path) { latests[id] = latest }
        }
        return latests
    }

    /// The mtimes of the directories that can hold this session's sidecars — the cheap question
    /// whose answer changes whenever an agent file is created or removed. Empty means the session
    /// has never fanned out, which is most sessions and costs exactly one `stat`.
    nonisolated private static func sidecarDirStamps(transcriptPath: String) -> [String: Date] {
        guard transcriptPath.hasSuffix(".jsonl") else { return [:] }
        let root = String(transcriptPath.dropLast(".jsonl".count)) + "/subagents"
        var stamps: [String: Date] = [:]
        guard let rootStamp = statMtime(root) else { return stamps }
        stamps[root] = rootStamp
        let workflows = root + "/workflows"
        for run in names(in: workflows) {
            let dir = workflows + "/" + run
            if let stamp = statMtime(dir) { stamps[dir] = stamp }
        }
        return stamps
    }

    /// One `stat` and nothing else: the probes run hundreds of times a second across the whole
    /// machine, and Foundation's attribute dictionaries are the cost being avoided.
    public nonisolated static func statMtime(_ path: String) -> Date? {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        #if os(Linux)
            let seconds = status.st_mtim
        #else
            let seconds = status.st_mtimespec
        #endif
        return Date(
            timeIntervalSince1970: TimeInterval(seconds.tv_sec)
                + TimeInterval(seconds.tv_nsec) / 1_000_000_000)
    }

    /// A transcript's date and size from one `stat`. The scan asks this of every transcript every
    /// two seconds, and `URL.resourceValues` costs a few hundred times as much for the same two
    /// numbers, most of an idle bridge's CPU.
    nonisolated static func statMtimeAndSize(_ path: String) -> (Date, Int)? {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        #if os(Linux)
            let seconds = status.st_mtim
        #else
            let seconds = status.st_mtimespec
        #endif
        let mtime = Date(
            timeIntervalSince1970: TimeInterval(seconds.tv_sec)
                + TimeInterval(seconds.tv_nsec) / 1_000_000_000)
        return (mtime, Int(status.st_size))
    }

    nonisolated static func isDirectory(_ path: String) -> Bool {
        var status = stat()
        return stat(path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFDIR
    }

    public nonisolated static func statSize(_ path: String) -> Int? {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        return Int(status.st_size)
    }

    /// One conversation whole, for display or adoption. Incremental: only bytes appended since
    /// the last fetch are read and folded.
    public func conversation(_ id: String) async -> TranscriptConversation? {
        if pathByID[id] == nil { scan() }
        guard let path = pathByID[id], let slot = cache[path], let entry = slot.entry else {
            return nil
        }
        let messages = await foldedMessages(atPath: path)
        return conversation(entry, messages: messages)
    }

    private func conversation(_ entry: Entry, messages: [Message]) -> TranscriptConversation {
        TranscriptConversation(
            id: entry.id, title: entry.title, titledBy: entry.titledBy, directory: entry.directory,
            model: entry.model ?? defaultModel(), effort: entry.effort,
            createdAt: entry.createdAt, updatedAt: entry.updatedAt, messages: messages)
    }

    /// The end of a conversation this machine holds only as a transcript, read off the end of the
    /// file: from the first prompt in the last megabytes on, wearing the ids the whole fold gives
    /// the same messages. Nil when the transcript is short, already folded, or one enormous turn,
    /// in all of which reading it whole is the way.
    public func recentConversation(_ id: String) async -> TranscriptConversation? {
        guard let path = path(for: id), folds[path] == nil, let entry = cache[path]?.entry,
            let size = Self.statSize(path), size > Self.tailWindows[0]
        else { return nil }
        let looks = findsMadeFiles
        let messages = await Task.detached(priority: .userInitiated) {
            Self.recentMessages(atPath: path, size: size, sessionID: id, findsMadeFiles: looks)
        }.value
        guard let messages else { return nil }
        return conversation(entry, messages: messages)
    }

    static let tailWindows = [1 << 20, 8 << 20]

    nonisolated static func recentMessages(
        atPath path: String, size: Int, sessionID: String, findsMadeFiles: Bool = true
    ) -> [Message]? {
        for window in tailWindows where window < size {
            var fold = TranscriptFold(sessionID: sessionID, findsMadeFiles: findsMadeFiles)
            _ = fold.consume(path: path, from: size - window, upTo: size, skippingCutLine: true)
            let messages = fold.snapshot
            if let prompt = messages.firstIndex(where: { $0.role == .user && $0.notice == nil }),
                messages.count - prompt >= 2
            {
                return Array(messages[prompt...])
            }
        }
        return nil
    }

    /// Messages folded from a transcript, served from a per-path incremental cache: the fold
    /// state persists between calls and only appended bytes are read and parsed. The read+parse
    /// runs off the actor, so a large first parse never blocks other index consumers.
    func foldedMessages(atPath path: String, includeSidechain: Bool = false) async -> [Message] {
        await advanceFold(atPath: path, includeSidechain: includeSidechain)?.fold.snapshot ?? []
    }

    /// Fold state advanced to end-of-file, handed to the watcher so tailing continues from the
    /// bytes history parsing already consumed instead of re-reading the whole file.
    public func foldHandoff(atPath path: String) async -> FoldState? {
        await advanceFold(atPath: path, includeSidechain: false)
    }

    /// Transcript paths keyed by session id — the observer's sweep list.
    public func pathsByID() -> [String: String] {
        scan()
        return pathByID
    }

    /// Advances the fold over appended bytes and reports exactly which messages the bytes past
    /// `known` changed, so the observer publishes precise upserts instead of re-sending a
    /// transcript. A transcript nothing has read lately is folded from its beginning to get
    /// there, and what lies before `known` is history every client already has: reported as
    /// changed, one line typed into an old chat sent the whole conversation to every open app.
    ///
    /// `isRewritten` says that the bytes before `known` are other ones by now: everything is changed
    /// then, and messages a client holds may be gone.
    public func advanceReportingChanges(atPath path: String, since known: Int = 0)
        async -> (messages: [Message], changed: Set<String>, isRewritten: Bool)?
    {
        guard let state = await advanceFold(atPath: path, includeSidechain: false, known: known)
        else { return nil }
        return (state.fold.snapshot, state.changed(since: known), state.isRewritten(since: known))
    }

    /// The session's current `/goal`, without folding its transcript (see ``GoalRead``).
    public func goal(for id: String) async -> GoalStatus? {
        if pathByID[id] == nil { scan() }
        guard let path = pathByID[id] else { return nil }
        return await goal(atPath: path)
    }

    /// Reads of one transcript wait for the one before them, so a burst of them searches a long
    /// file once.
    public func goal(atPath path: String) async -> GoalStatus? {
        let previous = goalTasks[path]
        let task = Task<GoalRead, Never> { [weak self] in
            _ = await previous?.value
            return await self?.advanceGoal(atPath: path) ?? GoalRead()
        }
        goalTasks[path] = task
        return await task.value.goal
    }

    private func advanceGoal(atPath path: String) async -> GoalRead {
        let prior = goalReads[path] ?? GoalRead()
        guard Self.statSize(path) != prior.offset else { return prior }
        let read = await Task.detached(priority: .userInitiated) {
            var next = prior
            next.advance(atPath: path)
            return next
        }.value
        goalReads[path] = read
        return read
    }

    /// When the conversation last said something, if that is later than `date`: what a stored
    /// conversation asks before reading its transcript again. The file's own date is asked first
    /// because it is one `stat`, and never believed alone: a process leaving the session writes
    /// its bookkeeping half an hour after the last word, and taking that for a newer conversation
    /// re-read the whole transcript on every open.
    public func lastSaid(_ id: String, after date: Date) -> Date? {
        guard let path = path(for: id), let written = Self.statMtime(path), written > date,
            let said = TranscriptParser.lastContentDate(atPath: path), said > date
        else { return nil }
        return said
    }

    /// The end of a stored conversation as its transcript has it, for words the store never heard:
    /// off the end of the file unless the whole is short or already in memory. Nil when that end is
    /// one enormous turn, which only folding hundreds of megabytes would answer; the store's own end
    /// then stands until the read of the whole.
    public func end(of id: String) async -> [Message]? {
        guard let path = path(for: id), let size = Self.statSize(path) else { return nil }
        if folds[path] != nil || size <= Self.tailWindows[0] { return await conversation(id)?.messages }
        return await recentConversation(id)?.messages
    }

    /// Serialized per path by chaining onto the previous advance — never by
    /// polling a shared slot, which can livelock the actor when a waiter
    /// re-checks faster than the owner's continuation clears it.
    private func advanceFold(
        atPath path: String, includeSidechain: Bool, known: Int = 0
    ) async -> FoldState? {
        let previous = foldTasks[path]
        let task = Task<FoldState?, Never> { [weak self] in
            _ = await previous?.value
            return await self?.performAdvance(
                path: path, includeSidechain: includeSidechain, known: known)
        }
        foldTasks[path] = task
        return await task.value
    }

    private func performAdvance(
        path: String, includeSidechain: Bool, known: Int
    ) async -> FoldState? {
        let prior = folds[path].flatMap { $0.includeSidechain == includeSidechain ? $0 : nil }
        let looks = findsMadeFiles
        let parse = Task.detached(priority: .userInitiated) {
            Self.advance(
                prior, path: path, includeSidechain: includeSidechain, findsMadeFiles: looks,
                known: known)
        }
        let state = await parse.value
        if let state {
            folds[path] = state
            touchFold(path)
        } else {
            dropFold(path)
        }
        return state
    }

    private nonisolated static func advance(
        _ prior: FoldState?, path: String, includeSidechain: Bool, findsMadeFiles: Bool, known: Int
    ) -> FoldState? {
        guard let size = statSize(path) else { return nil }
        let empty = FoldState(
            fold: TranscriptFold(
                includeSidechain: includeSidechain, sessionID: sessionID(forTranscriptPath: path),
                findsMadeFiles: findsMadeFiles),
            offset: 0,
            includeSidechain: includeSidechain)
        var state = prior ?? empty
        let read = prior?.offset ?? known
        if size != read, !TranscriptLines.continues(path: path, from: read, size: size) {
            state = empty
            state.restartedAt = size
        }
        for end in [min(known, size), size] where end > state.offset {
            let advanced = state.fold.consume(path: path, from: state.offset, upTo: end)
            state.offset += advanced.read
            state.note(advanced.changed)
        }
        return state
    }

    private func touchFold(_ path: String) {
        foldOrder.removeAll { $0 == path }
        foldOrder.append(path)
        foldTouchedAt[path] = .now
        while foldOrder.count > Self.foldCacheLimit {
            dropFold(foldOrder[0])
        }
    }

    private func dropFold(_ path: String) {
        folds[path] = nil
        foldTasks[path] = nil
        foldTouchedAt[path] = nil
        foldOrder.removeAll { $0 == path }
    }

    /// How long a transcript's fold is kept after the last time anything read it.
    public static let foldIdle: Duration = .seconds(600)

    /// Lets go of the folds nothing has read within `idle`, and says whether it let go of any. A
    /// fold of a long conversation holds tens of megabytes, and one read once an hour ago is
    /// cheaper to fold again than to keep; a conversation that is moving is read every few seconds
    /// and never goes.
    @discardableResult
    public func dropIdleFolds(idle: Duration = TranscriptIndex.foldIdle) -> Bool {
        let now = ContinuousClock.now
        let idlePaths = foldOrder.filter { path in
            foldTouchedAt[path].map { now - $0 >= idle } ?? true
        }
        idlePaths.forEach(dropFold)
        return !idlePaths.isEmpty
    }

    public static let activityWindow: TimeInterval = 180

    /// How long an unanswered question is taken for one somebody may still answer: a long weekend.
    /// A terminal closed on a question never says so, and its transcript asks for good.
    public static let questionWindow: TimeInterval = 3 * 24 * 3600

    /// Model and effort come from the transcript's own last answer, never from the server
    /// default: a session the CLI switched with `/model` or `/effort` must not keep advertising
    /// what it was started with.
    private func row(for entry: Entry, turnClosed: Bool) -> TranscriptRow {
        let threshold = Date().addingTimeInterval(-Self.activityWindow)
        let turnOpen = !turnClosed && entry.updatedAt > threshold
        let active =
            turnOpen
            || isSidecarActive(transcriptPath: entry.path, after: threshold)
            || openFanoutAgents(transcriptPath: entry.path) > 0
        let agents = active ? agentActivity(transcriptPath: entry.path) : nil
        let work = ledger?.work(atPath: entry.path)?.reading(turnOpen: turnOpen)
        return TranscriptRow(
            id: entry.id,
            title: entry.title,
            directory: entry.directory,
            model: entry.model ?? defaultModel(),
            effort: entry.effort,
            createdAt: entry.createdAt,
            updatedAt: entry.updatedAt,
            active: active,
            turnOpen: turnOpen,
            agents: agents?.count,
            agentTask: agents?.task,
            lastWords: active ? nil : entry.lastWords,
            asks: entry.updatedAt.timeIntervalSinceNow > -Self.questionWindow ? entry.asks : nil,
            workedSeconds: work?.seconds, turnStartedAt: work?.turnStartedAt)
    }

    /// A lookup for a session that has no transcript yet — every freshly created chat, until its
    /// first turn lands — misses `pathByID` and used to walk all of `~/.claude/projects` per
    /// request: two hundred stats twice per `GET /sessions/:id`, seconds of latency for a session
    /// that is empty by definition. A scan that just ran is still the truth for the next moment,
    /// so repeats inside the window are free; the watcher's sweep outruns the window anyway.
    private func scan() {
        if let last = lastScanAt, ContinuousClock.now - last < Self.scanDebounce { return }
        lastScanAt = ContinuousClock.now
        guard Self.isDirectory(root.path) else { return }
        var seen = Set<String>()
        var changed: [Look] = []
        for project in Self.names(in: root.path) {
            let folder = root.path + "/" + project
            for name in Self.names(in: folder) where name.hasSuffix(".jsonl") {
                let id = String(name.dropLast(".jsonl".count))
                guard UUID(uuidString: id) != nil else { continue }
                let path = folder + "/" + name
                seen.insert(path)
                if let look = look(at: path, id: id) { changed.append(look) }
            }
        }
        for (look, slot) in zip(changed, Self.slots(for: changed)) {
            cache[look.path] = slot
            if slot.entry != nil, isNewest(look) { pathByID[look.id] = look.path }
        }

        for stale in cache.keys where !seen.contains(stale) {
            if let id = cache[stale]?.entry?.id, pathByID[id] == stale {
                pathByID[id] = cache.first { $0.key != stale && $0.value.entry?.id == id }?.key
            }
            cache[stale] = nil
            sidecarProbes[stale] = nil
            goalReads[stale] = nil
            goalTasks[stale] = nil
        }
        pruneParseCaches()
        ledger?.count(
            cache.sorted { $0.value.mtime > $1.value.mtime }.map { (path: $0.key, size: $0.value.size) })
    }

    /// How long each conversation has been worked in, for the ones already counted.
    public func transcriptWork() -> [String: WorkedTime] {
        guard let ledger else { return [:] }
        scan()
        return pathByID.compactMapValues { ledger.work(atPath: $0) }
    }

    /// Whether no other transcript of the same conversation was written later than this one.
    private func isNewest(_ look: Look) -> Bool {
        guard let known = pathByID[look.id], known != look.path, let other = cache[known] else { return true }
        return other.mtime <= look.mtime
    }

    /// A transcript that has to be read again, because it is new or has been written to.
    private struct Look: Sendable {
        var path: String
        var id: String
        var mtime: Date
        var size: Int
        var isFirst: Bool
        var name: ChatName?
    }

    private func look(at path: String, id: String) -> Look? {
        guard let (mtime, size) = Self.statMtimeAndSize(path) else { return nil }
        let known = cache[path]
        if let known, known.mtime == mtime, known.size == size { return nil }
        return Look(
            path: path, id: id, mtime: mtime, size: size, isFirst: known == nil, name: known?.name)
    }

    /// Reads what each row needs, over every core when there are many to read: the first look at a
    /// machine is hundreds of transcripts, and somebody is waiting for the list.
    private nonisolated static func slots(for looks: [Look]) -> [CacheSlot] {
        guard looks.count > 4 else { return looks.map(slot(for:)) }
        return [CacheSlot](unsafeUninitializedCapacity: looks.count) { slots, count in
            nonisolated(unsafe) let base = slots.baseAddress!
            DispatchQueue.concurrentPerform(iterations: looks.count) { index in
                (base + index).initialize(to: slot(for: looks[index]))
            }
            count = looks.count
        }
    }

    /// The opening names the model that *started* the conversation; the end names the one answering
    /// now, which is what every badge in every client is claiming to show.
    private nonisolated static func slot(for look: Look) -> CacheSlot {
        TranscriptLines.pooled {
            let ending = TranscriptParser.ending(atPath: look.path, looksFurther: look.isFirst)
            var entry = TranscriptParser.entry(
                atPath: look.path, id: look.id, updatedAt: ending.contentDate ?? look.mtime)
            let name = ending.name ?? (ending.clearsName ? nil : look.name)
            if let model = ending.settings.model { entry?.model = model }
            entry?.effort = ending.settings.effort
            if let name {
                entry?.title = name.text
                entry?.titledBy = name.giver
            }
            entry?.lastWords = ending.lastWords
            entry?.asks = ending.asks
            return CacheSlot(
                mtime: look.mtime, size: look.size, entry: entry, contentDate: ending.contentDate,
                turnClosed: ending.turnClosed, name: name)
        }
    }
}

/// What a transcript's most recent answer ran with.
public struct TranscriptSettings: Sendable, Equatable {
    public var model: String?
    public var effort: String?
}

/// What a subagent's sidecar says it is doing, accumulated incrementally: how many tools it has
/// run, which one is current, its todo list when it keeps one, and when it started.
struct SubagentProgress: Sendable {
    var offset = 0
    var startedAt: Date?
    var toolCount = 0
    var currentTool: String?
    var todosDone = 0
    var todosTotal: Int?
    var currentTodo: String?
}

/// What a session's own records say about its calls and background tasks: when each was last
/// heard back from, keyed by the call's `tool_use_id` and by the task's own id, and which calls
/// launched an agent into the background.
///
/// An agent's sidecar going quiet is not the end of the agent, and its last write being recent is
/// not proof it is still out: whoever spawned it is told in so many words when it finishes — a
/// foreground call's `tool_result`, a background task's `<task-notification>` — and an agent that
/// word has answered since its last line is finished work, however few seconds ago it wrote. A
/// background launch's own `tool_result` answers only that the agent started, so it is recorded
/// as a launch rather than as an answer.
struct TranscriptAnswers: Sendable, Equatable {
    var heard: [String: Date] = [:]
    var launched: Set<String> = []

    mutating func hear(_ ids: [String], at stamp: Date) {
        for id in ids { heard[id] = max(heard[id] ?? stamp, stamp) }
    }

    mutating func merge(_ other: TranscriptAnswers) {
        heard.merge(other.heard, uniquingKeysWith: max)
        launched.formUnion(other.launched)
    }

    /// Whether an agent was heard back from at or after its last line. Both stamps come from the
    /// CLI's clock, and the answer is written after the line it answers, so this orders exactly.
    /// An agent can stop, report, and pick itself back up; a line past its report makes it out
    /// again, which is why this compares moments rather than asking whether any answer exists.
    func answered(agentID: String, toolUseID: String?, since lastLine: Date) -> Bool {
        let last = [heard[agentID], toolUseID.flatMap { heard[$0] }].compactMap { $0 }.max()
        guard let last else { return false }
        return last >= lastLine
    }

    func launched(agentID: String, toolUseID: String?) -> Bool {
        launched.contains(agentID) || toolUseID.map(launched.contains) == true
    }
}
