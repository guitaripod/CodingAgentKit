import Foundation
import Testing

@testable import AgentCore
@testable import LocalKit

/// The chats of one computer with no server on it: listed, opened, followed while they move, and
/// never written to.
@Suite struct LocalBackendTests {
    private final class Folder: Sendable {
        let root: URL

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("local-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        var backend: LocalBackend { LocalBackend(folder: root, readsNamedFiles: false) }

        func file(_ id: String) -> URL {
            root.appendingPathComponent("-tmp-app").appendingPathComponent("\(id).jsonl")
        }

        func begin(_ words: String) throws -> String {
            let id = UUID().uuidString.lowercased()
            try prompt(words, in: id)
            return id
        }

        func write(_ line: [String: Any], in id: String) throws {
            let file = file(id)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            var stamped = line
            stamped["uuid"] = UUID().uuidString
            let stamp = ISO8601DateFormatter()
            stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            stamped["timestamp"] = stamp.string(from: Date())
            stamped["cwd"] = "/tmp/app"
            try handle.write(contentsOf: JSONSerialization.data(withJSONObject: stamped) + Data("\n".utf8))
        }

        func prompt(_ words: String, in id: String) throws {
            try write(["type": "user", "message": ["role": "user", "content": words]], in: id)
        }

        func says(_ words: String, done: Bool, in id: String) throws {
            try write(
                [
                    "type": "assistant",
                    "message": [
                        "id": "m-\(UUID().uuidString)", "role": "assistant", "model": "claude-opus-5-6",
                        "stop_reason": done ? "end_turn" : "tool_use",
                        "content": [["type": "text", "text": words]],
                    ] as [String: Any],
                ], in: id)
        }

        func asks(_ question: String, in id: String) throws {
            try write(
                [
                    "type": "assistant",
                    "message": [
                        "id": "m-\(UUID().uuidString)", "role": "assistant", "model": "claude-opus-5-6",
                        "stop_reason": "tool_use",
                        "content": [
                            [
                                "type": "tool_use", "id": "ask1", "name": "AskUserQuestion",
                                "input": [
                                    "questions": [
                                        [
                                            "question": question, "header": "Name",
                                            "options": [["label": "Yes"], ["label": "No"]],
                                        ] as [String: Any]
                                    ]
                                ],
                            ] as [String: Any]
                        ],
                    ] as [String: Any],
                ], in: id)
        }
    }

    /// What a stream has said so far. A test does the next thing once it has heard the one before, never
    /// after so many seconds: on a small machine those go by before anything has started.
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var words: [String] = []

        var all: [String] { lock.withLock { words } }

        func add(_ word: String) { lock.withLock { words.append(word) } }

        /// Whether `word` is said, now or within a minute.
        func hears(_ word: String) async -> Bool {
            let end = ContinuousClock.now + .seconds(60)
            while !all.contains(word), ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(20))
            }
            return all.contains(word)
        }

        /// Writes down what a chat's stream says for as long as the task lives.
        func listen(to events: AsyncThrowingStream<BackendEvent, Error>) -> Task<Void, Error> {
            Task {
                for try await event in events {
                    switch event {
                    case .attached: add("attached")
                    case .resync: add("resync")
                    case .messageUpserted(let message, true): add(message.text)
                    case .status(let status): add(status.rawValue)
                    default: break
                    }
                }
            }
        }
    }

    /// The first event `take` accepts, or nil once `seconds` have gone by.
    private func first<T: Sendable>(
        of events: AsyncThrowingStream<BackendEvent, Error>, within seconds: Double = 60,
        _ take: @escaping @Sendable (BackendEvent) -> T?
    ) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                do { for try await event in events { if let found = take(event) { return found } } } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let found = await group.next() ?? nil
            group.cancelAll()
            return found
        }
    }

    @Test func everyChatIsListedUnderItsOwnIdNewestFirst() async throws {
        let folder = try Folder()
        let first = try folder.begin("fix the login")
        try folder.says("Fixed.", done: true, in: first)
        try await Task.sleep(for: .milliseconds(20))
        let second = try folder.begin("write the docs")
        let sessions = try await folder.backend.listSessions()
        #expect(sessions.map(\.id) == [second, first])
        #expect(sessions.map(\.title) == ["write the docs", "fix the login"])
        #expect(sessions.map(\.turnOpen) == [true, false])
        #expect(sessions[1].lastWords == "Fixed.")
        #expect(sessions[1].model == "claude-opus-5-6")
        #expect(sessions[1].directory == "/tmp/app")
        #expect(!sessions[0].reportsMarks)
    }

    @Test func aChatThatStoppedAtAQuestionSaysSoInTheListUntilItIsAnswered() async throws {
        let folder = try Folder()
        let id = try folder.begin("rename the app")
        try folder.asks("Keep the old name as an alias?", in: id)
        let listed = try #require(try await folder.backend.listSessions().first)
        #expect(listed.asks?.text == "Keep the old name as an alias?")
        let backend = folder.backend
        let open = backend.pendingQuestions(in: try await backend.messages(for: id), sessionID: id)
        #expect(open.map(\.id) == [listed.asks?.id])
        try folder.prompt("Yes, keep it", in: id)
        #expect(try await folder.backend.listSessions().first?.asks == nil)
    }

    @Test func aChatOpensWholeWithItsTurnAndSettles() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        try folder.says("Looking.", done: false, in: id)
        let backend = folder.backend
        let open = try await backend.transcript(for: id)
        #expect(open.messages.map(\.text) == ["fix the login", "Looking."])
        #expect(open.status == .running)
        #expect(open.sidecar != nil)
        try folder.says(" Fixed.", done: true, in: id)
        let settled = try await backend.transcript(for: id)
        #expect(settled.messages.count == 2)
        #expect(settled.messages[0] == open.messages[0])
        #expect(settled.status == .idle)
    }

    @Test func anOpenChatHearsWhatTheTerminalWritesAndThenThatItEnded() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let backend = folder.backend
        let story = Heard()
        let listening = story.listen(to: backend.events(for: id))
        defer { listening.cancel() }
        #expect(await story.hears("running"))
        try folder.says("Fixed.", done: true, in: id)
        #expect(await story.hears("idle"))
        #expect(story.all == ["attached", "running", "Fixed.", "idle"])
    }

    /// A conversation reads a chat and follows it in two calls, and the agent goes on between them.
    @Test func whatWasWrittenBetweenReadingAChatAndFollowingItIsTold() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let backend = folder.backend
        #expect(try await backend.transcript(for: id).messages.count == 1)
        try folder.says("Fixed.", done: true, in: id)
        let told = await first(of: backend.events(for: id)) { event in
            if case .messageUpserted(let message, _) = event { message.text } else { nil }
        }
        #expect(told == "Fixed.")
    }

    @Test func aChatThatWasDeletedIsNoLongerAtWork() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let backend = folder.backend
        let story = Heard()
        let listening = story.listen(to: backend.events(for: id))
        defer { listening.cancel() }
        #expect(await story.hears("running"))
        try FileManager.default.removeItem(at: folder.file(id))
        #expect(await story.hears("idle"))
    }

    @Test func aStreamStaysOpenWhileNothingHappens() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        try folder.says("Fixed.", done: true, in: id)
        let events = folder.backend.events(for: id)
        let ended = await first(of: events, within: 4) { _ in nil as Bool? }
        #expect(ended == nil)
        let gone = folder.backend.events(for: UUID().uuidString)
        #expect(await first(of: gone) { if case .attached = $0 { true } else { nil } } == true)
    }

    @Test func aTranscriptWrittenOverIsReadAgain() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login, and take your time over it")
        let backend = folder.backend
        let story = Heard()
        let listening = story.listen(to: backend.events(for: id))
        defer { listening.cancel() }
        #expect(await story.hears("running"))
        try Data("{}\n".utf8).write(to: folder.file(id))
        #expect(await story.hears("resync"))
    }

    /// Claude Code takes back an answer that broke off and writes the next one where it stood. What was
    /// read of the chat before may have been let go of by then.
    @Test(arguments: [true, false]) func anAnswerThatWasTakenBackIsReadAgain(isHeld: Bool) async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let asked = try Data(contentsOf: folder.file(id))
        try folder.says("Looking at", done: false, in: id)
        let backend = folder.backend
        if isHeld { _ = try await backend.transcript(for: id) }
        let story = Heard()
        let listening = story.listen(to: backend.events(for: id))
        defer { listening.cancel() }
        #expect(await story.hears("running"))
        try asked.write(to: folder.file(id))
        try folder.says("Looking at the login, which sends people back to itself", done: true, in: id)
        #expect(await story.hears("resync"))
    }

    @Test func theListHearsNewChatsAndLosesDeletedOnes() async throws {
        let folder = try Folder()
        let old = try folder.begin("fix the login")
        let backend = folder.backend
        let changes = try #require(await backend.sessionListChanges())
        let story = Heard()
        let listening = Task {
            for await change in changes {
                switch change {
                case .invalidated: story.add("read the list")
                case .upsert(let session): story.add(session.title)
                case .remove(let id): story.add("gone \(id)")
                }
            }
        }
        defer { listening.cancel() }
        #expect(await story.hears("read the list"))
        _ = try folder.begin("write the docs")
        #expect(await story.hears("write the docs"))
        try FileManager.default.removeItem(at: folder.file(old))
        #expect(await story.hears("gone \(old)"))
        let told = story.all.filter { $0 != "fix the login" }
        #expect(told.first == "read the list")
        #expect(told.last == "gone \(old)")
        #expect(Set(told) == ["read the list", "write the docs", "gone \(old)"])
    }

    @Test func aQuestionTheAgentIsWaitingOnIsReadOffTheTranscript() async throws {
        let folder = try Folder()
        let id = try folder.begin("rename the module")
        try folder.asks("Keep the old name as an alias?", in: id)
        let backend = folder.backend
        let messages = try await backend.messages(for: id)
        let asked = backend.pendingQuestions(in: messages, sessionID: id)
        #expect(asked.map { $0.questions.map(\.question) } == [["Keep the old name as an alias?"]])
        #expect(asked.first?.questions.first?.options.map(\.label) == ["Yes", "No"])
    }

    @Test func aConversationFollowsALocalChatToItsEnd() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let conversation = AgentConversation(backend: folder.backend, sessionID: id)
        let story = Heard()
        let watching = Task {
            for await state in await conversation.states() where state.connection == .live {
                if state.status == .running { story.add("at work") }
                if state.status == .idle, state.messages.last?.text == "Fixed." { story.add("answered") }
            }
        }
        defer { watching.cancel() }
        #expect(await story.hears("at work"))
        try folder.says("Fixed.", done: true, in: id)
        #expect(await story.hears("answered"))
    }

    @Test func wordsAreFoundAndNamedAsTheListNamesThem() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        try folder.says("The cookie was set twice.", done: true, in: id)
        try folder.write(["type": "ai-title", "aiTitle": "Login cookie"], in: id)
        let found = try await folder.backend.searchTranscripts("cookie twice", limit: 10)
        #expect(found.hits.map(\.sessionID) == [id])
        #expect(found.hits.first?.title == "Login cookie")
    }

    @Test func aFolderThatIsGoneSaysSoInsteadOfLookingEmpty() async throws {
        let backend = LocalBackend(
            folder: URL(fileURLWithPath: "/nowhere/\(UUID().uuidString)"), readsNamedFiles: false)
        await #expect(throws: LocalFolderUnreadable.self) { try await backend.listSessions() }
        await #expect(throws: LocalFolderUnreadable.self) { _ = try await backend.health() }
    }

    @Test func nothingIsEverSentAndNothingOutsideTheFolderIsRead() async throws {
        let folder = try Folder()
        let id = try folder.begin("fix the login")
        let backend = folder.backend
        #expect(backend.capabilities.watchesOnly)
        await #expect(throws: AgentError.self) { try await backend.send(SendPrompt(text: "hi"), to: id) }
        await #expect(throws: AgentError.self) { try await backend.deleteSession(id) }
        await #expect(throws: AgentError.self) { try await backend.renameSession(id, title: "x") }
        let outside = folder.root.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).png")
        try Data([1, 2]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let named = ServerFile.reference(path: outside.path, mime: "image/png", revision: nil)
        await #expect(throws: AgentError.self) { try await backend.attachmentData(named) }
        #expect(try await backend.mediaStream(for: named, playback: .any) == nil)
        let reaching = LocalBackend(folder: folder.root, readsNamedFiles: true)
        #expect(try await reaching.attachmentData(named) == Data([1, 2]))
        #expect(try await reaching.mediaStream(for: named, playback: .any)?.size == 2)
    }
}
