import Foundation
import Testing

@testable import TranscriptKit

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + seconds) }

private func work(_ events: [(TimeInterval, WorkedTime.Event)]) -> WorkedTime {
    events.reduce(into: WorkedTime()) { $0.take($1.1, at: at($1.0)) }
}

@Suite("The time an agent worked in a conversation")
struct WorkedTimeTests {
    @Test("Turns are added together and the night between them is not")
    func leavesOutTheNight() {
        let work = work([
            (0, .prompt), (10, .step(byAgent: true)), (60, .end(byAgent: true)),
            (40_000, .prompt), (40_030, .end(byAgent: true)),
        ])
        #expect(work.reading(turnOpen: false).seconds == 90)
        #expect(work.reading(turnOpen: false).turnStartedAt == nil)
    }

    @Test("An open turn is told by when it began, and by its last line once nobody runs it")
    func openTurn() {
        let work = work([(0, .prompt), (60, .end(byAgent: true)), (100, .prompt), (130, .step(byAgent: true))])
        #expect(work.reading(turnOpen: true).seconds == 60)
        #expect(work.reading(turnOpen: true).turnStartedAt == at(100))
        #expect(work.reading(turnOpen: false).seconds == 90)
    }

    @Test("A turn that was killed ends where it stopped, not at the next prompt")
    func killedTurn() {
        let work = work([
            (0, .prompt), (30, .step(byAgent: true)), (9_000, .prompt), (9_020, .end(byAgent: true)),
        ])
        #expect(work.reading(turnOpen: false).seconds.rounded() == 50)
    }

    @Test("The time a question waited for its answer is the person's")
    func question() {
        let asked: [(TimeInterval, WorkedTime.Event)] = [
            (0, .prompt), (20, .step(byAgent: true, asksPerson: true)),
        ]
        #expect(work(asked).reading(turnOpen: true).seconds == 20)
        #expect(work(asked).reading(turnOpen: true).turnStartedAt == nil)
        let answered = work(asked + [(5_020, .step(byAgent: false)), (5_050, .end(byAgent: true))])
        #expect(answered.reading(turnOpen: false).seconds.rounded() == 50)
    }

    @Test("A long command counts whole")
    func longCommand() {
        let work = work([
            (0, .prompt), (5, .step(byAgent: true)), (10_805, .step(byAgent: false)), (10_810, .end(byAgent: true)),
        ])
        #expect(work.reading(turnOpen: false).seconds == 10_810)
    }

    @Test("A turn the machine woke begins at the notice, and a notice alone is no work")
    func woken() {
        let before: [(TimeInterval, WorkedTime.Event)] = [(0, .prompt), (10, .end(byAgent: true)), (500, .notice)]
        #expect(work(before).reading(turnOpen: false).seconds == 10)
        let after = work(before + [(504, .step(byAgent: true)), (520, .end(byAgent: true))])
        #expect(after.reading(turnOpen: false).seconds == 30)
    }

    @Test("What trails a closed turn adds nothing")
    func trailing() {
        let work = work([
            (0, .prompt), (10, .end(byAgent: true)), (11, .end(byAgent: true)), (90, .note), (95, .end(byAgent: false)),
        ])
        #expect(work.reading(turnOpen: false).seconds == 10)
    }
}

@Suite("Counting transcripts")
struct WorkedLedgerTests {
    private let scratch = ScratchFolder()

    private func line(_ type: String, _ second: Int, _ message: String, extra: String = "") -> String {
        let stamp = at(TimeInterval(second)).formatted(TranscriptParser.fractionalTimestamp)
        return #"{"parentUuid":null,\#(extra)"type":"\#(type)","timestamp":"\#(stamp)","message":\#(message)}"# + "\n"
    }

    private func prompt(_ second: Int, _ words: String = "go") -> String {
        line("user", second, #"{"role":"user","content":"\#(words)"}"#)
    }

    private func answer(_ second: Int, stop: String = "end_turn", tool: String? = nil, extra: String = "") -> String {
        let block = tool.map { #"{"type":"tool_use","id":"t","name":"\#($0)","input":{}}"# } ?? #"{"type":"text","text":"ok"}"#
        return line(
            "assistant", second, #"{"id":"m","model":"claude-opus-5","stop_reason":"\#(stop)","content":[\#(block)]}"#,
            extra: extra)
    }

    private func result(_ second: Int) -> String {
        line("user", second, #"{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":"x"}]}"#)
    }

    private func write(_ lines: [String], to name: String) throws -> (path: String, size: Int) {
        let folder = scratch.url.appendingPathComponent("-home-worked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data(lines.joined().utf8).write(to: file)
        return (file.path, TranscriptIndex.statSize(file.path) ?? 0)
    }

    @Test("A line dated before the one it follows takes no time and gives none back")
    func clockSetBack() {
        var work = WorkedTime()
        work.take(.prompt, at: Date(timeIntervalSince1970: 1_000))
        work.take(.step(byAgent: true), at: Date(timeIntervalSince1970: 1_010))
        for second in [400.0, 500, 600] {
            work.take(.prompt, at: Date(timeIntervalSince1970: second))
            work.take(.end(byAgent: true), at: Date(timeIntervalSince1970: second + 50))
        }
        #expect(work.reading(turnOpen: false).seconds == 10)
    }

    @Test("Counting on from where it stopped says what counting from the start says")
    func carriesOn() throws {
        let lines = [
            prompt(0), answer(5, stop: "tool_use", tool: "Bash"), result(65), answer(70),
            answer(80, stop: "tool_use", tool: "Bash", extra: #""isSidechain":true,"#),
            prompt(1_000), answer(1_004, stop: "tool_use", tool: "AskUserQuestion"), result(9_000), answer(9_006),
            prompt(20_000), line("user", 20_009, #"{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}"#),
        ]
        let whole = WorkedLedger(file: nil)
        let all = try write(lines, to: "a.jsonl")
        whole.countNow([all])
        #expect(whole.work(atPath: all.path)?.reading(turnOpen: false).seconds.rounded() == 89)

        let book = scratch.url.appendingPathComponent("worked.json")
        for end in 1...lines.count {
            let part = try write(Array(lines[..<end]), to: "b.jsonl")
            WorkedLedger(file: book).countNow([part])
        }
        let path = try write(lines, to: "b.jsonl").path
        #expect(WorkedLedger(file: book).work(atPath: path) == whole.work(atPath: all.path))
    }

    @Test("A transcript that was taken back is counted again, and one that is gone is forgotten")
    func forgets() throws {
        let book = scratch.url.appendingPathComponent("worked.json")
        let ledger = WorkedLedger(file: book)
        ledger.countNow([try write([prompt(0), answer(50), prompt(100), answer(150)], to: "c.jsonl")])
        let shorter = try write([prompt(0), answer(50)], to: "c.jsonl")
        ledger.countNow([shorter])
        #expect(ledger.work(atPath: shorter.path)?.reading(turnOpen: false).seconds.rounded() == 50)
        try FileManager.default.removeItem(atPath: shorter.path)
        ledger.countNow([try write([prompt(0), answer(1)], to: "d.jsonl")])
        #expect(WorkedLedger(file: book).work(atPath: shorter.path) == nil)
    }

    @Test("A list says it once it is counted, and never waits for it")
    func rows() async throws {
        let id = UUID().uuidString.lowercased()
        _ = try write([prompt(0), answer(42)], to: "\(id).jsonl")
        #expect(await TranscriptIndex(root: scratch.url).rows().first?.workedSeconds == nil)
        let ledger = WorkedLedger(file: nil)
        let path = scratch.url.appendingPathComponent("-home-worked/\(id).jsonl").path
        ledger.countNow([(path, TranscriptIndex.statSize(path) ?? 0)])
        #expect(await TranscriptIndex(root: scratch.url, ledger: ledger).rows().first?.workedSeconds?.rounded() == 42)
    }

    @Test(
        "Counts the transcripts of the machine it runs on",
        .enabled(if: ProcessInfo.processInfo.environment["WORKED_ROOT"] != nil))
    func machine() throws {
        let root = try #require(ProcessInfo.processInfo.environment["WORKED_ROOT"])
        var files: [(path: String, size: Int)] = []
        for project in TranscriptIndex.names(in: root) {
            for name in TranscriptIndex.names(in: root + "/" + project) where name.hasSuffix(".jsonl") {
                let path = root + "/" + project + "/" + name
                files.append((path, TranscriptIndex.statSize(path) ?? 0))
            }
        }
        let ledger = WorkedLedger(file: scratch.url.appendingPathComponent("m.json"))
        let began = ContinuousClock.now
        ledger.countNow(files)
        print("counted \(files.count) files, \(files.reduce(0) { $0 + $1.size } >> 20) MB in \(ContinuousClock.now - began)")
        for file in files {
            guard let work = ledger.work(atPath: file.path) else { continue }
            let span = (work.lastAt ?? at(0)).timeIntervalSince(work.beganAt ?? at(0))
            print(Int(work.reading(turnOpen: false).seconds), Int(span), (file.path as NSString).lastPathComponent)
        }
    }
}
