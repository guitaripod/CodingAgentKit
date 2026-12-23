import Foundation
import Testing

@testable import TranscriptKit

/// The reader looks at bytes instead of decoding lines, so each shortcut is held to what the long way
/// round answers, over inputs nobody chose.
@Suite struct TranscriptLinesTests {
    @Test func aWordIsFoundWhereTheNaiveSearchFindsIt() {
        var dice = Dice(seed: 1)
        for _ in 0..<4_000 {
            let alphabet = Array("ab_\"<: ".utf8)
            let hay = (0..<dice.below(60)).map { _ in alphabet[dice.below(alphabet.count)] }
            let needle = (0...dice.below(4)).map { _ in alphabet[dice.below(alphabet.count)] }
            let naive = hay.count < needle.count
                ? nil : (0...(hay.count - needle.count)).first { Array(hay[$0..<($0 + needle.count)]) == needle }
            let found = hay.withUnsafeBytes { hay in
                needle.withUnsafeBytes { ByteSearch.offset(of: $0, in: hay) }
            }
            #expect(found == naive)
            let end = dice.below(hay.count + 1)
            let last = hay.withUnsafeBytes { ByteSearch.last(0x5F, in: $0, before: end) }
            #expect(last == hay[..<end].lastIndex(of: 0x5F))
        }
    }

    /// A file is read forward in stretches and back from its end, whatever the lengths of its lines,
    /// where they fall against the reader's own steps and whether the last one is finished.
    @Test func everyLineIsHandedOverOnceInBothDirections() async throws {
        var dice = Dice(seed: 2)
        for round in 0..<16 {
            await Task.yield()
            let lines = (0..<(1 + dice.below(40))).map { index in
                Data("\(index) ".utf8) + Data(repeating: 0x61, count: dice.below([20, 3_000, 90_000][dice.below(3)]))
            }
            var bytes = Data(lines.joined(separator: [0x0A]))
            if round % 2 == 0 { bytes.append(0x0A) }
            let file = try scratch(bytes)
            defer { try? FileManager.default.removeItem(at: file) }

            var forward: [Data] = []
            let reached = TranscriptLines.read(
                path: file.path, from: 0, upTo: bytes.count, stretch: 1 + dice.below(5_000),
                includingTail: true
            ) { stretch in
                TranscriptLines.forEach(in: stretch) { forward.append(Data($0)); return true }
                return true
            }
            #expect(forward == lines)
            #expect(reached == (round % 2 == 0 ? bytes.count : bytes.count - lines.last!.count))

            var back: [Data] = []
            var depths: [Int] = []
            TranscriptLines.readBack(path: file.path, reach: .max) { line, depth in
                back.append(Data(line))
                depths.append(depth)
                return true
            }
            #expect(back == lines.reversed())
            #expect(depths == depths.sorted())
            #expect(depths.last == bytes.count)
        }
    }

    /// A line too long to hold is lost, and nothing after it is: the next look goes on behind it.
    @Test func aLineTooLongToHoldIsSteppedOver() throws {
        let lines = [#"{"n":1}"#, #"{"n":2,"pad":""# + String(repeating: "x", count: 5_000) + #""}"#, #"{"n":3}"#]
        let bytes = Data((lines.joined(separator: "\n") + "\n").utf8)
        let file = try scratch(bytes)
        defer { try? FileManager.default.removeItem(at: file) }
        for end in [bytes.count, 3_000] {
            var numbers: [Int] = []
            func take(from start: Int, to end: Int) -> Int {
                TranscriptLines.read(path: file.path, from: start, upTo: end, stretch: 64, longest: 512) { stretch in
                    TranscriptLines.forEach(in: stretch) { line in
                        if let number = TranscriptLines.object(line)?["n"] as? Int { numbers.append(number) }
                        return true
                    }
                    return true
                }
            }
            let reached = take(from: 0, to: end)
            #expect(reached > end - 1_024)
            if reached < bytes.count { #expect(take(from: reached, to: bytes.count) == bytes.count) }
            #expect(numbers == [1, 3])
        }
    }

    @Test func readingBackStopsAtItsReachAndNeverHandsOverACutLine() throws {
        let lines = (0..<400).map { "{\"line\":\($0),\"pad\":\"\(String(repeating: "x", count: 300))\"}" }
        let file = try scratch(Data((lines.joined(separator: "\n") + "\n").utf8))
        defer { try? FileManager.default.removeItem(at: file) }
        var seen: [String] = []
        TranscriptLines.readBack(path: file.path, reach: 10_000) { line, _ in
            seen.append(String(decoding: line, as: UTF8.self))
            return true
        }
        #expect(seen.count > 20 && seen.count < 34)
        #expect(seen == Array(lines.suffix(seen.count).reversed()))
    }

    /// The arithmetic agrees with the format it replaces to the last bit, because a date goes over the
    /// wire and is compared for being the same moment.
    @Test func aPlainStampIsTheMomentTheFormatReads() {
        var dice = Dice(seed: 3)
        for _ in 0..<4_000 {
            let stamp = String(
                format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ", 1970 + dice.below(130), dice.below(14),
                dice.below(33), dice.below(25), dice.below(61), dice.below(61), dice.below(1_000))
            var copy = stamp
            guard let quick = copy.withUTF8(TranscriptParser.plainTimestamp) else { continue }
            #expect(quick == (try? Date(stamp, strategy: TranscriptParser.fractionalTimestamp)), "\(stamp)")
        }
        for odd in ["2026-12-23T04:59:12Z", "2026-12-23 04:59:12.345Z", "2026-02-30T04:59:12.345Z", "2026-12-23T04:5a:12.345Z", ""] {
            var copy = odd
            #expect(copy.withUTF8(TranscriptParser.plainTimestamp) == nil)
        }
        #expect(TranscriptParser.parseTimestamp("2026-12-23T04:59:12Z") != nil)
        #expect(TranscriptParser.parseTimestamp("2024-02-29T00:00:00.000Z")?.timeIntervalSince1970 == 1_709_164_800)
    }

    @Test func aPictureIsLeftOutAndEverythingAroundItStays() throws {
        let picture = String(repeating: "iVBORw0KGgo/+AbZ", count: 40_000)
        let words = String(repeating: "not a picture ", count: 1_000)
        let line = """
            {"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":[{"type":"image","source":{"type":"base64","media_type":"image/webp","data":"\(picture)"}},{"type":"text","text":"\(words)"}]}]},"toolUseResult":{"type":"image","file":{"base64":"\(picture)","type":"image/webp","originalSize":7}},"data":"\(words)","timestamp":"2026-12-23T04:59:12.345Z"}
            """
        let object = try #require(Array(line.utf8).withUnsafeBytes { TranscriptLines.object($0) })
        let file = (object["toolUseResult"] as? [String: Any])?["file"] as? [String: Any]
        #expect(file?["base64"] as? String == "")
        #expect(file?["originalSize"] as? Int == 7)
        #expect(object["data"] as? String == words)
        #expect(object["timestamp"] as? String == "2026-12-23T04:59:12.345Z")
        let block = ((object["message"] as? [String: Any])?["content"] as? [[String: Any]])?.first
        #expect(ImageResult.mime(block: try #require(block), result: nil) == "image/webp")
        #expect(TranscriptParser.flatten(block?["content"]) == words)
        Array(line.utf8).withUnsafeBytes { #expect(TranscriptLines.pictures(in: $0).count == 2) }
    }

    /// Only a line that names its kind before anything else is stepped over, and never one a
    /// conversation is written in.
    @Test func aRecordIsToldFromConversationByHowItOpens() {
        func isRecord(_ line: String) -> Bool { Array(line.utf8).withUnsafeBytes(TranscriptLines.isRecord) }
        #expect(isRecord(#"{"type":"last-prompt","lastPrompt":"hello"}"#))
        #expect(isRecord(#"{"type":"api-request-blob","body":{"type":"user"}}"#))
        #expect(!isRecord(#"{"type":"user","message":{"content":"hello"}}"#))
        #expect(!isRecord(#"{"type":"assistant","message":{}}"#))
        #expect(!isRecord(#"{"type":"system","subtype":"compact_boundary"}"#))
        #expect(!isRecord(#"{"type":"attachment","attachment":{}}"#))
        #expect(!isRecord(#"{"parentUuid":null,"type":"last-prompt"}"#))
        #expect(!isRecord(""))
    }

    /// The quick look that spares a call the search for files it made may only ever say no when the
    /// search itself would come back empty.
    @Test func aCallIsOnlySparedTheSearchForMediaWhenItNamesNone() {
        var dice = Dice(seed: 4)
        let pieces = ["/tmp/a", ".png", ".PNG", ".mp4", ".tar", ".", "..", " ", "\n", "'", "x", "9", "_", ".pn", ".jpeg", "?", "é", "/", ".swift", "="]
        var named = 0
        for _ in 0..<4_000 {
            let text = (0..<(1 + dice.below(6))).map { _ in pieces[dice.below(pieces.count)] }.joined()
            guard !MadeMedia.paths(input: text, output: nil, cwd: "/work").isEmpty else { continue }
            named += 1
            #expect(MadeMedia.mayNameMedia(text), "\(text)")
        }
        #expect(named > 200)
        #expect(!MadeMedia.mayNameMedia("swift build 2>&1 | tail -3 && echo 1.2.3 done..."))
    }

    /// The Mac's own screenshots are megabytes, and a chat begun by pasting one has its first words
    /// after all of it.
    @Test func aChatThatOpensWithAHugePictureIsListedByItsWords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("-work")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let picture = String(repeating: "iVBORw0KGgo/+AbZ", count: 200_000)
        try """
            {"type":"user","uuid":"p","cwd":"/work","timestamp":"2026-12-23T04:59:12.345Z","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\(picture)"}},{"type":"text","text":"why is this button cut off"}]}}
            {"type":"assistant","uuid":"a","timestamp":"2026-12-23T04:59:13.345Z","message":{"id":"m","role":"assistant","model":"claude-opus-5-6","stop_reason":"end_turn","content":[{"type":"text","text":"It has no room."}]}}

            """.write(to: project.appendingPathComponent("\(id).jsonl"), atomically: true, encoding: .utf8)
        let rows = await TranscriptIndex(root: root).rows()
        #expect(rows.map(\.title) == ["why is this button cut off"])
        #expect(rows.first?.directory == "/work")
        #expect(rows.first?.lastWords == "It has no room.")
        #expect(rows.first?.model == "claude-opus-5-6")
    }

    private func scratch(_ bytes: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lines-\(UUID().uuidString)")
        try bytes.write(to: file)
        return file
    }

    /// The same throws every run, so a failure can be had again.
    private struct Dice {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
        mutating func below(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return bound > 0 ? Int(state % UInt64(bound)) : 0
        }
    }
}
