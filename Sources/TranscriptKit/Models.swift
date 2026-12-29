import Foundation

public enum Role: String, Codable, Sendable {
    case user
    case assistant
    /// Neither side of the conversation — a boundary the CLI recorded in it, such as a compaction.
    case system
}

public enum ToolStatus: String, Codable, Sendable {
    case running
    case completed
    case error
    /// A call ended rather than finished — an interrupted turn's tool whose result never arrived.
    case stopped
}

public struct ToolCall: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var input: String
    public var output: String?
    public var status: ToolStatus
    /// How the work this call handed to the background ended. A tool that starts a workflow or a
    /// background command answers within milliseconds and the work runs for minutes, so the call's
    /// own `output` is a receipt for a launch and says nothing about an ending. The harness reports
    /// the ending in its own line later, naming the call; this is that report seated back on it.
    public var background: BackgroundOutcome?
    /// The pictures, videos and songs the call wrote, proved on disk (`MadeMedia`), so a client
    /// shows what a turn made even when the reply never names its path.
    public var made: [FileRef]?
    /// When the call was made, said of a call that handed its work to the background. The message
    /// holding the call is dated by its first word, minutes earlier in a long turn, so without this
    /// a client times the work from before it began.
    public var launchedAt: Date?

    public init(
        id: String, name: String, input: String, output: String? = nil, status: ToolStatus,
        background: BackgroundOutcome? = nil, made: [FileRef]? = nil, launchedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.input = input
        self.output = output
        self.status = status
        self.background = background
        self.made = made
        self.launchedAt = launchedAt
    }
}

/// The end of work a tool call handed to the background, as the harness reported it.
///
/// The report is a `<task-notification>` line in the transcript, which is condensed to one human
/// sentence before a client ever sees it — the ids and the returned value inside it are the only
/// proof a run ended, and prose is not a place to keep proof. So it travels as this instead.
public struct BackgroundOutcome: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case completed
        case failed
        /// Killed rather than finished — a timeout, a teardown, someone pressing stop. Over, with
        /// no answer, which is a different fact from a failure.
        case stopped
    }

    public var taskID: String?
    public var status: Status
    public var summary: String?
    public var result: String?
    public var reportedAt: Date?

    public init(
        taskID: String? = nil, status: Status, summary: String? = nil, result: String? = nil,
        reportedAt: Date? = nil
    ) {
        self.taskID = taskID
        self.status = status
        self.summary = summary
        self.result = result
        self.reportedAt = reportedAt
    }
}

/// A file in a conversation: one that travelled with a prompt, or one the agent
/// read and is therefore showing. `url` is relative to the bridge root so a
/// client can fetch the bytes without knowing where on the host they landed.
public struct FileRef: Codable, Sendable, Equatable {
    public var path: String
    public var mime: String
    public var filename: String?
    public var url: String?

    public init(
        path: String, mime: String, filename: String? = nil, url: String? = nil
    ) {
        self.path = path
        self.mime = mime
        self.filename = filename
        self.url = url
    }
}

/// The seam left where the CLI replaced the conversation so far with a summary of it. The numbers
/// come straight off the transcript's `compact_boundary` record; ``summary`` is the
/// `isCompactSummary` message that follows it, which is a 16k-word artifact no client should ever
/// render as a chat bubble.
public struct Compaction: Codable, Sendable, Equatable {
    public var trigger: String?
    public var tokensBefore: Int?
    public var tokensAfter: Int?
    public var durationMs: Double?
    public var preservedMessages: Int?
    public var summary: String?

    public init(
        trigger: String? = nil, tokensBefore: Int? = nil, tokensAfter: Int? = nil, durationMs: Double? = nil,
        preservedMessages: Int? = nil, summary: String? = nil
    ) {
        self.trigger = trigger
        self.tokensBefore = tokensBefore
        self.tokensAfter = tokensAfter
        self.durationMs = durationMs
        self.preservedMessages = preservedMessages
        self.summary = summary
    }
}

public enum Part: Codable, Sendable, Equatable {
    case text(String)
    case reasoning(String)
    case tool(ToolCall)
    case file(FileRef)
    case compaction(Compaction)

    private enum CodingKeys: String, CodingKey { case kind, text, tool, file, compaction }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let value):
            try c.encode("text", forKey: .kind)
            try c.encode(value, forKey: .text)
        case .reasoning(let value):
            try c.encode("reasoning", forKey: .kind)
            try c.encode(value, forKey: .text)
        case .tool(let call):
            try c.encode("tool", forKey: .kind)
            try c.encode(call, forKey: .tool)
        case .file(let file):
            try c.encode("file", forKey: .kind)
            try c.encode(file, forKey: .file)
        case .compaction(let value):
            try c.encode("compaction", forKey: .kind)
            try c.encode(value, forKey: .compaction)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "tool": self = .tool(try c.decode(ToolCall.self, forKey: .tool))
        case "reasoning": self = .reasoning(try c.decode(String.self, forKey: .text))
        case "file": self = .file(try c.decode(FileRef.self, forKey: .file))
        case "compaction":
            self = .compaction(try c.decode(Compaction.self, forKey: .compaction))
        default: self = .text(try c.decode(String.self, forKey: .text))
        }
    }
}

public struct Message: Codable, Sendable, Equatable {
    public var id: String
    public var role: Role
    public var parts: [Part]
    public var createdAt: Date
    /// How long the turn took: from the moment the person pressed return to the last thing the
    /// turn wrote, which is the wait they actually had rather than the model's own share of it.
    /// It grows while the turn does and stops because the turn stopped. Deliberately not a second
    /// timestamp — a message that carries an end stamp reads as finished to everything that has
    /// to tell a live turn from a settled one, and this bridge stamps no completion.
    public var seconds: Double?
    /// What answered, as the CLI recorded it on the turn's own API calls — never the session's
    /// configured model, which is what it would run *next* rather than what it just ran.
    public var model: String?
    /// Everything the turn's calls consumed, added up with each API message charged exactly once:
    /// the CLI repeats a call's usage on every line it writes for that call, so counting lines
    /// inflates a turn by nearly two.
    public var usage: TokenCounts?
    /// What the turn's *last* API call was handed and wrote back, which is the conversation's
    /// footprint in the model's context window right now. `usage` adds every call together — the
    /// right number for a bill, and roughly the call count times too large for a window — so a
    /// client asking how full the window is reads this one and never the sum.
    public var context: TokenCounts?
    /// Priced from the same rate table the spend report uses, so a turn's own account and the
    /// conversation's total can never disagree. An estimate, and every surface says so.
    public var costUSD: Double?
    /// The effort level the turn ran at, as the agent recorded it on the turn itself, so a client
    /// can tell what each level costs. Absent where the agent recorded none.
    public var effort: String?
    /// What this message is when nobody typed it: the harness reporting that work the agent left
    /// running has ended. The sentence still rides in the message's text for a client that knows
    /// no better; one that does draws a note between the turns instead of a prompt.
    public var notice: Notice?
    /// Why the answer ended in a failure, in the agent's own words, when it recorded one on the
    /// answer itself: a conversation read from an agent's transcript keeps the failed turn.
    public var error: String?
    /// The question card this message answers, by its call's id, when the person's words went
    /// to an agent as the answer to what it had asked and not as a prompt of their own.
    public var answers: String?
    /// The model that said this, when it is a guest in the conversation and not the conversation's
    /// own. On a ``notice`` it is who handed the floor over. Added to, never renamed.
    public var speaker: Speaker?
    /// The models the person spoke to with this message instead of the conversation's own.
    public var addressed: [Speaker]?

    public init(
        id: String, role: Role, parts: [Part], createdAt: Date, seconds: Double? = nil, model: String? = nil,
        usage: TokenCounts? = nil, context: TokenCounts? = nil, costUSD: Double? = nil, effort: String? = nil,
        notice: Notice? = nil, error: String? = nil, answers: String? = nil, speaker: Speaker? = nil,
        addressed: [Speaker]? = nil
    ) {
        self.id = id
        self.role = role
        self.parts = parts
        self.createdAt = createdAt
        self.seconds = seconds
        self.model = model
        self.usage = usage
        self.context = context
        self.costUSD = costUSD
        self.effort = effort
        self.notice = notice
        self.error = error
        self.answers = answers
        self.speaker = speaker
        self.addressed = addressed
    }
}

/// A model the person brought into a conversation that another model runs: it answers there under
/// its own name, from a conversation of its own that only it reads. Added to, never renamed.
public struct Speaker: Codable, Sendable, Equatable {
    /// What it is called in the conversation's words, `opus`.
    public var handle: String
    /// The name the person reads.
    public var name: String
    public var model: String
    public var level: String?
    /// The machine it runs on, as people read it.
    public var machine: String
    /// The client's own id for the server it runs on.
    public var server: String
    public var local: Bool?
    /// The run it speaks from, `opus#1`, which its approvals and its Stop are named by.
    public var run: String?

    public init(
        handle: String, name: String, model: String, level: String? = nil, machine: String, server: String,
        local: Bool? = nil, run: String? = nil
    ) {
        self.handle = handle
        self.name = name
        self.model = model
        self.level = level
        self.machine = machine
        self.server = server
        self.local = local
        self.run = run
    }
}

/// The harness's own line in a conversation, said in a shape a client can draw without reading
/// English: which kind of work came back, how it ended, and what it was called.
///
/// Claude Code writes the end of a background command or agent as a line in the transcript and
/// starts a turn of its own on it. Sent as a prompt it wears the reader's voice in every client;
/// this says whose line it is.
public struct Notice: Codable, Sendable, Equatable {
    public enum Work: String, Codable, Sendable {
        case command
        case agent
    }

    public var work: Work
    public var outcome: BackgroundOutcome.Status
    public var title: String

    public init(
        work: Work, outcome: BackgroundOutcome.Status, title: String
    ) {
        self.work = work
        self.outcome = outcome
        self.title = title
    }
}

/// One `<task-notification>` line read whole: which work it reports on, which call started that
/// work, and how it ended. Internal to the fold — a client is handed the ``BackgroundOutcome`` this
/// resolves to, seated on the call, rather than a notification it would have to match up itself.
public struct TaskNotification: Sendable, Equatable {
    public var taskIDs: [String]
    public var toolUseID: String?
    public var status: BackgroundOutcome.Status
    public var summary: String?
    public var result: String?

    public init(
        taskIDs: [String], toolUseID: String? = nil, status: BackgroundOutcome.Status, summary: String? = nil,
        result: String? = nil
    ) {
        self.taskIDs = taskIDs
        self.toolUseID = toolUseID
        self.status = status
        self.summary = summary
        self.result = result
    }

    public func outcome(taskID: String?, at reportedAt: Date) -> BackgroundOutcome {
        BackgroundOutcome(
            taskID: taskID ?? taskIDs.first, status: status, summary: summary, result: result,
            reportedAt: reportedAt)
    }
}

/// The agents working for one session, as a list row can describe them.
public struct AgentActivity: Sendable {
    public var count: Int
    public var task: String?

    public init(
        count: Int, task: String? = nil
    ) {
        self.count = count
        self.task = task
    }
}
