import Foundation
import Testing

@testable import TranscriptKit

/// A transcript written line by line the way the CLI writes one.
private struct Transcript {
    let root: URL
    let id = UUID().uuidString.lowercased()
    let path: String
    private var clock = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("reads-\(UUID().uuidString)")
        let project = root.appendingPathComponent("-home-reads")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        path = project.appendingPathComponent("\(id).jsonl").path
        FileManager.default.createFile(atPath: path, contents: nil)
    }

    private mutating func stamp() -> String {
        clock.addTimeInterval(1)
        return clock.formatted(TranscriptParser.fractionalTimestamp)
    }

    func append(raw: String) throws {
        let handle = try #require(FileHandle(forWritingAtPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(raw.utf8))
    }

    /// Claude Code takes back the end of a transcript, such as an answer that broke off.
    func takeBack(to size: Int) throws {
        let handle = try #require(FileHandle(forWritingAtPath: path))
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(size))
    }

    mutating func prompt(_ text: String) throws {
        try append(raw: #"{"type":"user","uuid":"\#(UUID().uuidString)","timestamp":"\#(stamp())","message":{"role":"user","content":"\#(text)"}}"# + "\n")
    }

    mutating func answer(_ text: String) throws {
        try append(raw: #"{"type":"assistant","uuid":"\#(UUID().uuidString)","timestamp":"\#(stamp())","message":{"id":"\#(UUID().uuidString)","role":"assistant","model":"claude-opus-5","stop_reason":"end_turn","content":[{"type":"text","text":"\#(text)"}]}}"# + "\n")
    }

    mutating func goal(_ condition: String, met: Bool) throws {
        try append(raw: #"{"type":"attachment","timestamp":"\#(stamp())","attachment":{"type":"goal_status","condition":"\#(condition)","met":\#(met)}}"# + "\n")
    }

    func index() -> TranscriptIndex {
        TranscriptIndex(root: root)
    }

    var size: Int { TranscriptIndex.statSize(path) ?? 0 }

    var folded: TranscriptFold {
        var fold = TranscriptFold(sessionID: id)
        _ = fold.consume(path: path, from: 0, upTo: size)
        return fold
    }
}

@Suite struct GoalReadTests {
    @Test func theNewestRecordIsFoundWithoutFoldingAndAgreesWithTheFold() async throws {
        var transcript = try Transcript()
        let index = transcript.index()
        try transcript.prompt("hello")
        try transcript.answer("a goal_status is only a word here")
        #expect(await index.goal(atPath: transcript.path) == nil)
        try transcript.goal("ship it", met: false)
        try transcript.answer(String(repeating: "x", count: 9 << 20))
        #expect(await index.goal(atPath: transcript.path)?.condition == "ship it")
        #expect(await index.goal(atPath: transcript.path) == transcript.folded.goal)
        try transcript.goal("ship it", met: true)
        #expect(await index.goal(atPath: transcript.path)?.met == true)
        #expect(await index.goal(atPath: transcript.path) == transcript.folded.goal)
    }

    @Test func aLineStillBeingWrittenIsReadOnceItEnds() throws {
        var transcript = try Transcript()
        try transcript.prompt("hello")
        let whole = #"{"type":"attachment","attachment":{"type":"goal_status","condition":"later","met":false}}"#
        try transcript.append(raw: String(whole.prefix(60)))
        var read = GoalRead()
        read.advance(atPath: transcript.path)
        #expect(read.goal == nil)
        try transcript.append(raw: String(whole.dropFirst(60)) + "\n")
        read.advance(atPath: transcript.path)
        #expect(read.goal?.condition == "later")
        #expect(read.offset == transcript.size)
    }

    @Test func aFileReplacedByAShorterOneIsReadFromItsBeginning() throws {
        var transcript = try Transcript()
        try transcript.goal("a rather long condition that fills the line", met: false)
        var read = GoalRead()
        read.advance(atPath: transcript.path)
        #expect(read.goal != nil)
        try Data(#"{"type":"mode"}"#.utf8 + [0x0A]).write(to: URL(fileURLWithPath: transcript.path))
        read.advance(atPath: transcript.path)
        #expect(read.goal == nil)
    }

    @Test func anEndThatWasTakenBackIsForgottenThoughMoreStandsThereNow() throws {
        var transcript = try Transcript()
        try transcript.prompt("hello")
        let kept = transcript.size
        try transcript.goal("ship it", met: false)
        var read = GoalRead()
        read.advance(atPath: transcript.path)
        #expect(read.goal != nil)
        try transcript.takeBack(to: kept)
        try transcript.answer(String(repeating: "x", count: 4_000))
        read.advance(atPath: transcript.path)
        #expect(read.goal == nil && read.offset == transcript.size)
    }
}

@Suite struct TranscriptGrowthTests {
    /// The fold of an old chat is let go; reading it again to report one new line must not report
    /// the whole conversation as new.
    @Test func aLineAddedToAnOldChatReportsOnlyItself() async throws {
        var transcript = try Transcript()
        for turn in 0..<20 {
            try transcript.prompt("prompt \(turn)")
            try transcript.answer("answer \(turn)")
        }
        let index = transcript.index()
        let known = transcript.size
        try transcript.prompt("one more")
        let first = try #require(await index.advanceReportingChanges(atPath: transcript.path, since: known))
        #expect(first.messages.count == 41)
        #expect(first.changed == [try #require(first.messages.last?.id)])
    }

    /// A client opening the chat folds the new line before the observer's sweep gets to it.
    @Test func anotherReaderDoesNotHideAChangeFromTheObserver() async throws {
        var transcript = try Transcript()
        try transcript.prompt("one")
        let index = transcript.index()
        _ = await index.advanceReportingChanges(atPath: transcript.path)
        let known = transcript.size
        try transcript.answer("two")
        _ = await index.foldedMessages(atPath: transcript.path)
        let advance = try #require(await index.advanceReportingChanges(atPath: transcript.path, since: known))
        #expect(advance.changed == [try #require(advance.messages.last?.id)])
    }

    /// An answer that broke off is taken back, and the one written where it stood is longer by the time
    /// anybody looks.
    @Test func anEndWrittenAgainIsReadAgain() async throws {
        var transcript = try Transcript()
        try transcript.prompt("one")
        let asked = transcript.size
        try transcript.answer("two, and it bre")
        let index = transcript.index()
        _ = await index.advanceReportingChanges(atPath: transcript.path)
        let known = transcript.size
        try transcript.takeBack(to: asked)
        try transcript.answer("two, and this time all of it")
        let again = try #require(await index.advanceReportingChanges(atPath: transcript.path, since: known))
        #expect(again.messages.map(\.id) == transcript.folded.snapshot.map(\.id))
        #expect(again.isRewritten && again.changed == Set(again.messages.map(\.id)))
        let caughtUp = transcript.size
        try transcript.prompt("three")
        let next = try #require(await index.advanceReportingChanges(atPath: transcript.path, since: caughtUp))
        #expect(!next.isRewritten)
        #expect(next.changed == [try #require(next.messages.last?.id)])
    }

    @Test func aTranscriptNeverSeenReportsAllOfItself() async throws {
        var transcript = try Transcript()
        try transcript.prompt("one")
        try transcript.answer("two")
        let advance = try #require(await transcript.index().advanceReportingChanges(atPath: transcript.path))
        #expect(advance.changed.count == 2)
    }

    @Test func bookkeepingIsNotTakenForANewerConversation() async throws {
        var transcript = try Transcript()
        try transcript.prompt("one")
        try transcript.answer("two")
        let said = try #require(TranscriptParser.lastContentDate(atPath: transcript.path))
        try transcript.append(raw: #"{"type":"last-prompt","lastPrompt":"one"}"# + "\n")
        let index = transcript.index()
        #expect(await index.lastSaid(transcript.id, after: said) == nil)
        #expect(await index.lastSaid(transcript.id, after: said.addingTimeInterval(-1)) == said)
    }

    @Test func theEndOfALongTranscriptWearsTheIdsOfTheWhole() throws {
        var transcript = try Transcript()
        for turn in 0..<30 {
            try transcript.prompt("prompt \(turn)")
            try transcript.answer(String(repeating: "z", count: 100_000))
        }
        let end = try #require(
            TranscriptIndex.recentMessages(atPath: transcript.path, size: transcript.size, sessionID: transcript.id))
        let whole = transcript.folded.snapshot
        #expect(end.first?.role == .user)
        #expect(end.count >= 10 && end.count < whole.count)
        #expect(end == Array(whole.suffix(end.count)))
    }

    @Test func theEndOfATranscriptIsReadWithoutFoldingUnlessItIsShort() async throws {
        var transcript = try Transcript()
        try transcript.prompt("one")
        try transcript.answer("two")
        #expect(await transcript.index().end(of: transcript.id)?.count == 2)

        for turn in 0..<30 {
            try transcript.prompt("prompt \(turn)")
            try transcript.answer(String(repeating: "z", count: 100_000))
        }
        let index = transcript.index()
        let end = try #require(await index.end(of: transcript.id))
        #expect(end.count >= 10 && end.count < 62)
        #expect(end.last?.id == transcript.folded.snapshot.last?.id)

        try transcript.prompt("one enormous turn")
        for _ in 0..<9 { try transcript.answer(String(repeating: "y", count: 1 << 20)) }
        #expect(await index.end(of: transcript.id) == nil)
    }
}

/// Two reads of one transcript meet often: a fold let go and made again, a chat that goes from this
/// computer's folder to its server. What was written once has to read the same in both.
@Suite struct SameReadTests {
    @Test func aCallReadAgainIsTheSameCall() throws {
        var transcript = try Transcript()
        defer { try? FileManager.default.removeItem(at: transcript.root) }
        try transcript.prompt("edit it")
        try transcript.append(raw: #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-23T10:00:00Z","message":{"id":"m1","role":"assistant","model":"claude-opus-5","content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"replace_all":false,"old_string":"x","file_path":"a.swift","new_string":"y","description":"d","command":"c"}}]}}"# + "\n")

        let first = transcript.folded.snapshot
        for _ in 0..<12 { #expect(transcript.folded.snapshot == first) }
        guard case .tool(let call) = first.last?.parts.last else {
            Issue.record("the call is not in the turn")
            return
        }
        #expect(
            call.input
                == #"{"command":"c","description":"d","file_path":"a.swift","new_string":"y","old_string":"x","replace_all":false}"#
        )
    }
}

/// A transcript's fold is kept while something reads it and let go once nothing has for a while.
@Suite struct IdleFoldTests {
    @Test func aFoldNothingReadsIsLetGoAndFoldedAgainOnTheNextRead() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("idle-fold-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("-tmp-project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let file = project.appendingPathComponent("\(id).jsonl")
        let line = #"{"type":"user","uuid":"u1","sessionId":"\#(id)","timestamp":"2026-11-04T10:00:00Z","message":{"role":"user","content":"hello there"}}"#
        try Data((line + "\n").utf8).write(to: file)
        let index = TranscriptIndex(root: root)

        let first = await index.foldedMessages(atPath: file.path)
        #expect(await !index.dropIdleFolds(idle: .seconds(600)))
        #expect(await index.dropIdleFolds(idle: .zero))
        #expect(await !index.dropIdleFolds(idle: .zero))
        #expect(await index.foldedMessages(atPath: file.path) == first)
        #expect(!first.isEmpty)
    }
}
