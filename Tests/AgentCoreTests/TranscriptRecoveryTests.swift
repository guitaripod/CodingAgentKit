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

private struct Watched {
    let conversation: AgentConversation
    let observer: Task<Void, Never>

    init(_ backend: MockBackend, cache: SessionCache? = nil) {
        conversation = AgentConversation(
            backend: backend, sessionID: "mock", policy: fastPolicy, cache: cache)
        let conversation = conversation
        observer = Task { for await _ in await conversation.states() {} }
    }

    func becomes(
        within polls: Int = 150, _ predicate: @Sendable (ConversationState) -> Bool
    ) async -> Bool {
        for _ in 0..<polls {
            if predicate(await conversation.state) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}

@Suite struct TranscriptRecoveryTests {
    /// A chat opened for the first time holds nothing, so every message it shows has to come out of
    /// a read — and the read that reaches the end of a long conversation is the whole of it. The
    /// last messages must not wait for that.
    @Test func aChatHoldingNothingShowsItsEndBeforeTheWholeOfItHasBeenRead() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.delayTranscript(by: .milliseconds(1500))
        for index in 0..<40 {
            backend.serveInTranscriptOnly(
                message("m\(index)", "said \(index)", at: Double(index)), for: "mock")
        }
        let watched = Watched(backend)

        #expect(
            await watched.becomes(within: 60) { $0.messages.count == 30 },
            "the end of the conversation waited for the whole of it")
        #expect(await watched.conversation.state.hasLoadedTranscript == false)
        #expect(await watched.becomes(within: 400) { $0.messages.count == 40 })
        watched.observer.cancel()
    }

    /// A chat whose one read failed has nothing else coming: the events that would have healed it
    /// were spent before the chat was opened. Without a second attempt of its own it shows nothing
    /// until it is left and opened again.
    @Test func aChatWhoseFirstReadFailedHealsItselfWithoutBeingReopened() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveInTranscriptOnly(message("u1", "the prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "the answer", at: 1), for: "mock")
        backend.failTranscriptReads(1)
        let watched = Watched(backend)

        #expect(
            await watched.becomes(within: 300) { $0.messages.map(\.id) == ["u1", "a1"] },
            "the chat kept showing nothing until it was reopened")
        #expect(backend.subscriptionCount == 1, "the chat healed by redialling rather than asking again")
        watched.observer.cancel()
    }

    /// The tail takes the held transcript off the screen only while a read is on its way. When that
    /// read fails, the conversation this device last had belongs back where it was: a chat is not
    /// made to sit on the newest thirty messages because its one read did not arrive.
    @Test func aFailedReadPutsBackTheConversationTheTailDisplaced() async {
        let cache = InMemorySessionCache()
        await cache.store(
            (0..<5).map { message("h\($0)", "held \($0)", at: Double($0)) }, for: "mock")
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        for index in 0..<40 {
            backend.serveInTranscriptOnly(
                message("n\(index)", "new \(index)", at: Double(10 + index)), for: "mock")
        }
        backend.failTranscriptReads(1)
        backend.delayTranscript(by: .milliseconds(300))
        let watched = Watched(backend, cache: cache)

        #expect(
            await watched.becomes(within: 60) { $0.messages.count == 30 },
            "the newest did not show while the read was out")
        #expect(
            await watched.becomes(within: 100) { $0.messages.first?.id == "h0" },
            "the read failed and the conversation it displaced never came back")
        #expect(await watched.becomes(within: 400) { $0.messages.count == 40 })
        watched.observer.cancel()
    }

    /// A tail asked for beside a read, arriving after that read has answered the whole
    /// conversation, must not put an older account of the end back on the screen.
    @Test func aTailOvertakenByTheWholeConversationAddsNothing() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.serveInTranscriptOnly(message("u1", "the prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "the answer", at: 1), for: "mock")
        let watched = Watched(backend)
        #expect(await watched.becomes { $0.messages.map(\.id) == ["u1", "a1"] })

        backend.serveInTranscriptOnly(message("u2", "later", at: 2), for: "mock")
        try? await watched.conversation.refresh()
        #expect(await watched.becomes(within: 100) { $0.messages.map(\.id) == ["u1", "a1", "u2"] })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await watched.conversation.state.messages.map(\.id) == ["u1", "a1", "u2"])
        watched.observer.cancel()
    }
}
