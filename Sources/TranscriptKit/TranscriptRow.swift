import Foundation

/// One conversation as a list can show it, read off its transcript and nothing else.
public struct TranscriptRow: Sendable, Equatable {
    public var id: String
    /// The name the conversation was given, or its first prompt when nobody has named it.
    public var title: String
    public var directory: String?
    /// What the last answer ran on, never what the conversation was started with; nil when nothing
    /// has answered yet and the reader knows no default.
    public var model: String?
    public var effort: String?
    public var createdAt: Date
    public var updatedAt: Date
    /// Something is moving in the conversation: its own turn, or an agent it sent out.
    public var active: Bool
    /// The conversation's own turn is open, narrower than ``active``.
    public var turnOpen: Bool
    /// How many agents are out for it and, when it is one, what that one was sent to do.
    public var agents: Int?
    public var agentTask: String?
    /// What the answer that closed the last turn began with; nil while anything is moving.
    public var lastWords: String?
    /// The question the conversation has stopped at; nil once it is answered, and once nobody has
    /// answered it for longer than ``TranscriptIndex/questionWindow``.
    public var asks: OpenQuestion?
    /// How long the agent has worked in it, in seconds: every turn that is over. Nil until its
    /// transcript has been counted (``WorkedLedger``).
    public var workedSeconds: TimeInterval?
    /// When the turn that is at work began, whose time comes on top of ``workedSeconds``.
    public var turnStartedAt: Date?
}

/// Who a conversation has its title from.
public enum TitleGiver: Sendable, Equatable {
    /// Named with `/rename`.
    case person
    /// Claude Code wrote it, as its own resume list shows it.
    case claude
    /// Nobody did, so it goes by its first prompt.
    case firstPrompt
}

/// The name on record for a conversation, and who gave it.
struct ChatName: Sendable, Equatable {
    var text: String
    var giver: TitleGiver
}

/// A question an agent put to the person through `AskUserQuestion` and nobody has answered.
public struct OpenQuestion: Sendable, Equatable {
    /// The call that asks it.
    public var id: String
    /// The question on one plain line, the first of them when it asks several.
    public var text: String
}

/// One conversation whole, as its transcript tells it.
public struct TranscriptConversation: Sendable, Equatable {
    public var id: String
    public var title: String
    public var titledBy: TitleGiver
    public var directory: String?
    public var model: String?
    public var effort: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [Message]
}

/// One agent a conversation sent out, read from the transcript it writes beside the conversation's.
public struct SidecarAgent: Sendable, Equatable {
    public var id: String
    public var title: String
    public var agentType: String?
    public var toolUseID: String?
    public var updatedAt: Date
    public var active: Bool
    public var completed: Bool
    /// The workflow run that fanned this agent out: the `workflows/<runID>/` folder its sidecar sits
    /// in, which is the `Run ID` the Workflow call answered with. A workflow agent has no spawning
    /// call to name it, so without this a chat that ran several workflows could not place it.
    public var runID: String?
    /// What a live agent is doing right now, from its sidecar: when it keeps a todo list, how far
    /// through it is; always, how many tools it has run and which one is current.
    public var startedAt: Date?
    public var toolCount: Int?
    public var currentTool: String?
    public var todosDone: Int?
    public var todosTotal: Int?
    public var currentTodo: String?
}
