import AgentCore
import BridgeKit
import Foundation
import TranscriptKit

/// One message as the transcript has it beside the same message as the client draws it, so a turn
/// that grew by a step costs that step and not the turn.
struct MappedMessage: Sendable {
    let source: TranscriptKit.Message
    let chat: ChatMessage

    /// The same shape ``BridgeBackend`` decodes off the wire, part ids and all: a chat read here and
    /// later through a server on this computer is the same chat to whatever holds it.
    init(_ source: TranscriptKit.Message, after before: MappedMessage? = nil) {
        self.source = source
        if let note = source.notice?.note {
            chat = ChatMessage(
                id: source.id, role: .system, agentType: .claudeCode,
                parts: [MessagePart(id: "\(source.id)/note", kind: .note(note))],
                createdAt: source.createdAt, completedAt: source.createdAt)
            return
        }
        let model = BridgeModelName.split(source.model)
        let usage = source.usage?.client
        chat = ChatMessage(
            id: source.id, role: source.role.client, agentType: .claudeCode,
            parts: Self.parts(of: source, after: before), createdAt: source.createdAt,
            error: source.error.unlessEmpty, costUSD: source.costUSD,
            providerID: model.providerID, modelID: model.modelID,
            reasoningEffort: source.effort.unlessEmpty,
            totalTokens: usage.map(\.total), usage: usage, context: source.context?.client,
            duration: source.seconds)
    }

    private static func parts(
        of source: TranscriptKit.Message, after before: MappedMessage?
    ) -> [MessagePart] {
        let known = before.flatMap { $0.source.notice == nil ? $0 : nil }
        var seen: [String: Int] = [:]
        return source.parts.enumerated().map { index, part in
            let name = part.clientID
            let earlier = seen[name, default: 0]
            seen[name] = earlier + 1
            let id = earlier == 0 ? name : "\(name)-\(earlier)"
            if let known, index < known.source.parts.count, known.source.parts[index] == part {
                return MessagePart(id: id, kind: known.chat.parts[index].kind)
            }
            return MessagePart(id: id, kind: part.clientKind)
        }
    }

    /// A conversation mapped in place, remapping only what differs from the last look at it.
    static func mapping(
        _ messages: [TranscriptKit.Message], after before: [MappedMessage]
    ) -> [MappedMessage] {
        messages.enumerated().map { index, message in
            guard index < before.count, before[index].source.id == message.id else {
                return MappedMessage(message)
            }
            let known = before[index]
            return known.source == message ? known : MappedMessage(message, after: known)
        }
    }
}

extension TranscriptKit.Role {
    fileprivate var client: MessageRole {
        switch self {
        case .user: .user
        case .assistant: .assistant
        case .system: .system
        }
    }
}

extension TranscriptKit.Part {
    fileprivate var clientID: String {
        switch self {
        case .text: "text"
        case .reasoning: "reasoning"
        case .tool(let call): call.id
        case .file: "file"
        case .compaction: "compaction"
        }
    }

    fileprivate var clientKind: MessagePart.Kind {
        switch self {
        case .text(let value): .text(value)
        case .reasoning(let value): .reasoning(value)
        case .tool(let call): .tool(call.client)
        case .file(let file): .file(file.client)
        case .compaction(let value): .compaction(value.client)
        }
    }
}

extension TranscriptKit.ToolCall {
    fileprivate var client: ClientToolCall {
        ClientToolCall(
            id: id, name: name, status: status.client,
            input: try? JSONDecoder().decode(JSONValue.self, from: Data(input.utf8)),
            output: output, title: name, background: background?.client,
            made: made?.map(\.client), launchedAt: launchedAt)
    }
}

extension TranscriptKit.ToolStatus {
    fileprivate var client: ClientToolStatus {
        switch self {
        case .running: .running
        case .completed: .completed
        case .error: .error
        case .stopped: .stopped
        }
    }
}

extension TranscriptKit.BackgroundOutcome {
    fileprivate var client: ClientBackgroundOutcome {
        ClientBackgroundOutcome(
            taskID: taskID, status: status.client, summary: summary, result: result,
            reportedAt: reportedAt)
    }
}

extension TranscriptKit.BackgroundOutcome.Status {
    fileprivate var client: ClientBackgroundOutcome.Status {
        switch self {
        case .completed: .completed
        case .failed: .failed
        case .stopped: .stopped
        }
    }
}

extension TranscriptKit.FileRef {
    fileprivate var client: FileReference {
        FileReference(path: path, mime: mime, url: url, filename: filename)
    }
}

extension TranscriptKit.Compaction {
    fileprivate var client: ClientCompaction {
        ClientCompaction(
            trigger: trigger.flatMap(ClientCompaction.Trigger.init(rawValue:)),
            tokensBefore: tokensBefore, tokensAfter: tokensAfter,
            duration: durationMs.map { $0 / 1000 }, preservedMessageCount: preservedMessages,
            summary: summary.unlessEmpty)
    }
}

extension TranscriptKit.Notice {
    fileprivate var note: TranscriptNote? {
        guard !title.isEmpty else { return nil }
        let work: TranscriptNote.Work =
            switch self.work {
            case .command: .command
            case .agent: .agent
            }
        let outcome: TranscriptNote.Outcome =
            switch self.outcome {
            case .completed: .completed
            case .failed: .failed
            case .stopped: .cancelled
            }
        return TranscriptNote(.workFinished(title, work: work, outcome: outcome))
    }
}

extension TranscriptKit.TokenCounts {
    fileprivate var client: MessageUsage {
        MessageUsage(
            input: input, output: output, reasoning: 0, cacheRead: cacheRead, cacheWrite: cacheWrite,
            cacheLifetime: cacheWrite1h > 0 ? 3600 : cacheWrite5m > 0 ? 300 : nil)
    }
}

extension TranscriptKit.GoalStatus {
    var client: SessionGoal {
        SessionGoal(
            condition: condition, isMet: met, didFail: failed ?? false, reason: reason,
            iterations: iterations, duration: durationMs.map { $0 / 1000 }, tokens: tokens,
            updatedAt: updatedAt)
    }
}

extension TranscriptKit.TranscriptRow {
    var session: AgentSession {
        let model = BridgeModelName.split(self.model)
        return AgentSession(
            id: id, agentType: .claudeCode, title: title, directory: directory,
            createdAt: createdAt, updatedAt: updatedAt, isActive: active, model: model.modelID,
            modelProviderID: model.providerID, reasoningEffort: effort.unlessEmpty,
            activeAgents: agents, agentTask: agentTask, lastWords: lastWords.unlessEmpty,
            turnOpen: turnOpen, asks: asks.map { AskedQuestion(id: $0.id, text: $0.text) },
            workedSeconds: workedSeconds, turnStartedAt: turnStartedAt)
    }
}

extension TranscriptKit.SidecarAgent {
    var summary: SubagentSummary {
        SubagentSummary(
            id: id, title: title, agentType: agentType, toolUseID: toolUseID, updatedAt: updatedAt,
            isActive: active, isCompleted: completed, startedAt: startedAt, toolCount: toolCount,
            currentTool: currentTool, todosDone: todosDone, todosTotal: todosTotal,
            currentTodo: currentTodo, workflowRunID: runID)
    }
}

extension Optional where Wrapped == String {
    var unlessEmpty: String? { flatMap { $0.isEmpty ? nil : $0 } }
}
