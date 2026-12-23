import Foundation
import Testing

@testable import TranscriptKit

/// What a chat is called and what was said in it, read the way the terminal showed them: the name
/// Claude Code gave it, a prompt that carried a picture, a command typed with `!`, and words typed
/// while the agent was still working.
@Suite struct ReaderWithoutServerTests {
    private final class Chat {
        let root: URL
        let id = UUID().uuidString
        let file: URL

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("reader-\(UUID().uuidString)")
            let project = root.appendingPathComponent("-tmp-app")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            file = project.appendingPathComponent("\(id).jsonl")
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ line: [String: Any]) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: JSONSerialization.data(withJSONObject: line) + Data("\n".utf8))
        }

        func prompt(_ content: Any, at stamp: String = "2026-12-23T10:00:00.000Z") throws {
            try write([
                "type": "user", "uuid": UUID().uuidString, "timestamp": stamp, "cwd": "/tmp/app",
                "message": ["role": "user", "content": content],
            ])
        }

        func answer(_ text: String, at stamp: String = "2026-12-23T10:00:05.000Z") throws {
            try write([
                "type": "assistant", "uuid": UUID().uuidString, "timestamp": stamp, "cwd": "/tmp/app",
                "message": [
                    "id": "m-\(UUID().uuidString)", "role": "assistant", "model": "claude-opus-5-6",
                    "stop_reason": "end_turn", "content": [["type": "text", "text": text]],
                ] as [String: Any],
            ])
        }

        func queued(_ words: String, origin: String? = nil, mode: String = "prompt") throws {
            var attachment: [String: Any] = [
                "type": "queued_command", "prompt": words, "commandMode": mode,
            ]
            if let origin { attachment["origin"] = ["kind": origin] }
            try write([
                "type": "attachment", "uuid": UUID().uuidString,
                "timestamp": "2026-12-23T10:00:03.000Z", "attachment": attachment,
            ])
        }

        func fold() throws -> [Message] {
            var fold = TranscriptFold()
            _ = fold.consume(try Data(contentsOf: file))
            return fold.snapshot
        }
    }

    private func words(_ message: Message) -> String {
        message.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    @Test func aChatWearsTheNameItWasGiven() async throws {
        let chat = try Chat()
        try chat.prompt("the login page is slow, can you look")
        #expect(await TranscriptIndex(root: chat.root).rows().map(\.title) == ["the login page is slow, can you look"])
        try chat.write(["type": "ai-title", "aiTitle": "Slow login page", "sessionId": chat.id])
        #expect(await TranscriptIndex(root: chat.root).rows().map(\.title) == ["Slow login page"])
        try chat.write(["type": "custom-title", "customTitle": "Login", "sessionId": chat.id])
        try chat.write(["type": "ai-title", "aiTitle": "Slow login page, again", "sessionId": chat.id])
        #expect(await TranscriptIndex(root: chat.root).rows().map(\.title) == ["Login"])
    }

    @Test func aChatSaysWhoNamedIt() async throws {
        let chat = try Chat()
        func giver() async -> TitleGiver? {
            await TranscriptIndex(root: chat.root).conversation(chat.id)?.titledBy
        }
        try chat.prompt("the login page is slow, can you look")
        #expect(await giver() == .firstPrompt)
        try chat.write(["type": "ai-title", "aiTitle": "Slow login page", "sessionId": chat.id])
        #expect(await giver() == .claude)
        try chat.write(["type": "custom-title", "customTitle": "Login", "sessionId": chat.id])
        #expect(await giver() == .person)
        try chat.write(["type": "custom-title", "customTitle": "", "sessionId": chat.id])
        #expect(await giver() == .claude, "a name taken away leaves the one Claude Code wrote")
    }

    @Test func aNameTakenAwayIsLetGoOfByAnIndexThatKnewIt() async throws {
        let chat = try Chat()
        try chat.prompt("the login page is slow, can you look")
        try chat.write(["type": "custom-title", "customTitle": "Login", "sessionId": chat.id])
        let index = TranscriptIndex(root: chat.root)
        #expect(await index.rows().map(\.title) == ["Login"])
        try chat.write(["type": "custom-title", "customTitle": "", "sessionId": chat.id])
        try await Task.sleep(for: .seconds(2.1))
        #expect(await index.rows().map(\.title) == ["the login page is slow, can you look"])
    }

    @Test func aChatTwoProjectsHoldIsListedOnceAndOutlivesEitherFile() async throws {
        let chat = try Chat()
        try chat.prompt("the login page is slow")
        let moved = chat.root.appendingPathComponent("-tmp-other/\(chat.id).jsonl")
        try FileManager.default.createDirectory(
            at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: chat.file, to: moved)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: moved.path)
        try chat.answer("Fixed.", at: "2026-12-23T11:00:00.000Z")
        let index = TranscriptIndex(root: chat.root)
        #expect(await index.rows().map(\.lastWords) == ["Fixed."])
        #expect(await index.path(for: chat.id)?.hasSuffix("-tmp-app/\(chat.id).jsonl") == true)
        try FileManager.default.removeItem(at: chat.file)
        try await Task.sleep(for: .seconds(2.1))
        #expect(await index.rows().map(\.id) == [chat.id])
        #expect(await index.path(for: chat.id)?.hasSuffix("-tmp-other/\(chat.id).jsonl") == true)
    }

    @Test func aNameFarFromTheEndIsFoundOnTheFirstLookAndNeverForgotten() async throws {
        let chat = try Chat()
        try chat.prompt("look at the tests")
        try chat.write(["type": "ai-title", "aiTitle": "Flaky tests", "sessionId": chat.id])
        for _ in 0..<4 { try chat.answer(String(repeating: "x", count: 60_000)) }
        let index = TranscriptIndex(root: chat.root)
        #expect(await index.rows().map(\.title) == ["Flaky tests"])
        for _ in 0..<4 { try chat.answer(String(repeating: "y", count: 60_000)) }
        try await Task.sleep(for: .seconds(2.1))
        #expect(await index.rows().map(\.title) == ["Flaky tests"])
    }

    @Test func aChatThatOpenedWithAPictureIsListed() async throws {
        let chat = try Chat()
        try chat.prompt([
            ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "AA=="]],
            ["type": "text", "text": "what is wrong in this screenshot"],
        ])
        #expect(await TranscriptIndex(root: chat.root).rows().map(\.title) == ["what is wrong in this screenshot"])
    }

    @Test func aShellCommandReadsAsTypedAndItsOutputIsNobodysWords() throws {
        let chat = try Chat()
        try chat.prompt("<bash-input>git status</bash-input>")
        try chat.prompt("<bash-stdout>nothing to commit</bash-stdout><bash-stderr></bash-stderr>")
        #expect(try chat.fold().map(words) == ["! git status"])
    }

    @Test func wordsTypedWhileTheAgentWorksAreShownWhereTheyWereTyped() throws {
        let chat = try Chat()
        try chat.prompt("rename the module")
        try chat.answer("On it.")
        try chat.queued("and keep the old name as an alias", origin: "human")
        try chat.queued("one more thing")
        try chat.answer("Done, with the alias.")
        let messages = try chat.fold()
        #expect(messages.map(\.role) == [.user, .assistant, .user, .user, .assistant])
        #expect(messages.map(words)[2...3] == ["and keep the old name as an alias", "one more thing"])
    }

    @Test func aPeersOrTheHarnessesQueuedWordsAreNotThePersons() throws {
        let chat = try Chat()
        try chat.prompt("rename the module")
        try chat.answer("On it.")
        try chat.queued("from another session", origin: "peer")
        try chat.queued("<task-notification><task-id>a</task-id></task-notification>", mode: "task-notification")
        #expect(try chat.fold().map(\.role) == [.user, .assistant])
    }

    @Test func filesACallMadeAreNotLookedForWhenNothingOutsideMayBeRead() async throws {
        let chat = try Chat()
        let picture = chat.root.appendingPathComponent("chart.png")
        let asked = Date().addingTimeInterval(-5)
        let stamp = ISO8601DateFormatter()
        try chat.prompt("draw it", at: stamp.string(from: asked))
        try chat.write([
            "type": "assistant", "uuid": UUID().uuidString, "timestamp": stamp.string(from: asked),
            "cwd": chat.root.path,
            "message": [
                "id": "m1", "role": "assistant", "model": "claude-opus-5-6",
                "content": [
                    [
                        "type": "tool_use", "id": "t1", "name": "Write",
                        "input": ["file_path": picture.path, "content": "x"],
                    ] as [String: Any]
                ],
            ] as [String: Any],
        ])
        try Data([1]).write(to: picture)
        try chat.write([
            "type": "user", "uuid": UUID().uuidString,
            "timestamp": stamp.string(from: Date().addingTimeInterval(5)),
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "tool_use_id": "t1", "content": "wrote \(picture.path)"]],
            ] as [String: Any],
        ])
        func made(_ looks: Bool) async -> [FileRef]? {
            let index = TranscriptIndex(root: chat.root, findsMadeFiles: looks)
            guard case .tool(let call)? = await index.conversation(chat.id)?.messages.last?.parts.last else {
                return nil
            }
            return call.made
        }
        #expect(await made(true)?.map(\.path) == [picture.path])
        #expect(await made(false) == nil)
    }
}
