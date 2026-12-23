import AgentCore
import BridgeKit
import Foundation

/// The Claude Code chats kept on this computer, read straight from the folder the CLI writes them
/// in, with no server between.
///
/// It reads and never writes. Every chat in the folder is listed and opens whole, moves while its
/// agent works and can be searched; nothing can be sent to one, answered in it, renamed or deleted
/// (``BackendCapabilities/watchesOnly``). A chat wears the id tailscode-server gives the same
/// transcript, so once a server runs on this computer it is the same conversation there.
///
/// What a transcript does not say, this cannot either: a tool waiting for leave in a terminal is
/// written down only once it is answered, so such a chat reads as still working.
public struct LocalBackend: CodingAgentBackend {
    private let chats: LocalChats

    /// - Parameters:
    ///   - folder: where Claude Code keeps its projects, `~/.claude/projects` unless it was moved.
    ///   - readsNamedFiles: whether a picture or a video a chat only names is read where it lies. An
    ///     app that was handed `folder` and nothing else says no, and such a file is then shown only
    ///     as far as the transcript keeps a copy of it.
    public init(folder: URL, readsNamedFiles: Bool) {
        chats = LocalChats(folder: folder, readsNamedFiles: readsNamedFiles)
    }

    public var folder: URL { chats.folder }
    public var agentType: AgentType { .claudeCode }
    public var capabilities: BackendCapabilities { Self.watching }

    /// The interruption flag is the truth and not a promise: whether a turn was cut off cannot be
    /// told from a turn still waiting in a terminal, so nothing is reported and nothing is guessed.
    /// Attachments are taken because an answer is written here and goes out through the server that
    /// takes this folder's place, pictures and all.
    private static let watching = BackendCapabilities(
        supportsFileBrowsing: false, supportsDiffs: false, supportsPermissions: false,
        supportsMultipleSessions: true, supportsModelSelection: false, supportsAttachments: true,
        supportsQuestions: true, answersQuestionsByMessage: true, supportsSubagents: true,
        supportsGoals: true, reportsMessageCompletion: false, reportsInterruptions: true,
        transcriptCarriesSidecar: true, transcriptReadsDifferences: true,
        supportsTranscriptSearch: true, watchesOnly: true)

    public func health() async throws -> ServerHealth {
        try chats.checkReadable()
        return ServerHealth(healthy: true)
    }

    public func listSessions() async throws -> [AgentSession] { try await chats.sessions() }

    public func messages(for sessionID: String) async throws -> [ChatMessage] {
        try await transcript(for: sessionID).messages
    }

    public func transcript(for sessionID: String) async throws -> TranscriptSnapshot {
        try await chats.transcript(sessionID)
    }

    public func recentTranscript(for sessionID: String, limit: Int) async throws -> TranscriptSnapshot? {
        await chats.recentTranscript(sessionID)
    }

    public func revision(for sessionID: String) async throws -> SessionRevision? {
        await chats.revision(sessionID)
    }

    public func goal(for sessionID: String) async throws -> SessionGoal? {
        await chats.goal(sessionID)
    }

    public func interruption(for sessionID: String) async throws -> TurnInterruption? { nil }

    public func subagents(for sessionID: String) async throws -> [SubagentSummary] {
        await chats.agents(sessionID)
    }

    public func subagentMessages(sessionID: String, agentID: String) async throws -> [ChatMessage] {
        try await chats.agentMessages(sessionID, agentID: agentID)
    }

    public func pendingQuestions(
        in messages: [ChatMessage], sessionID: String
    ) -> [QuestionRequest] {
        QuestionRequest.awaitingAnswer(in: messages, sessionID: sessionID)
    }

    /// Putting a question away is this reader's own business and writes nothing.
    public func rejectQuestion(_ request: QuestionRequest) async throws {}

    public func searchTranscripts(_ query: String, limit: Int) async throws -> TranscriptSearchResult {
        try chats.checkReadable()
        return await chats.search(query, limit: limit)
    }

    public func attachmentData(_ file: FileReference) async throws -> Data {
        try await chats.bytes(of: file)
    }

    /// The names a chat's own model is shown by; nothing can be picked for a chat that is only read.
    public func availableModels() async throws -> [ModelInfo] { BridgeBackend.models }

    public func createSession(title: String?, directory: String?) async throws -> AgentSession {
        throw AgentError.unsupported("createSession")
    }

    public func send(_ prompt: SendPrompt, to sessionID: String) async throws {
        throw AgentError.unsupported("send")
    }

    public func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error> {
        let chats = chats
        return AsyncThrowingStream { events in
            let id = UUID()
            let joining = Task { await chats.read(sessionID, id, events) }
            events.onTermination = { _ in
                joining.cancel()
                Task { await chats.leave(id) }
            }
        }
    }
}

extension LocalBackend: SessionListStreaming, SubagentStreaming {
    public func sessionListChanges() async -> AsyncStream<SessionListChange>? {
        let chats = chats
        return AsyncStream { changes in
            let id = UUID()
            let joining = Task { await chats.watchList(id, changes) }
            changes.onTermination = { _ in
                joining.cancel()
                Task { await chats.leave(id) }
            }
        }
    }

    public func subagentChanges(for sessionID: String) async -> AsyncStream<[SubagentSummary]>? {
        let chats = chats
        return AsyncStream { changes in
            let id = UUID()
            let joining = Task { await chats.watchAgents(of: sessionID, id, changes) }
            changes.onTermination = { _ in
                joining.cancel()
                Task { await chats.leave(id) }
            }
        }
    }
}

extension LocalBackend: MediaStreamingBackend {
    /// A player opens the file where it lies; nil when files outside the folder are not looked at.
    public func mediaStream(for file: FileReference, playback: MediaPlayback) async throws -> MediaStream? {
        guard chats.readsNamedFiles, let path = ServerFile.path(of: file) ?? file.path else { return nil }
        guard FileManager.default.isReadableFile(atPath: path) else {
            throw AgentError.http(status: 404, body: "")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int
        return MediaStream(url: URL(fileURLWithPath: path), mime: file.mime, size: size)
    }
}

/// The folder Claude Code keeps its chats in was moved or deleted, or may no longer be read.
public struct LocalFolderUnreadable: Error, Sendable, Equatable {
    public let path: String
}
