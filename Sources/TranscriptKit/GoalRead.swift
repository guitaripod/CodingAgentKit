import Foundation

/// The newest `/goal` record of one transcript, and how far into the file it has been looked for.
///
/// The goal is the only thing a stored conversation is asked of its transcript on every read, and
/// it used to be answered by folding the whole file into messages: a transcript runs to hundreds
/// of megabytes, so opening a chat nobody had read for ten minutes waited over a second for a
/// record nearly every chat does not have. Here the bytes are searched for the record's own name
/// and only a line holding it is parsed, and a later read looks no further back than the last one.
struct GoalRead: Sendable, Equatable {
    /// Every byte before this, always the start of a line, has been searched.
    private(set) var offset = 0
    private(set) var goal: GoalStatus?

    /// Searches what the file at `path` has gained since the last look. One that does not go on from
    /// there is another file under the same name, and is read from its beginning.
    mutating func advance(atPath path: String) {
        guard let size = TranscriptIndex.statSize(path) else { return }
        if !TranscriptLines.continues(path: path, from: offset, size: size) { self = GoalRead() }
        offset = TranscriptLines.read(path: path, from: offset, upTo: size) { lines in
            TranscriptLines.forEach(in: lines, holding: "goal_status") { line in
                if let found = Self.record(in: line) { goal = found }
            }
            return true
        }
    }

    /// The goal a line records, read exactly as the fold reads it; nil when the line only quotes
    /// the record's name.
    private static func record(in line: UnsafeRawBufferPointer) -> GoalStatus? {
        guard let object = TranscriptLines.object(line), object["type"] as? String == "attachment",
            let attachment = object["attachment"] as? [String: Any]
        else { return nil }
        return GoalStatus(
            attachment: attachment,
            timestamp: (object["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp))
    }
}
