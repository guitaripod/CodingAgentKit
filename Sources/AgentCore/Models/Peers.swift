import Foundation

/// What a peer does for the chat's model: change files in its own copy, answer without changing
/// anything, or check every change before the lead may apply it. Added to, never renamed.
public enum PeerRole: String, Sendable, Hashable, Codable, CaseIterable {
    case work
    case ask
    case check
}

/// The server a peer runs on, as a roster names it.
public struct PeerServerRef: Sendable, Hashable, Codable {
    /// The client's own id for the server, for the client's use only.
    public var id: String
    /// The machine's name as people read it.
    public var name: String
    /// Where the lead's bridge reaches it (`http://arch:4098`). Nil is the lead's own bridge.
    public var address: String?

    public init(id: String, name: String, address: String? = nil) {
        self.id = id
        self.name = name
        self.address = address
    }
}

/// A conversation that is already there, by the id its own server knows it under.
public struct PeerChatRef: Sendable, Hashable, Codable {
    public var sessionID: String
    public var title: String

    public init(sessionID: String, title: String) {
        self.sessionID = sessionID
        self.title = title
    }
}

/// One model the person @-mentioned, or one of their chats, as `SendRequest.peers` carries it to the lead's bridge
/// (tailscode-server 1.72). The bridge checks it, keeps it on the conversation's roster and writes
/// the `<peers>` block the lead reads.
public struct PeerRosterEntry: Sendable, Hashable, Codable {
    /// What the lead calls it: the chip's name in lower case, hyphens for spaces.
    public var handle: String
    /// The chip's name as the person reads it.
    public var name: String
    public var server: PeerServerRef
    /// The model as the peer's bridge takes it: `opus`, or an agent's `codex/gpt-6.3-astra`.
    public var model: String
    /// What the person reads the model as, with its door: "GPT-6.3 Astra via Codex".
    public var label: String?
    public var level: String?
    public var role: PeerRole
    /// How many of it run, 1 to 4: each copy is its own run and chat.
    public var copies: Int?
    /// The peer server's leave for this lead to start runs there (`POST /peers/grant`).
    public var grant: String?
    /// The model runs on the machine itself, so a run of it costs nothing.
    public var local: Bool?
    /// The entry is this conversation rather than a model: the lead may read it and ask it
    /// (``AgentCapabilities/supportsChatLinks``), and nothing is started for it.
    public var chat: PeerChatRef?
    /// The message is spoken to this model: it answers in the conversation itself, under its own
    /// name, and the conversation's model takes no turn (``AgentCapabilities/supportsGuests``).
    public var speaks: Bool?

    public init(
        handle: String, name: String, server: PeerServerRef, model: String, label: String? = nil,
        level: String? = nil, role: PeerRole = .work, copies: Int? = nil, grant: String? = nil,
        local: Bool? = nil, chat: PeerChatRef? = nil, speaks: Bool? = nil
    ) {
        self.chat = chat
        self.speaks = speaks
        self.handle = handle
        self.name = name
        self.server = server
        self.model = model
        self.label = label
        self.level = level
        self.role = role
        self.copies = copies
        self.grant = grant
        self.local = local
    }
}

/// A model the person brought into a conversation that another model runs, as the one who said a
/// message there. Added to, never renamed.
public struct ChatSpeaker: Sendable, Hashable, Codable {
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
    /// The run it speaks from, which its approvals and its Stop are named by.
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

/// Where a run is, as the lead's bridge reports it. A state this client does not know yet reads as
/// working, because the contract is added to and a newer bridge's word is still a run in flight.
public enum PeerRunState: String, Sendable, Hashable, Codable, CaseIterable {
    case starting
    case working
    case waitsForPerson
    case waitingForMachine
    case waitingForChange
    case checking
    /// A question to a chat that waits behind the turn that chat is on.
    case waitingForTurn
    case done
    case failed
    case stopped

    public var isSettled: Bool { self == .done || self == .failed || self == .stopped }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PeerRunState(rawValue: raw) ?? .working
    }
}

/// A check peer's word on a change.
public enum PeerVerdictWord: String, Sendable, Hashable, Codable, CaseIterable {
    case pass
    case concerns
    case fail
}

/// One checker's verdict on one change. A missing verdict is a checker that failed or was stopped.
public struct PeerCheck: Sendable, Hashable, Codable {
    public var handle: String
    public var run: String
    public var verdict: PeerVerdictWord?
    public var notes: String?

    public init(handle: String, run: String, verdict: PeerVerdictWord? = nil, notes: String? = nil) {
        self.handle = handle
        self.run = run
        self.verdict = verdict
        self.notes = notes
    }
}

/// A leave a peer waits on the person for: a tool it wants to run, or a question it put.
public struct PeerAsk: Sendable, Hashable, Codable {
    public var id: String
    public var title: String
    public var tool: String?
    public var question: Bool?

    public init(id: String, title: String, tool: String? = nil, question: Bool? = nil) {
        self.id = id
        self.title = title
        self.tool = tool
        self.question = question
    }
}

/// One file of a peer's change.
public struct PeerPatchFile: Sendable, Hashable, Codable {
    public var path: String
    public var added: Int
    public var removed: Int

    public init(path: String, added: Int, removed: Int) {
        self.path = path
        self.added = added
        self.removed = removed
    }
}

/// A peer's change, file by file.
public struct PeerPatch: Sendable, Hashable, Codable {
    public var files: [PeerPatchFile]

    public init(files: [PeerPatchFile]) { self.files = files }

    public var added: Int { files.reduce(0) { $0 + $1.added } }
    public var removed: Int { files.reduce(0) { $0 + $1.removed } }
}

/// What laying a change on the lead's tree did.
public struct PeerApplied: Sendable, Hashable, Codable {
    public var applied: [String]
    public var conflicts: [String]
    public var refused: String?

    public init(applied: [String], conflicts: [String] = [], refused: String? = nil) {
        self.applied = applied
        self.conflicts = conflicts
        self.refused = refused
    }
}

/// One run a lead started, as its card draws it: `SubagentSummary.peer`.
public struct PeerRun: Sendable, Hashable, Codable {
    /// The run's handle, `astra#1`.
    public var run: String
    public var handle: String
    public var name: String
    public var role: PeerRole
    public var model: String
    public var level: String?
    /// The machine the run is on, as people read it.
    public var machine: String
    /// The client's id for the server the run is on.
    public var server: String
    public var local: Bool?
    /// The peer's own conversation on its server.
    public var sessionID: String?
    public var state: PeerRunState
    public var step: String?
    public var asks: [PeerAsk]?
    public var headline: String?
    public var files: PeerPatch?
    public var applied: PeerApplied?
    public var checks: [PeerCheck]?
    /// The run this one checks, for a check run.
    public var checking: String?
    public var spendUSD: Double?
    /// The model that answered, when the provider says.
    public var ran: String?
    public var failure: String?
    /// Why the provider would not answer, when that is why the run failed.
    public var refusal: ModelRefusal?
    public var startedAt: Date
    public var settledAt: Date?
    /// When the run's machine stopped answering, while it has not answered since.
    public var awaySince: Date?
    /// The conversation asked, when the run is a question to one of the person's chats.
    public var chat: PeerChatRef?
    /// The first words of what it was asked.
    public var question: String?
    /// The run is a guest that answers in the conversation itself, so its words are messages there
    /// (``ChatMessage/speaker``) and it has no card.
    public var speaks: Bool?

    public init(
        run: String, handle: String, name: String, role: PeerRole, model: String, level: String? = nil,
        machine: String, server: String, local: Bool? = nil, sessionID: String? = nil,
        state: PeerRunState, step: String? = nil, asks: [PeerAsk]? = nil, headline: String? = nil,
        files: PeerPatch? = nil, applied: PeerApplied? = nil, checks: [PeerCheck]? = nil,
        checking: String? = nil, spendUSD: Double? = nil, ran: String? = nil, failure: String? = nil,
        refusal: ModelRefusal? = nil, startedAt: Date, settledAt: Date? = nil, awaySince: Date? = nil,
        chat: PeerChatRef? = nil, question: String? = nil, speaks: Bool? = nil
    ) {
        self.chat = chat
        self.speaks = speaks
        self.question = question
        self.refusal = refusal
        self.run = run
        self.handle = handle
        self.name = name
        self.role = role
        self.model = model
        self.level = level
        self.machine = machine
        self.server = server
        self.local = local
        self.sessionID = sessionID
        self.state = state
        self.step = step
        self.asks = asks
        self.headline = headline
        self.files = files
        self.applied = applied
        self.checks = checks
        self.checking = checking
        self.spendUSD = spendUSD
        self.ran = ran
        self.failure = failure
        self.startedAt = startedAt
        self.settledAt = settledAt
        self.awaySince = awaySince
    }
}

/// The lead a peer's conversation works for: `Session.askedBy` on the peer's server.
public struct PeerAskedBy: Sendable, Hashable, Codable {
    public var machine: String
    public var sessionID: String
    public var title: String
    public var model: String
    public var run: String

    public init(machine: String, sessionID: String, title: String, model: String, run: String) {
        self.machine = machine
        self.sessionID = sessionID
        self.title = title
        self.model = model
        self.run = run
    }
}

/// A peer server's leave for one lead conversation to start runs there, for a day.
public struct PeerGrant: Sendable, Hashable, Codable {
    public var grant: String
    public var expires: Date

    public init(grant: String, expires: Date) {
        self.grant = grant
        self.expires = expires
    }
}

/// The bridges that speak model peers (tailscode-server 1.72): a grant for a lead on another
/// server, and a run stopped from its card.
public protocol PeerHostingBackend: Sendable {
    /// Asks this server for leave for `leadSession`, which runs on `leadMachine`, to start runs here,
    /// and to read and ask the conversations here named in `chats`, and no others.
    func peerGrant(leadSession: String, leadMachine: String?, chats: [String]) async throws -> PeerGrant
    /// Stops one run a conversation on this server leads, and that run alone.
    func stopPeerRun(sessionID: String, run: String) async throws
    /// Stops the lead's turn and leaves every run it started going (⌥Stop, a long press on the phone).
    func abortKeepingPeers(sessionID: String) async throws
}

extension PeerHostingBackend {
    /// Leave to start runs here, and to reach no conversation that is already here.
    public func peerGrant(leadSession: String, leadMachine: String?) async throws -> PeerGrant {
        try await peerGrant(leadSession: leadSession, leadMachine: leadMachine, chats: [])
    }
}
