import Foundation
import Testing

@testable import AgentCore
@testable import LocalKit

/// Chats nobody wrote right: every kind of line Claude Code writes, with its numbers, its words and its
/// shape changed at random.
///
/// An app lists every chat of a computer the moment it opens, so one line that brings the reader down
/// brings the app down at every launch, and the person has no way past it. What holds here is getting to
/// the end: a trap takes the whole run with it, and the seed it was at is the last one written.
/// `DAMAGED_CHATS=<n>` reads n folders of them, many at a time. Without it there are two, one after the
/// other: the tests beside this one wait on clocks, and a small machine has no core to spare for more.
@Suite struct DamagedChatTests {
    @Test func noLineBringsTheReaderDown() async throws {
        let asked = ProcessInfo.processInfo.environment["DAMAGED_CHATS"].flatMap(Int.init)
        let folders = asked ?? 2
        let lanes = asked == nil ? 1 : max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        var read = 0
        try await withThrowingTaskGroup(of: Int.self) { group in
            var next = 0
            func add() {
                guard next < folders else { return }
                let seed = next
                next += 1
                group.addTask { try await DamagedFolder(seed: UInt64(seed)).read() }
            }
            for _ in 0..<lanes { add() }
            for try await found in group {
                read += found
                add()
            }
        }
        #expect(read > folders * DamagedFolder.chats / 2)
    }
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func once(in count: Int) -> Bool { Int.random(in: 0..<count, using: &self) == 0 }
}

private struct DamagedFolder {
    static let chats = 16

    let root: URL
    private let seed: UInt64
    private var dice: Dice

    init(seed: UInt64) {
        self.seed = seed
        dice = Dice(state: seed)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("damaged-\(UUID().uuidString)")
    }

    /// Reads every chat the way an app does: the list, the end of each, the whole of it, its agents, all of
    /// that again once each has grown, and a search over the lot. Answers how many the list held.
    func read() async throws -> Int {
        defer { try? FileManager.default.removeItem(at: root) }
        FileHandle.standardError.write(Data("damaged chats: folder \(seed)\n".utf8))
        var writing = self
        let backend = LocalBackend(folder: root, readsNamedFiles: true)
        let begun = try writing.write()
        for chat in begun { await open(chat.id, in: backend) }
        for chat in begun { try writing.grow(chat) }
        let listed = try await backend.listSessions()
        for session in listed { await open(session.id, in: backend) }
        for words in ["the", "a \"nan", "Ä"] { _ = try await backend.searchTranscripts(words, limit: 40) }
        return listed.count
    }

    private func open(_ id: String, in backend: LocalBackend) async {
        _ = try? await backend.recentTranscript(for: id, limit: 60)
        let whole = try? await backend.transcript(for: id)
        _ = backend.pendingQuestions(in: whole?.messages ?? [], sessionID: id)
        _ = try? await backend.goal(for: id)
        _ = try? await backend.revision(for: id)
        for agent in (try? await backend.subagents(for: id)) ?? [] {
            _ = try? await backend.subagentMessages(sessionID: id, agentID: agent.id)
        }
    }

    private struct Chat {
        let id: String
        let file: URL
        let rest: Data
    }

    private mutating func write() throws -> [Chat] {
        let project = root.appendingPathComponent("-tmp-app")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return try (0..<Self.chats).map { _ in
            let id = UUID().uuidString.lowercased()
            let file = project.appendingPathComponent("\(id).jsonl")
            let written = damaged(Lines.chat)
            let half = Int.random(in: 0...written.count, using: &dice)
            try written.prefix(half).write(to: file)
            try writeAgents(beside: project.appendingPathComponent(id))
            return Chat(id: id, file: file, rest: Data(written.dropFirst(half)))
        }
    }

    private func grow(_ chat: Chat) throws {
        let handle = try FileHandle(forWritingTo: chat.file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: chat.rest)
    }

    private mutating func writeAgents(beside folder: URL) throws {
        let agents = folder.appendingPathComponent("subagents")
        let run = agents.appendingPathComponent("workflows/wf_1")
        let marks = folder.appendingPathComponent("workflows")
        for made in [run, marks] {
            try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        }
        for (name, place) in [("agent-a1", agents), ("agent-a2", run)] {
            try damaged(Lines.agent).write(to: place.appendingPathComponent("\(name).jsonl"))
            try damaged([Lines.agentCard]).write(to: place.appendingPathComponent("\(name).meta.json"))
        }
        try damaged(Lines.ledger).write(to: run.appendingPathComponent("journal.jsonl"))
        try damaged([#"{"status":"completed"}"#]).write(to: marks.appendingPathComponent("wf_1.json"))
    }

    /// The lines with some of them left out, said twice or moved, and most of the rest changed.
    private mutating func damaged(_ lines: [String]) -> Data {
        var kept = lines.filter { _ in !dice.once(in: 12) }
        if let twice = kept.randomElement(using: &dice), dice.once(in: 2) { kept.append(twice) }
        if dice.once(in: 3) { kept.shuffle(using: &dice) }
        var written = Data()
        for line in kept {
            written.append(dice.once(in: 3) ? Data(line.utf8) : changed(line))
            if !dice.once(in: 40) { written.append(0x0A) }
        }
        return written
    }

    private mutating func changed(_ line: String) -> Data {
        guard var object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { return Data(line.utf8) }
        for _ in 0..<Int.random(in: 1...3, using: &dice) {
            var place = Int.random(in: 0..<Self.places(in: object), using: &dice)
            object = replaced(in: object, at: &place)
        }
        guard JSONSerialization.isValidJSONObject(object),
            var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        else { return Data(line.utf8) }
        if dice.once(in: 8), !data.isEmpty {
            let at = Int.random(in: 0..<data.count, using: &dice)
            switch Int.random(in: 0..<3, using: &dice) {
            case 0: data[data.startIndex + at] = UInt8.random(in: 0...255, using: &dice)
            case 1: data = data.prefix(at)
            default: data.insert(contentsOf: [0xFF, 0x22, 0x5C], at: data.startIndex + at)
            }
        }
        return data
    }

    private static func places(in value: Any) -> Int {
        if let object = value as? [String: Any] { return object.values.reduce(1) { $0 + places(in: $1) } }
        if let list = value as? [Any] { return list.reduce(1) { $0 + places(in: $1) } }
        return 1
    }

    private mutating func replaced(in value: Any, at place: inout Int) -> Any {
        defer { place -= 1 }
        if place == 0 { return odd(for: value) }
        if var object = value as? [String: Any] {
            for key in object.keys.sorted() where place > 0 {
                place -= 1
                guard let held = object[key] else { continue }
                let size = Self.places(in: held)
                if place < size {
                    var within = place
                    object[key] = replaced(in: held, at: &within)
                }
                place -= size - 1
            }
            return object
        }
        if var list = value as? [Any] {
            for index in list.indices where place > 0 {
                place -= 1
                let size = Self.places(in: list[index])
                if place < size {
                    var within = place
                    list[index] = replaced(in: list[index], at: &within)
                }
                place -= size - 1
            }
            return list
        }
        return value
    }

    /// Words get something put into them or are cut, and anything may become something else altogether.
    private mutating func odd(for value: Any) -> Any {
        if let words = value as? String, !dice.once(in: 3) {
            let at = words.index(words.startIndex, offsetBy: Int.random(in: 0...words.count, using: &dice))
            let scrap = Lines.scraps.randomElement(using: &dice) ?? ""
            let cut = String(words[..<at]) + scrap
            return dice.once(in: 3) ? cut : cut + String(words[at...])
        }
        if value is NSNumber || dice.once(in: 2) { return Lines.numbers.randomElement(using: &dice) ?? 0 }
        switch Int.random(in: 0..<8, using: &dice) {
        case 0: return NSNull()
        case 1: return [Any]()
        case 2: return [String: Any]()
        case 3: return [[["type": "text"]], "x", NSNull()] as [Any]
        case 4: return ["type": Lines.scraps.randomElement(using: &dice) ?? "", "text": 4] as [String: Any]
        case 5: return String(repeating: "x ", count: 6000)
        case 6: return Bool.random(using: &dice)
        default: return Lines.scraps.randomElement(using: &dice) ?? ""
        }
    }
}

private enum Lines {
    static var numbers: [Any] {
        [0, -1, 1, Int.max, Int.min, Int.max - 1, UInt64.max, 1e308, -1e308, 1e19, 0.5, -0.0, 4_102_444_800_000]
    }

    static let scraps = [
        "", "\"", "\\", "\n", "\u{0}", "<", ">", "[", "](", ")", "[a](b", "…", "👩‍🚀", "e\u{301}", "\u{2028}", "/",
        "<duration_ms>nan</duration_ms>", "<duration_ms>1e30</duration_ms>", "<duration_ms>-inf</duration_ms>",
        "<subagent_tokens>9223372036854775807</subagent_tokens>", "<tool_uses>-4</tool_uses>",
        "<task-notification>", "</task-notification>", "</summary><summary>", "<summary>", "</summary>",
        "<bash-input>", "</bash-input>", "<command-name>", "</command-name>/x", "<reply-style>", "</reply-style>",
        "<system-reminder>", "[Request interrupted by user]", "2026-13-45T99:99:99.999Z", "0000-00-00T00:00:00Z",
        "99999999999-01-01T00:00:00.000Z", "-271821-04-20T00:00:00.000Z", "Task ID: ", "Run ID: wf_", "/tmp/a.png",
        "Attached image (use the Read tool to view it): ", "```", "\u{FEFF}", "%", "%@", "file:///", "🧑‍🧑‍🧒‍🧒",
    ]

    static let agentCard = #"{"agentType":"general-purpose","description":"Look at the tests","toolUseId":"toolu_4","spawnDepth":1}"#

    static let ledger = [
        #"{"type":"started","agentId":"a2","at":"2026-12-23T09:00:20.000Z"}"#,
        #"{"type":"result","agentId":"a2"}"#, #"{"type":"started","agentId":"a3"}"#,
    ]

    static let agent = [
        #"{"type":"user","uuid":"s1","isSidechain":true,"agentId":"a1","timestamp":"2026-12-23T09:00:10.000Z","cwd":"/tmp/app","message":{"role":"user","content":"Look at the tests"}}"#,
        #"{"type":"assistant","uuid":"s2","isSidechain":true,"timestamp":"2026-12-23T09:00:12.000Z","message":{"id":"m9","role":"assistant","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"toolu_9","name":"TodoWrite","input":{"todos":[{"content":"Read","status":"completed","activeForm":"Reading"},{"content":"Run","status":"in_progress","activeForm":"Running"}]}}],"usage":{"input_tokens":20,"output_tokens":9}}}"#,
        #"{"type":"user","uuid":"s3","isSidechain":true,"timestamp":"2026-12-23T09:00:13.000Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_9","content":"ok"}]}}"#,
        #"{"type":"assistant","uuid":"s4","isSidechain":true,"timestamp":"2026-12-23T09:00:15.000Z","message":{"id":"m10","role":"assistant","model":"claude-haiku-5-5","stop_reason":"end_turn","content":[{"type":"text","text":"Two of them fail."}]}}"#,
    ]

    static let chat = [
        #"{"type":"ai-title","aiTitle":"Fix the login loop","sessionId":"x"}"#,
        #"{"type":"custom-title","customTitle":"The login loop","sessionId":"x"}"#,
        #"{"type":"user","uuid":"u1","parentUuid":null,"isSidechain":false,"timestamp":"2026-12-23T09:00:00.000Z","cwd":"/tmp/app","gitBranch":"master","effort":"high","message":{"role":"user","content":"Find out why [the login](https://a.b/c) loops.\n\n- and fix it"}}"#,
        #"{"type":"user","uuid":"u2","timestamp":"2026-12-23T09:00:01.000Z","message":{"role":"user","content":[{"type":"text","text":"Like this one.\n\nAttached image (use the Read tool to view it): /tmp/a.png"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}}]}}"#,
        #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-23T09:00:02.000Z","effort":"high","message":{"id":"m1","role":"assistant","model":"claude-opus-5-6","content":[{"type":"thinking","thinking":"The guard reads the cookie before it is there.","signature":"abc"}],"usage":{"input_tokens":1200,"output_tokens":3,"cache_read_input_tokens":41800,"cache_creation_input_tokens":900,"cache_creation":{"ephemeral_5m_input_tokens":300,"ephemeral_1h_input_tokens":600},"iterations":[{"input_tokens":4,"output_tokens":5,"cache_read_input_tokens":6}]}}}"#,
        #"{"type":"assistant","uuid":"a2","timestamp":"2026-12-23T09:00:03.000Z","message":{"id":"m1","role":"assistant","model":"claude-opus-5-6","content":[{"type":"text","text":"I'll follow the redirect."},{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"npm test","description":"Run the tests"}}],"usage":{"input_tokens":1200,"output_tokens":90}}}"#,
        #"{"type":"user","uuid":"u3","timestamp":"2026-12-23T09:00:05.000Z","toolUseResult":{"stdout":"1 failed","stderr":"","interrupted":false},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"Exit code 1\n1 failed","is_error":true}]}}"#,
        #"{"type":"assistant","uuid":"a3","timestamp":"2026-12-23T09:00:06.000Z","message":{"id":"m2","role":"assistant","model":"claude-opus-5-6","content":[{"type":"tool_use","id":"toolu_2","name":"Read","input":{"file_path":"/tmp/a.png"}},{"type":"tool_use","id":"toolu_3","name":"TodoWrite","input":{"todos":[{"content":"Fix it","status":"in_progress","activeForm":"Fixing it"},{"content":"Ship it","status":"pending"}]}}]}}"#,
        #"{"type":"user","uuid":"u4","timestamp":"2026-12-23T09:00:07.000Z","toolUseResult":{"type":"image","file":{"type":"image/png","base64":"iVBORw0KGgo="}},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_2","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}}]},{"type":"tool_result","tool_use_id":"toolu_3","content":"Todos have been modified"}]}}"#,
        #"{"type":"assistant","uuid":"a4","timestamp":"2026-12-23T09:00:08.000Z","message":{"id":"m3","role":"assistant","model":"claude-opus-5-6","content":[{"type":"tool_use","id":"toolu_4","name":"Agent","input":{"description":"Look at the tests","prompt":"Look at the tests","subagent_type":"general-purpose","run_in_background":true}},{"type":"tool_use","id":"toolu_5","name":"Workflow","input":{"name":"review"}},{"type":"tool_use","id":"toolu_6","name":"Bash","input":{"command":"sleep 60","run_in_background":true}}]}}"#,
        #"{"type":"user","uuid":"u5","timestamp":"2026-12-23T09:00:09.000Z","toolUseResult":{"isAsync":true,"status":"async_launched","agentId":"a1","description":"Look at the tests","prompt":"Look at the tests"},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_4","content":[{"type":"text","text":"Async agent launched successfully.\nagentId: a1"}]}]}}"#,
        #"{"type":"user","uuid":"u6","timestamp":"2026-12-23T09:00:09.500Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_5","content":"Workflow launched in background. Task ID: w1\nRun ID: wf_1"},{"type":"tool_result","tool_use_id":"toolu_6","content":"Command running in background with ID: b1"}]}}"#,
        #"{"type":"attachment","uuid":"t1","timestamp":"2026-12-23T09:00:10.000Z","attachment":{"type":"goal_status","condition":"the login works","met":false,"failed":false,"iterations":3,"durationMs":61000,"tokens":5200,"reason":"it still loops"}}"#,
        #"{"type":"attachment","uuid":"t2","timestamp":"2026-12-23T09:00:11.000Z","attachment":{"type":"queued_command","commandMode":"prompt","prompt":"and the logout too","origin":{"kind":"human"}}}"#,
        #"{"type":"attachment","uuid":"t3","timestamp":"2026-12-23T09:00:12.000Z","attachment":{"type":"queued_command","commandMode":"task-notification","prompt":[{"type":"text","text":"<task-notification>\n<task-id>w1</task-id>\n<tool-use-id>toolu_5</tool-use-id>\n<status>completed</status>\n<summary>Dynamic workflow \"review\" completed</summary>\n<result>{\"ok\":true}</result>\n</task-notification>"}]}}"#,
        #"{"type":"user","uuid":"u7","timestamp":"2026-12-23T09:00:20.000Z","message":{"role":"user","content":"<task-notification>\n<task-id>a1</task-id>\n<tool-use-id>toolu_4</tool-use-id>\n<status>completed</status>\n<summary>Agent \"Look at the tests\" completed</summary>\n<result>\"Two of them fail.\"</result>\n<usage><subagent_tokens>18200</subagent_tokens><tool_uses>6</tool_uses><duration_ms>61200</duration_ms></usage>\n</task-notification>"}}"#,
        #"{"type":"assistant","uuid":"a5","timestamp":"2026-12-23T09:00:22.000Z","message":{"id":"m4","role":"assistant","model":"claude-opus-5-6","stop_reason":"end_turn","content":[{"type":"text","text":"**Fixed.** See `callback.ts` and [the guard](src/guard.ts).\n\n---\n\n- 42 tests pass"}]}}"#,
        #"{"type":"system","subtype":"turn_duration","uuid":"y1","durationMs":22000,"timestamp":"2026-12-23T09:00:22.100Z"}"#,
        #"{"type":"user","uuid":"u8","timestamp":"2026-12-23T09:01:00.000Z","message":{"role":"user","content":"<command-name>/compact</command-name>\n<command-message>compact</command-message>\n<command-args>keep the tests</command-args>"}}"#,
        #"{"type":"system","subtype":"compact_boundary","uuid":"y2","timestamp":"2026-12-23T09:01:30.000Z","compactMetadata":{"trigger":"manual","preTokens":513000,"postTokens":12400,"durationMs":133000,"preservedMessages":{"uuids":["u7","a5"]}}}"#,
        #"{"type":"user","uuid":"u9","isCompactSummary":true,"timestamp":"2026-12-23T09:01:31.000Z","message":{"role":"user","content":"This session is being continued from a previous conversation."}}"#,
        #"{"type":"user","uuid":"u10","timestamp":"2026-12-23T09:02:00.000Z","message":{"role":"user","content":"<bash-input>git status</bash-input>"}}"#,
        #"{"type":"user","uuid":"u11","isMeta":true,"timestamp":"2026-12-23T09:02:01.000Z","message":{"role":"user","content":"Caveat: the messages below were generated by the user"}}"#,
        #"{"type":"user","uuid":"u12","timestamp":"2026-12-23T09:02:02.000Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
        #"{"type":"user","uuid":"u13","timestamp":"2026-12-23T09:02:10.000Z","message":{"role":"user","content":"What now?\n\n<reply-style>\nshort\n</reply-style>"}}"#,
        #"{"type":"assistant","uuid":"a6","timestamp":"2026-12-23T09:02:12.000Z","message":{"id":"m5","role":"assistant","model":"claude-opus-5-6","stop_reason":"tool_use","content":[{"type":"text","text":"One thing to decide."},{"type":"tool_use","id":"toolu_7","name":"AskUserQuestion","input":{"questions":[{"question":"Keep them signed in?","header":"Sessions","multiSelect":false,"options":[{"label":"Yes","description":"Rewrite the cookie"},{"label":"No"}]}]}}]}}"#,
        #"{"type":"file-history-snapshot","messageId":"a6","snapshot":{"trackedFileBackups":{}}}"#,
        #"{"type":"last-prompt","lastPrompt":"What now?","sessionId":"x"}"#,
    ]
}
