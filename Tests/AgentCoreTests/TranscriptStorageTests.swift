import Foundation
import Testing

@testable import AgentCore

@Suite("A transcript read again keeps the storage it is held in")
struct TranscriptStorageTests {
    private let long = String(repeating: "a line that a tool printed\n", count: 200)

    private func call(_ id: String, output: String, status: ToolStatus = .completed) -> MessagePart {
        MessagePart(
            id: id,
            kind: .tool(
                ToolCall(
                    id: id, name: "Bash", status: status,
                    input: .object(["command": .string("cat \(output.count)-" + long)]), output: output)))
    }

    private func answer(_ id: String, _ parts: [MessagePart]) -> ChatMessage {
        ChatMessage(
            id: id, role: .assistant, agentType: .claudeCode, parts: parts,
            createdAt: Date(timeIntervalSince1970: 1))
    }

    /// The same messages the way a second read of the server decodes them.
    private func readAgain(_ messages: [ChatMessage]) throws -> [ChatMessage] {
        try JSONDecoder().decode([ChatMessage].self, from: JSONEncoder().encode(messages))
    }

    private func address(_ part: MessagePart) -> UnsafeRawPointer? {
        guard case .tool(let call) = part.kind, var output = call.output else { return nil }
        return output.withUTF8 { UnsafeRawPointer($0.baseAddress) }
    }

    private func address(_ parts: [MessagePart]) -> UnsafeRawPointer? {
        parts.withUnsafeBytes { $0.baseAddress }
    }

    @Test func aMessageThatSaysTheSameIsTheHeldOne() throws {
        let held = [answer("a", [call("1", output: long)]), answer("b", [call("2", output: long + "2")])]
        let read = try readAgain(held)
        #expect(address(read[0].parts) != address(held[0].parts))
        let kept = read.keepingStorage(of: held)
        #expect(kept == read)
        for index in held.indices { #expect(address(kept[index].parts) == address(held[index].parts)) }
    }

    @Test func aMessageThatGrewKeepsThePartsThatDidNot() throws {
        let held = [answer("a", [call("1", output: long), call("2", output: "", status: .running)])]
        var grown = try readAgain(held)
        grown[0].parts[1] = call("2", output: long + "done")
        grown[0].parts.append(MessagePart(id: "3", kind: .text("Done.")))
        grown[0].completedAt = Date(timeIntervalSince1970: 9)
        let kept = grown.keepingStorage(of: held)
        #expect(kept == grown)
        #expect(address(kept[0].parts[0]) == address(held[0].parts[0]))
        #expect(address(kept[0].parts[1]) == address(grown[0].parts[1]))
    }

    @Test func messagesAndPartsAreFoundWhereverTheyMoved() throws {
        let held = [
            answer("a", [call("1", output: long), call("2", output: long + "2")]),
            answer("b", [call("3", output: long + "3")]),
        ]
        var read = try readAgain(held)
        read[0].parts.remove(at: 0)
        read.insert(answer("new", [call("9", output: long)]), at: 0)
        let kept = read.keepingStorage(of: held)
        #expect(kept == read)
        #expect(address(kept[1].parts[0]) == address(held[0].parts[1]))
        #expect(address(kept[2].parts) == address(held[1].parts))
    }

    @Test func nothingHeldIsNothingKept() throws {
        let messages = [answer("a", [call("1", output: long), call("1", output: "twice")])]
        #expect(messages.keepingStorage(of: []) == messages)
        #expect([ChatMessage]().keepingStorage(of: messages).isEmpty)
        #expect(try readAgain(messages).keepingStorage(of: messages) == messages)
    }

    @Test func whatIsKeptIsAlwaysWhatWasRead() throws {
        var state: UInt64 = 5
        func below(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(truncatingIfNeeded: state >> 33) % bound
        }
        func transcript() -> [ChatMessage] {
            (0..<below(5)).map { _ in
                answer(
                    "m\(below(6))",
                    (0..<below(5)).map { _ in call("p\(below(5))", output: "out \(below(3))") })
            }
        }
        for _ in 0..<2_000 {
            let read = transcript()
            #expect(read.keepingStorage(of: transcript()) == read)
        }
    }
}
