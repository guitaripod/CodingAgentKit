import Foundation
import Testing

@testable import AgentCore

/// A server whose stop takes as long, and answers as, a test says.
private final class StoppableServer: CodingAgentBackend, @unchecked Sendable {
    let agentType: AgentType = .claudeCode
    let capabilities = BackendCapabilities(
        supportsFileBrowsing: false, supportsDiffs: false, supportsPermissions: true,
        supportsMultipleSessions: true, supportsModelSelection: false, supportsAttachments: false,
        supportsAbort: true)
    private let lock = NSLock()
    private var log: [String] = []
    private var running: Bool?
    private var continuation: AsyncThrowingStream<BackendEvent, Error>.Continuation?
    let abortTakes: Duration
    let abortFails: Error?
    let sendFails: Error?

    init(abortTakes: Duration = .zero, abortFails: Error? = nil, sendFails: Error? = nil) {
        self.abortTakes = abortTakes
        self.abortFails = abortFails
        self.sendFails = sendFails
    }

    var calls: [String] { lock.withLock { log } }
    func note(_ call: String) { lock.withLock { log.append(call) } }
    func say(_ event: BackendEvent) { _ = lock.withLock { continuation }?.yield(event) }
    func setRunning(_ value: Bool?) { lock.withLock { running = value } }

    func health() async throws -> ServerHealth { ServerHealth(healthy: true, version: "1") }
    func listSessions() async throws -> [AgentSession] { [] }
    func createSession(title: String?, directory: String?) async throws -> AgentSession {
        throw AgentError.unsupported("create")
    }
    func deleteSession(_ sessionID: String) async throws {}
    func messages(for sessionID: String) async throws -> [ChatMessage] { [] }
    func revision(for sessionID: String) async throws -> SessionRevision? {
        SessionRevision(updatedAt: nil, running: lock.withLock { running })
    }
    func send(_ prompt: SendPrompt, to sessionID: String) async throws {
        note("send")
        if let sendFails { throw sendFails }
    }
    func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws {}
    func abort(sessionID: String) async throws {
        note("abort")
        setRunning(false)
        try await Task.sleep(for: abortTakes)
        note("aborted")
        if let abortFails { throw abortFails }
    }
    func events(for sessionID: String) -> AsyncThrowingStream<BackendEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: BackendEvent.self)
        lock.withLock { self.continuation = continuation }
        continuation.yield(.attached)
        return stream
    }
}

@Suite("Stopping a turn")
struct StopTests {
    private func watching(_ server: StoppableServer) async throws -> (AgentConversation, Task<Void, Never>) {
        let conversation = AgentConversation(backend: server, sessionID: "s")
        let states = await conversation.states()
        let watcher = Task { for await _ in states {} }
        try await until { await conversation.state.connection == .live }
        try await until { await conversation.state.hasLoadedTranscript }
        server.say(.status(.running))
        try await until { await conversation.state.status == .running }
        return (conversation, watcher)
    }

    private func until(_ holds: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await holds() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("never held")
    }

    @Test("The turn reads stopped at the press, not when the server answers")
    func stoppedAtThePress() async throws {
        let server = StoppableServer(abortTakes: .milliseconds(600))
        let (conversation, watcher) = try await watching(server)
        defer { watcher.cancel() }
        let pressed = ContinuousClock.now
        let stop = Task { try await conversation.cancelCurrentTurn() }
        try await until { await conversation.state.status == .idle }
        #expect(ContinuousClock.now - pressed < .milliseconds(300))
        #expect(!server.calls.contains("aborted"))
        server.say(.status(.running))
        try await Task.sleep(for: .milliseconds(50))
        #expect(await conversation.state.status == .idle)
        try await stop.value
        #expect(await conversation.state.status == .idle)
        server.say(.status(.idle))
        try await Task.sleep(for: .milliseconds(50))
        server.say(.status(.running))
        try await until { await conversation.state.status == .running }
    }

    @Test("What the turn asked for goes with it, and comes back if the stop is refused")
    func refusedStopPutsTheTurnBack() async throws {
        let server = StoppableServer(
            abortTakes: .milliseconds(100), abortFails: AgentError.http(status: 500, body: "no"))
        let (conversation, watcher) = try await watching(server)
        defer { watcher.cancel() }
        server.say(.permission(PermissionRequest(id: "p", sessionID: "s", title: "rm")))
        try await until { await conversation.state.pendingPermissions.count == 1 }
        let stop = Task { try await conversation.cancelCurrentTurn() }
        try await until { await conversation.state.status == .idle }
        #expect(await conversation.state.pendingPermissions.isEmpty)
        await #expect(throws: AgentError.self) { try await stop.value }
        #expect(await conversation.state.status == .running)
        #expect(await conversation.state.pendingPermissions.count == 1)
    }

    @Test("A message sent after a stop waits for it, and a second press is the same stop")
    func aMessageNeverOvertakesTheStop() async throws {
        let server = StoppableServer(abortTakes: .milliseconds(200))
        let (conversation, watcher) = try await watching(server)
        defer { watcher.cancel() }
        async let first: Void = conversation.cancelCurrentTurn()
        try await until { server.calls.contains("abort") }
        async let second: Void = conversation.cancelCurrentTurn()
        async let sent: Void = conversation.send("next")
        _ = try await (first, second, sent)
        #expect(server.calls == ["abort", "aborted", "send"])
        #expect(await conversation.state.status == .running)
    }

    @Test("A prompt taken back on its way is stopped when it lands after the stop")
    func aPromptThatLandsLateIsStopped() async throws {
        let server = StoppableServer(sendFails: CancellationError())
        let (conversation, watcher) = try await watching(server)
        defer { watcher.cancel() }
        try? await conversation.send("late")
        try await conversation.cancelCurrentTurn()
        server.setRunning(true)
        try await until { server.calls.filter { $0 == "abort" }.count == 2 }
        #expect(await conversation.state.status == .idle)
    }
}
