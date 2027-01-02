import AgentCore
import Foundation
import Synchronization

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct MockScriptStep: Sendable {
    public var event: BackendEvent
    public var delay: Duration

    public init(_ event: BackendEvent, delay: Duration = .milliseconds(20)) {
        self.event = event
        self.delay = delay
    }
}

/// A scriptable in-memory backend for previews, deterministic tests, and shippable demo modes.
///
/// `events(for:)` replays the session's script with per-step delays. When `failAfter` is set, the
/// FIRST subscription throws after that many events (simulating a mid-stream drop); later
/// subscriptions replay the full script — which is how the reconnect path is exercised.
///
/// With `interactive: true` the event stream stays open after the replay and `send` answers each
/// prompt with the next `replyTurns` script (cycled, retagged with unique message ids and fresh
/// dates), streamed live to that session's subscribers — enough to hold a real conversation
/// against scripted content.
public final class MockBackend: FileBrowsingBackend, GitObservingBackend, WorkObservingBackend,
    Sendable
{
    public let agentType: AgentType
    public let capabilities: BackendCapabilities
    let uploads: MockUploads?

    private let script: [MockScriptStep]
    /// How many of the script's steps the transcript the backend *serves* already reflects. Nil
    /// means all of them — the default, where a read and the stream agree. A prefix models a
    /// transcript that has not caught up with the stream: everything past it arrives over the
    /// stream only, which is how a seam that did not exist when the conversation was read is
    /// exercised.
    private let transcriptPrefix: Int?
    private let scripts: [String: [MockScriptStep]]
    private let replyTurns: [[MockScriptStep]]
    private let interactive: Bool
    private let failAfter: Int?
    private let failure: BackendFailure
    private let models: [ModelInfo]
    private let modelsFailures: Int
    private let defaultModelID: String?
    private let effortOptions: [String]
    private let serverHealth: ServerHealth
    /// What asking after the server's health throws, for a server that is not there, or one that
    /// wants a password it was not given.
    private let healthFailure: AgentError?
    /// How long the server takes to say how it is: a machine that is asleep or out of reach
    /// answers nothing until a request gives up, and whoever asked must not wait that long.
    private let healthDelay: Duration?
    private let quota: UsageQuota?
    private let analytics: UsageAnalyticsReport?
    private let additionalQuotas: [UsageQuota]
    private let usage: AgentUsage?
    private let fileTree: [String: [FileNode]]
    private let fileContents: [String: String]
    private let serverFiles: [String: Data]
    private let modelViews: [String: ModelView]
    private let diffs: [FileDiff]
    private let subagentSummaries: [SubagentSummary]
    private let subagentOwners: [String: [SubagentSummary]]
    private let subagentScripts: [String: [MockScriptStep]]
    private let derivesQuestionsFromTranscript: Bool
    private let commands: [AgentCommand]
    private let git: GitSnapshot?
    private let workLedger: WorkLedger?
    private let gitPatches: [String: String]
    private let waitSupport: TurnWaitSupport
    private let waitResults: [String: [TurnWaitResult]]
    private let pushReceipt: DevicePushRegistration.Receipt
    private let mutable = Mutex(Mutable())

    struct Mutable {
        var chapters: [String: [ConversationChapter]] = [:]
        var chapterRevisions: [String: Int] = [:]
        var heldPermissions: [String: [PermissionRequest]] = [:]
        var subscriptions = 0
        var sentPrompts: [SendPrompt] = []
        var backgroundStops: [String] = []
        var desks: DeskPresence?
        var deskReports: [DeskReport] = []
        var reverts: [String] = []
        var restores: [String] = []
        var standingReverts: [String: SessionRevert] = [:]
        var sessions: [AgentSession] = []
        var stoppedPeerRuns: [String: Set<String>] = [:]
        var peerGrants = 0
        var appendedEvents: [String: [MockScriptStep]] = [:]
        var cleared: Set<String> = []
        var continuations: [String: [UUID: AsyncThrowingStream<BackendEvent, Error>.Continuation]] = [:]
        var replyIndex = 0
        var mintCounter = 0
        var modelsFailures = 0
        var waitCallCounts: [String: Int] = [:]
        var transcriptOnly: [String: [ChatMessage]] = [:]
        var transcriptStatus: BackendStatus?
        var liveEfforts: [String: [String]] = [:]
        var streamedStatus: [String: BackendStatus] = [:]
        var runningCompaction: CompactionActivity?
        var transcriptDelay: Duration = .zero
        var transcriptFailures = 0
        var servesSuffix = true
        var suffixReads = 0
        var transcriptReads = 0
        var servesRecentTranscript = false
        var recentReads = 0
        var servesBeginningCheck = false
        var beginningReads = 0
        var queues: [String: QueueSnapshot] = [:]
        var queuedPrompts: [String: EnqueuePrompt] = [:]
        var startedQueueIDs: Set<String> = []
        var enqueueRequests: [EnqueuePrompt] = []
        var queueEdits: [String] = []
        var queueCancels: [String] = []
        var queueResumes = 0
        var machineSchedules: [MachineSchedule]?
        var machineAgents: MachineAgentsReport?
        var machineCores: MachineCores?
        var formerIDs: [String: [String: String]] = [:]
        var formerServers: [String: FormerServerState] = [:]
        var formerServerRetirements: [String] = []
        var formerProofs: [String: (password: String, key: String)] = [:]
        var signIns: [String: AgentSignInRelay] = [:]
        var machineExperts: [MachineExpert]?
        var expertNotes: [String: [ExpertNote]] = [:]
        var expertJournals: [String: [ExpertJournalEntry]] = [:]
        var expertDebriefs: [String: ExpertDebrief] = [:]
        var expertSkills: [ExpertSkill] = []
        var machineHorizons: [MachineHorizon]?
        var horizonNotebooks: [String: String] = [:]
        var horizonRounds: [String: [HorizonRound]] = [:]
        var shells: [String: MockShell] = [:]
    }

    let terminalWorld: MockTerminalWorld

    let agentRegistry: [RegistryAgent]

    func withMachine<T>(_ body: (inout Mutable) throws -> T) rethrows -> T {
        try mutable.withLock { try body(&$0) }
    }

    public init(
        agentType: AgentType = .openCode,
        script: [MockScriptStep] = [],
        scripts: [String: [MockScriptStep]] = [:],
        replyTurns: [[MockScriptStep]] = [],
        interactive: Bool = false,
        failAfter: Int? = nil,
        failure: BackendFailure = BackendFailure(message: "mock failure", retryable: true),
        sessions: [AgentSession]? = nil,
        models: [ModelInfo] = [],
        modelsFailures: Int = 0,
        defaultModelID: String? = nil,
        reasoningEffortOptions: [String] = [],
        health: ServerHealth = ServerHealth(healthy: true, version: "mock"),
        healthFailure: AgentError? = nil,
        healthDelay: Duration? = nil,
        capabilities: BackendCapabilities? = nil,
        quota: UsageQuota? = nil,
        additionalQuotas: [UsageQuota] = [],
        sessionUsage: AgentUsage? = nil,
        analytics: UsageAnalyticsReport? = nil,
        fileTree: [String: [FileNode]] = [:],
        fileContents: [String: String] = [:],
        diffs: [FileDiff] = [],
        subagents: [SubagentSummary] = [],
        subagentsBySession: [String: [SubagentSummary]] = [:],
        subagentScripts: [String: [MockScriptStep]] = [:],
        derivesQuestionsFromTranscript: Bool = false,
        commands: [AgentCommand] = MockBackend.demoCommands,
        git: GitSnapshot? = nil,
        gitPatches: [String: String] = [:],
        work: WorkLedger? = nil,
        transcriptPrefix: Int? = nil,
        turnWaitSupport: TurnWaitSupport = .supported,
        turnWaitResults: [String: [TurnWaitResult]] = [:],
        pushReceipt: DevicePushRegistration.Receipt = DevicePushRegistration.Receipt(),
        deskPresence: DeskPresence? = nil,
        serverQueue: Bool = false,
        schedules: [MachineSchedule]? = nil,
        machineAgents: MachineAgentsReport? = nil,
        agentRegistry: [RegistryAgent] = [],
        chapters: [String: [ConversationChapter]] = [:],
        experts: MockExperts? = nil,
        horizons: MockHorizons? = nil,
        terminals: MockTerminalWorld? = nil,
        serverFiles: [String: Data] = [:],
        modelViews: [String: ModelView] = [:],
        peers: Bool = false,
        uploads: MockUploads? = nil
    ) {
        self.uploads = uploads
        self.serverFiles = serverFiles
        self.modelViews = modelViews
        self.agentRegistry = agentRegistry
        self.terminalWorld = terminals ?? MockTerminalWorld()
        self.agentType = agentType
        self.script = script
        self.transcriptPrefix = transcriptPrefix
        self.scripts = scripts
        self.replyTurns = replyTurns
        self.interactive = interactive
        self.failAfter = failAfter
        self.failure = failure
        self.models = models
        self.modelsFailures = modelsFailures
        self.defaultModelID = defaultModelID
        self.effortOptions = reasoningEffortOptions
        self.serverHealth = health
        self.healthFailure = healthFailure
        self.healthDelay = healthDelay
        self.quota = quota
        self.additionalQuotas = additionalQuotas
        self.usage = sessionUsage
        self.analytics = analytics
        self.fileTree = fileTree
        self.fileContents = fileContents
        self.diffs = diffs
        self.subagentSummaries = subagents
        self.subagentOwners = subagentsBySession
        self.subagentScripts = subagentScripts
        self.derivesQuestionsFromTranscript = derivesQuestionsFromTranscript
        self.commands = commands
        self.git = git
        self.gitPatches = gitPatches
        self.workLedger = work
        self.waitSupport = turnWaitSupport
        self.waitResults = turnWaitResults
        self.pushReceipt = pushReceipt
        self.capabilities =
            capabilities
            ?? BackendCapabilities(
                supportsFileBrowsing: true, supportsDiffs: true, supportsPermissions: true,
                supportsMultipleSessions: true, supportsModelSelection: true,
                supportsAttachments: true, supportsAbort: true, supportsSessionUsage: true,
                supportsQuestions: true, supportsCommands: !commands.isEmpty,
                supportsCompaction: true, supportsCompactionInstructions: true,
                supportsSchedules: schedules != nil, supportsMachineAgents: machineAgents != nil,
                supportsExperts: experts != nil, supportsHorizons: horizons != nil, supportsServerQueue: serverQueue,
                supportsQueueEdit: serverQueue, supportsQueueEffortEdit: serverQueue,
                supportsTerminals: terminals != nil, supportsPeers: peers, supportsChatLinks: peers, supportsGuests: peers,
                supportsLiveEffort: true, supportsUploads: uploads != nil)
        mutable.withLock {
            $0.desks = deskPresence
            $0.chapters = chapters
            $0.machineSchedules = schedules
            $0.machineAgents = machineAgents
            $0.machineExperts = experts?.experts
            $0.expertNotes = experts?.notes ?? [:]
            $0.expertJournals = experts?.journals ?? [:]
            $0.expertDebriefs = experts?.debriefs ?? [:]
            $0.expertSkills = experts?.skills ?? []
            $0.machineHorizons = horizons?.horizons
            $0.horizonNotebooks = horizons?.notebooks ?? [:]
            $0.horizonRounds = horizons?.rounds ?? [:]
            $0.modelsFailures = modelsFailures
            $0.sessions =
                sessions
                ?? [
                    AgentSession(
                        id: "mock", agentType: agentType, title: "Mock session",
                        createdAt: Date(timeIntervalSince1970: 0),
                        updatedAt: Date(timeIntervalSince1970: 0))
                ]
        }
    }

    /// Puts a message in the transcript the backend serves that the stream never delivers — a seam
    /// the compaction wrote while the client was not listening.
    public func serveInTranscriptOnly(_ message: ChatMessage, for sessionID: String) {
        mutable.withLock { $0.transcriptOnly[sessionID, default: []].append(message) }
    }

    /// What the served transcript says about the turn, the way a server that reports whether one
    /// is open does. Nil, the default, is a server that does not say.
    public func serveTranscriptStatus(_ status: BackendStatus?) {
        mutable.withLock { $0.transcriptStatus = status }
    }

    /// How long a read of the transcript takes, so the stream can be heard before the conversation
    /// has been read at all.
    public func delayTranscript(by delay: Duration) {
        mutable.withLock { $0.transcriptDelay = delay }
    }

    /// Makes the next `count` reads of the transcript fail the way a read that timed out on the
    /// wire does, so a conversation that never got its first transcript can be driven that way.
    public func failTranscriptReads(_ count: Int) {
        mutable.withLock { $0.transcriptFailures = count }
    }

    /// Whether the server can hand back what comes after a message it already gave, the way
    /// opencode 2 can. On by default, because the mock holds the whole log and a real server holds
    /// it too; a test that wants a server which cannot read from a position turns it off.
    public func serveTranscriptSuffix(_ serves: Bool) {
        mutable.withLock { $0.servesSuffix = serves }
    }

    /// How many reads of "what comes after this message" have been made.
    public var suffixReadCount: Int { mutable.withLock { $0.suffixReads } }

    /// How many whole reads of a transcript have been made.
    public var transcriptReadCount: Int { mutable.withLock { $0.transcriptReads } }

    /// Takes a message out of what the server serves, the way a transcript rewritten under a
    /// client loses one — the anchor a suffix read would name stops existing.
    public func forgetInTranscript(_ id: String, for sessionID: String) {
        mutable.withLock { state in
            state.transcriptOnly[sessionID]?.removeAll { $0.id == id }
        }
    }

    /// Whether the server can read the end of a conversation without the rest of it, the way
    /// opencode 2 does. Off by default, which is a server that cannot.
    public func serveRecentTranscript(_ serves: Bool) {
        mutable.withLock { $0.servesRecentTranscript = serves }
    }

    /// How many reads of the end of a conversation have been made.
    public var recentTranscriptReads: Int { mutable.withLock { $0.recentReads } }

    /// Whether the server can say which record its conversation begins with, the way opencode 2
    /// can. Off by default, which is a server that cannot, and a conversation then has to read the
    /// whole of itself to find out whether what it holds still begins where the server's does.
    public func serveBeginningCheck(_ serves: Bool) {
        mutable.withLock { $0.servesBeginningCheck = serves }
    }

    /// How many times the first record of a conversation has been asked for.
    public var beginningCheckReads: Int { mutable.withLock { $0.beginningReads } }

    public func transcriptStillBegins(with messageID: String, for sessionID: String) async throws
        -> Bool?
    {
        guard mutable.withLock({ $0.servesBeginningCheck }) else { return nil }
        mutable.withLock { $0.beginningReads += 1 }
        let served = try await messages(for: sessionID)
        return served.first?.id == messageID
    }

    /// What a read of the compaction in flight answers, the way a server that can tell does.
    public func serveRunningCompaction(_ activity: CompactionActivity?) {
        mutable.withLock { $0.runningCompaction = activity }
    }

    /// Announces a compaction to whoever is listening, the way a server that reports one does: the
    /// stream says it began or ended, and a read afterwards is what the seam comes back on.
    public func announceCompaction(_ activity: CompactionActivity?, for sessionID: String) {
        mutable.withLock { $0.runningCompaction = activity }
        deliverNow([MockScriptStep(.compaction(activity), delay: .zero)], to: sessionID)
    }

    public func runningCompaction(for sessionID: String) async throws -> CompactionActivity? {
        mutable.withLock { $0.runningCompaction }
    }

    public var recordedPrompts: [SendPrompt] { mutable.withLock { $0.sentPrompts } }
    /// Every session whose background work a client asked to stop, in order.
    public var backgroundStops: [String] { mutable.withLock { $0.backgroundStops } }
    /// Every message a client asked to revert to, in order.
    public var reverts: [String] { mutable.withLock { $0.reverts } }
    /// Every session a client asked to bring a revert back on, in order.
    public var restores: [String] { mutable.withLock { $0.restores } }

    public func availableCommands(directory: String?) async throws -> [AgentCommand] { commands }

    /// A catalog shaped like a real machine's rather than a token one: the agent's own verbs, a
    /// command the project contributes, one from a plugin, an MCP prompt and a skill — the mix a
    /// completion list has to stay legible under, and the only commands a demo can show off.
    public static let demoCommands: [AgentCommand] = [
        AgentCommand(name: "compact", details: "Summarise the conversation and carry the summary forward", argumentHint: "<what the summary must keep>", source: .builtin),
        AgentCommand(name: "context", details: "How much of the window this conversation is using", source: .builtin),
        AgentCommand(name: "goal", details: "Keep working until a condition is met", argumentHint: "<condition> | clear", source: .builtin),
        AgentCommand(name: "init", details: "Write an AGENTS.md for this project", source: .builtin),
        AgentCommand(name: "review", details: "Review the working diff", argumentHint: "[path]", source: .builtin),
        AgentCommand(name: "usage", details: "Tokens and spend for this session", source: .builtin),
        AgentCommand(name: "test", details: "Run the suite and triage what fails", source: .project, scope: "pulse-server"),
        AgentCommand(name: "deploy", details: "Ship the current branch to staging", argumentHint: "<environment>", source: .project, scope: "pulse-server"),
        AgentCommand(name: "pr:open", details: "Open a pull request from this branch", argumentHint: "<title>", source: .plugin, scope: "github"),
        AgentCommand(name: "pr:review", details: "Review an open pull request", argumentHint: "<number>", source: .plugin, scope: "github"),
        AgentCommand(name: "linear:issue", details: "Create an issue from this conversation", argumentHint: "<title>", source: .mcp, scope: "linear"),
        AgentCommand(name: "security-review", details: "Audit the pending changes for vulnerabilities", source: .skill),
        AgentCommand(name: "simplify", details: "Reuse, simplify and tidy the changed code", source: .skill),
    ]

    public func health() async throws -> ServerHealth {
        if let healthDelay { try await Task.sleep(for: healthDelay) }
        if let healthFailure { throw healthFailure }
        return serverHealth
    }
    public func listSessions() async throws -> [AgentSession] { mutable.withLock { $0.sessions } }

    public func createSession(title: String?, directory: String?) async throws -> AgentSession {
        mutable.withLock { state in
            state.mintCounter += 1
            let session = AgentSession(
                id: "mock-new-\(state.mintCounter)", agentType: agentType,
                title: title ?? "New chat", directory: directory,
                createdAt: Date(), updatedAt: Date())
            state.sessions.insert(session, at: 0)
            return session
        }
    }

    public func deleteSession(_ sessionID: String) async throws {
        mutable.withLock { $0.sessions.removeAll { $0.id == sessionID } }
    }

    public func renameSession(_ sessionID: String, title: String) async throws {
        mutable.withLock { state in
            guard let index = state.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
            state.sessions[index].title = title
            state.sessions[index].updatedAt = Date()
        }
    }

    public func forkSession(_ sessionID: String) async throws -> AgentSession {
        mutable.withLock { state in
            state.mintCounter += 1
            let original = state.sessions.first { $0.id == sessionID }
            let fork = AgentSession(
                id: "mock-fork-\(state.mintCounter)", agentType: agentType,
                title: "Fork: \(original?.title ?? sessionID)", directory: original?.directory,
                createdAt: Date(), updatedAt: Date())
            state.sessions.insert(fork, at: 0)
            state.appendedEvents[fork.id] = state.appendedEvents[sessionID] ?? []
            if scripts[fork.id] == nil, let base = scripts[sessionID] {
                state.appendedEvents[fork.id] = base + (state.appendedEvents[fork.id] ?? [])
            }
            return fork
        }
    }

    public func messages(for sessionID: String) async throws -> [ChatMessage] {
        var reducer = MessageReducer(agentType: agentType)
        let log = fullLog(for: sessionID)
        let served = transcriptPrefix.map { Array(log.prefix($0)) } ?? log
        for step in served { reducer.apply(step.event) }
        for message in mutable.withLock({ $0.transcriptOnly[sessionID] ?? [] }) {
            reducer.apply(.messageUpserted(message, replaceParts: true))
        }
        return reducer.snapshot
    }

    /// The messages with the revert standing on the session, the way a server that keeps one on
    /// its record answers a re-read.
    public func transcript(for sessionID: String) async throws -> TranscriptSnapshot {
        mutable.withLock { $0.transcriptReads += 1 }
        let delay = mutable.withLock { $0.transcriptDelay }
        if delay > .zero { try await Task.sleep(for: delay) }
        try mutable.withLock { state in
            guard state.transcriptFailures > 0 else { return }
            state.transcriptFailures -= 1
            throw AgentError.connection("the read was cut off")
        }
        let messages = try await messages(for: sessionID)
        return TranscriptSnapshot(
            messages: messages, status: mutable.withLock { $0.transcriptStatus },
            revert: mutable.withLock { $0.standingReverts[sessionID] },
            queue: capabilities.supportsServerQueue
                ? mutable.withLock { $0.queues[sessionID] ?? .empty } : nil,
            chapters: mutable.withLock { $0.chapters[sessionID] },
            chaptersRevision: mutable.withLock { $0.chapterRevisions[sessionID] ?? 0 },
            permissions: mutable.withLock { $0.heldPermissions[sessionID] })
    }

    /// What the server holds as waiting on the person's leave, answered whole by the next read,
    /// the way a bridge that keeps the list answers one. Nothing is said on the stream.
    public func holdPermissions(_ permissions: [PermissionRequest], for sessionID: String) {
        mutable.withLock { $0.heldPermissions[sessionID] = permissions }
    }

    /// How many times a conversation's events have been subscribed to, so a test can wait for a
    /// live subscriber before announcing something only the stream carries.
    public var subscriptionCount: Int { mutable.withLock { $0.subscriptions } }

    /// Replaces a conversation's chapters the way a server that keeps them does when a topic
    /// moves: the next read serves them, and every live subscriber hears the whole list now.
    public func setChapters(_ chapters: [ConversationChapter], for sessionID: String) {
        let revision = mutable.withLock { state in
            state.chapters[sessionID] = chapters
            state.chapterRevisions[sessionID, default: 0] += 1
            return state.chapterRevisions[sessionID] ?? 0
        }
        broadcast(.chapters(chapters, revision: revision), to: sessionID)
    }

    /// The conversation after a message the client already holds, answered from the same log the
    /// whole read is built from. An anchor this log does not contain is answered the way the real
    /// server answers one it does not know — with nothing at all — unless the mock is asked to be
    /// a server that cannot read from a position.
    public func transcript(for sessionID: String, after messageID: String) async throws
        -> TranscriptSnapshot?
    {
        guard mutable.withLock({ $0.servesSuffix }) else { return nil }
        mutable.withLock { $0.suffixReads += 1 }
        let delay = mutable.withLock { $0.transcriptDelay }
        if delay > .zero { try await Task.sleep(for: delay) }
        try mutable.withLock { state in
            guard state.transcriptFailures > 0 else { return }
            state.transcriptFailures -= 1
            throw AgentError.connection("the read was cut off")
        }
        let served = try await messages(for: sessionID)
        guard let joint = served.firstIndex(where: { $0.id == messageID }) else { return nil }
        return TranscriptSnapshot(
            messages: Array(served[(joint + 1)...]),
            status: mutable.withLock { $0.transcriptStatus },
            revert: mutable.withLock { $0.standingReverts[sessionID] })
    }

    public func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot? {
        guard mutable.withLock({ $0.servesRecentTranscript }) else { return nil }
        mutable.withLock { $0.recentReads += 1 }
        let messages = try await messages(for: sessionID)
        return TranscriptSnapshot(
            messages: Array(messages.suffix(limit)),
            status: mutable.withLock { $0.transcriptStatus })
    }

    public func send(_ prompt: SendPrompt, to sessionID: String) async throws {
        for id in prompt.attachments.compactMap(\.carriedID) {
            _ = try await (uploads?.desk ?? .shared).landed(id, on: self)
        }
        let outcome: (committed: [MockScriptStep], turn: [MockScriptStep], targets: [Subscriber])? =
            mutable.withLock { state in
            state.sentPrompts.append(prompt)
            guard interactive else { return nil }
            let committed = commitStandingRevert(on: sessionID, in: &state)
            let targets = record(committed, for: sessionID, in: &state)
            var steps: [MockScriptStep] = []
            state.mintCounter += 1
            let suffix = "#\(state.mintCounter)"
            var parts = [MessagePart(id: "t", kind: .text(prompt.text))]
            let guests = Self.guests(of: prompt)
            for (index, attachment) in prompt.attachments.enumerated() {
                parts.append(
                    MessagePart(
                        id: "f\(index)",
                        kind: .file(
                            FileReference(
                                mime: attachment.mime, filename: attachment.filename ?? "attachment"))))
            }
            steps.append(
                MockScriptStep(
                    .messageUpserted(
                        ChatMessage(
                            id: "user\(suffix)", role: .user, agentType: agentType,
                            parts: parts, createdAt: Date(), addressed: guests.isEmpty ? nil : guests),
                        replaceParts: true), delay: .milliseconds(80)))
            steps.append(MockScriptStep(.status(.running), delay: .milliseconds(200)))
            if !replyTurns.isEmpty {
                let reply = replyTurns[state.replyIndex % replyTurns.count]
                state.replyIndex += 1
                let answers = Self.retagged(reply, suffix: suffix)
                steps += guests.first.map { Self.spoken(answers, by: $0) } ?? answers
            }
            steps.append(MockScriptStep(.status(.idle), delay: .milliseconds(150)))
            if let index = state.sessions.firstIndex(where: { $0.id == sessionID }) {
                state.sessions[index].updatedAt = Date()
            }
            return (committed, steps, targets)
        }
        guard let outcome else { return }
        yield(outcome.committed, to: outcome.targets)
        stream(outcome.turn, to: sessionID)
    }

    /// The models a prompt is spoken to, which answer it in place of the conversation's own.
    private static func guests(of prompt: SendPrompt) -> [ChatSpeaker] {
        (prompt.peers ?? []).filter { $0.speaks == true }.map { entry in
            ChatSpeaker(
                handle: entry.handle, name: entry.name, model: entry.model, level: entry.level,
                machine: entry.server.name, server: entry.server.id, local: entry.local, run: entry.handle + "#1")
        }
    }

    /// A scripted reply in a guest's mouth.
    private static func spoken(_ steps: [MockScriptStep], by guest: ChatSpeaker) -> [MockScriptStep] {
        steps.map { step in
            guard case .messageUpserted(var message, let replaceParts) = step.event, message.role == .assistant else {
                return step
            }
            message.speaker = guest
            message.modelID = guest.model
            return MockScriptStep(.messageUpserted(message, replaceParts: replaceParts), delay: step.delay)
        }
    }

    /// Takes a level the way the bridge does: a turn under way (one a test set running, or one a
    /// scripted send is streaming) at its next step, the next turn otherwise, each level kept for a
    /// test to read.
    public func setLiveEffort(sessionID: String, effort: String) async throws -> LiveEffort {
        guard capabilities.supportsLiveEffort else { throw AgentError.unsupported("effort") }
        return mutable.withLock { state -> LiveEffort in
            state.liveEfforts[sessionID, default: []].append(effort)
            let running = state.transcriptStatus == .running || state.streamedStatus[sessionID] == .running
            return running ? .nextStep : .nextTurn
        }
    }

    /// Every level sent to a conversation without a message, in order.
    public func liveEfforts(in sessionID: String) -> [String] {
        mutable.withLock { $0.liveEfforts[sessionID] ?? [] }
    }

    public func abort(sessionID: String) async throws {
        stopLivePeerRuns(sessionID)
        try await endTurn(sessionID)
    }

    /// Ends the turn as Stop does, before deciding anything about the runs it started.
    func endTurn(_ sessionID: String) async throws {
        pauseQueueAfterStop(sessionID)
        guard interactive else { return }
        stream([MockScriptStep(.status(.idle), delay: .zero)], to: sessionID)
    }

    /// Tells the session's live stream `event` now, after the script has played out, and records it
    /// in the session's log like any event the demo world raises. A test that needs an event to
    /// arrive at a moment of its choosing raises it here instead of scripting a delay.
    public func say(_ event: BackendEvent, in sessionID: String) {
        guard interactive else { return }
        deliverNow([MockScriptStep(event, delay: .zero)], to: sessionID)
    }

    /// Winds the session back to `messageID`, putting back the files the demo's diffs name so a
    /// revert in the demo world says what it undid, and tells the session's stream. The revert
    /// stands on the session until it is restored or the next message makes it final.
    public func revert(sessionID: String, to messageID: String) async throws -> SessionRevert {
        let revert = SessionRevert(
            messageID: messageID,
            files: diffs.map {
                SessionRevert.File(
                    path: $0.path, change: .modified, additions: $0.additions,
                    deletions: $0.deletions)
            })
        mutable.withLock { state in
            state.reverts.append(messageID)
            state.standingReverts[sessionID] = revert
        }
        if interactive { deliverNow([MockScriptStep(.revert(revert), delay: .zero)], to: sessionID) }
        return revert
    }

    public func restoreRevert(sessionID: String) async throws {
        mutable.withLock { state in
            state.restores.append(sessionID)
            state.standingReverts[sessionID] = nil
        }
        guard interactive else { return }
        deliverNow([MockScriptStep(.revert(nil), delay: .zero)], to: sessionID)
    }

    /// Every prompt a client handed to the queue, in order, repeats included.
    public var recordedEnqueues: [EnqueuePrompt] { mutable.withLock { $0.enqueueRequests } }
    /// The ids of every queued prompt a client edited, in order.
    public var recordedQueueEdits: [String] { mutable.withLock { $0.queueEdits } }
    /// The ids of every queued prompt a client cancelled, in order.
    public var recordedQueueCancels: [String] { mutable.withLock { $0.queueCancels } }
    /// How many times a client lifted the pause.
    public var recordedQueueResumes: Int { mutable.withLock { $0.queueResumes } }

    /// What the server's queue holds for the session, the way a server that keeps one answers a
    /// read. It is not announced: use ``announceQueue(for:)`` to tell the session's stream.
    public func serveQueue(_ snapshot: QueueSnapshot, for sessionID: String) {
        mutable.withLock { $0.queues[sessionID] = snapshot }
    }

    /// The queue as the server holds it now.
    public func servedQueue(for sessionID: String) -> QueueSnapshot {
        mutable.withLock { $0.queues[sessionID] ?? .empty }
    }

    /// Tells the session's live stream the queue as it stands. Announcements are never added to
    /// the replayed log, so a reconnect does not replay a queue that is no longer the queue.
    public func announceQueue(for sessionID: String) {
        broadcast(.queue(servedQueue(for: sessionID)), to: sessionID)
    }

    /// Starts a waiting prompt the way the server does when its turn comes: it leaves the queue,
    /// a later cancel or edit of it is refused, and the queue is announced. In an interactive mock
    /// it also runs the turn.
    public func startQueued(id: String, in sessionID: String) async {
        let started = mutable.withLock { state in
            takeQueued(id: id, in: sessionID, state: &state)
        }
        announceQueue(for: sessionID)
        if let started { try? await send(started.prompt, to: sessionID) }
    }

    /// Enqueues like a server that keeps the queue: a repeat of an id changes nothing, a prompt
    /// with nothing running starts at once and never appears in the queue, and the session is
    /// busy exactly when ``serveTranscriptStatus(_:)`` says a turn is open. Enqueueing clears
    /// the pause, and on an idle session with a queue the head starts.
    public func enqueue(sessionID: String, prompt: EnqueuePrompt) async throws -> EnqueueResult {
        guard capabilities.supportsServerQueue else { throw AgentError.unsupported("queue") }
        let (result, starting, changed) = mutable.withLock { state in
            state.enqueueRequests.append(prompt)
            var queue = state.queues[sessionID] ?? .empty
            if queue.items.contains(where: { $0.id == prompt.id }) {
                return (EnqueueResult(started: false, queue: queue), [EnqueuePrompt](), false)
            }
            if state.startedQueueIDs.contains(prompt.id) {
                return (EnqueueResult(started: true, queue: queue), [], false)
            }
            let idle = state.transcriptStatus != .running
            if idle, queue.items.isEmpty {
                state.startedQueueIDs.insert(prompt.id)
                queue.paused = false
                state.queues[sessionID] = queue
                return (EnqueueResult(started: true, queue: queue), [prompt], true)
            }
            queue.paused = false
            queue.items.append(Self.queued(prompt))
            state.queuedPrompts[prompt.id] = prompt
            state.queues[sessionID] = queue
            var starting: [EnqueuePrompt] = []
            if idle, let head = queue.items.first {
                if let started = takeQueued(id: head.id, in: sessionID, state: &state) {
                    starting.append(started)
                }
            }
            return (
                EnqueueResult(started: false, queue: state.queues[sessionID] ?? .empty), starting,
                true
            )
        }
        if changed { announceQueue(for: sessionID) }
        for started in starting { try? await send(started.prompt, to: sessionID) }
        return result
    }

    public func editQueued(sessionID: String, id: String, edit: QueuedPromptEdit) async throws
        -> QueueSnapshot
    {
        guard capabilities.supportsQueueEdit else { throw AgentError.unsupported("queue") }
        let snapshot = try mutable.withLock { state -> QueueSnapshot in
            state.queueEdits.append(id)
            var queue = state.queues[sessionID] ?? .empty
            guard let index = queue.items.firstIndex(where: { $0.id == id }) else {
                throw QueueError.alreadyStarted
            }
            if let text = edit.text { queue.items[index].text = text }
            if let model = edit.model { queue.items[index].model = model.modelID }
            if let effort = edit.reasoningEffort { queue.items[index].effort = effort }
            state.queues[sessionID] = queue
            return queue
        }
        announceQueue(for: sessionID)
        return snapshot
    }

    public func cancelQueued(sessionID: String, id: String) async throws -> QueueSnapshot {
        guard capabilities.supportsServerQueue else { throw AgentError.unsupported("queue") }
        let (snapshot, removed) = try mutable.withLock { state -> (QueueSnapshot, Bool) in
            state.queueCancels.append(id)
            var queue = state.queues[sessionID] ?? .empty
            guard let index = queue.items.firstIndex(where: { $0.id == id }) else {
                if state.startedQueueIDs.contains(id) { throw QueueError.alreadyStarted }
                return (queue, false)
            }
            queue.items.remove(at: index)
            state.queuedPrompts[id] = nil
            state.queues[sessionID] = queue
            return (queue, true)
        }
        if removed { announceQueue(for: sessionID) }
        return snapshot
    }

    public func resumeQueue(sessionID: String) async throws -> QueueSnapshot {
        guard capabilities.supportsServerQueue else { throw AgentError.unsupported("queue") }
        let (snapshot, starting) = mutable.withLock { state -> (QueueSnapshot, [EnqueuePrompt]) in
            state.queueResumes += 1
            var queue = state.queues[sessionID] ?? .empty
            queue.paused = false
            state.queues[sessionID] = queue
            var starting: [EnqueuePrompt] = []
            if state.transcriptStatus != .running, let head = queue.items.first,
                let started = takeQueued(id: head.id, in: sessionID, state: &state)
            {
                starting.append(started)
            }
            return (state.queues[sessionID] ?? .empty, starting)
        }
        announceQueue(for: sessionID)
        for started in starting { try? await send(started.prompt, to: sessionID) }
        return snapshot
    }

    private func takeQueued(id: String, in sessionID: String, state: inout Mutable) -> EnqueuePrompt?
    {
        var queue = state.queues[sessionID] ?? .empty
        guard let index = queue.items.firstIndex(where: { $0.id == id }) else { return nil }
        let item = queue.items.remove(at: index)
        state.queues[sessionID] = queue
        state.startedQueueIDs.insert(id)
        return state.queuedPrompts.removeValue(forKey: id) ?? Self.prompt(of: item)
    }

    /// The prompt a queue item stands for, for an item the server was handed in its served
    /// queue rather than through an enqueue.
    private static func prompt(of item: QueuedPrompt) -> EnqueuePrompt {
        EnqueuePrompt(
            id: item.id, kind: item.kind,
            prompt: SendPrompt(
                text: item.text,
                model: item.model.map { ModelSelection(providerID: "mock", modelID: $0) },
                reasoningEffort: item.effort))
    }

    /// A Stop ends the running turn and holds the queue back, the way the server does.
    private func pauseQueueAfterStop(_ sessionID: String) {
        let paused = mutable.withLock { state -> Bool in
            guard capabilities.supportsServerQueue, var queue = state.queues[sessionID],
                !queue.items.isEmpty
            else { return false }
            queue.paused = true
            state.queues[sessionID] = queue
            return true
        }
        if paused { announceQueue(for: sessionID) }
    }

    private static func queued(_ prompt: EnqueuePrompt) -> QueuedPrompt {
        QueuedPrompt(
            id: prompt.id, text: prompt.prompt.text, kind: prompt.kind,
            model: prompt.prompt.model?.modelID, effort: prompt.prompt.reasoningEffort,
            attachments: prompt.prompt.attachments.map {
                QueuedAttachment(mime: $0.mime, filename: $0.filename, size: $0.data?.count ?? $0.size)
            },
            createdAt: Date())
    }

    /// Yields an event to the session's live subscribers without adding it to the replayed log.
    private func broadcast(_ event: BackendEvent, to sessionID: String) {
        let targets = mutable.withLock { Array(($0.continuations[sessionID] ?? [:]).values) }
        for continuation in targets { continuation.yield(event) }
    }

    public func registerDeviceTokenReceipt(
        _ registration: DevicePushRegistration
    ) async throws -> DevicePushRegistration.Receipt {
        pushReceipt
    }

    /// A mock that was given desks keeps them and every report it hears; one that was not keeps
    /// none, like a bridge from before desks.
    public func reportDesk(_ report: DeskReport) async throws -> Bool {
        mutable.withLock {
            guard $0.desks != nil else { return false }
            $0.deskReports.append(report)
            return true
        }
    }

    public func deskPresence() async throws -> DeskPresence? {
        mutable.withLock { $0.desks }
    }

    public func deskAwayRequest(awayAfter: TimeInterval) async throws -> TurnWaitRequest? {
        guard mutable.withLock({ $0.desks != nil }) else { return nil }
        var request = URLRequest(
            url: URL(string: "https://mock.invalid/presence/wait?awayAfter=\(Int(awayAfter))")!)
        request.httpMethod = "GET"
        return TurnWaitRequest(request: request, uploadsEmptyBody: false)
    }

    public func holdNotice(_ notice: DeskHeldNotice) async throws -> Bool { false }

    /// The reports desks have sent this mock, oldest first.
    public var reportedDesks: [DeskReport] { mutable.withLock { $0.deskReports } }

    /// Changes what this mock says about the desks reporting to it, as a desk arriving or leaving
    /// would.
    public func setDeskPresence(_ presence: DeskPresence?) {
        mutable.withLock { $0.desks = presence }
    }

    public func turnWaitSupport() async -> TurnWaitSupport { waitSupport }

    /// A placeholder request scripted tests never actually send — the session id rides the URL
    /// only so a test can tell one session's request from another's at a glance.
    public func turnWaitRequest(for sessionID: String) async throws -> TurnWaitRequest? {
        guard waitSupport == .supported else { return nil }
        var request = URLRequest(url: URL(string: "https://mock.invalid/wait/\(sessionID)")!)
        request.httpMethod = "GET"
        return TurnWaitRequest(request: request, uploadsEmptyBody: false)
    }

    /// Ignores the status and body a real backend would decode off the wire — a mock never puts
    /// one there — and instead answers the next result scripted for this session, advancing its
    /// own call count so a script of several answers plays out in order and the last one repeats
    /// for every call past the end of the script.
    public func turnWaitResult(
        status: Int, headers: [String: String], body: Data, sessionID: String
    ) async throws -> TurnWaitResult {
        guard let queued = waitResults[sessionID], !queued.isEmpty else {
            throw AgentError.unsupported("turn wait")
        }
        let index = mutable.withLock { state -> Int in
            let current = state.waitCallCounts[sessionID, default: 0]
            state.waitCallCounts[sessionID] = current + 1
            return current
        }
        return queued[min(index, queued.count - 1)]
    }

    /// Makes the session's standing revert final the way a server does when the next message
    /// arrives: the commit is announced, and the messages it set aside leave the log for good, so
    /// a later re-read agrees with what the stream said.
    private func commitStandingRevert(on sessionID: String, in state: inout Mutable)
        -> [MockScriptStep]
    {
        guard let standing = state.standingReverts.removeValue(forKey: sessionID) else { return [] }
        var reducer = MessageReducer(agentType: agentType)
        let base = state.cleared.contains(sessionID) ? [] : baseScript(for: sessionID)
        for step in base + (state.appendedEvents[sessionID] ?? []) { reducer.apply(step.event) }
        let transcript = reducer.snapshot
        let setAside =
            transcript.firstIndex { $0.id == standing.messageID }.map { transcript[$0...] } ?? []
        return [MockScriptStep(.revertCommitted(messageID: standing.messageID), delay: .zero)]
            + setAside.map { MockScriptStep(.messageRemoved(messageID: $0.id), delay: .zero) }
    }

    /// Ends the mock's background work: the session is told the work is gone, and the request is
    /// remembered so a test can see that the client asked.
    public func stopBackgroundWork(sessionID: String) async throws {
        mutable.withLock { $0.backgroundStops.append(sessionID) }
        guard interactive else { return }
        stream([MockScriptStep(.backgroundWork(nil), delay: .zero)], to: sessionID)
    }

    public func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws
    {}

    public func answerQuestion(_ request: QuestionRequest, answers: [[String]]) async throws {
        guard interactive else { return }
        stream(
            [MockScriptStep(.questionResolved(requestID: request.id), delay: .zero)],
            to: request.sessionID)
    }

    public func rejectQuestion(_ request: QuestionRequest) async throws {
        guard interactive else { return }
        stream(
            [MockScriptStep(.questionResolved(requestID: request.id), delay: .zero)],
            to: request.sessionID)
    }

    public func clearConversation(_ sessionID: String) async throws {
        mutable.withLock { state in
            state.cleared.insert(sessionID)
            state.appendedEvents[sessionID] = []
        }
    }

    public func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error> {
        let failAt = mutable.withLock { state -> Int? in
            state.subscriptions += 1
            return state.subscriptions == 1 ? failAfter : nil
        }
        let (replay, snapshotAppendedCount) = replaySnapshot(for: sessionID)
        let failure = failure
        let interactive = interactive
        return AsyncThrowingStream { continuation in
            let token = UUID()
            let task = Task { [weak self] in
                var count = 0
                for step in replay {
                    if Task.isCancelled { return }
                    if let failAt, count == failAt {
                        continuation.finish(throwing: failure)
                        return
                    }
                    try? await Task.sleep(for: step.delay)
                    continuation.yield(step.event)
                    count += 1
                }
                if let failAt, count == failAt {
                    continuation.finish(throwing: failure)
                    return
                }
                guard interactive, let self else {
                    continuation.finish()
                    return
                }
                self.registerLiveContinuation(
                    continuation, token: token, sessionID: sessionID,
                    deliveringAppendedAfter: snapshotAppendedCount)
            }
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                self?.mutable.withLock { _ = $0.continuations[sessionID]?.removeValue(forKey: token) }
            }
        }
    }

    /// Registers a live subscriber atomically with the replay hand-off: under one lock it delivers
    /// any events appended after the replay snapshot (so a subscriber attaching mid-reply misses
    /// nothing) and installs the continuation. The `Task.isCancelled` guard drops a continuation
    /// whose consumer already terminated during replay — `onTermination` cancels the task before
    /// removing the token, so a cancelled task never leaves a stale continuation in the dictionary.
    private func registerLiveContinuation(
        _ continuation: AsyncThrowingStream<BackendEvent, Error>.Continuation,
        token: UUID, sessionID: String, deliveringAppendedAfter snapshotAppendedCount: Int
    ) {
        mutable.withLock { state in
            guard !Task.isCancelled else { return }
            let appended = state.appendedEvents[sessionID] ?? []
            for step in appended.dropFirst(snapshotAppendedCount) {
                continuation.yield(step.event)
            }
            state.continuations[sessionID, default: [:]][token] = continuation
        }
    }

    public func pendingQuestions(for sessionID: String) async throws -> [QuestionRequest] {
        openQuestions(in: fullLog(for: sessionID))
    }

    /// Mirrors a Claude-style ask, where the question is an unanswered tool call
    /// in the transcript rather than a pushed request. Opt in per instance so the
    /// opencode-shaped scripts keep exercising the event path.
    public func pendingQuestions(
        in messages: [ChatMessage], sessionID: String
    ) -> [QuestionRequest] {
        guard derivesQuestionsFromTranscript else { return [] }
        return QuestionRequest.awaitingAnswer(in: messages, sessionID: sessionID)
    }

    public func listFiles(path: String?) async throws -> [FileNode] {
        fileTree[path ?? "."] ?? fileTree[path ?? ""] ?? []
    }

    public func fileContent(path: String) async throws -> String { fileContents[path] ?? "" }

    /// The bytes of a file an agent named by its path, from `serverFiles`; a path the mock was not
    /// given is missing, the way a real server answers for a file that is not there.
    public func attachmentData(_ file: FileReference) async throws -> Data {
        guard let path = ServerFile.path(of: file) else {
            throw AgentError.unsupported("attachments")
        }
        guard let bytes = serverFiles[path] else {
            throw AgentError.http(status: 404, body: #"{"error":"not readable"}"#)
        }
        return bytes
    }

    public func gitSnapshot(directory: String?, sessionID: String?) async throws -> GitSnapshot? {
        git
    }

    public func gitPatch(directory: String?, sessionID: String?, path: String, staged: Bool)
        async throws -> GitPatch?
    {
        guard let patch = gitPatches[path] else { return nil }
        return GitPatch(path: path, staged: staged, patch: patch)
    }

    public func gitCommit(directory: String?, sessionID: String?, hash: String) async throws
        -> GitCommitDetail?
    {
        guard let commit = git?.commits.first(where: { $0.hash == hash || $0.short == hash })
        else { return nil }
        return GitCommitDetail(
            hash: commit.hash, short: commit.short, subject: commit.subject, author: commit.author,
            at: commit.at, refs: commit.refs)
    }

    public func work(since: Date?, limit: Int, sessionID: String?, hash: String?) async throws
        -> WorkLedger?
    {
        guard var ledger = workLedger else { return nil }
        ledger.commits = Array(
            ledger.commits.filter { commit in
                (since.map { commit.at >= $0 } ?? true)
                    && (sessionID.map { commit.sessionID == $0 } ?? true)
                    && (hash.map { commit.hash.hasPrefix($0) } ?? true)
            }.prefix(limit))
        return ledger
    }

    public func diff(sessionID: String) async throws -> [FileDiff] { diffs }

    public func find(pattern: String) async throws -> [String] {
        let lowered = pattern.lowercased()
        return fileTree.values.flatMap { $0 }
            .filter { !$0.isDirectory && $0.path.lowercased().contains(lowered) }
            .map(\.path)
    }

    public func providers() async throws -> [Provider] {
        [Provider(id: "mock", name: "Mock", models: models, defaultModelID: models.first?.id)]
    }

    public func availableModels() async throws -> [ModelInfo] {
        let failures = mutable.withLock { mutable in
            let owed = mutable.modelsFailures
            mutable.modelsFailures = max(0, owed - 1)
            return owed
        }
        if failures > 0 { throw BackendFailure(message: "mock failure", retryable: true) }
        let agentModels = mutable.withLock { $0.machineAgents?.agents ?? [] }
            .filter { $0.added && $0.state == .ready }
            .flatMap { agent in
                agent.models.map {
                    ModelInfo(
                        id: $0.id, name: $0.name, providerID: agent.id,
                        variants: agent.efforts.isEmpty ? nil : agent.efforts.map(\.id), agentName: agent.name)
                }
            }
        return models + agentModels
    }

    public func defaultModel() async throws -> ModelSelection? {
        if let defaultModelID, let match = models.first(where: { $0.id == defaultModelID }) {
            return match.selection
        }
        return models.first?.selection
    }

    public var reasoningEffortOptions: [String] { effortOptions }
    public func setReasoningEffort(_ level: String) async throws {}
    public func applyModelSelection(_ model: ModelSelection) async throws {}

    public func sessionUsage(_ sessionID: String) async throws -> AgentUsage? { usage }
    public func usageAnalytics(days: Int) async throws -> UsageAnalyticsReport? { analytics }
    public func usageQuota() async throws -> UsageQuota? { quota }
    public func additionalUsageQuotas() async throws -> [UsageQuota] { additionalQuotas }

    /// Scoped per session when a fixture says which conversation spawned what,
    /// so a demo session that spawned nothing reports nothing.
    public func subagents(for sessionID: String) async throws -> [SubagentSummary] {
        let listed = subagentOwners(sessionID)
        return withMachine { Self.stoppedPeers(listed, in: sessionID, state: &$0) }
    }

    func subagentOwners(_ sessionID: String) -> [SubagentSummary] {
        subagentOwners.isEmpty ? subagentSummaries : (subagentOwners[sessionID] ?? [])
    }

    public func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage] {
        guard let steps = subagentScripts[agentID] else {
            throw AgentError.unsupported("subagents")
        }
        var reducer = MessageReducer(agentType: agentType)
        for step in steps { reducer.apply(step.event) }
        return reducer.snapshot
    }

    private func baseScript(for sessionID: String) -> [MockScriptStep] {
        scripts[sessionID] ?? script
    }

    private func fullLog(for sessionID: String) -> [MockScriptStep] {
        replaySnapshot(for: sessionID).log
    }

    /// Snapshots the session's replay log together with the count of already-appended live steps,
    /// under a single lock, so a subscriber can later deliver exactly the steps appended after the
    /// snapshot without gaps or duplicates.
    private func replaySnapshot(for sessionID: String) -> (log: [MockScriptStep], appendedCount: Int)
    {
        mutable.withLock { state in
            let appended = state.appendedEvents[sessionID] ?? []
            let base = state.cleared.contains(sessionID) ? [] : baseScript(for: sessionID)
            return (base + appended, appended.count)
        }
    }

    /// Folds a session log into the questions the agent is still waiting on, matching how a real
    /// backend reports open questions: each `.question` stays pending until a matching
    /// `.questionResolved` (emitted by `answerQuestion`/`rejectQuestion` in interactive mode) clears it.
    private func openQuestions(in log: [MockScriptStep]) -> [QuestionRequest] {
        var open: [QuestionRequest] = []
        for step in log {
            switch step.event {
            case .question(let request):
                if !open.contains(where: { $0.id == request.id }) { open.append(request) }
            case .questionResolved(let requestID):
                open.removeAll { $0.id == requestID }
            default:
                break
            }
        }
        return open
    }

    private typealias Subscriber = AsyncThrowingStream<BackendEvent, Error>.Continuation

    /// Writes steps into the session's log in one stroke and returns who is listening. Steps that
    /// have to read as one change, like a revert made final and the messages it set aside, are
    /// recorded together so a re-read never lands between them.
    private func record(
        _ steps: [MockScriptStep], for sessionID: String, in state: inout Mutable
    ) -> [Subscriber] {
        state.appendedEvents[sessionID, default: []].append(contentsOf: steps)
        return Array((state.continuations[sessionID] ?? [:]).values)
    }

    private func yield(_ steps: [MockScriptStep], to targets: [Subscriber]) {
        for step in steps { for target in targets { target.yield(step.event) } }
    }

    /// Records steps and tells the session's subscribers before returning, in the order the caller
    /// made them, where `stream` would hand them to a task that may run after a later call.
    private func deliverNow(_ steps: [MockScriptStep], to sessionID: String) {
        let targets = mutable.withLock { record(steps, for: sessionID, in: &$0) }
        yield(steps, to: targets)
    }

    /// Streams steps to the session's live subscribers with per-step delays, recording each into
    /// the session's appended log so `messages(for:)` and later subscriptions replay them.
    private func stream(_ steps: [MockScriptStep], to sessionID: String) {
        Task { [weak self] in
            for step in steps {
                guard let self else { return }
                try? await Task.sleep(for: step.delay)
                let targets = self.mutable.withLock { state in
                    state.appendedEvents[sessionID, default: []].append(step)
                    if case .status(let status) = step.event { state.streamedStatus[sessionID] = status }
                    return Array((state.continuations[sessionID] ?? [:]).values)
                }
                for continuation in targets { continuation.yield(step.event) }
            }
        }
    }

    /// Rewrites message ids with a per-turn suffix (and fresh dates on upserts) so a cycled reply
    /// script never collides with its previous use in the reducer.
    private static func retagged(_ steps: [MockScriptStep], suffix: String) -> [MockScriptStep] {
        steps.map { step in
            let event: BackendEvent
            switch step.event {
            case .messageUpserted(let message, let replaceParts):
                event = .messageUpserted(
                    ChatMessage(
                        id: message.id + suffix, role: message.role, agentType: message.agentType,
                        parts: message.parts, createdAt: Date(), completedAt: message.completedAt,
                        isStreaming: message.isStreaming, error: message.error,
                        costUSD: message.costUSD, providerID: message.providerID,
                        modelID: message.modelID, totalTokens: message.totalTokens,
                        usage: message.usage, context: message.context),
                    replaceParts: replaceParts)
            case .partUpserted(let messageID, let part):
                event = .partUpserted(messageID: messageID + suffix, part)
            case .partTextDelta(let messageID, let partID, let delta):
                event = .partTextDelta(messageID: messageID + suffix, partID: partID, delta: delta)
            case .partRemoved(let messageID, let partID):
                event = .partRemoved(messageID: messageID + suffix, partID: partID)
            case .messageRemoved(let messageID):
                event = .messageRemoved(messageID: messageID + suffix)
            default:
                event = step.event
            }
            return MockScriptStep(event, delay: step.delay)
        }
    }
}

/// The mock hands out no tickets, so a client plays what it names through the fallback every
/// server without tickets takes: the whole file fetched once.
extension MockBackend: MediaStreamingBackend {
    public func mediaStream(for file: FileReference, playback: MediaPlayback) async throws
        -> MediaStream?
    { nil }
}

extension MockBackend: ModelViewingBackend {
    /// The model a scripted conversation names, from `modelViews`: under its path and the showing that
    /// is meant (`teapot.blend#again`) where the script has it made twice, else under its path. The
    /// copy in another format lies beside the one it was given. One the mock was not given is missing,
    /// as on a real server, and a mock given none is a server from before models.
    public func modelView(for file: FileReference, format: ModelFormat, again: Bool) async throws -> ModelView? {
        guard !modelViews.isEmpty else { return nil }
        guard let path = ServerFile.path(of: file),
            var view = modelViews["\(path)#\(ServerFile.revision(of: file) ?? "")"] ?? modelViews[path]
        else {
            throw AgentError.http(status: 404, body: #"{"error":"not readable"}"#)
        }
        let copy = view.model.url.deletingPathExtension().appendingPathExtension(format.rawValue)
        view.model = MediaStream(url: copy, mime: nil, size: nil)
        return view
    }
}
