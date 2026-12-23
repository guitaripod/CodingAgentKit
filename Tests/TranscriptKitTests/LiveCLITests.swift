import Foundation
import Testing

@testable import TranscriptKit

/// Which chats a running Claude Code still serves, which is what an agent it left in the background
/// lives and dies with.
@Suite struct LiveCLITests {
    @Test func aTaskHandleNamesItsSession() {
        #expect(
            LiveCLI.taskSession(
                in: "/tmp/claude-1000/-home-sam-Dev-app/0e7cd02f-aa7d/tasks") == "0e7cd02f-aa7d")
        #expect(
            LiveCLI.taskSession(
                in: "/tmp/claude-1000/-home-sam-Dev-app/0e7cd02f-aa7d/tasks/b1.output")
                == "0e7cd02f-aa7d")
        #expect(LiveCLI.taskSession(in: "/home/sam/project/tasks") == nil)
    }

    #if os(Linux)
        /// The machine's word is read off the process table: a `claude` holding a session's tasks
        /// directory is serving that session.
        @Test func aLiveCLIHoldingATasksDirectoryServesItsSession() async throws {
            let root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("claude-probe-\(UUID().uuidString)")
            let session = UUID().uuidString
            let tasks = root.appendingPathComponent("-tmp-project/\(session)/tasks")
            try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let cli = root.appendingPathComponent("claude")
            try FileManager.default.createSymbolicLink(
                at: cli, withDestinationURL: URL(fileURLWithPath: "/bin/bash"))
            let process = Process()
            process.executableURL = cli
            process.arguments = ["-c", "exec 7<\"$0\"; while sleep 1; do :; done", tasks.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer { process.terminate() }
            var served: Set<String>?
            for _ in 0..<50 where served?.contains(session) != true {
                served = LiveCLI.sessionsServed()
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(served?.contains(session) == true)
        }
    #endif
}
