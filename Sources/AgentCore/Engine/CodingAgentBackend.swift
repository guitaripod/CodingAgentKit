import Foundation

public struct BackendCapabilities: Sendable, Hashable {
    public var supportsFileBrowsing: Bool
    public var supportsDiffs: Bool
    public var supportsPermissions: Bool
    public var supportsMultipleSessions: Bool
    public var supportsModelSelection: Bool
    public var supportsAttachments: Bool
    public var supportsReasoningEffort: Bool
    public var supportsClearing: Bool
    public var supportsForking: Bool
    public var supportsAbort: Bool
    public var supportsSessionUsage: Bool
    /// Whether the backend can aggregate the whole account's ledger over a window
    /// (``CodingAgentBackend/usageAnalytics(days:)``) rather than only one session's spend.
    public var supportsUsageAnalytics: Bool
    public var supportsQuestions: Bool
    /// Whether answering a question is indistinguishable from sending its text as
    /// a prompt — true for an agent whose ask blocks on a tool result no client
    /// can write. A client should then route the answer through its ordinary send
    /// path, so it queues behind a running turn instead of being refused by it.
    public var answersQuestionsByMessage: Bool
    public var supportsRenaming: Bool
    /// Whether the server keeps a conversation's bookmark, so saving a chat on one device shows
    /// it on every other. False leaves the bookmark where it has always been: on the device.
    public var supportsSavedChats: Bool
    /// Whether the server keeps what a person decides about a conversation — saved, pinned,
    /// archived, last read — and reports it on every listing, so a decision made on one device
    /// reaches every other client the server answers. False leaves those marks on the device.
    public var supportsSessionMarks: Bool
    public var supportsSubagents: Bool
    /// Whether the backend can list the slash commands it will resolve, so a client can offer them
    /// for completion instead of guessing.
    public var supportsCommands: Bool
    /// Whether the backend reports a standing ``SessionGoal`` for a session.
    public var supportsGoals: Bool
    /// Whether the backend can summarize a conversation into its own context
    /// (``AgentConversation/compact(instructions:)``) and reports the boundary it left behind as a
    /// ``Compaction`` part in the transcript.
    public var supportsCompaction: Bool
    /// Whether the compaction the backend runs accepts an instruction steering what the summary
    /// must keep. A server whose summarize takes none (opencode's) still compacts; the preflight
    /// just has no field for a sentence the server would drop.
    public var supportsCompactionInstructions: Bool
    /// Whether summarizing runs as a turn of the conversation, so that the turn closing is the
    /// server saying no compaction is under way. True of the Claude Code bridge, where a
    /// compaction is a turn that spends its minutes reading; false where it is not — the oh-my-pi
    /// bridge compacts between turns with none open, and opencode summarizes beside them.
    public var compactionRunsAsTurn: Bool
    /// Whether ``CodingAgentBackend/runningCompaction(for:)`` can tell "nothing is being
    /// summarized" from "I cannot say", so that a nil answer ends a compaction the stream is
    /// still holding as running. False for a backend whose nil only ever means it cannot tell.
    public var reportsRunningCompaction: Bool
    /// Whether this backend stamps `completedAt` on finished assistant
    /// messages. When false, a message upsert with a nil `completedAt` says
    /// nothing about liveness, so the engine must not infer "running" from it
    /// — only explicit status events and live text deltas count.
    public var reportsMessageCompletion: Bool
    /// Whether the server itself notices a turn its machine cut off and reports it
    /// (``CodingAgentBackend/interruption(for:)``). A server that does knows what a client can only
    /// infer, so the client must not infer it as well — two answers to one question is how a card
    /// ends up contradicting the machine it describes.
    public var reportsInterruptions: Bool
    /// Whether the backend can search inside conversations it has stored, rather than only listing
    /// their titles. A chat list matches titles; this is what makes what was actually said — the
    /// answer, the diff, the command that worked — findable after it scrolls off.
    public var supportsTranscriptSearch: Bool
    /// Whether the backend can end the background work a conversation's process is carrying
    /// between turns (``CodingAgentBackend/stopBackgroundWork(sessionID:)``) — a shell the model
    /// started and stepped back from that is never going to finish. Distinct from
    /// ``supportsAbort``, which stops a turn: the work this ends is what goes on after the turn.
    public var supportsBackgroundStop: Bool
    /// The transcript read answers the conversation's goal and cut-off turn as well
    /// (``TranscriptSnapshot/sidecar``), so a refresh asks for neither separately.
    public var transcriptCarriesSidecar: Bool
    /// The whole-transcript read costs what changed since the last one: the backend holds what it
    /// read and the server answers with the difference. A refresh then has nothing to gain from
    /// reading an end and splicing it on, which cannot see a change above where it joins.
    public var transcriptReadsDifferences: Bool
    /// The server keeps schedules and asks them itself (``MachineScheduling``).
    public var supportsSchedules: Bool
    /// The server hosts ACP agents beside its own (``MachineAgentHosting``).
    public var supportsMachineAgents: Bool
    /// The server lists the conversations its hosted agents hold themselves to an app that
    /// declares ``ClientFeatures/agentSessions``, each marked ``AgentSession/isImported``.
    public var listsAgentSessions: Bool
    /// The server keeps experts: standing roles whose tasks start with a brief and end with a
    /// debrief (``MachineExperts``).
    public var supportsExperts: Bool
    /// The server keeps horizons: goals worked on for weeks by rounds that wake by themselves
    /// (``MachineHorizons``).
    public var supportsHorizons: Bool
    /// The server holds shells for its clients (``TerminalHostingBackend``): a terminal on the
    /// machine the agent works on, kept across every client's coming and going.
    public var supportsTerminals: Bool
    /// Whether the backend can wind a conversation back to a message (setting aside what came
    /// after it and the file changes the agent made since) and bring it back again
    /// (``CodingAgentBackend/revert(sessionID:to:)``, ``CodingAgentBackend/restoreRevert(sessionID:)``).
    /// A server that hosts several agents answers this of each conversation instead
    /// (``TranscriptSnapshot/canRevert``), so a client reads ``ConversationState/canRevert``,
    /// which is this flag wherever the server says nothing narrower.
    public var supportsRevert: Bool
    /// Whether the server holds a conversation's queue, so a message sent behind a running turn
    /// lives on the server, every client of the conversation sees the same queue, and the server
    /// drains it. False leaves queueing on the device, where it has always been.
    public var supportsServerQueue: Bool
    /// Whether a queued prompt can still be edited on the server
    /// (``CodingAgentBackend/editQueued(sessionID:id:edit:)``). Cancelling is always offered with
    /// ``supportsServerQueue``; a backend that cannot cancel throws
    /// ``AgentError/unsupported(_:)`` from ``CodingAgentBackend/cancelQueued(sessionID:id:)``.
    public var supportsQueueEdit: Bool
    /// Whether a queued prompt keeps a reasoning level of its own that can still be changed on
    /// the server (``QueuedPromptEdit/reasoningEffort``). A server whose queue holds only words,
    /// with the level a setting of the whole session, answers false: a level picked for one
    /// waiting message there would be a level for every message after it.
    public var supportsQueueEffortEdit: Bool
    /// The server takes @-mentioned models in a send and runs them as peers of the conversation's
    /// model (``PeerHostingBackend``, ``SendPrompt/peers``).
    public var supportsPeers: Bool
    /// The server takes one of the person's other chats in a send as well, for the conversation's
    /// model to read and ask (``PeerRosterEntry/chat``), and answers such questions from chats on
    /// other servers.
    public var supportsChatLinks: Bool
    /// Whether a message may be spoken to a model other than the conversation's own, which then
    /// answers in it under its own name (``PeerRosterEntry/speaks``, tailscode-server 1.103).
    public var supportsGuests: Bool
    /// Whether a level can be sent without a message and reach a turn under way at its next step
    /// (``CodingAgentBackend/setLiveEffort(sessionID:effort:)``).
    public var supportsLiveEffort: Bool
    /// The server takes a large file ahead of the message that names it (``UploadingBackend``) and
    /// hands a video to its agent as pictures of its frames.
    public var supportsUploads: Bool
    /// The backend reads conversations and does nothing else: nothing can be sent to one, answered
    /// in it, renamed, stopped or deleted through it. Every other flag names one thing a server may
    /// lack; this says there is no server, so a client asks for one where it would have sent.
    public var watchesOnly: Bool

    public init(
        supportsFileBrowsing: Bool,
        supportsDiffs: Bool,
        supportsPermissions: Bool,
        supportsMultipleSessions: Bool,
        supportsModelSelection: Bool,
        supportsAttachments: Bool,
        supportsReasoningEffort: Bool = false,
        supportsClearing: Bool = false,
        supportsForking: Bool = false,
        supportsAbort: Bool = false,
        supportsSessionUsage: Bool = false,
        supportsUsageAnalytics: Bool = false,
        supportsQuestions: Bool = false,
        answersQuestionsByMessage: Bool = false,
        supportsRenaming: Bool = false,
        supportsSavedChats: Bool = false,
        supportsSessionMarks: Bool = false,
        supportsSubagents: Bool = false,
        supportsCommands: Bool = false,
        supportsGoals: Bool = false,
        supportsCompaction: Bool = false,
        supportsCompactionInstructions: Bool = false,
        compactionRunsAsTurn: Bool = false,
        reportsRunningCompaction: Bool = false,
        reportsMessageCompletion: Bool = true,
        reportsInterruptions: Bool = false,
        transcriptCarriesSidecar: Bool = false,
        transcriptReadsDifferences: Bool = false,
        supportsTranscriptSearch: Bool = false,
        supportsBackgroundStop: Bool = false,
        supportsSchedules: Bool = false,
        supportsMachineAgents: Bool = false,
        listsAgentSessions: Bool = false,
        supportsExperts: Bool = false,
        supportsHorizons: Bool = false,
        supportsRevert: Bool = false,
        supportsServerQueue: Bool = false,
        supportsQueueEdit: Bool = false,
        supportsQueueEffortEdit: Bool = false,
        supportsTerminals: Bool = false,
        supportsPeers: Bool = false,
        supportsChatLinks: Bool = false,
        supportsGuests: Bool = false,
        supportsLiveEffort: Bool = false,
        supportsUploads: Bool = false,
        watchesOnly: Bool = false
    ) {
        self.supportsFileBrowsing = supportsFileBrowsing
        self.supportsDiffs = supportsDiffs
        self.supportsPermissions = supportsPermissions
        self.supportsMultipleSessions = supportsMultipleSessions
        self.supportsModelSelection = supportsModelSelection
        self.supportsAttachments = supportsAttachments
        self.supportsReasoningEffort = supportsReasoningEffort
        self.supportsClearing = supportsClearing
        self.supportsForking = supportsForking
        self.supportsAbort = supportsAbort
        self.supportsSessionUsage = supportsSessionUsage
        self.supportsUsageAnalytics = supportsUsageAnalytics
        self.supportsQuestions = supportsQuestions
        self.answersQuestionsByMessage = answersQuestionsByMessage
        self.supportsRenaming = supportsRenaming
        self.supportsSavedChats = supportsSavedChats
        self.supportsSessionMarks = supportsSessionMarks
        self.supportsSubagents = supportsSubagents
        self.supportsCommands = supportsCommands
        self.supportsGoals = supportsGoals
        self.supportsCompaction = supportsCompaction
        self.supportsCompactionInstructions = supportsCompactionInstructions
        self.compactionRunsAsTurn = compactionRunsAsTurn
        self.reportsRunningCompaction = reportsRunningCompaction
        self.reportsMessageCompletion = reportsMessageCompletion
        self.reportsInterruptions = reportsInterruptions
        self.transcriptCarriesSidecar = transcriptCarriesSidecar
        self.transcriptReadsDifferences = transcriptReadsDifferences
        self.supportsTranscriptSearch = supportsTranscriptSearch
        self.supportsBackgroundStop = supportsBackgroundStop
        self.supportsSchedules = supportsSchedules
        self.supportsMachineAgents = supportsMachineAgents
        self.listsAgentSessions = listsAgentSessions
        self.supportsExperts = supportsExperts
        self.supportsHorizons = supportsHorizons
        self.supportsRevert = supportsRevert
        self.supportsServerQueue = supportsServerQueue
        self.supportsQueueEdit = supportsQueueEdit
        self.supportsQueueEffortEdit = supportsQueueEffortEdit
        self.supportsTerminals = supportsTerminals
        self.supportsPeers = supportsPeers
        self.supportsChatLinks = supportsChatLinks
        self.supportsGuests = supportsGuests
        self.supportsLiveEffort = supportsLiveEffort
        self.supportsUploads = supportsUploads
        self.watchesOnly = watchesOnly
    }
}

/// One place inside one conversation where the words were found.
public struct TranscriptMatch: Sendable, Hashable, Codable {
    /// Which register the words were in — prose, the model's reasoning, a tool's input (named by
    /// the tool), or what a tool answered. Looking for a shell command and looking for a sentence
    /// are different searches, and only the person doing it knows which one this was.
    public var kind: String
    public var role: MessageRole
    /// The words, with enough either side to recognise them by.
    public var text: String
    public var at: Date?

    public init(kind: String, role: MessageRole, text: String, at: Date? = nil) {
        self.kind = kind
        self.role = role
        self.text = text
        self.at = at
    }
}

/// One conversation the words were found in, and where in it they were.
public struct TranscriptSearchHit: Sendable, Hashable, Codable, Identifiable {
    public var sessionID: String
    public var title: String
    public var directory: String?
    public var updatedAt: Date
    public var matches: [TranscriptMatch]
    /// How many places matched in the whole conversation, which is usually more than are carried
    /// here — a result has to be able to say "and forty more in this one".
    public var total: Int

    public var id: String { sessionID }

    public init(
        sessionID: String, title: String, directory: String? = nil, updatedAt: Date,
        matches: [TranscriptMatch], total: Int
    ) {
        self.sessionID = sessionID
        self.title = title
        self.directory = directory
        self.updatedAt = updatedAt
        self.matches = matches
        self.total = total
    }
}

/// What one server had to say about a query.
public struct TranscriptSearchResult: Sendable, Hashable, Codable {
    public var hits: [TranscriptSearchHit]
    /// Conversations actually opened.
    public var scanned: Int
    /// Whether the server stopped before it had looked everywhere. A search that quietly gave up is
    /// worse than one that says so, because an absence then reads as an answer.
    public var truncated: Bool

    public init(hits: [TranscriptSearchHit], scanned: Int = 0, truncated: Bool = false) {
        self.hits = hits
        self.scanned = scanned
        self.truncated = truncated
    }
}

public struct AgentUsage: Sendable, Hashable, Codable {
    public var costUSD: Double?
    public var tokens: Int?

    public init(costUSD: Double? = nil, tokens: Int? = nil) {
        self.costUSD = costUSD
        self.tokens = tokens
    }
}

/// What a whole conversation has cost, turn by turn, as the backend can account for it.
///
/// A subscription bills a flat fee, so a backend that prices tokens against the metered API rates
/// says so with ``estimated`` and every surface repeats it: this is what the conversation would
/// have cost on the API, which is the only figure that makes two conversations comparable.
public struct SessionSpendReport: Sendable, Hashable, Codable {
    /// The token tiers that price differently — cache reads are an order of magnitude cheaper than
    /// fresh input, and cache writes cost more than either, which is most of why one conversation
    /// costs ten times another.
    public struct Tokens: Sendable, Hashable, Codable {
        public var input: Int
        public var output: Int
        public var cacheRead: Int
        public var cacheWrite5m: Int
        public var cacheWrite1h: Int

        public init(
            input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite5m: Int = 0,
            cacheWrite1h: Int = 0
        ) {
            self.input = input
            self.output = output
            self.cacheRead = cacheRead
            self.cacheWrite5m = cacheWrite5m
            self.cacheWrite1h = cacheWrite1h
        }

        public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
        public var total: Int { input + output + cacheRead + cacheWrite }
        /// The tokens the model actually worked through, counting each one once: a cached prefix
        /// is billed as a write the first time and as a read on every turn after it, so cache
        /// reads are re-reads of text already counted and including them would rank a model by
        /// how long its conversations were rather than by how much of the work it did.
        public var fresh: Int { input + output + cacheWrite }
    }

    /// One prompt and everything the agent did answering it. It begins when the person pressed
    /// return, because the wait is part of what the turn was.
    public struct Turn: Sendable, Hashable, Codable {
        public var at: Date
        public var seconds: Double?
        public var model: String?
        public var calls: Int
        public var tokens: Tokens
        public var costUSD: Double
        public var prompt: String?

        public init(
            at: Date, seconds: Double? = nil, model: String? = nil, calls: Int = 1,
            tokens: Tokens = Tokens(), costUSD: Double = 0, prompt: String? = nil
        ) {
            self.at = at
            self.seconds = seconds
            self.model = model
            self.calls = calls
            self.tokens = tokens
            self.costUSD = costUSD
            self.prompt = prompt
        }
    }

    public struct ModelShare: Sendable, Hashable, Codable {
        public var model: String
        public var turns: Int
        public var tokens: Tokens
        public var costUSD: Double

        public init(model: String, turns: Int, tokens: Tokens, costUSD: Double) {
            self.model = model
            self.turns = turns
            self.tokens = tokens
            self.costUSD = costUSD
        }
    }

    public var costUSD: Double
    public var tokens: Tokens
    public var turns: [Turn]
    public var byModel: [ModelShare]
    public var startedAt: Date?
    public var endedAt: Date?
    /// True when the money was priced from a rate table rather than reported by the provider.
    public var estimated: Bool

    public init(
        costUSD: Double, tokens: Tokens, turns: [Turn], byModel: [ModelShare],
        startedAt: Date? = nil, endedAt: Date? = nil, estimated: Bool = true
    ) {
        self.costUSD = costUSD
        self.tokens = tokens
        self.turns = turns
        self.byModel = byModel
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.estimated = estimated
    }
}

/// The whole account's ledger over a window of days, aggregated by the machine that holds the
/// transcripts: every session's turns bucketed by day, model, project and tool, with the records
/// worth bragging about. Everything a server can say about how it has been used, in one report.
///
/// Money follows ``SessionSpendReport``'s rules — API-equivalent value, marked ``estimated``,
/// never a bill.
public struct UsageAnalyticsReport: Sendable, Hashable, Codable {
    public typealias Tokens = SessionSpendReport.Tokens

    public struct Totals: Sendable, Hashable, Codable {
        public var costUSD: Double
        public var tokens: Tokens
        public var turns: Int
        public var toolCalls: Int
        public var sessions: Int
        public var activeDays: Int

        public init(
            costUSD: Double = 0, tokens: Tokens = Tokens(), turns: Int = 0, toolCalls: Int = 0,
            sessions: Int = 0, activeDays: Int = 0
        ) {
            self.costUSD = costUSD
            self.tokens = tokens
            self.turns = turns
            self.toolCalls = toolCalls
            self.sessions = sessions
            self.activeDays = activeDays
        }
    }

    /// One calendar day in the server's own timezone, keyed "yyyy-MM-dd" — the bucket boundary
    /// belongs to the machine where the work happened.
    public struct Day: Sendable, Hashable, Codable {
        public var day: String
        public var costUSD: Double
        public var tokens: Tokens
        public var turns: Int
        public var toolCalls: Int
        public var sessions: Int

        public init(
            day: String, costUSD: Double = 0, tokens: Tokens = Tokens(), turns: Int = 0,
            toolCalls: Int = 0, sessions: Int = 0
        ) {
            self.day = day
            self.costUSD = costUSD
            self.tokens = tokens
            self.turns = turns
            self.toolCalls = toolCalls
            self.sessions = sessions
        }
    }

    public struct Project: Sendable, Hashable, Codable {
        public var directory: String
        public var name: String
        public var sessions: Int
        public var turns: Int
        public var costUSD: Double
        public var tokens: Tokens

        public init(
            directory: String, name: String, sessions: Int = 0, turns: Int = 0,
            costUSD: Double = 0, tokens: Tokens = Tokens()
        ) {
            self.directory = directory
            self.name = name
            self.sessions = sessions
            self.turns = turns
            self.costUSD = costUSD
            self.tokens = tokens
        }
    }

    public struct Tool: Sendable, Hashable, Codable {
        public var name: String
        public var calls: Int

        public init(name: String, calls: Int) {
            self.name = name
            self.calls = calls
        }
    }

    public struct Compactions: Sendable, Hashable, Codable {
        public var count: Int
        public var reclaimedTokens: Int

        public init(count: Int = 0, reclaimedTokens: Int = 0) {
            self.count = count
            self.reclaimedTokens = reclaimedTokens
        }
    }

    public struct Subagents: Sendable, Hashable, Codable {
        public var runs: Int
        public var tokens: Tokens
        public var costUSD: Double

        public init(runs: Int = 0, tokens: Tokens = Tokens(), costUSD: Double = 0) {
            self.runs = runs
            self.tokens = tokens
            self.costUSD = costUSD
        }
    }

    public struct Records: Sendable, Hashable, Codable {
        public struct BusiestDay: Sendable, Hashable, Codable {
            public var day: String
            public var costUSD: Double
            public var turns: Int

            public init(day: String, costUSD: Double, turns: Int) {
                self.day = day
                self.costUSD = costUSD
                self.turns = turns
            }
        }

        public struct Session: Sendable, Hashable, Codable {
            public var id: String
            public var title: String
            public var costUSD: Double
            public var turns: Int

            public init(id: String, title: String, costUSD: Double, turns: Int) {
                self.id = id
                self.title = title
                self.costUSD = costUSD
                self.turns = turns
            }
        }

        public struct Turn: Sendable, Hashable, Codable {
            public var at: Date
            public var costUSD: Double
            public var seconds: Double?
            public var model: String?
            public var prompt: String?
            public var sessionTitle: String?

            public init(
                at: Date, costUSD: Double, seconds: Double? = nil, model: String? = nil,
                prompt: String? = nil, sessionTitle: String? = nil
            ) {
                self.at = at
                self.costUSD = costUSD
                self.seconds = seconds
                self.model = model
                self.prompt = prompt
                self.sessionTitle = sessionTitle
            }
        }

        public var busiestDay: BusiestDay?
        public var priciestSession: Session?
        public var priciestTurn: Turn?
        public var longestTurn: Turn?
        public var streakDays: Int

        public init(
            busiestDay: BusiestDay? = nil, priciestSession: Session? = nil,
            priciestTurn: Turn? = nil, longestTurn: Turn? = nil, streakDays: Int = 0
        ) {
            self.busiestDay = busiestDay
            self.priciestSession = priciestSession
            self.priciestTurn = priciestTurn
            self.longestTurn = longestTurn
            self.streakDays = streakDays
        }
    }

    /// Which facts a report actually measured. A server that aggregates the CLI's own
    /// transcripts knows every one of them; a server whose only affordable ledger is its session
    /// records knows what was spent and on which model, and nothing about the turns inside. The
    /// distinction has to travel with the numbers, because a zero that means "none" and a zero
    /// that means "not counted" are different facts and only one of them may be drawn as a bar.
    public struct Coverage: OptionSet, Sendable, Hashable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// How many prompts the window holds.
        public static let turns = Coverage(rawValue: 1 << 0)
        /// Tool calls, by name.
        public static let tools = Coverage(rawValue: 1 << 1)
        /// The hour of the day each turn began.
        public static let clock = Coverage(rawValue: 1 << 2)
        /// The priciest turn and the longest one, named by the words that started them.
        public static let turnRecords = Coverage(rawValue: 1 << 3)
        /// Compaction seams and what they reclaimed.
        public static let compactions = Coverage(rawValue: 1 << 4)
        /// Money landing on the day it was spent rather than on the day its conversation was
        /// last touched.
        public static let dailyPrecision = Coverage(rawValue: 1 << 5)

        public static let all: Coverage = [
            .turns, .tools, .clock, .turnRecords, .compactions, .dailyPrecision,
        ]
        /// What a ledger of session records alone can honestly claim: the money, the tokens, the
        /// model and the project, per conversation.
        public static let sessionTotals: Coverage = []

        public init(from decoder: Decoder) throws {
            rawValue = try decoder.singleValueContainer().decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public var since: Date
    public var generatedAt: Date
    public var days: Int
    public var estimated: Bool
    public var totals: Totals
    public var daily: [Day]
    public var models: [SessionSpendReport.ModelShare]
    public var projects: [Project]
    public var tools: [Tool]
    /// Turns begun in each hour of the server's day, index 0–23 — the account's clock.
    public var hourTurns: [Int]
    public var hourCostUSD: [Double]
    /// What the window's cache reads would have cost as fresh input, less what they cost as
    /// reads — the money caching kept in the person's pocket.
    public var cacheSavedUSD: Double
    public var compactions: Compactions
    public var subagents: Subagents
    public var records: Records
    /// Nil on a report from a server that predates the distinction, which measured
    /// everything; read it through ``covers``.
    public var coverage: Coverage?

    /// What this report measured, with an older server's silence read as the full set.
    public var covers: Coverage { coverage ?? .all }

    public init(
        since: Date, generatedAt: Date, days: Int, estimated: Bool = true,
        totals: Totals = Totals(), daily: [Day] = [],
        models: [SessionSpendReport.ModelShare] = [], projects: [Project] = [],
        tools: [Tool] = [], hourTurns: [Int] = [], hourCostUSD: [Double] = [],
        cacheSavedUSD: Double = 0, compactions: Compactions = Compactions(),
        subagents: Subagents = Subagents(), records: Records = Records(),
        coverage: Coverage? = nil
    ) {
        self.since = since
        self.generatedAt = generatedAt
        self.days = days
        self.estimated = estimated
        self.totals = totals
        self.daily = daily
        self.models = models
        self.projects = projects
        self.tools = tools
        self.hourTurns = hourTurns
        self.hourCostUSD = hourCostUSD
        self.cacheSavedUSD = cacheSavedUSD
        self.compactions = compactions
        self.subagents = subagents
        self.records = records
        self.coverage = coverage
    }

    /// A report with nothing to say. Turns alone are not the test: a server that counts
    /// conversations rather than turns, or one whose models cost nothing to run, has a
    /// full ledger and no turn count and no money.
    public var isEmpty: Bool {
        totals.turns == 0 && totals.sessions == 0 && totals.costUSD <= 0
            && totals.tokens.total == 0
    }
}

/// Live subscription quota for a provider (Claude Max/Pro rolling rate limits), sourced from the
/// provider's own usage API rather than estimated from message costs.
public struct UsageQuota: Sendable, Hashable, Codable {
    /// One rate-limit gauge in a provider's quota, ready to render as a progress bar.
    public struct Gauge: Sendable, Hashable, Codable {
        public var key: String
        public var label: String
        /// The *used* fraction of this quota window as reported by the provider: `0.0` is a fresh
        /// window, `1.0` is exhausted, and a bar bound to it fills as quota is consumed (do not
        /// invert). Normally within `0...1`, but the Kit passes the provider value through without
        /// clamping, so a value can momentarily read slightly above `1` when the provider counts an
        /// over-limit request — clamp at the presentation layer if a bar must not overflow.
        public var fraction: Double
        /// When the window opened, when the provider states it. A window with both a stated start
        /// and reset is a fixed interval the server can account for exactly.
        public var startsAt: Date?
        /// When the window is expected to reset, if known.
        public var resetsAt: Date?
        /// Whether ``resetsAt`` is a real provider-reported reset time rather than one the backend
        /// estimated locally. Show an exact countdown only when `true`; otherwise treat ``resetsAt``
        /// as approximate.
        public var trustedReset: Bool
        /// For spend-based windows, the money already used and the window's ceiling, when the
        /// provider reports them. A renderer can then say "$0.61 of $40" instead of "2%".
        public var usedUSD: Double?
        public var limitUSD: Double?
        /// The provider's own verdict on this window as of the last response a turn got, where the
        /// server heard one: `true` while requests through it are being refused, `false` while they
        /// are answered (a window can run past its cap and still be served), nil when nobody knows.
        /// ``fraction`` already reads `1` for a refusal; this is what tells that refusal apart from
        /// a reading rounded up to a whole 100 %.
        public var refused: Bool?
        /// What the turns this machine's own transcripts hold would have cost at list prices since
        /// the window opened, where the server counts it. It is one machine's part of the account's
        /// spend: only the sum over every machine that works on the account, against ``fraction``,
        /// says what the whole window is worth.
        public var spentUSD: Double?
        /// The moment ``spentUSD`` is counted from: where the window opened, or was reset early.
        public var spentSince: Date?
        /// What the whole window is worth at list prices, once somebody has worked it out. A server
        /// never sends it; whoever folds the machines' readings together fills it in.
        public var worthUSD: Double?
        /// How many of the account's full weeks a full one of this window is, 1 for the week itself.
        /// Filled in with ``worthUSD``, by the same hand.
        public var weeks: Double?

        public init(
            key: String, label: String, fraction: Double, resetsAt: Date?, trustedReset: Bool,
            usedUSD: Double? = nil, limitUSD: Double? = nil, currency: String? = nil,
            startsAt: Date? = nil, refused: Bool? = nil, spentUSD: Double? = nil,
            spentSince: Date? = nil, worthUSD: Double? = nil, weeks: Double? = nil
        ) {
            self.key = key
            self.label = label
            self.fraction = fraction
            self.startsAt = startsAt
            self.resetsAt = resetsAt
            self.trustedReset = trustedReset
            self.usedUSD = usedUSD
            self.limitUSD = limitUSD
            self.currency = currency
            self.refused = refused
            self.spentUSD = spentUSD
            self.spentSince = spentSince
            self.worthUSD = worthUSD
            self.weeks = weeks
        }

        /// The ISO code of the money `usedUSD`/`limitUSD` carry, when it is not USD — a prepaid
        /// provider balance may report CNY. A renderer that shows the money uses this for its
        /// symbol; nil means USD.
        public var currency: String?
    }

    public struct Detail: Sendable, Hashable, Codable {
        public var key: String
        public var value: String

        public init(key: String, value: String) {
            self.key = key
            self.value = value
        }
    }

    public var providerName: String
    public var subtitle: String
    public var source: String
    public var live: Bool
    public var gauges: [Gauge]
    public var details: [Detail]
    /// Why a live reading could not be taken, when the server says. A quota with no gauges and a
    /// reason is still worth showing: it is the difference between "nothing left" and "could not
    /// ask", and only the server knows which one happened.
    public var error: String?
    /// A short, stable word for ``error`` — `key_expired`, `unreachable`, `no_subscription` — so a
    /// client can write the sentence in the reader's language instead of showing the server's.
    public var errorCode: String?
    /// The account the reading belongs to, when the provider names one. Two machines signed into
    /// different accounts of the same provider are not one card.
    public var accountID: String?
    /// The usage route's schema, so a client can tell a reading that carries account identity and
    /// exact windows from one written by an older bridge.
    public var schema: Int?
    /// Which machine's transcripts the money was counted from, the same words however the machine is
    /// reached, so a server a person added under two addresses is added up once.
    public var spentBy: String?
    /// What that machine spent and when, where it could not read the plan just now and so cannot say
    /// what falls in which window.
    public var spend: [Spend]?

    /// One model's spend at list prices over the last days.
    public struct Spend: Sendable, Hashable, Codable {
        public var model: String
        /// Seconds since 1970, each beside its part of ``usd``.
        public var at: [Int]
        public var usd: [Double]

        public init(model: String, at: [Int], usd: [Double]) {
            self.model = model
            self.at = at
            self.usd = usd
        }
    }

    public init(
        providerName: String, subtitle: String, source: String, live: Bool,
        gauges: [Gauge], details: [Detail], error: String? = nil,
        errorCode: String? = nil, accountID: String? = nil, schema: Int? = nil,
        spentBy: String? = nil, spend: [Spend]? = nil
    ) {
        self.providerName = providerName
        self.subtitle = subtitle
        self.source = source
        self.live = live
        self.gauges = gauges
        self.details = details
        self.error = error
        self.errorCode = errorCode
        self.accountID = accountID
        self.schema = schema
        self.spentBy = spentBy
        self.spend = spend
    }
}

public struct ServerHealth: Sendable, Hashable {
    public var healthy: Bool
    public var version: String?
    /// How the server let this device in, when it says. Nil is a server that does not report it.
    public var access: ServerAccess?
    /// Whether Claude Code is on the machine a bridge runs on. False only where a bridge said
    /// so: such a machine works through the other agents it hosts, so a client offers none of
    /// Claude's models there and asks for no Claude sign-in.
    public var hasClaudeCode: Bool
    /// How many phones and iPads running the iOS app registered with the server for pushes in
    /// the last 30 days. Nil is a server that does not say.
    public var phones: Int?

    public init(
        healthy: Bool, version: String? = nil, access: ServerAccess? = nil, hasClaudeCode: Bool = true,
        phones: Int? = nil
    ) {
        self.healthy = healthy
        self.version = version
        self.access = access
        self.hasClaudeCode = hasClaudeCode
        self.phones = phones
    }
}

/// What admitted this device to a server: the password it sent, the tailnet identity the server
/// looked up for it, or nothing at all. The identity is the server's reading of this device —
/// the account it is signed into and the name the tailnet knows it by — so a machine that asked
/// for no password can say why rather than looking unprotected.
public struct ServerAccess: Sendable, Hashable, Codable {
    public enum Mode: String, Sendable, Codable {
        case password
        case tailnet
        case open
    }

    public var mode: Mode
    public var login: String?
    public var node: String?
    public var os: String?

    public init(mode: Mode, login: String? = nil, node: String? = nil, os: String? = nil) {
        self.mode = mode
        self.login = login
        self.node = node
        self.os = os
    }
}

public enum BackendStatus: String, Sendable, Hashable, Codable {
    case idle
    case running
    /// Render this exactly like ``idle`` (a settled turn). No current backend emits it — it is a
    /// leftover from the removed agentapi TUI-scraping transport (0.6.1) — but it stays a valid case
    /// so older cached ``ConversationState`` JSON that recorded it still decodes.
    case stable
    case unknown
}

public struct BackendFailure: Error, Sendable, Hashable, Codable {
    public var message: String
    public var code: String?
    public var retryable: Bool
    public var detail: String?

    public init(message: String, code: String? = nil, retryable: Bool = false, detail: String? = nil) {
        self.message = message
        self.code = code
        self.retryable = retryable
        self.detail = detail
    }
}

public struct PermissionRequest: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var sessionID: String
    public var title: String?
    public var toolName: String?

    public init(id: String, sessionID: String, title: String? = nil, toolName: String? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.title = title
        self.toolName = toolName
    }
}

public enum PermissionDecision: String, Sendable {
    case once
    case always
    case reject
}

/// A structured question the agent asks mid-turn (opencode's question tool):
/// one request can carry several questions, each with predefined options,
/// optional multi-select, and optional free-form ("custom") answers.
public struct QuestionRequest: Sendable, Hashable, Codable, Identifiable {
    public struct Option: Sendable, Hashable, Codable {
        public let label: String
        public let description: String

        public init(label: String, description: String) {
            self.label = label
            self.description = description
        }
    }

    public struct Item: Sendable, Hashable, Codable {
        public let question: String
        public let header: String
        public let options: [Option]
        public let multiple: Bool
        public let custom: Bool

        public init(
            question: String, header: String, options: [Option],
            multiple: Bool = false, custom: Bool = false
        ) {
            self.question = question
            self.header = header
            self.options = options
            self.multiple = multiple
            self.custom = custom
        }
    }

    public let id: String
    public var sessionID: String
    public var questions: [Item]

    public init(id: String, sessionID: String, questions: [Item]) {
        self.id = id
        self.sessionID = sessionID
        self.questions = questions
    }
}

public enum BackendEvent: Sendable {
    case messageUpserted(ChatMessage, replaceParts: Bool)
    case partUpserted(messageID: String, MessagePart)
    /// Text that belongs on the end of a part. A `nil` `partID` means the backend named only the
    /// message — tailscode-server's `delta` frames carry no part at all — and the delta belongs to
    /// whichever text block that message is currently being written into. Only the reducer holding
    /// the real transcript can answer that, so no decoder may guess an id on the backend's behalf.
    case partTextDelta(messageID: String, partID: String?, delta: String)
    case partRemoved(messageID: String, partID: String)
    case messageRemoved(messageID: String)
    case status(BackendStatus)
    /// The event transport for this session is open and current.
    ///
    /// Without it a client can only infer that it is connected from traffic, and an idle
    /// conversation produces none — so a perfectly healthy chat that nobody is talking in reads as
    /// "connecting" forever. A backend that keeps a socket open announces it here when the socket
    /// opens and whenever it proves itself (a heartbeat), which is what makes "live" a fact rather
    /// than a guess about how recently something happened to be said.
    case attached
    /// The event transport for this session has dropped and is being dialled again.
    ///
    /// The counterpart of ``attached`` for a transport shared by every conversation on a server:
    /// the socket going away is a fact about the connection rather than about any one
    /// subscription, so nobody's stream is ended over it. A conversation hearing this says it is
    /// reconnecting and keeps listening; the next ``attached`` says the socket is back, and a
    /// transport that replays what was missed owes nothing else.
    case detached
    /// The transport lost continuity and cannot say what was missed — a replay window that
    /// closed, a frame that arrived past a hole — so the transcript must be re-read before
    /// anything later on this stream can be trusted. The subscription itself stays open: a
    /// conversation re-reads in place, holding what streams meanwhile, rather than dropping the
    /// stream and dialling a new one into a window nothing covers.
    case resync
    /// The session's standing goal changed; `nil` once nothing is being pursued.
    case goal(SessionGoal?)
    /// A compaction started, finished (`nil`), or failed. Distinct from ``status`` because
    /// compaction runs *inside* a turn: the backend is still running, just not answering.
    case compaction(CompactionActivity?)
    /// A turn the server's machine cut off, or `nil` once one has been picked back up or let go.
    /// It arrives on the stream as well as on the fetch, because the server may notice it while a
    /// client is already watching — a bridge that restarts reconnects the stream it just dropped.
    case interruption(TurnInterruption?)
    /// The work the agent's process is carrying between turns changed; `nil` once nothing is
    /// running. Distinct from ``status`` because no turn is open either way — the prompt is free
    /// and the machine is still busy for this chat, which is a state of its own rather than idle.
    case backgroundWork(BackgroundWork?)
    /// The turn is waiting on its provider between attempts, or `nil` once an attempt is answering
    /// again or the turn ended. Distinct from ``status``: the turn is open throughout, and what
    /// changed is only whether anybody can say why nothing is arriving.
    case retry(TurnRetry?)
    /// The conversation was wound back to a message, or `nil` once the revert was undone and the
    /// messages it set aside are back in effect.
    case revert(SessionRevert?)
    /// The standing revert was made final, by the next message as a rule, and the messages from
    /// `messageID` on are gone from the server for good. Distinct from a revert undone, which
    /// brings those messages back: these leave the transcript at once, rather than returning
    /// until a re-read finds them deleted.
    case revertCommitted(messageID: String)
    /// The server's queue for this conversation changed: an enqueue, an edit, a cancel, an item
    /// starting, a pause or a resume. Always the whole queue, never a delta, so the newest one
    /// heard is the queue.
    case queue(QueueSnapshot)
    /// The conversation's chapters changed: one opened, one was renamed or summed up, or a clear
    /// dropped them. Always the whole list with the server's count of changes to it, so a list
    /// counted lower than one already held is older and is never adopted.
    case chapters([ConversationChapter], revision: Int)
    case permission(PermissionRequest)
    /// An approval stopped being pending — answered here, on another device, or in the terminal.
    /// Without it a second client keeps a live approval card for a tool the first already allowed,
    /// and answering it posts a decision the server has no request for.
    case permissionResolved(requestID: String)
    case question(QuestionRequest)
    case questionResolved(requestID: String)
    case failure(BackendFailure)
    case unknown(type: String)
}

/// One read of a conversation: its messages, and — where the server can say — whether a turn is
/// open in it right now. `status` is `nil` from a server that cannot say, which leaves the reader
/// to what the transcript's own shape implies; it is never a guess made on the server's behalf.
public struct TranscriptSnapshot: Sendable {
    public var messages: [ChatMessage]
    public var status: BackendStatus?
    /// Work the agent's process is carrying with no turn open, where the server can say; `nil`
    /// from one that reports none or has no such notion.
    public var backgroundWork: BackgroundWork?
    /// The provider wait the open turn is in, where the server records one; `nil` otherwise.
    public var retry: TurnRetry?
    /// The revert standing on the conversation, where the server holds one; `nil` otherwise.
    public var revert: SessionRevert?
    /// Whether this conversation can be wound back, from a server that says so of each
    /// conversation: a bridge hosts several agents, and only some keep the snapshots a revert
    /// needs. `nil` from a server whose ``BackendCapabilities/supportsRevert`` is the whole
    /// answer.
    public var canRevert: Bool?
    /// The server's queue for the conversation, where it holds one. `nil` from a server that
    /// keeps none or cannot say, which leaves the queue a client holds as it is; an empty
    /// snapshot is the server saying nothing is waiting.
    public var queue: QueueSnapshot?
    /// The conversation's goal and its cut-off turn, where the server answers them in this same
    /// read. `nil` from one that does not, which leaves each to a lookup of its own.
    public var sidecar: TranscriptSidecar?
    /// The conversation's chapters, oldest first, where the server keeps them. `nil` from one that
    /// keeps none, which a reader takes as no chapters.
    public var chapters: [ConversationChapter]?
    /// The server's count of changes to ``chapters``, so a read that left before a newer list was
    /// announced and arrives after it is known to be older.
    public var chaptersRevision: Int
    /// Everything the open turn's agent is waiting on the person's leave for, where the server
    /// answers that in this same read: the whole list, empty when nothing is asked. `nil` from a
    /// server that tells it only as events, which leaves what a client holds as it is.
    public var permissions: [PermissionRequest]?

    public init(
        messages: [ChatMessage], status: BackendStatus? = nil,
        backgroundWork: BackgroundWork? = nil, retry: TurnRetry? = nil,
        revert: SessionRevert? = nil, canRevert: Bool? = nil, queue: QueueSnapshot? = nil,
        sidecar: TranscriptSidecar? = nil, chapters: [ConversationChapter]? = nil,
        chaptersRevision: Int = 0, permissions: [PermissionRequest]? = nil
    ) {
        self.messages = messages
        self.status = status
        self.backgroundWork = backgroundWork
        self.retry = retry
        self.revert = revert
        self.canRevert = canRevert
        self.queue = queue
        self.sidecar = sidecar
        self.chapters = chapters
        self.chaptersRevision = chaptersRevision
        self.permissions = permissions
    }
}

/// What a transcript read can carry beside the messages, so a refresh needs no second and third
/// round trip to learn them. Each field is the server's whole answer: `nil` is *none*, never
/// *cannot say* — a server that cannot say leaves ``TranscriptSnapshot/sidecar`` itself `nil`.
public struct TranscriptSidecar: Sendable, Hashable {
    public var goal: SessionGoal?
    public var interruption: TurnInterruption?

    public init(goal: SessionGoal? = nil, interruption: TurnInterruption? = nil) {
        self.goal = goal
        self.interruption = interruption
    }
}

/// A coding-agent server behind one unified surface. Conformers translate their wire protocol
/// into ``BackendEvent`` values a ``MessageReducer`` folds.
public protocol CodingAgentBackend: Sendable {
    var agentType: AgentType { get }
    var capabilities: BackendCapabilities { get }

    func health() async throws -> ServerHealth
    func listSessions() async throws -> [AgentSession]
    /// The conversations, across every worktree the server knows rather than
    /// just its own — a session list that covers one project at a time would
    /// otherwise lose every chat that works elsewhere. `knownDirectories` are
    /// extra places the caller has seen sessions work in. This is what a chat
    /// list is built from, so a session a spawned agent was handed
    /// (``AgentSession/isSubagent``) is never in it; ``listSessions()`` stays
    /// the server's literal listing, which is what spend has to be counted
    /// from. Defaults to the plain listing, minus subagents.
    func listAllSessions(knownDirectories: [String]) async throws -> [AgentSession]
    /// Worktrees this server knows about, for backends whose session list covers
    /// only one at a time. Empty when the backend has no such notion.
    func projects() async throws -> [AgentProject]
    /// Sessions belonging to one worktree; `nil` means whatever the server
    /// considers its own.
    func listSessions(inWorktree worktree: String?) async throws -> [AgentSession]
    func createSession(title: String?, directory: String?) async throws -> AgentSession
    func deleteSession(_ sessionID: String) async throws
    func messages(for sessionID: String) async throws -> [ChatMessage]
    /// The transcript together with what the server says about the turn in it. A transcript alone
    /// cannot always say whether a turn is open — a backend that never stamps completion leaves
    /// every assistant message looking the same whether it is finished or half-written — so a
    /// server that knows says so beside the words, and a re-read of the conversation corrects a
    /// status the stream left stale in either direction. Defaults to the messages with no verdict.
    func transcript(for sessionID: String) async throws -> TranscriptSnapshot
    /// The newest `limit` messages of the conversation with the status the server gives beside
    /// them, read without the rest of it: a client that already holds the older messages shows the
    /// latest of the conversation after one small request instead of after the whole transcript.
    /// `nil` from a backend that cannot read from the end, which leaves the full read as the only one.
    func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot?
    /// What the server wrote after `messageID`, oldest first, with the status and the queue the
    /// server gives beside it: a client holding the conversation up to that message asks for the
    /// rest of it by name instead of reading the whole thing again to find out where it got to.
    ///
    /// `nil` from a backend that cannot read from a position, and from one whose anchor is gone —
    /// a transcript rewritten under the client has to be read whole, and there is no way to tell
    /// that apart from a conversation with nothing new in it except by asking.
    func transcript(for sessionID: String, after messageID: String) async throws
        -> TranscriptSnapshot?
    /// Whether the conversation the server holds still begins with `messageID`, asked for the first
    /// record alone rather than for the conversation. A suffix read and a tail read both say what
    /// came after something, so neither can notice a conversation rewritten above what a device
    /// holds; this is the cheap question that can, and the whole read is what a `false` — or a
    /// backend that cannot say — leaves as the answer.
    ///
    /// Must be cheap — one record, not the transcript.
    func transcriptStillBegins(with messageID: String, for sessionID: String) async throws -> Bool?
    /// Where the server's own record of this session stands right now, asked on a clock while the
    /// event stream is silent. It exists because silence on a stream is not evidence that nothing
    /// happened: opencode's bus is per-process, so a turn another process on that machine is
    /// running writes the same transcript with nothing on the wire, and a client that believed the
    /// stream would leave the answer unread until somebody reopened the chat.
    ///
    /// Must be cheap — one small request, not the transcript. `nil` from a backend that cannot say,
    /// which leaves the conversation on its other defences rather than asserting nothing changed.
    func revision(for sessionID: String) async throws -> SessionRevision?
    func send(_ prompt: SendPrompt, to sessionID: String) async throws
    func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error>
    func abort(sessionID: String) async throws
    /// Ends the background work the conversation's process is carrying with no turn open. The
    /// server says why when it cannot — a turn is open, nothing is resident, the work is an agent
    /// rather than a shell — and that sentence is thrown as ``AgentError/server(_:)`` so a client
    /// can show it rather than a status code.
    func stopBackgroundWork(sessionID: String) async throws
    func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws
    /// Answers a pending question request: one answer array per question, in
    /// order, each holding the selected option labels (or a custom string).
    func answerQuestion(_ request: QuestionRequest, answers: [[String]]) async throws
    func rejectQuestion(_ request: QuestionRequest) async throws
    /// Questions currently blocking a turn — used to recover state after a
    /// reconnect, since the asked event is not replayed. Empty when
    /// unsupported.
    func pendingQuestions(for sessionID: String) async throws -> [QuestionRequest]
    /// Questions readable straight out of a transcript the client already holds,
    /// for agents whose ask-the-user tool is an ordinary tool call awaiting its
    /// result rather than a side-channel request. Pure and synchronous, so a
    /// conversation can re-derive it on every structural update for free.
    func pendingQuestions(in messages: [ChatMessage], sessionID: String) -> [QuestionRequest]
    /// Bytes behind a file part the backend itself handed out, fetched over the
    /// same transport and credentials as the rest of the session — a client
    /// cannot open the server's URL on its own when it sits behind auth or a
    /// private overlay. Throws ``AgentError/unsupported(_:)`` by default.
    func attachmentData(_ file: FileReference) async throws -> Data
    func availableModels() async throws -> [ModelInfo]
    /// Named agent presets selectable per prompt via `SendPrompt.agent` (opencode exposes them at
    /// `GET /agent`). Defaults to empty and no shipped backend overrides it yet, so an agent picker
    /// has nothing to list — pass known `SendPrompt.agent` names out of band until discovery lands.
    func availableAgents() async throws -> [String]
    func defaultModel() async throws -> ModelSelection?

    /// Reasoning-effort levels a conformer accepts as `SendPrompt.reasoningEffort` (Claude Code:
    /// low/medium/high/xhigh/max). Empty if the backend has no effort control.
    var reasoningEffortOptions: [String] { get }
    /// Applies a reasoning-effort level as a standing, out-of-band session setting — for a backend
    /// that keeps effort server-side rather than reading it per message. The current backends take
    /// effort per prompt via `SendPrompt.reasoningEffort` instead, so none override this and the
    /// default throws ``AgentError/unsupported(_:)``; prefer the per-send parameter.
    func setReasoningEffort(_ level: String) async throws
    /// Applies a model selection as a standing, out-of-band session setting — for a backend that
    /// persists the model server-side rather than reading it per message. The current backends take
    /// the model per prompt via `SendPrompt.model` instead, so none override this and the default
    /// throws ``AgentError/unsupported(_:)``; prefer the per-send parameter.
    func applyModelSelection(_ model: ModelSelection) async throws
    /// Clears the conversation in place (Claude Code sends a `/clear` control command) for backends
    /// that keep a single long-lived session rather than discrete ones.
    func clearConversation(_ sessionID: String) async throws
    /// The last turn's cost/token usage for a session, if the backend reports it.
    func sessionUsage(_ sessionID: String) async throws -> AgentUsage?
    /// Everything the backend can account for about what this conversation has cost, turn by turn.
    /// `nil` when the backend cannot say — the client then falls back to whatever the transcript it
    /// already holds can be made to admit.
    func sessionSpend(_ sessionID: String) async throws -> SessionSpendReport?
    /// The whole account's ledger over the last `days` days, aggregated across every session the
    /// backend's machine holds. `nil` when the backend cannot say — a server too old for the
    /// route is one that cannot answer, never one that spent nothing.
    func usageAnalytics(days: Int) async throws -> UsageAnalyticsReport?
    /// Live subscription quota (rolling rate-limit gauges) for the whole account, if the backend
    /// exposes a usage API. `nil` when unsupported.
    func usageQuota() async throws -> UsageQuota?
    /// Registers an ActivityKit push token so the server can drive Live
    /// Activity updates over APNs while the app is suspended. No-op for
    /// backends without push infrastructure.
    func registerLiveActivity(_ registration: LiveActivityRegistration, for sessionID: String) async throws
    /// Registers a conversation as a row of the device's board, the one Live Activity that
    /// follows every chat of a server: `registration.token` is the board's push token, shared by
    /// every row. Answers whether the server pushes the board; a server from before boards, or a
    /// backend without push infrastructure, answers false and the app keeps the board itself.
    func registerLiveActivityRow(_ registration: LiveActivityRegistration, for sessionID: String) async throws -> Bool
    /// Registers the app's APNs device token server-wide, so the backend can push
    /// turn-completion alerts and silent usage refreshes while the app is
    /// suspended. No-op for backends without push infrastructure.
    func registerDeviceToken(_ registration: DevicePushRegistration) async throws
    /// Removes a previously registered APNs device token, so a server the app no
    /// longer knows stops pushing to it. No-op for backends without push
    /// infrastructure.
    func unregisterDeviceToken(_ registration: DevicePushRegistration) async throws
    /// The receipt a device-token registration left behind — a bridge can accept a token with no
    /// working APNs client behind it at all, so a caller that needs to know whether it is really
    /// covered by a remote push asks here rather than trusting the bare success of
    /// ``registerDeviceToken(_:)``. A protocol requirement (not just an extension default) because
    /// a caller almost always holds its backend as `any CodingAgentBackend`, and only a
    /// requirement dispatches to a conformer's own override through that box.
    func registerDeviceTokenReceipt(
        _ registration: DevicePushRegistration
    ) async throws -> DevicePushRegistration.Receipt
    /// Tells the server which chats this device's icon counts, so its pushes can set the number
    /// without waking the app. Nil from a server that cannot: one without the route, or one that
    /// does not know this device's token.
    func reportStandingNotices(_ report: StandingNotices) async throws -> StandingNotices.Answer?
    /// Tells this server whether the person is at this desktop. `false` from a server that keeps no
    /// desks, so a desk stops telling it for a while instead of failing every report.
    func reportDesk(_ report: DeskReport) async throws -> Bool
    /// What this server knows about the desks reporting to it; nil from a server that keeps none.
    func deskPresence() async throws -> DeskPresence?
    /// A side-effect-free request a background `URLSession` can hold until nobody has been at a
    /// desk for `awayAfter` seconds, answered with ``DeskPresence`` (`away: true`). Nil from a
    /// server that keeps no desks.
    func deskAwayRequest(awayAfter: TimeInterval) async throws -> TurnWaitRequest?
    /// A side-effect-free request a background `URLSession` can hold until none of these jobs is in
    /// the line of the ComfyUI on this server's own machine, answered with ``RenderWaitState``. Nil
    /// from a backend that holds none; a server built before the route answers 404.
    func renderWaitRequest(for ids: [String], port: Int) async throws -> TurnWaitRequest?
    /// Hands a notice this device would hold while its person is at a desk to the server that
    /// pushes to it, which sends it once they leave. `false` from a server that cannot: one with
    /// no push key, one that does not know this device, or one built before it.
    func holdNotice(_ notice: DeskHeldNotice) async throws -> Bool
    /// Live quotas for other providers the backend's host machine is signed into (the bridge
    /// serves Grok's billing quota alongside Claude's). Empty when unsupported.
    func additionalUsageQuotas() async throws -> [UsageQuota]
    /// Branches a session into a new one seeded with the same history, so the next prompt explores a
    /// different direction without disturbing the original (Claude Code resumes with `--fork-session`).
    func forkSession(_ sessionID: String) async throws -> AgentSession
    /// Renames a session's display title.
    func renameSession(_ sessionID: String, title: String) async throws
    /// Marks a conversation as one the user keeps, on the server that holds it — the bookmark is a
    /// fact about the conversation rather than about the device that made it, so every client the
    /// server answers sees the same shortlist. Throws ``AgentError/unsupported(_:)`` on a backend
    /// with no notion of it, which leaves the bookmark device-local.
    func setSessionSaved(_ sessionID: String, saved: Bool) async throws
    /// Tells the server what a person decided about a conversation, in one request however many
    /// marks the decision touches. Throws ``AgentError/unsupported(_:)`` on a backend that keeps no
    /// marks, which leaves them on the device; a server that does keep them weighs each field by
    /// ``SessionMarkChange/at`` against what it already holds.
    func setSessionMarks(_ sessionID: String, _ change: SessionMarkChange) async throws
    /// Slash commands this server will resolve — built-ins plus whatever the machine and the given
    /// worktree contribute. Empty when the backend can't enumerate them.
    func availableCommands(directory: String?) async throws -> [AgentCommand]
    /// The slash commands a conversation takes: those of the agent it is with
    /// (``AgentSession/agentID``) where the server hosts several, and the server's own for a
    /// conversation with its own agent, which is all a server with one agent has.
    func availableCommands(directory: String?, agentID: String?) async throws -> [AgentCommand]
    /// Runs a slash command in a session. Backends with a dedicated command API use it; the rest
    /// fall back to sending `/name arguments` as prompt text, which is how a CLI-backed agent
    /// resolves commands anyway. Either road carries the run's model, effort and agent: a command
    /// is a turn, and a turn the client picked a model for must reach the server carrying it.
    func runCommand(_ run: CommandRun, in sessionID: String) async throws
    /// Whether running a command is indistinguishable from sending its text as a prompt. When true
    /// a client can route commands through its ordinary send path — echoing the typed command into
    /// the transcript and showing the turn start — instead of firing a side-channel request whose
    /// effect only appears once the server streams it back.
    var resolvesCommandsFromPromptText: Bool { get }
    /// The session's standing goal, if the backend tracks one.
    func goal(for sessionID: String) async throws -> SessionGoal?
    /// A turn this server's own machine cut off, if it knows of one. `nil` means nothing was
    /// interrupted; a backend that cannot tell throws ``AgentError/unsupported(_:)``, which is a
    /// different answer and must not be rendered as "nothing happened".
    func interruption(for sessionID: String) async throws -> TurnInterruption?
    /// A compaction this server is running right now, as the server itself reports it rather than
    /// as this process remembers it.
    ///
    /// Compacting is minutes of work that on some backends is not a turn at all, so the only thing
    /// saying it is happening is an activity held in memory by whoever started it. Leave the
    /// conversation and come back — a fresh screen, a second device, a relaunch — and that memory
    /// is gone while the machine is still rewriting the transcript, which leaves a conversation
    /// being replaced looking like an idle one. Read at every transcript load, so the card comes
    /// back with the conversation.
    ///
    /// `nil` means nothing is being summarized *or* that this backend cannot tell; a caller must
    /// therefore adopt an answer, never clear a running compaction because of a nil.
    func runningCompaction(for sessionID: String) async throws -> CompactionActivity?
    /// Picks the interrupted turn back up on the server that holds it.
    func resumeInterruption(sessionID: String) async throws
    /// Lets the interrupted turn go without continuing it. The record goes; the transcript keeps
    /// whatever actually happened.
    func dismissInterruption(sessionID: String) async throws
    /// Subagents spawned within a session (Claude Code sidecar transcripts). Empty when unsupported.
    func subagents(for sessionID: String) async throws -> [SubagentSummary]
    /// A subagent's full transcript, rendered in the same message model as the session itself.
    func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage]
    /// Searches inside every conversation this server has stored — what was said, what was
    /// reasoned, what was run and what it answered — rather than only their titles. Throws
    /// ``AgentError/unsupported(_:)`` by default; check ``BackendCapabilities/supportsTranscriptSearch``
    /// before offering it, and treat a server that lacks it as one that cannot answer rather than
    /// one that found nothing.
    func searchTranscripts(_ query: String, limit: Int) async throws -> TranscriptSearchResult
    /// Winds the conversation back to `messageID`: that message and everything after it are set
    /// aside and the files the agent changed since are put back, until ``restoreRevert(sessionID:)``
    /// undoes it or the next prompt makes it final. The server refuses while a turn is running.
    /// Throws ``AgentError/unsupported(_:)`` by default; check ``BackendCapabilities/supportsRevert``.
    func revert(sessionID: String, to messageID: String) async throws -> SessionRevert
    /// Undoes the revert standing on the conversation: the messages come back into effect and the
    /// files return to how the agent left them.
    func restoreRevert(sessionID: String) async throws
    /// Hands a prompt to the server. When nothing is running it starts at once and the result
    /// says so; otherwise it joins the server's queue behind the running turn and the server
    /// starts it when its turn comes. The prompt's id makes this safe to repeat: asking again with
    /// the same id changes nothing and answers the current queue. Throws
    /// ``AgentError/unsupported(_:)`` by default; check ``BackendCapabilities/supportsServerQueue``.
    func enqueue(sessionID: String, prompt: EnqueuePrompt) async throws -> EnqueueResult
    /// Changes a prompt still waiting in the queue and answers the queue as it now stands. Throws
    /// ``QueueError/alreadyStarted`` when the prompt started or is gone, and
    /// ``AgentError/unsupported(_:)`` by default; check ``BackendCapabilities/supportsQueueEdit``.
    func editQueued(sessionID: String, id: String, edit: QueuedPromptEdit) async throws
        -> QueueSnapshot
    /// Takes a prompt out of the queue and answers the queue as it now stands. An id that is
    /// already gone changes nothing, so a retry is safe; a prompt that has started throws
    /// ``QueueError/alreadyStarted``. Throws ``AgentError/unsupported(_:)`` by default.
    func cancelQueued(sessionID: String, id: String) async throws -> QueueSnapshot
    /// Lifts the pause a Stop left on the queue and starts its head if the conversation is idle.
    /// Throws ``AgentError/unsupported(_:)`` by default.
    func resumeQueue(sessionID: String) async throws -> QueueSnapshot
    /// Changes the level the conversation thinks at without a message: a turn under way takes it
    /// in at its next step, and the next turn otherwise. The conversation's recorded level stays
    /// what its last message set. Throws ``AgentError/unsupported(_:)`` by default; check
    /// ``BackendCapabilities/supportsLiveEffort``.
    func setLiveEffort(sessionID: String, effort: String) async throws -> LiveEffort
    /// A self-contained, side-effect-free request that answers only once this session's turn ends
    /// or needs the person — safe to hand to a background `URLSession` this process does not
    /// itself drive. `nil` when ``turnWaitSupport()`` is not ``TurnWaitSupport/supported``.
    func turnWaitRequest(for sessionID: String) async throws -> TurnWaitRequest?
    /// The same request, held for what the caller is waiting to hear: the turn ending, or the work
    /// it belongs to settling. Defaults to ``turnWaitRequest(for:)`` for a server that cannot tell
    /// the two apart.
    func turnWaitRequest(for sessionID: String, until: TurnWaitUntil) async throws -> TurnWaitRequest?
    /// Whether, and why not, this session's server can be waited on right now. Defaults to
    /// ``TurnWaitSupport/unavailable(_:)`` with ``TurnWaitSupport/Reason/none``.
    func turnWaitSupport() async -> TurnWaitSupport
    /// Reads what a ``turnWaitRequest(for:)`` answered with, from the raw response a caller — very
    /// possibly a background session in another process — actually received. Throws for any
    /// status or body this backend cannot make sense of, which a caller treats the same as an
    /// unknown or unsupported wait rather than a settled outcome.
    func turnWaitResult(
        status: Int, headers: [String: String], body: Data, sessionID: String
    ) async throws -> TurnWaitResult
}

extension CodingAgentBackend {
    public func revert(sessionID: String, to messageID: String) async throws -> SessionRevert {
        throw AgentError.unsupported("revert")
    }

    public func restoreRevert(sessionID: String) async throws {
        throw AgentError.unsupported("revert")
    }

    public func abort(sessionID: String) async throws {
        throw AgentError.unsupported("abort")
    }

    public func enqueue(sessionID: String, prompt: EnqueuePrompt) async throws -> EnqueueResult {
        throw AgentError.unsupported("queue")
    }

    public func editQueued(sessionID: String, id: String, edit: QueuedPromptEdit) async throws
        -> QueueSnapshot
    {
        throw AgentError.unsupported("queue")
    }

    public func cancelQueued(sessionID: String, id: String) async throws -> QueueSnapshot {
        throw AgentError.unsupported("queue")
    }

    public func setLiveEffort(sessionID: String, effort: String) async throws -> LiveEffort {
        throw AgentError.unsupported("effort")
    }

    public func resumeQueue(sessionID: String) async throws -> QueueSnapshot {
        throw AgentError.unsupported("queue")
    }

    public func stopBackgroundWork(sessionID: String) async throws {
        throw AgentError.unsupported("background stop")
    }

    public func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws
    {
        throw AgentError.unsupported("permissions")
    }

    public func answerQuestion(_ request: QuestionRequest, answers: [[String]]) async throws {
        throw AgentError.unsupported("questions")
    }

    public func rejectQuestion(_ request: QuestionRequest) async throws {
        throw AgentError.unsupported("questions")
    }

    public func pendingQuestions(for sessionID: String) async throws -> [QuestionRequest] { [] }

    public func pendingQuestions(
        in messages: [ChatMessage], sessionID: String
    ) -> [QuestionRequest] { [] }

    public func deleteSession(_ sessionID: String) async throws {
        throw AgentError.unsupported("deleteSession")
    }

    public func availableModels() async throws -> [ModelInfo] { [] }
    public func availableAgents() async throws -> [String] { [] }
    public func defaultModel() async throws -> ModelSelection? { nil }

    public var reasoningEffortOptions: [String] { [] }
    public func setReasoningEffort(_ level: String) async throws {
        throw AgentError.unsupported("reasoningEffort")
    }
    public func applyModelSelection(_ model: ModelSelection) async throws {
        throw AgentError.unsupported("modelSelection")
    }
    public func clearConversation(_ sessionID: String) async throws {
        throw AgentError.unsupported("clearConversation")
    }
    public func projects() async throws -> [AgentProject] { [] }

    public func listAllSessions(knownDirectories: [String]) async throws -> [AgentSession] {
        try await listSessions().filter { !$0.isSubagent }
    }

    public func listSessions(inWorktree worktree: String?) async throws -> [AgentSession] {
        try await listSessions()
    }

    public func revision(for sessionID: String) async throws -> SessionRevision? { nil }
    public func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot? { nil }

    public func transcript(for sessionID: String, after messageID: String) async throws
        -> TranscriptSnapshot?
    { nil }

    public func transcriptStillBegins(with messageID: String, for sessionID: String) async throws
        -> Bool?
    { nil }

    public func transcript(for sessionID: String) async throws -> TranscriptSnapshot {
        TranscriptSnapshot(messages: try await messages(for: sessionID), status: nil)
    }

    public func sessionUsage(_ sessionID: String) async throws -> AgentUsage? { nil }
    public func sessionSpend(_ sessionID: String) async throws -> SessionSpendReport? { nil }
    public func usageAnalytics(days: Int) async throws -> UsageAnalyticsReport? { nil }
    public func usageQuota() async throws -> UsageQuota? { nil }
    public func additionalUsageQuotas() async throws -> [UsageQuota] { [] }
    public func forkSession(_ sessionID: String) async throws -> AgentSession {
        throw AgentError.unsupported("fork")
    }

    public func setSessionSaved(_ sessionID: String, saved: Bool) async throws {
        throw AgentError.unsupported("saved chats")
    }

    public func setSessionMarks(_ sessionID: String, _ change: SessionMarkChange) async throws {
        throw AgentError.unsupported("session marks")
    }

    public func renameSession(_ sessionID: String, title: String) async throws {
        throw AgentError.unsupported("rename")
    }

    public func availableCommands(directory: String?) async throws -> [AgentCommand] { [] }

    public func availableCommands(directory: String?, agentID: String?) async throws -> [AgentCommand] {
        try await availableCommands(directory: directory)
    }

    /// Prompt text is the universal fallback: an agent CLI resolves `/name args` from a plain
    /// prompt, so a backend only needs to override this if it has a first-class command endpoint.
    public func runCommand(_ run: CommandRun, in sessionID: String) async throws {
        try await send(run.prompt, to: sessionID)
    }

    public var resolvesCommandsFromPromptText: Bool { true }

    public func goal(for sessionID: String) async throws -> SessionGoal? { nil }

    public func interruption(for sessionID: String) async throws -> TurnInterruption? {
        throw AgentError.unsupported("interruption")
    }

    public func runningCompaction(for sessionID: String) async throws -> CompactionActivity? {
        nil
    }

    public func resumeInterruption(sessionID: String) async throws {
        throw AgentError.unsupported("interruption")
    }

    public func dismissInterruption(sessionID: String) async throws {
        throw AgentError.unsupported("interruption")
    }

    public func subagents(for sessionID: String) async throws -> [SubagentSummary] { [] }

    public func attachmentData(_ file: FileReference) async throws -> Data {
        throw AgentError.unsupported("attachments")
    }

    public func searchTranscripts(_ query: String, limit: Int) async throws
        -> TranscriptSearchResult
    {
        throw AgentError.unsupported("search")
    }

    public func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage] {
        throw AgentError.unsupported("subagents")
    }
}

public protocol FileBrowsingBackend: CodingAgentBackend {
    func listFiles(path: String?) async throws -> [FileNode]
    func fileContent(path: String) async throws -> String
    func diff(sessionID: String) async throws -> [FileDiff]
    func find(pattern: String) async throws -> [String]
    func providers() async throws -> [Provider]
}
