import AgentTestSupport
import Foundation
import Testing

@testable import AgentCore

private let fastPolicy = ConnectionPolicy(
    reconnectBaseDelay: .milliseconds(5),
    reconnectMaxDelay: .milliseconds(20),
    reconnectJitter: 0
)

private func message(_ id: String, _ text: String, at offset: TimeInterval) -> ChatMessage {
    let at = Date(timeIntervalSince1970: 1_800_000_000 + offset)
    return ChatMessage(
        id: id, role: id.hasPrefix("u") ? .user : .assistant, agentType: .openCode,
        parts: [MessagePart(id: "t", kind: .text(text))], createdAt: at, completedAt: at)
}

private func seam(_ id: String, at offset: TimeInterval) -> ChatMessage {
    let at = Date(timeIntervalSince1970: 1_800_000_000 + offset)
    return ChatMessage(
        id: id, role: .system, agentType: .openCode,
        parts: [
            MessagePart(
                id: "\(id)/compaction",
                kind: .compaction(Compaction(trigger: .auto, summary: "summarized")))
        ],
        createdAt: at, completedAt: at)
}

@Suite struct CompactionSeamTests {
    /// The card a compaction wears is the running state; the thing it leaves behind is the seam in
    /// the conversation. A stream that says the compaction ended is not the transcript saying the
    /// seam is there — the seam is written where the compaction stood, so a chat that only continued
    /// from its newest message would lose every trace of the summary.
    @Test func aCompactionEndedByTheStreamDrawsTheSeamItLeftBehind() async {
        let backend = MockBackend(
            agentType: .openCode, script: [], interactive: true)
        backend.serveInTranscriptOnly(message("u1", "the prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "the answer", at: 1), for: "mock")
        let started = CompactionActivity(startedAt: Date(timeIntervalSinceNow: -30))
        backend.serveRunningCompaction(started)
        let conversation = AgentConversation(
            backend: backend, sessionID: "mock", policy: fastPolicy)
        await conversation.useRefreshGate(RefreshGate(limit: 2))
        let observer = Task { for await _ in await conversation.states() {} }

        func becomes(_ predicate: @Sendable (ConversationState) -> Bool, within polls: Int = 3_000)
            async -> Bool
        {
            for _ in 0..<polls {
                if predicate(await conversation.state) { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return false
        }

        #expect(await becomes { $0.compaction?.isRunning == true })

        backend.serveInTranscriptOnly(seam("cmp_1", at: 2), for: "mock")
        backend.announceCompaction(nil, for: "mock")

        #expect(await becomes { $0.compaction == nil })
        #expect(
            await becomes { $0.messages.contains { $0.id == "cmp_1" } },
            "the compaction ended and left no trace of the summary behind")
        observer.cancel()
    }
}
