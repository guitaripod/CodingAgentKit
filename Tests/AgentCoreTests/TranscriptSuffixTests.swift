import AgentTestSupport
import Foundation
import Testing

@testable import AgentCore

private let fastPolicy = ConnectionPolicy(
    reconnectBaseDelay: .milliseconds(5),
    reconnectMaxDelay: .milliseconds(20),
    reconnectJitter: 0
)

private func message(
    _ id: String, _ text: String, at offset: TimeInterval, completed: Bool = true
) -> ChatMessage {
    let at = Date(timeIntervalSince1970: 1_800_000_000 + offset)
    return ChatMessage(
        id: id, role: id.hasPrefix("u") ? .user : .assistant, agentType: .openCode,
        parts: [MessagePart(id: "t", kind: .text(text))], createdAt: at,
        completedAt: completed ? at : nil)
}

private struct Watched {
    let conversation: AgentConversation
    let observer: Task<Void, Never>

    init(_ backend: MockBackend) {
        conversation = AgentConversation(backend: backend, sessionID: "mock", policy: fastPolicy)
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

@Suite struct TranscriptSuffixTests {
    private func opened(
        _ backend: MockBackend, holding ids: [String] = ["u1", "a1"]
    ) async -> Watched {
        for (index, id) in ids.enumerated() {
            backend.serveInTranscriptOnly(message(id, "said \(id)", at: Double(index)), for: "mock")
        }
        let watched = Watched(backend)
        #expect(await watched.becomes { $0.messages.map(\.id) == ids })
        return watched
    }

    /// A chat that already holds a conversation the server gave it asks only for what follows the
    /// newest message it has, instead of reading the whole thing again to find out where it got to.
    @Test func aHeldConversationAsksOnlyForWhatFollowsIt() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        let watched = await opened(backend)
        #expect(backend.transcriptReadCount == 1)

        backend.serveInTranscriptOnly(message("u2", "next", at: 2), for: "mock")
        backend.serveInTranscriptOnly(message("a2", "answer", at: 3), for: "mock")
        try? await watched.conversation.refresh()

        #expect(
            await watched.becomes(within: 100) { $0.messages.map(\.id) == ["u1", "a1", "u2", "a2"] })
        #expect(backend.suffixReadCount == 1, "the chat re-read the whole conversation")
        #expect(backend.transcriptReadCount == 1)
        watched.observer.cancel()
    }

    /// The ordinary reopen: nothing happened while the chat was away, so the answer is one small
    /// request and the transcript is left exactly as it was.
    @Test func nothingNewLeavesTheConversationExactlyAsItWas() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        let watched = await opened(backend)

        try? await watched.conversation.refresh()
        try? await Task.sleep(for: .milliseconds(80))

        #expect(backend.suffixReadCount >= 1)
        #expect(backend.transcriptReadCount == 1, "an up-to-date chat re-read the whole conversation")
        #expect(await watched.conversation.state.messages.map(\.id) == ["u1", "a1"])
        watched.observer.cancel()
    }

    /// A backend that cannot read from a position is read whole, as every backend was before.
    @Test func aBackendThatCannotReadFromAPositionGetsTheWholeConversation() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveTranscriptSuffix(false)
        let watched = await opened(backend)

        backend.serveInTranscriptOnly(message("u2", "next", at: 2), for: "mock")
        try? await watched.conversation.refresh()

        #expect(await watched.becomes(within: 100) { $0.messages.count == 3 })
        #expect(backend.suffixReadCount == 0)
        #expect(backend.transcriptReadCount == 2)
        watched.observer.cancel()
    }

    /// The anchor is gone — the transcript was rewritten under this client — so nothing after it
    /// can be trusted to join what is held, and the whole conversation is read.
    @Test func anAnchorTheServerForgotIsReadWhole() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        let watched = await opened(backend)

        backend.forgetInTranscript("a1", for: "mock")
        backend.serveInTranscriptOnly(message("u2", "next", at: 2), for: "mock")
        try? await watched.conversation.refresh()

        #expect(await watched.becomes(within: 100) { $0.messages.map(\.id) == ["u1", "u2"] })
        #expect(backend.transcriptReadCount == 2, "a rewritten transcript was answered from its end")
        watched.observer.cancel()
    }

    /// A newest message still being written is not a position to continue from: its parts keep
    /// arriving under the same id, so nothing the server lists after it is the whole of what moved.
    /// The record before it is a position, and what the server wrote after that one is the turn as
    /// it stands — a handful of records, where reading the whole conversation is what a phone paid
    /// for on every part that arrived.
    @Test func aHalfWrittenNewestMessageIsReadFromTheRecordBeforeIt() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveInTranscriptOnly(message("u1", "prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(
            message("a1", "still writing", at: 1, completed: false), for: "mock")
        let watched = Watched(backend)
        #expect(await watched.becomes { $0.messages.count == 2 })

        backend.serveInTranscriptOnly(
            message("a1", "finished writing", at: 1), for: "mock")
        try? await watched.conversation.refresh()

        #expect(await watched.becomes(within: 100) { $0.messages.last?.text == "finished writing" })
        #expect(backend.suffixReadCount == 1, "the turn was not read from the record before it")
        #expect(backend.transcriptReadCount == 1, "a turn being written re-read the whole conversation")
        watched.observer.cancel()
    }
}
