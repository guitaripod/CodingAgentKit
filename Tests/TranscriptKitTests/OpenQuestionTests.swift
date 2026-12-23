import Foundation
import Testing

@testable import TranscriptKit

/// A chat that stopped at a question is waiting on a person, and a list is where they find out. These
/// pin which transcripts ask something and which only once did.
@Suite struct OpenQuestionTests {
    private let scratch = ScratchFolder()

    private func write(_ lines: [String], in folder: String? = nil) throws -> String {
        let root = folder.map { URL(fileURLWithPath: $0) } ?? scratch.url
        let file = root.appendingPathComponent("\(UUID().uuidString.lowercased()).jsonl")
        try lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }

    private func line(_ object: [String: Any]) throws -> String {
        var object = object
        object["timestamp"] = object["timestamp"] ?? Self.stamp(Date())
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func prompt(_ text: String, at date: Date = Date()) throws -> String {
        try line([
            "type": "user", "cwd": "/tmp/app", "timestamp": Self.stamp(date),
            "message": ["role": "user", "content": text],
        ])
    }

    private func block(
        _ block: [String: Any], message: String = "msg_1", stop: String = "tool_use",
        sidechain: Bool = false, at date: Date = Date()
    ) throws -> String {
        try line([
            "type": "assistant", "isSidechain": sidechain, "timestamp": Self.stamp(date),
            "message": [
                "id": message, "role": "assistant", "model": "claude-opus-5-6", "stop_reason": stop,
                "content": [block],
            ],
        ])
    }

    private func says(_ text: String, message: String = "msg_1", stop: String = "tool_use") throws -> String {
        try block(["type": "text", "text": text], message: message, stop: stop)
    }

    private func asks(
        _ questions: [String], id: String = "toolu_ask", message: String = "msg_1",
        sidechain: Bool = false, at date: Date = Date()
    ) throws -> String {
        try block(
            [
                "type": "tool_use", "id": id, "name": "AskUserQuestion",
                "input": ["questions": questions.map { ["question": $0, "header": "Choice"] }],
            ], message: message, sidechain: sidechain, at: date)
    }

    private func calls(_ id: String, message: String = "msg_1") throws -> String {
        try block(["type": "tool_use", "id": id, "name": "Bash", "input": ["command": "ls"]], message: message)
    }

    private func result(_ id: String) throws -> String {
        try line([
            "type": "user",
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "tool_use_id": id, "content": "done"]],
            ],
        ])
    }

    private func question(_ lines: [String]) throws -> OpenQuestion? {
        TranscriptParser.ending(atPath: try write(lines)).asks
    }

    @Test func aTurnThatStoppedAtAQuestionAsksIt() throws {
        let asked = try question([
            try prompt("add a cache"), try says("Two ways to do it."),
            try asks(["Which **store** should it use?\n\nRedis is running already.", "And how long?"]),
        ])
        #expect(asked?.id == "toolu_ask")
        #expect(asked?.text == "Which store should it use? Redis is running already.")
    }

    @Test func whatTheCLIFilesAfterAQuestionLeavesItOpen() throws {
        let asked = try question([
            try prompt("add a cache"), try asks(["Which store?"]),
            try line(["type": "last-prompt", "prompt": "add a cache"]),
            try line(["type": "ai-title", "aiTitle": "Add a cache"]),
            try line(["type": "user", "isMeta": true, "message": ["role": "user", "content": "caveat"]]),
        ])
        #expect(asked?.text == "Which store?")
    }

    @Test func aCallMadeBesideTheQuestionDoesNotAnswerIt() throws {
        let asked = try question([
            try prompt("add a cache"), try asks(["Which store?"]), try calls("toolu_ls"),
            try result("toolu_ls"),
        ])
        #expect(asked?.text == "Which store?")
    }

    @Test func anAnswerSettlesItHoweverItCame() throws {
        #expect(
            try question([
                try prompt("add a cache"), try asks(["Which store?"]), try result("toolu_ask"),
            ]) == nil)
        #expect(
            try question([
                try prompt("add a cache"), try asks(["Which store?"]), try prompt("Redis"),
            ]) == nil)
        #expect(
            try question([
                try prompt("add a cache"), try asks(["Which store?"]), try result("toolu_ask"),
                try says("Redis it is.", message: "msg_2", stop: "end_turn"),
            ]) == nil)
        #expect(
            try question([
                try prompt("add a cache"), try asks(["Which store?"]),
                try prompt("[Request interrupted by user for tool use]"),
            ]) == nil)
    }

    @Test func onlyTheNewestAnswerCanAsk() throws {
        #expect(
            try question([
                try prompt("add a cache"), try asks(["Which store?"], message: "msg_1"),
                try calls("toolu_ls", message: "msg_2"),
            ]) == nil)
        #expect(
            try question([
                try prompt("add a cache"), try calls("toolu_ls"),
                try asks(["A subagent's own?"], message: "msg_9", sidechain: true),
            ]) == nil)
    }

    @Test func aListSaysItForALongWeekendAndNoLonger() async throws {
        let root = NSTemporaryDirectory() + "asks-\(UUID().uuidString)"
        let folder = root + "/-tmp-app"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let hour: TimeInterval = 3600
        for (words, age) in [("since friday", 70 * hour), ("since last week", 80 * hour)] {
            let date = Date(timeIntervalSinceNow: -age)
            _ = try write([try prompt(words, at: date), try asks(["Which store?"], at: date)], in: folder)
        }
        let rows = await TranscriptIndex(root: URL(fileURLWithPath: root)).rows()
        #expect(rows.map(\.title) == ["since friday", "since last week"])
        #expect(rows.map(\.asks?.text) == ["Which store?", nil])
        #expect(rows.allSatisfy { !$0.active })
    }
}
