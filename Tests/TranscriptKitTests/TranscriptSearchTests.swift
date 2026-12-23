import Foundation
import Testing

@testable import TranscriptKit

/// Search's promise: it finds what was actually said — prose, reasoning, the command that ran and
/// what it answered — across every conversation on the machine, and it never claims a completeness
/// it did not deliver.
@Suite struct TranscriptSearchTests {
    private let scratch = ScratchFolder()

    private func makeRoot() throws -> URL {
        let root = scratch.url
            .appendingPathComponent("search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// One transcript, written the way the CLI writes them: one JSON object per line.
    @discardableResult
    private func write(_ lines: [[String: Any]], project: String, in root: URL) throws -> String {
        let id = UUID().uuidString
        let dir = root.appendingPathComponent(project)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let body =
            lines.compactMap {
                (try? JSONSerialization.data(withJSONObject: $0)).flatMap {
                    String(data: $0, encoding: .utf8)
                }
            }.joined(separator: "\n") + "\n"
        try body.write(
            to: dir.appendingPathComponent("\(id).jsonl"), atomically: true, encoding: .utf8)
        return id
    }

    /// A subagent transcript, filed where the CLI files them: under the conversation that spawned
    /// it, at whatever depth.
    private func writeSubagent(
        _ lines: [[String: Any]], project: String, session: String, workflow: String? = nil,
        in root: URL
    ) throws {
        var dir = root.appendingPathComponent(project).appendingPathComponent(session)
            .appendingPathComponent("subagents")
        if let workflow { dir = dir.appendingPathComponent("workflows").appendingPathComponent(workflow) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let body =
            lines.compactMap {
                (try? JSONSerialization.data(withJSONObject: $0)).flatMap {
                    String(data: $0, encoding: .utf8)
                }
            }.joined(separator: "\n") + "\n"
        try body.write(
            to: dir.appendingPathComponent("agent-\(UUID().uuidString).jsonl"), atomically: true,
            encoding: .utf8)
    }

    private func user(_ text: String) -> [String: Any] {
        ["type": "user", "cwd": "/home/m/proj", "message": ["content": text]]
    }

    private func assistant(_ blocks: [[String: Any]]) -> [String: Any] {
        ["type": "assistant", "cwd": "/home/m/proj", "message": ["content": blocks]]
    }

    @Test("Prose in either voice is findable")
    func findsProse() async throws {
        let root = try makeRoot()
        try write(
            [user("how do I mount a squashfs"), assistant([["type": "text", "text": "Use unsquashfs"]])],
            project: "a", in: root)
        try write([user("something else entirely")], project: "b", in: root)

        let byQuestion = await TranscriptSearch.run(root: root, query: "squashfs", limit: 10, budget: 60)
        #expect(byQuestion.hits.count == 1)
        let byAnswer = await TranscriptSearch.run(root: root, query: "unsquashfs", limit: 10, budget: 60)
        #expect(byAnswer.hits.count == 1)
        #expect(byAnswer.hits.first?.matches.first?.role == .assistant)
    }

    @Test("The command that ran and what it answered are findable too")
    func findsToolTraffic() async throws {
        let root = try makeRoot()
        try write(
            [
                assistant([
                    [
                        "type": "tool_use", "id": "t1", "name": "Bash",
                        "input": ["command": "btrfs subvolume snapshot /home /snap"],
                    ]
                ]),
                [
                    "type": "user", "cwd": "/home/m/proj",
                    "message": [
                        "content": [
                            [
                                "type": "tool_result", "tool_use_id": "t1",
                                "content": "Create a snapshot of '/home'",
                            ]
                        ]
                    ],
                ],
            ], project: "a", in: root)

        let command = await TranscriptSearch.run(root: root, query: "subvolume snapshot", limit: 10, budget: 60)
        #expect(command.hits.first?.matches.contains { $0.kind == "Bash" } == true)
        let output = await TranscriptSearch.run(root: root, query: "Create a snapshot", limit: 10, budget: 60)
        #expect(output.hits.first?.matches.contains { $0.kind == "result" } == true)
    }

    @Test("Reasoning is searchable, and says that is what it was")
    func findsReasoning() async throws {
        let root = try makeRoot()
        try write(
            [assistant([["type": "thinking", "thinking": "the mtime ordering is the tricky part"]])],
            project: "a", in: root)
        let found = await TranscriptSearch.run(root: root, query: "mtime ordering", limit: 10, budget: 60)
        #expect(found.hits.first?.matches.first?.kind == "reasoning")
    }

    @Test("Several words narrow rather than widen")
    func termsAreConjunctive() async throws {
        let root = try makeRoot()
        try write([user("the cascade renders markdown safely")], project: "a", in: root)
        try write([user("the cascade is a wave")], project: "b", in: root)
        #expect(await TranscriptSearch.run(root: root, query: "cascade markdown", limit: 10, budget: 60).hits.count == 1)
        #expect(await TranscriptSearch.run(root: root, query: "cascade", limit: 10, budget: 60).hits.count == 2)
    }

    @Test("Case is not a thing anyone remembers about a phrase they read")
    func caseInsensitive() async throws {
        let root = try makeRoot()
        try write([user("The Taptic Engine is absent here")], project: "a", in: root)
        #expect(await TranscriptSearch.run(root: root, query: "taptic ENGINE", limit: 10, budget: 60).hits.count == 1)
    }

    @Test("A word whose first letter is no ASCII one is found at the start of a sentence and in capitals")
    func caseInsensitiveBeyondASCII() async throws {
        let root = try makeRoot()
        try write([user("Äänitys katkeaa kesken")], project: "a", in: root)
        try write([user("miksi äänitys katkeaa")], project: "b", in: root)
        try write([user("ÄÄNITYS POIS")], project: "c", in: root)
        for query in ["äänitys", "Äänitys", "ÄÄNITYS"] {
            #expect(await TranscriptSearch.run(root: root, query: query, limit: 10, budget: 60).hits.count == 3)
        }
        let first = await TranscriptSearch.run(root: root, query: "äänitys kesken", limit: 10, budget: 60).hits.first
        #expect(first?.matches.first?.text == "Äänitys katkeaa kesken")
    }

    @Test("An accent is found in its letter and beside it, however the search was typed")
    func accentsEitherWay() async throws {
        let root = try makeRoot()
        try write([user("the caf\u{e9} is open")], project: "a", in: root)
        try write([user("wrote Cafe\u{301}.md to disk")], project: "b", in: root)
        for query in ["caf\u{e9}", "cafe\u{301}", "CAF\u{c9}"] {
            #expect(await TranscriptSearch.run(root: root, query: query, limit: 10, budget: 60).hits.count == 2)
        }
    }

    @Test("What JSON writes with a backslash is found as it was said")
    func findsWhatJSONEscapes() async throws {
        let root = try makeRoot()
        try write([user(#"set name to "main" and stop"#)], project: "a", in: root)
        try write([user(#"open C:\Users\sam\notes"#)], project: "b", in: root)
        for query in [#""main""#, #"users\sam"#, "\"", #"\"#] {
            #expect(await TranscriptSearch.run(root: root, query: query, limit: 10, budget: 60).hits.count == 1, "\(query)")
        }
        #expect(await TranscriptSearch.run(root: root, query: #""stop""#, limit: 10, budget: 60).hits.isEmpty)
    }

    @Test("A snippet carries enough either side to recognise the match by, and says where it cut")
    func snippetsAreWindowed() async throws {
        let root = try makeRoot()
        let filler = String(repeating: "padding words ", count: 60)
        try write([user(filler + "NEEDLE" + filler)], project: "a", in: root)
        let text = try #require(
            await TranscriptSearch.run(root: root, query: "needle", limit: 10, budget: 60).hits.first?.matches.first?
                .text)
        #expect(text.contains("NEEDLE"))
        #expect(text.hasPrefix("…"))
        #expect(text.hasSuffix("…"))
        #expect(text.count < 250)
    }

    @Test("A word that ends in the middle of a character is quoted with all of it")
    func aCharacterIsNeverCut() async throws {
        let root = try makeRoot()
        let accented = "cafe\u{301}s"
        let filler = String(repeating: "padding words ", count: 60)
        try write([user(filler + accented + " " + filler)], project: "a", in: root)
        try write([user(accented)], project: "b", in: root)
        let hits = await TranscriptSearch.run(root: root, query: "cafe", limit: 10, budget: 60).hits
        #expect(hits.count == 2)
        #expect(hits.allSatisfy { $0.matches.first?.text.contains(accented) == true })
    }

    @Test("A conversation resumed from another folder is searched where it was written last")
    func aConversationInTwoFolders() async throws {
        let root = try makeRoot()
        let id = try write([user("the word beacon")], project: "old", in: root)
        let old = root.appendingPathComponent("old/\(id).jsonl")
        let new = root.appendingPathComponent("new/\(id).jsonl")
        try FileManager.default.createDirectory(
            at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: old, to: new)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: old.path)
        let hits = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60).hits
        #expect(hits.map(\.total) == [1] && hits.first?.matches.count == 1)
    }

    @Test("What an agent did in a conversation kept in two folders is counted once")
    func anAgentInTwoFolders() async throws {
        let root = try makeRoot()
        let id = try write([user("look for it")], project: "old", in: root)
        try writeSubagent(
            [assistant([["type": "text", "text": "beacon found"]])], project: "old", session: id, in: root)
        let new = root.appendingPathComponent("new")
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        for name in ["\(id).jsonl", id] {
            try FileManager.default.copyItem(
                at: root.appendingPathComponent("old/\(name)"), to: new.appendingPathComponent(name))
        }
        try writeSubagent(
            [assistant([["type": "text", "text": "beacon again"]])], project: "new", session: id, in: root)
        #expect(await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60).hits.map(\.total) == [2])
    }

    @Test("A transcript that cannot be opened is said to be unread", .enabled(if: geteuid() != 0))
    func anUnreadableTranscript() async throws {
        let root = try makeRoot()
        let id = try write([user("the word beacon")], project: "a", in: root)
        try write([user("another beacon")], project: "b", in: root)
        #expect(await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60).truncated == false)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: root.appendingPathComponent("a/\(id).jsonl").path)
        let found = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60)
        #expect(found.hits.count == 1 && found.truncated)
    }

    @Test("A search that ran out of time in the last transcript says so")
    func aTranscriptCutByTheDeadline() async throws {
        let root = try makeRoot()
        let filler = user(String(repeating: "padding words ", count: 75_000))
        try write([[String: Any]](repeating: filler, count: 8) + [user("the word beacon")], project: "a", in: root)
        let cut = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 0)
        #expect(cut.hits.isEmpty && cut.truncated)
        let whole = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60)
        #expect(whole.hits.count == 1 && !whole.truncated)
    }

    @Test("A chat that opens with a picture of a whole desk still says where it was held")
    func theFolderBehindAPicture() async throws {
        let root = try makeRoot()
        let picture: [String: Any] = [
            "type": "image",
            "source": ["type": "base64", "media_type": "image/png", "data": String(repeating: "A", count: 5 << 20)],
        ]
        var opening = user("")
        opening["message"] = ["content": [picture, ["type": "text", "text": "what is this beacon"]]]
        try write([opening], project: "a", in: root)
        let hit = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60).hits.first
        #expect(hit?.directory == "/home/m/proj" && hit?.title == "what is this beacon")
    }

    @Test("A conversation reports every place it matched, not only the ones returned")
    func totalOutrunsReturned() async throws {
        let root = try makeRoot()
        let lines = (0..<20).map { user("occurrence number \($0) of the word beacon") }
        try write(lines, project: "a", in: root)
        let hit = try #require(await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60).hits.first)
        #expect(hit.total == 20)
        #expect(hit.matches.count == TranscriptSearch.matchesPerSession)
    }

    @Test("Nothing said is nothing found, and an empty query is not a match for everything")
    func emptyCases() async throws {
        let root = try makeRoot()
        try write([user("hello")], project: "a", in: root)
        #expect(await TranscriptSearch.run(root: root, query: "absent", limit: 10, budget: 60).hits.isEmpty)
        #expect(await TranscriptSearch.run(root: root, query: "   ", limit: 10, budget: 60).hits.isEmpty)
        #expect(await TranscriptSearch.run(root: root, query: "   ", limit: 10, budget: 60).scanned == 0)
    }

    @Test("A limit is a limit, and reaching it is admitted rather than hidden")
    func limitIsReported() async throws {
        let root = try makeRoot()
        for index in 0..<6 { try write([user("shared word marker \(index)")], project: "p\(index)", in: root) }
        let capped = await TranscriptSearch.run(root: root, query: "marker", limit: 2, budget: 60)
        #expect(capped.hits.count == 2)
        #expect(capped.truncated)
        #expect(await TranscriptSearch.run(root: root, query: "marker", limit: 20, budget: 60).truncated == false)
    }

    @Test("What a subagent did is found under the conversation that sent it")
    func subagentWorkIsFound() async throws {
        let root = try makeRoot()
        let session = try write([user("audit the login flow")], project: "a", in: root)
        try writeSubagent(
            [assistant([["type": "text", "text": "the session cookie is never rotated"]])],
            project: "a", session: session, in: root)
        try writeSubagent(
            [assistant([["type": "thinking", "thinking": "checking the rotation window"]])],
            project: "a", session: session, workflow: "wf_1", in: root)

        let found = await TranscriptSearch.run(root: root, query: "rotated", limit: 10, budget: 60)
        #expect(found.hits.count == 1)
        #expect(found.hits.first?.sessionID == session)
        #expect(found.hits.first?.title == "audit the login flow")
        let nested = await TranscriptSearch.run(root: root, query: "rotation window", limit: 10, budget: 60)
        #expect(nested.hits.first?.sessionID == session)
    }

    @Test("A conversation and its subagents are one row, not several")
    func subagentsFoldIntoOneRow() async throws {
        let root = try makeRoot()
        let session = try write([user("the beacon is missing")], project: "a", in: root)
        try writeSubagent([assistant([["type": "text", "text": "beacon found"]])],
            project: "a", session: session, in: root)
        try writeSubagent([assistant([["type": "text", "text": "beacon again"]])],
            project: "a", session: session, in: root)

        let found = await TranscriptSearch.run(root: root, query: "beacon", limit: 10, budget: 60)
        #expect(found.hits.count == 1)
        #expect(found.hits.first?.total == 3)
        #expect(found.hits.first?.matches.count == 3)
    }

    @Test("A conversation is named and placed by its own transcript, not by the agent whose words were found")
    func aConversationIsPlacedByItself() async throws {
        let root = try makeRoot()
        var errand = assistant([["type": "text", "text": "beacon and lantern"]])
        errand["cwd"] = "/home/m/proj/.claude/worktrees/one"
        for index in 0..<8 {
            let session = try write([user("errand \(index) for the beacon")], project: "p\(index)", in: root)
            try writeSubagent([errand], project: "p\(index)", session: session, in: root)
        }
        for query in ["beacon", "lantern"] {
            let hits = await TranscriptSearch.run(root: root, query: query, limit: 10, budget: 60).hits
            #expect(hits.count == 8 && hits.allSatisfy { $0.directory == "/home/m/proj" })
            #expect(hits.allSatisfy { $0.title.hasSuffix("for the beacon") })
        }
    }

    @Test("A subagent whose conversation is gone is not offered as somewhere to go back to")
    func orphanedSubagentsAreLeftOut() async throws {
        let root = try makeRoot()
        try writeSubagent([assistant([["type": "text", "text": "orphan marker here"]])],
            project: "a", session: UUID().uuidString, in: root)
        #expect(await TranscriptSearch.run(root: root, query: "orphan marker", limit: 10, budget: 60).hits.isEmpty)
    }

    @Test("A conversation carries where it happened, so a result can name its project")
    func hitsCarryDirectory() async throws {
        let root = try makeRoot()
        try write([user("find me")], project: "a", in: root)
        #expect(await TranscriptSearch.run(root: root, query: "find me", limit: 5, budget: 60).hits.first?.directory
            == "/home/m/proj")
    }
}
