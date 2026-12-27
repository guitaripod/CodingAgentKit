import Foundation

public struct ModelSelection: Sendable, Hashable, Codable {
    public var providerID: String
    public var modelID: String

    public init(providerID: String, modelID: String) {
        self.providerID = providerID
        self.modelID = modelID
    }

    /// Parses a `providerID/modelID` string; returns nil if either side is empty.
    public init?(string: String) {
        guard let slash = string.firstIndex(of: "/") else { return nil }
        let provider = String(string[..<slash])
        let model = String(string[string.index(after: slash)...])
        guard !provider.isEmpty, !model.isEmpty else { return nil }
        self.init(providerID: provider, modelID: model)
    }

    public var rawValue: String { "\(providerID)/\(modelID)" }
}

public struct PromptAttachment: Sendable, Hashable, Codable {
    public var mime: String
    public var filename: String?
    public var data: Data?
    public var url: String?
    /// How many bytes the file has, where they are not in `data`.
    public var size: Int?

    public init(mime: String, filename: String? = nil, data: Data? = nil, url: String? = nil, size: Int? = nil) {
        self.mime = mime
        self.filename = filename
        self.data = data
        self.url = url
        self.size = size
    }
}

public struct SendPrompt: Sendable, Hashable, Codable {
    public var text: String
    public var model: ModelSelection?
    public var reasoningEffort: String?
    public var agent: String?
    public var attachments: [PromptAttachment]
    /// How long the person wants replies from this message on, in words the agent reads; empty
    /// asks for no style, nil leaves the conversation's as it is. When nil, `ReplyStyleSource`
    /// is asked.
    public var replyStyle: String?
    /// The models the person @-mentioned in this message, for the lead's bridge to keep as the
    /// conversation's roster. Nil and empty both leave the roster as it was.
    public var peers: [PeerRosterEntry]?

    public init(
        text: String,
        model: ModelSelection? = nil,
        reasoningEffort: String? = nil,
        agent: String? = nil,
        attachments: [PromptAttachment] = [],
        replyStyle: String? = nil,
        peers: [PeerRosterEntry]? = nil
    ) {
        self.text = text
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.agent = agent
        self.attachments = attachments
        self.replyStyle = replyStyle
        self.peers = peers
    }
}

/// Where a send that names no reply style finds the person's, by conversation id: set once by an
/// app, so a message sent from anywhere (a chat, a notification, a quick ask) carries it.
public enum ReplyStyleSource {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var provider: (@Sendable (String) -> String?)?

    public static func set(_ source: (@Sendable (String) -> String?)?) {
        lock.withLock { provider = source }
    }

    public static func style(for sessionID: String) -> String? {
        lock.withLock { provider }?(sessionID)
    }
}

/// Per-model input capabilities, as advertised by the server's model catalog.
/// Absent (`nil` on `ModelInfo`) means the server didn't say — callers should
/// fall back to the backend-level capability rather than assuming either way.
public struct ModelCapabilities: Sendable, Hashable, Codable {
    public var attachment: Bool
    public var imageInput: Bool
    public var pdfInput: Bool

    public init(attachment: Bool, imageInput: Bool, pdfInput: Bool) {
        self.attachment = attachment
        self.imageInput = imageInput
        self.pdfInput = pdfInput
    }
}

public struct ModelInfo: Identifiable, Sendable, Hashable, Codable {
    public let id: String
    public var name: String
    public var providerID: String
    public var capabilities: ModelCapabilities?
    /// Named effort/thinking variants the server accepts for this model (opencode calls them
    /// variants: "low", "high", …), in ascending effort order. `nil` or empty means the model
    /// takes no per-turn effort control.
    public var variants: [String]?
    /// How many tokens the model can hold at once, as the server's catalog states it. Nil means
    /// the catalog did not say, and a client may fall back to what it knows about the name.
    public var contextWindow: Int?
    /// The ACP agent that runs this model, by name, when the model is reached through an agent the
    /// server hosts (Hermes, Gemini CLI) rather than through the server's own. Its ``providerID``
    /// is then the agent's id, and a conversation started on it is a conversation with that agent.
    public var agentName: String?
    /// Why the model's provider would not answer lately, while the server believes it still stands.
    public var refusal: ModelRefusal?
    /// The model's name as its author wrote it (`Qwen4-35B-A3B-Optimus-Crime`), where the server
    /// that runs it says, for a model whose id and name are a codename that names no maker.
    public var family: String?

    public init(
        id: String, name: String, providerID: String, capabilities: ModelCapabilities? = nil,
        variants: [String]? = nil, contextWindow: Int? = nil, agentName: String? = nil,
        refusal: ModelRefusal? = nil, family: String? = nil
    ) {
        self.refusal = refusal
        self.family = family
        self.id = id
        self.name = name
        self.providerID = providerID
        self.capabilities = capabilities
        self.variants = variants
        self.contextWindow = contextWindow
        self.agentName = agentName
    }

    public var isAgentModel: Bool { agentName != nil }

    public var selection: ModelSelection { ModelSelection(providerID: providerID, modelID: id) }
}

public struct Provider: Identifiable, Sendable, Hashable, Codable {
    public let id: String
    public var name: String
    public var models: [ModelInfo]
    public var defaultModelID: String?

    public init(id: String, name: String, models: [ModelInfo], defaultModelID: String? = nil) {
        self.id = id
        self.name = name
        self.models = models
        self.defaultModelID = defaultModelID
    }
}
