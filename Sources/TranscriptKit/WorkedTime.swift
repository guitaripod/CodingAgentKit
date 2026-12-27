import Foundation

/// How long an agent has worked in a conversation: its turns added together, each from the prompt that
/// began it to the line that closed it.
///
/// The time between turns is nobody's work and is left out, which is why this is counted from the
/// turns and never read off the conversation's first and last date: a chat picked up the next
/// morning has not been worked in for a night. Neither has one that stood at a question until
/// somebody came back to answer it, nor one whose process was killed and that was asked again later.
///
/// It is a fold over the conversation's lines in the order they were written, so what was counted once
/// is carried on with whatever was written since.
public struct WorkedTime: Codable, Sendable, Equatable {
    /// The turns that are over, in seconds.
    public private(set) var settled: TimeInterval = 0
    /// When the open turn began, moved on by as long as it stood waiting for the person.
    public private(set) var openSince: Date?
    /// The first and the newest line counted.
    public private(set) var beganAt: Date?
    public private(set) var lastAt: Date?
    /// When the CLI handed the agent something by itself with no turn open. An answer that follows
    /// began here.
    private var wokenAt: Date?
    private var waitsForPerson = false

    /// The longest an open turn may be silent and still be at work, which is what a server gives a
    /// turn that outlived it. A longer silence is a computer that slept.
    static let longestSilence: TimeInterval = 12 * 3_600

    public init() {}

    /// One thing said in a conversation, as far as time goes.
    public enum Event: Sendable, Equatable {
        /// Somebody asked for something.
        case prompt
        /// Something was handed to the agent that need not start a turn.
        case notice
        /// The turn went on: an answer that calls a tool, or a tool that came back.
        case step(byAgent: Bool, asksPerson: Bool = false)
        /// The turn is over.
        case end(byAgent: Bool)
        /// A line of the turn, if one is open, that starts and ends nothing.
        case note
    }

    /// Counts one line on. A line dated before the one it follows was written after it all the same, by
    /// a clock that was set back, and takes no time.
    public mutating func take(_ event: Event, at written: Date) {
        let date = max(written, lastAt ?? written)
        beganAt = beganAt ?? date
        defer { lastAt = date }
        passSilence(until: date)
        switch event {
        case .prompt:
            if let lastAt { close(at: lastAt) }
            openSince = date
            settle()
        case .notice:
            if openSince == nil { wokenAt = date }
        case .step(let byAgent, let asksPerson):
            openSince = openSince ?? start(byAgent: byAgent, at: date)
            settle()
            waitsForPerson = asksPerson
        case .end(let byAgent):
            if byAgent { openSince = openSince ?? start(byAgent: true, at: date) }
            close(at: date)
            settle()
        case .note:
            return
        }
    }

    /// The whole of it as a list says it: the seconds that no longer move and, while a turn is open, when
    /// that turn began. What was open in a turn nobody is running any more counts up to its last line.
    public func reading(turnOpen: Bool) -> (seconds: TimeInterval, turnStartedAt: Date?) {
        guard let openSince else { return (settled, nil) }
        if turnOpen, !waitsForPerson { return (settled, openSince) }
        return (settled + max(0, (lastAt ?? openSince).timeIntervalSince(openSince)), nil)
    }

    private mutating func passSilence(until date: Date) {
        guard let openSince, let lastAt else { return }
        let gap = date.timeIntervalSince(lastAt)
        guard gap > 0, waitsForPerson || gap > Self.longestSilence else { return }
        self.openSince = openSince.addingTimeInterval(gap)
    }

    private func start(byAgent: Bool, at date: Date) -> Date {
        guard byAgent, let wokenAt, date.timeIntervalSince(wokenAt) < Self.longestSilence else { return date }
        return min(wokenAt, date)
    }

    private mutating func close(at date: Date) {
        guard let openSince else { return }
        settled += max(0, date.timeIntervalSince(openSince))
        self.openSince = nil
    }

    private mutating func settle() {
        wokenAt = nil
        waitsForPerson = false
    }
}

extension TranscriptParser {
    /// Counts the lines of a transcript on.
    static func accumulateWork(_ work: inout WorkedTime, bytes: UnsafeRawBufferPointer) {
        TranscriptLines.forEach(in: bytes) { line in
            guard !TranscriptLines.isRecord(line), let object = TranscriptLines.object(line),
                object["isSidechain"] as? Bool != true, let date = contentDate(of: object)
            else { return true }
            work.take(workEvent(of: object), at: date)
            return true
        }
    }

    private static func workEvent(of line: [String: Any]) -> WorkedTime.Event {
        let byAgent = line["type"] as? String == "assistant"
        let content = (line["message"] as? [String: Any])?["content"]
        if line["type"] as? String == "user" {
            if flatten(content).hasPrefix("[Request interrupted") { return .end(byAgent: false) }
            if turnVerdict(of: line) == nil { return .notice }
            return isPrompt(content) ? .prompt : .step(byAgent: false)
        }
        switch turnVerdict(of: line) {
        case true?: return .end(byAgent: byAgent)
        case false?: return .step(byAgent: byAgent, asksPerson: byAgent && asksPerson(content))
        case nil: return .note
        }
    }

    private static func asksPerson(_ content: Any?) -> Bool {
        (content as? [[String: Any]] ?? []).contains {
            $0["type"] as? String == "tool_use" && $0["name"] as? String == "AskUserQuestion"
        }
    }
}
