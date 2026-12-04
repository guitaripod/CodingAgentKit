import AgentCore
import AgentTestSupport
import Foundation
import Testing

private func bytes(_ text: String) -> Data { Data(text.utf8) }

@Suite("What a terminal's bytes spell")
struct TerminalTextTests {
    @Test func linesComeOutWithoutColourOrTitleCodes() {
        var text = TerminalText()
        let lines = text.take(
            bytes("\u{1b}[1;34mproject\u{1b}[0m \u{1b}[32m>\u{1b}[0m ls\r\n\u{1b}]0;title\u{07}README.md  Sources\r\n"))
        #expect(lines == ["project > ls", "README.md  Sources"])
    }

    @Test func aLineCutAnywhereIsHandedOverOnlyWhenItEnds() {
        var text = TerminalText()
        #expect(text.take(bytes("TAILSCODE-PA")).isEmpty)
        #expect(text.unfinished == "TAILSCODE-PA")
        #expect(text.take(bytes("IR tails\u{1b}[")).isEmpty)
        #expect(text.take(bytes("0mcode://connect\r")).isEmpty)
        #expect(text.take(bytes("\n")) == ["TAILSCODE-PAIR tailscode://connect"])
        #expect(text.unfinished.isEmpty)
    }

    @Test func aLineDrawnOverIsReadAsItLastStood() {
        var text = TerminalText()
        let lines = text.take(bytes("Downloading  10%\rDownloading 100%\r\u{1b}[KDone\r\nnext\r\n"))
        #expect(lines == ["Done", "next"])
        var bar = TerminalText()
        #expect(bar.take(bytes("12345\rab\n")) == ["ab345"])
        var erased = TerminalText()
        #expect(erased.take(bytes("typo\u{8}\u{8}\u{1b}[Kpe\n")) == ["type"])
    }

    @Test func aStringCodeEndedTheLongWayIsSkippedWhole() {
        var text = TerminalText()
        #expect(text.take(bytes("a\u{1b}]8;;http://x\u{1b}\\b\u{1b}Pq#1\u{1b}\\c\n")) == ["abc"])
    }
}

@Suite("A command run through a server's terminal")
struct TerminalCommandTests {
    private static let install = "sh -c 'install-the-bridge'"

    private func server(_ answers: [String: String]) -> MockBackend {
        MockBackend(terminals: MockTerminalWorld(answers: answers))
    }

    @Test func theRunEndsOnTheLineThatSaysHowItWent() async throws {
        let backend = server([
            Self.install: "Checking this computer:\n  Tailscale: connected\nDONE tailscode://connect?v=1\nafter"
        ])
        let seen = Lines()
        let found = try await TerminalCommand.run(
            Self.install, through: backend, timeout: .seconds(10), progress: { seen.add($0) }
        ) { line in
            line.hasPrefix("DONE ") ? String(line.dropFirst(5)) : nil
        }
        #expect(found == "tailscode://connect?v=1")
        #expect(seen.all.contains("Checking this computer:"))
        #expect(seen.all.contains("Tailscale: connected"))
        #expect(!seen.all.contains("after"))
        #expect(try await backend.terminals().isEmpty)
    }

    @Test func theTypedCommandComingBackIsNotTakenForItsAnswer() async throws {
        let command = "sh -c 'run && printf \"DONE %s\" ok'"
        let backend = server([command: "DONE yes"])
        let found = try await TerminalCommand.run(command, through: backend, timeout: .seconds(10)) { line in
            line.hasPrefix("DONE ") && !line.contains("%s") ? String(line.dropFirst(5)) : nil
        }
        #expect(found == "yes")
    }

    @Test func aShellThatEndsFirstIsAFailureAndItsTerminalIsClosed() async throws {
        let backend = server([:])
        do {
            _ = try await TerminalCommand.run("exit 3", through: backend, timeout: .seconds(10)) {
                (_: String) -> String? in nil
            }
            Issue.record("a shell that ended is not a run that finished")
        } catch let failure as TerminalCommand.Failure {
            guard case .ended = failure else {
                Issue.record("expected an ended shell, got \(failure)")
                return
            }
        }
        #expect(try await backend.terminals().isEmpty)
    }

    @Test func aRunThatNeverSaysTimesOutWithItsLastLinesAndClosesTheTerminal() async throws {
        let backend = server(["slow": "still working\nand working"])
        do {
            _ = try await TerminalCommand.run("slow", through: backend, timeout: .milliseconds(300)) {
                (_: String) -> String? in nil
            }
            Issue.record("a run that never said is not a run that finished")
        } catch let failure as TerminalCommand.Failure {
            guard case .timedOut(let lines) = failure else {
                Issue.record("expected a timeout, got \(failure)")
                return
            }
            #expect(lines.contains("still working"))
            #expect(lines.contains("and working"))
        }
        #expect(try await backend.terminals().isEmpty)
    }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    var all: [String] { lock.withLock { lines } }

    func add(_ line: String) { lock.withLock { lines.append(line) } }
}
