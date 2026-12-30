import Foundation
import Testing

@testable import TranscriptKit

@Suite struct ErrandTests {
    @Test func aHeadlessRunAnotherChatStartedIsNotListed() async throws {
        let listed = try await rows(startedBy: "subprocess", prompt: "sdk")
        #expect(listed.isEmpty)
    }

    @Test func somebodyTypingIntoACLIAChatStartedIsListed() async throws {
        let listed = try await rows(startedBy: "subprocess", prompt: "typed")
        #expect(listed.count == 1)
    }

    @Test func aHeadlessRunNoChatStartedIsListed() async throws {
        let listed = try await rows(startedBy: nil, prompt: "sdk")
        #expect(listed.count == 1)
    }

    @Test func anErrandStillOpensByItsID() async throws {
        let (root, id) = try write(startedBy: "subprocess", prompt: "sdk")
        defer { try? FileManager.default.removeItem(at: root) }
        let found = await TranscriptIndex(root: root).conversation(id)
        #expect(found?.messages.isEmpty == false)
    }

    private func rows(startedBy via: String?, prompt: String) async throws -> [TranscriptRow] {
        let (root, _) = try write(startedBy: via, prompt: prompt)
        defer { try? FileManager.default.removeItem(at: root) }
        return await TranscriptIndex(root: root).rows()
    }

    private func write(startedBy via: String?, prompt: String) throws -> (URL, String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("-tmp-look")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        var lines: [String] = []
        if let via {
            lines.append(
                #"{"type":"derived-from","v":1,"sessions":[{"type":"claude_code_session","via":"\#(via)"}]}"#)
        }
        lines.append(
            #"{"type":"user","cwd":"/tmp/look","timestamp":"2026-12-30T03:45:36.276Z","promptSource":"\#(prompt)","message":{"role":"user","content":"Read the picture"}}"#)
        try (lines.joined(separator: "\n") + "\n").write(
            to: project.appendingPathComponent("\(id).jsonl"), atomically: true, encoding: .utf8)
        return (root, id)
    }
}
