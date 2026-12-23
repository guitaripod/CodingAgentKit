import Foundation
import Testing
import TranscriptKit

@testable import AgentCore
@testable import BridgeKit
@testable import LocalKit

/// A chat read off the disk and the same chat read through a server have to be one chat, message for
/// message and part for part, or a chat that moves from one to the other redraws itself and loses
/// what was filed against it.
@Suite struct WireParityTests {
    private func overTheWire(_ message: TranscriptKit.Message) throws -> ChatMessage {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try BridgeCoding.decoder.decode(BRMessage.self, from: encoder.encode(message))
            .chat(agentType: .claudeCode)
    }

    private let second = Date(timeIntervalSince1970: 1_790_000_000)

    private var everyShape: [TranscriptKit.Message] {
        let call = TranscriptKit.ToolCall(
            id: "t1", name: "Bash", input: #"{"command":"swift test","timeout":120000,"dry":false,"f":1.5}"#,
            output: "ok", status: .completed,
            background: TranscriptKit.BackgroundOutcome(
                taskID: "b1", status: .stopped, summary: "killed", result: nil, reportedAt: second),
            made: [FileRef(path: "/tmp/a.png", mime: "image/png", filename: "a.png", url: "/files/raw?path=a")],
            launchedAt: second)
        return [
            TranscriptKit.Message(id: "u1", role: .user, parts: [.text("hello")], createdAt: second),
            TranscriptKit.Message(
                id: "a1", role: .assistant,
                parts: [
                    .reasoning("hm"), .text("one"), .tool(call), .text("two"), .reasoning("again"), .text("three"),
                    .file(FileRef(path: "/tmp/b.png", mime: "image/png", filename: nil, url: nil)),
                    .tool(
                        TranscriptKit.ToolCall(id: "t2", name: "Read", input: "not json", status: .stopped)),
                ],
                createdAt: second, seconds: 12.5, model: "claude-opus-5-6",
                usage: TokenCounts(input: 5, output: 7, cacheRead: 11, cacheWrite5m: 13, cacheWrite1h: 17),
                context: TokenCounts(input: 1, output: 2, cacheWrite5m: 3), costUSD: 0.42, effort: "high"),
            TranscriptKit.Message(
                id: "a2", role: .assistant, parts: [.text("")], createdAt: second, model: "opencode/a/b",
                usage: TokenCounts(), effort: "", error: "overloaded"),
            TranscriptKit.Message(
                id: "s1", role: .system,
                parts: [
                    .compaction(
                        TranscriptKit.Compaction(
                            trigger: "manual", tokensBefore: 10, tokensAfter: 2, durationMs: 1500,
                            preservedMessages: 3, summary: ""))
                ], createdAt: second),
            TranscriptKit.Message(
                id: "n1", role: .user, parts: [.text("A command finished")], createdAt: second,
                notice: Notice(work: .command, outcome: .stopped, title: "swift test")),
            TranscriptKit.Message(
                id: "n2", role: .user, parts: [.text("An agent finished")], createdAt: second,
                notice: Notice(work: .agent, outcome: .completed, title: "")),
        ]
    }

    @Test func aMessageReadHereIsTheMessageAServerSends() throws {
        for message in everyShape {
            #expect(MappedMessage(message).chat == (try overTheWire(message)))
        }
    }

    @Test func remappingWhatGrewSaysWhatMappingItWholeWouldHave() {
        var growing = everyShape[1]
        let before = [everyShape[0], growing].map { MappedMessage($0) }
        growing.parts.append(.text("four"))
        growing.parts[2] = .tool(TranscriptKit.ToolCall(id: "t1", name: "Bash", input: "{}", output: "changed", status: .error))
        growing.seconds = 20
        let now = [everyShape[0], growing, everyShape[2]]
        #expect(MappedMessage.mapping(now, after: before).map(\.chat) == now.map { MappedMessage($0).chat })
    }

    @Test func anAnswerWhoseIdBecomesANoteIsMappedAgainWhole() {
        var message = everyShape[0]
        let before = [MappedMessage(message)]
        message.notice = Notice(work: .agent, outcome: .failed, title: "Look around")
        #expect(MappedMessage.mapping([message], after: before).map(\.chat) == [MappedMessage(message).chat])
        #expect(MappedMessage.mapping([everyShape[0]], after: [MappedMessage(message)]).map(\.chat) == [MappedMessage(everyShape[0]).chat])
    }
}
