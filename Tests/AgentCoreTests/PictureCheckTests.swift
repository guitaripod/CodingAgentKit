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

/// A clock that stands still until a test moves it.
private final class SteppedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)

    var now: Date { lock.withLock { current } }

    func advance(by interval: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(interval) }
    }
}

private struct Watched {
    let conversation: AgentConversation
    let observer: Task<Void, Never>

    init(_ conversation: AgentConversation) {
        self.conversation = conversation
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

/// Waits for something the server was asked for: the reads a chat makes are not the state it
/// shows, and the tail it paints at once is on screen before any read has gone out at all.
private func waitUntil(
    within polls: Int = 300, _ predicate: @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<polls {
        if await predicate() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@Suite struct PictureCheckTests {
    private func opened(
        _ backend: MockBackend, cache: SessionCache? = nil, clock: SteppedClock? = nil
    ) async -> Watched {
        let conversation = AgentConversation(
            backend: backend, sessionID: "mock", policy: fastPolicy, cache: cache)
        if let clock { await conversation.useClock { clock.now } }
        return Watched(conversation)
    }

    /// A chat that already holds the beginning of a conversation proves that beginning with a page
    /// of records instead of reading the whole conversation to find out. On a long one that read is
    /// tens of megabytes, and it was made on every open.
    @Test func aHeldBeginningIsCheckedInsteadOfReadWhole() async {
        let cache = InMemorySessionCache()
        await cache.store(
            [message("u1", "the prompt", at: 0), message("a1", "the answer", at: 1)], for: "mock")
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.serveBeginningCheck(true)
        backend.serveInTranscriptOnly(message("u1", "the prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "the answer", at: 1), for: "mock")
        backend.serveInTranscriptOnly(message("u2", "next", at: 2), for: "mock")
        backend.serveInTranscriptOnly(message("a2", "and its answer", at: 3), for: "mock")

        let watched = await opened(backend, cache: cache)
        #expect(
            await waitUntil { backend.beginningCheckReads == 1 },
            "the beginning was never checked: the conversation was read whole instead")
        #expect(
            await watched.becomes { $0.messages.map(\.id) == ["u1", "a1", "u2", "a2"] },
            "the chat did not bring itself up to date from its end")
        #expect(backend.transcriptReadCount == 0, "a held beginning was read whole all over again")
        watched.observer.cancel()
    }

    /// The check exists for the conversation a compaction rewrote underneath a device that still
    /// holds the old one. The stale transcript still reaches back into the new end — so the end
    /// splices — and the beginning is the only evidence that the messages above the join are not
    /// the server's any more.
    @Test func aBeginningTheServerNoLongerSharesIsReadWhole() async {
        let cache = InMemorySessionCache()
        await cache.store(
            [
                message("h0", "what the compaction replaced", at: 0),
                message("u1", "the prompt", at: 1),
                message("a1", "the answer", at: 2),
            ], for: "mock")
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.serveBeginningCheck(true)
        backend.serveInTranscriptOnly(message("u1", "rewritten", at: 10), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "under a new id", at: 11), for: "mock")
        backend.serveInTranscriptOnly(message("u2", "and on", at: 12), for: "mock")

        let watched = await opened(backend, cache: cache)
        #expect(
            await waitUntil { backend.transcriptReadCount == 1 },
            "a rewritten conversation was never read whole")
        #expect(backend.beginningCheckReads == 1, "the whole read was not the check's doing")
        #expect(
            await watched.becomes { $0.messages.map(\.id) == ["u1", "a1", "u2"] },
            "the stale beginning was left above the new end")
        watched.observer.cancel()
    }

    /// A turn being written has no position to continue from — its parts keep arriving under the
    /// same id — so the conversation is followed from the record before it. Reading the whole of it
    /// every ten seconds of a streaming turn is what wrote gigabytes of a long conversation to a
    /// phone's flash, one page at a time.
    @Test func aHalfWrittenNewestMessageIsFollowedFromTheRecordBeforeIt() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.serveBeginningCheck(true)
        backend.serveInTranscriptOnly(message("u1", "prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(
            message("a1", "still writing", at: 1, completed: false), for: "mock")
        let watched = await opened(backend)
        #expect(await waitUntil { backend.transcriptReadCount == 1 })

        backend.serveInTranscriptOnly(message("a1", "finished writing", at: 1), for: "mock")
        try? await watched.conversation.refresh()

        #expect(await watched.becomes(within: 100) { $0.messages.last?.text == "finished writing" })
        #expect(backend.suffixReadCount >= 1, "the turn was not read from the record before it")
        #expect(
            backend.transcriptReadCount == 1,
            "a turn being written re-read the whole conversation")
        watched.observer.cancel()
    }

    /// A backend that can read neither its end nor from a position is read whole, as every backend
    /// was before: nothing else can say what the conversation is.
    @Test func aBackendThatCanReadNeitherEndNorAPositionIsReadWhole() async {
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveTranscriptSuffix(false)
        backend.serveRecentTranscript(false)
        backend.serveBeginningCheck(false)
        backend.serveInTranscriptOnly(message("u1", "prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(
            message("a1", "still writing", at: 1, completed: false), for: "mock")
        let watched = await opened(backend)
        #expect(await waitUntil { backend.transcriptReadCount == 1 })

        backend.serveInTranscriptOnly(message("a1", "written", at: 1), for: "mock")
        try? await watched.conversation.refresh()

        #expect(await watched.becomes(within: 100) { $0.messages.last?.text == "written" })
        #expect(backend.transcriptReadCount == 2, "the whole conversation was not read")
        watched.observer.cancel()
    }

    /// The check is on a clock, not on every read: a picture proven ten minutes ago is still the
    /// server's, and asking again before then would be a request per refresh for nothing.
    @Test func aPictureIsCheckedAgainOnlyOnceTheClockHasMoved() async {
        let clock = SteppedClock()
        let cache = InMemorySessionCache()
        await cache.store(
            [message("u1", "the prompt", at: 0), message("a1", "the answer", at: 1)], for: "mock")
        let backend = MockBackend(agentType: .openCode, script: [], interactive: true)
        backend.serveRecentTranscript(true)
        backend.serveBeginningCheck(true)
        backend.serveInTranscriptOnly(message("u1", "the prompt", at: 0), for: "mock")
        backend.serveInTranscriptOnly(message("a1", "the answer", at: 1), for: "mock")

        let watched = await opened(backend, cache: cache, clock: clock)
        #expect(await waitUntil { backend.beginningCheckReads == 1 })

        try? await watched.conversation.refresh()
        #expect(await waitUntil { backend.suffixReadCount + backend.recentTranscriptReads >= 2 })
        #expect(backend.beginningCheckReads == 1, "the beginning was checked again inside ten minutes")

        clock.advance(by: 11 * 60)
        try? await watched.conversation.refresh()
        #expect(
            await waitUntil { backend.beginningCheckReads == 2 },
            "a picture nobody had checked for ten minutes was taken on trust")
        #expect(backend.transcriptReadCount == 0)
        watched.observer.cancel()
    }
}
