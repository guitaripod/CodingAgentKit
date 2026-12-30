import Foundation

/// Parses Claude Code CLI transcript files (`.jsonl`, one JSON object per line).
public enum TranscriptParser {
    private static let summaryScanLimit = 512 * 1024
    /// How far a scan of the opening goes to finish a line that began inside it. A chat can open
    /// with a picture of a whole desk, and its first words then stand after megabytes of base64.
    static let openingLimit = 32 << 20
    /// How far back from the end a question about a transcript's last lines is asked. The last few
    /// answer nearly every one; a tail that is one enormous tool result needs the rest.
    private static let endingReach = 4 << 20
    public static let toolOutputLimit = 10_000

    /// Cheap prefix scan: enough to produce a list row without reading the whole file.
    static func entry(atPath path: String, id: String, updatedAt: Date) -> TranscriptIndex.Entry? {
        guard let size = TranscriptIndex.statSize(path) else { return nil }
        var opening = Opening()
        var walked = 0
        TranscriptLines.read(
            path: path, from: 0, upTo: min(size, openingLimit), stretch: 64 << 10,
            includingTail: true
        ) { stretch in
            var goesOn = true
            TranscriptLines.forEach(in: stretch) { line in
                let start = walked + TranscriptLines.offset(of: line, in: stretch)
                goesOn = start < summaryScanLimit && opening.wantsMore(after: line)
                return goesOn
            }
            walked += stretch.count
            return goesOn
        }
        guard let heading = opening.title ?? opening.commandTitle else { return nil }
        return TranscriptIndex.Entry(
            id: id, title: heading, directory: opening.directory, model: opening.model,
            createdAt: opening.createdAt ?? updatedAt, updatedAt: updatedAt, path: path,
            isErrand: opening.isErrand)
    }

    /// What the first lines of a transcript say of the conversation: where it was held, when it
    /// began, what answered and what it was first asked.
    private struct Opening {
        var directory: String?
        var model: String?
        var createdAt: Date?
        var title: String?
        var commandTitle: String?
        private var isStartedByAChat = false
        private var isHeadless = false

        /// Whether another chat ran this one to get an answer for itself: its shell started the
        /// CLI, and the prompt came from a program. Somebody typing into a CLI a chat started is
        /// a conversation of their own.
        var isErrand: Bool { isStartedByAChat && isHeadless }

        /// Takes what a line adds and says whether anything is still unknown. Only a line that names
        /// something unknown is decoded: the opening is mostly instructions and tool lists.
        mutating func wantsMore(after line: UnsafeRawBufferPointer) -> Bool {
            guard mayAdd(line), let object = TranscriptLines.object(line) else { return true }
            if directory == nil, let cwd = object["cwd"] as? String { directory = cwd }
            if createdAt == nil, let stamp = object["timestamp"] as? String {
                createdAt = parseTimestamp(stamp)
            }
            let message = object["message"] as? [String: Any]
            if object["type"] as? String == "derived-from" { isStartedByAChat = Self.isSubprocess(object) }
            if model == nil, let value = message?["model"] as? String, value != "<synthetic>" {
                model = value
            }
            if title == nil, isRealLine(object), object["type"] as? String == "user",
                let content = promptWords(message?["content"])
            {
                isHeadless = object["promptSource"] as? String == "sdk"
                if let typed = typedText(content) {
                    title = deriveTitle(typed)
                } else if commandTitle == nil, let command = commandText(content) {
                    commandTitle = deriveTitle(command)
                }
            }
            return title == nil || directory == nil || model == nil || createdAt == nil
        }

        private func mayAdd(_ line: UnsafeRawBufferPointer) -> Bool {
            directory == nil && ByteSearch.contains(line, "\"cwd\"")
                || createdAt == nil && ByteSearch.contains(line, "\"timestamp\"")
                || model == nil && ByteSearch.contains(line, "\"model\"")
                || title == nil && ByteSearch.contains(line, "\"user\"")
                || ByteSearch.contains(line, "\"derived-from\"")
        }

        /// The record Claude Code writes when the shell of another session started this one.
        private static func isSubprocess(_ record: [String: Any]) -> Bool {
            let sources = record["sessions"] as? [[String: Any]] ?? []
            return sources.contains { $0["via"] as? String == "subprocess" }
        }
    }

    /// The words of a prompt, whether the CLI wrote it as plain text or, with a picture beside it,
    /// as blocks. Nil for a tool coming back, which is nobody's prompt.
    private static func promptWords(_ content: Any?) -> String? {
        if let typed = content as? String { return typed }
        guard isPrompt(content) else { return nil }
        let words = flatten(content)
        return words.isEmpty ? nil : words
    }

    /// What the last lines of a transcript say of the conversation, for its row in a list.
    struct Ending {
        var contentDate: Date?
        var settings = TranscriptSettings()
        var turnClosed = false
        /// What the answer that closed the last turn began with; nil while a turn is open.
        var lastWords: String?
        var name: ChatName?
        /// Whether the name a person gave was taken away again, which an older look may still hold.
        var clearsName = false
        /// The question the turn has stopped at.
        var asks: OpenQuestion?
    }

    /// Everything a row asks of a transcript's end, in one walk back from it: when it last moved,
    /// what answered last and how hard it thought, whether the turn is over and what it ended on,
    /// and the name on record. Each line is decoded at most once, and not at all when what it could
    /// say is known already.
    /// - Parameter looksFurther: whether to look a megabyte back for a name when the last lines hold
    ///   none, which is worth its read once for a transcript nobody has looked at yet and never again.
    static func ending(atPath path: String, looksFurther: Bool = true) -> Ending {
        var date: Date?
        var settings: TranscriptSettings?
        var closed: Bool?
        var words: String?
        var name = GivenName(looksFurther: looksFurther)
        var asking = Asking()
        TranscriptLines.readBack(path: path, reach: endingReach) { line, depth in
            let naming = name.wantsMore(after: line, depth: depth)
            let looksForQuestion = closed != true && !asking.isSettled
            guard
                date == nil || settings == nil || closed != false && words == nil || looksForQuestion
            else { return naming }
            let mayTell =
                date == nil || closed == nil || looksForQuestion
                || ByteSearch.contains(line, "\"assistant\"")
                || closed == true && words == nil && !ByteSearch.contains(line, "\"tool_use_id\"")
            guard mayTell, !TranscriptLines.isRecord(line),
                let object = TranscriptLines.object(line)
            else { return true }
            date = date ?? contentDate(of: object)
            settings = settings ?? answerSettings(of: object)
            closed = closed ?? turnVerdict(of: object)
            words = words ?? closingWords(of: object)
            if closed != true { asking.take(object) }
            return true
        }
        return Ending(
            contentDate: date, settings: settings ?? TranscriptSettings(), turnClosed: closed ?? false,
            lastWords: closed == true ? words.flatMap { $0.isEmpty ? nil : $0 } : nil, name: name.found,
            clearsName: name.isCleared, asks: closed == true ? nil : asking.found)
    }

    /// The question a turn has stopped at, looked for walking back from its end.
    ///
    /// The model is not called again until a question is answered, so only its newest answer can
    /// hold an open one. The CLI files every part of an answer on a line of its own under one
    /// message id, and a call made beside the question may have come back before it.
    private struct Asking {
        private var messageID: String?
        private var heard: Set<String> = []
        private(set) var found: OpenQuestion?
        private(set) var isSettled = false

        mutating func take(_ line: [String: Any]) {
            guard !isSettled, line["isSidechain"] as? Bool != true,
                let message = line["message"] as? [String: Any]
            else { return }
            switch line["type"] as? String {
            case "assistant" where message["model"] as? String != "<synthetic>":
                take(answer: message)
            case "user" where line["isMeta"] as? Bool != true:
                take(prompt: message["content"])
            default:
                return
            }
        }

        private mutating func take(answer message: [String: Any]) {
            let id = message["id"] as? String ?? ""
            guard messageID == nil || messageID == id else {
                isSettled = true
                return
            }
            messageID = id
            let blocks = message["content"] as? [[String: Any]] ?? []
            guard let call = blocks.last(where: Self.asksPerson), let callID = call["id"] as? String
            else { return }
            isSettled = true
            guard !heard.contains(callID) else { return }
            found = Self.question(of: call).map { OpenQuestion(id: callID, text: $0) }
        }

        private mutating func take(prompt content: Any?) {
            guard !isPrompt(content) else {
                isSettled = true
                return
            }
            for block in content as? [[String: Any]] ?? [] {
                if let id = block["tool_use_id"] as? String { heard.insert(id) }
            }
        }

        private static func asksPerson(_ block: [String: Any]) -> Bool {
            block["type"] as? String == "tool_use"
                && (block["name"] as? String)?.caseInsensitiveCompare("AskUserQuestion") == .orderedSame
        }

        private static func question(of call: [String: Any]) -> String? {
            let asked = (call["input"] as? [String: Any])?["questions"] as? [[String: Any]]
            guard let text = asked?.lazy.compactMap({ $0["question"] as? String }).first else { return nil }
            let line = LastWords.digest(text) ?? firstLine(text)
            return line.isEmpty ? nil : line
        }
    }

    /// What the conversation is called: the name a person gave it with `/rename`, else the one
    /// Claude Code wrote for it, which its own resume list shows. The CLI files both again near the
    /// end of the transcript each time a process leaves the session, so the tail holds the newest.
    /// Nil for a conversation nobody has named, which goes by its first prompt.
    private struct GivenName {
        private var windows: [Int]
        private var typed: String?
        private var written: String?
        private static let longestRecord = 4 << 10
        private static let furthest = 1 << 20

        init(looksFurther: Bool) {
            windows = looksFurther ? [64 << 10, Self.furthest] : [64 << 10]
        }

        var isCleared: Bool { typed?.isEmpty == true }

        var found: ChatName? {
            if let typed, !typed.isEmpty { return ChatName(text: typed, giver: .person) }
            if let written, !written.isEmpty { return ChatName(text: written, giver: .claude) }
            return nil
        }

        /// Takes a line that begins `depth` bytes from the end and says whether an older one could
        /// still name the conversation.
        mutating func wantsMore(after line: UnsafeRawBufferPointer, depth: Int) -> Bool {
            while let window = windows.first, depth > window {
                windows = found == nil ? Array(windows.dropFirst()) : []
            }
            guard !windows.isEmpty else { return false }
            guard line.count < Self.longestRecord else { return true }
            typed = typed ?? Self.name(in: line, record: "custom-title", field: "customTitle")
            written = written ?? Self.name(in: line, record: "ai-title", field: "aiTitle")
            if typed?.isEmpty == false { windows = [] }
            if isCleared, windows.last != Self.furthest { windows.append(Self.furthest) }
            return !windows.isEmpty
        }

        /// The name a record gives, empty for one that takes a name away; nil from any other line.
        private static func name(
            in line: UnsafeRawBufferPointer, record: String, field: String
        ) -> String? {
            guard ByteSearch.contains(line, record), let object = TranscriptLines.object(line),
                object["type"] as? String == record
            else { return nil }
            return (object[field] as? String).map {
                String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            }
        }
    }

    /// The newest line of conversation that answers a question, as its answer.
    private static func newest<Answer>(
        atPath path: String, _ answer: ([String: Any]) -> Answer?
    ) -> Answer? {
        TranscriptLines.pooled {
            var found: Answer?
            TranscriptLines.readBack(path: path, reach: endingReach) { line, _ in
                guard !TranscriptLines.isRecord(line), let object = TranscriptLines.object(line)
                else { return true }
                found = answer(object)
                return found == nil
            }
            return found
        }
    }

    /// Timestamp of the last conversation line in a transcript: a prompt, an answer, or a note the
    /// CLI or a hook filed inside a turn. Never the file's date and never the CLI's bookkeeping. An
    /// interactive CLI left open keeps touching the file (trailing `last-prompt` metadata, no
    /// timestamp), so file mtime alone reads attached-but-idle sessions as active forever; and a
    /// process leaving a session files a queue dequeue or an artifact link that is timestamped, so
    /// a reaped process moved its chat up the list.
    static func lastContentDate(atPath path: String) -> Date? {
        newest(atPath: path, contentDate(of:))
    }

    static func contentDate(of line: [String: Any]) -> Date? {
        guard let type = line["type"] as? String, conversationLineTypes.contains(type) else { return nil }
        return (line["timestamp"] as? String).flatMap(parseTimestamp)
    }

    private static let conversationLineTypes: Set<String> = ["user", "assistant", "system", "attachment"]

    /// The model and effort of the transcript's last real answer. Read from the tail because a
    /// conversation can change either mid-way — `/model`, `/effort`, or a client sending its own
    /// — and only the newest line says what is answering now.
    static func lastSettings(atPath path: String) -> TranscriptSettings {
        newest(atPath: path, answerSettings(of:)) ?? TranscriptSettings()
    }

    private static func answerSettings(of line: [String: Any]) -> TranscriptSettings? {
        guard line["type"] as? String == "assistant", line["isSidechain"] as? Bool != true,
            let model = (line["message"] as? [String: Any])?["model"] as? String,
            model != "<synthetic>"
        else { return nil }
        return TranscriptSettings(model: model, effort: line["effort"] as? String)
    }

    /// What the answer that closed the transcript's last turn began with, as a list row can quote
    /// it. The newest text the conversation's own model wrote, looked for no further back than the
    /// prompt that began the turn: a turn that ended without a word has nothing to quote, and the
    /// answer before it is not this turn's.
    static func lastWords(atPath path: String) -> String? {
        newest(atPath: path, closingWords(of:)).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The quote a line holds, an empty string when it is the prompt that began the turn, or nil
    /// when it is neither and an older line may be.
    private static func closingWords(of line: [String: Any]) -> String? {
        guard line["isSidechain"] as? Bool != true, let message = line["message"] as? [String: Any]
        else { return nil }
        switch line["type"] as? String {
        case "assistant":
            guard message["model"] as? String != "<synthetic>",
                let blocks = message["content"] as? [[String: Any]]
            else { return nil }
            return blocks.reversed().lazy.compactMap { block -> String? in
                guard block["type"] as? String == "text" else { return nil }
                return (block["text"] as? String).flatMap { LastWords.digest($0) }
            }.first
        case "user":
            guard line["isMeta"] as? Bool != true, line["isCompactSummary"] as? Bool != true,
                isPrompt(message["content"])
            else { return nil }
            return ""
        default:
            return nil
        }
    }

    /// Whether a user line's content is something a person sent: typed words, or words with a
    /// picture or a file beside them, which the CLI writes as blocks. A tool coming back is blocks
    /// too and is the turn going on, and the CLI's own angle-bracket bookkeeping is nobody's prompt.
    static func isPrompt(_ content: Any?) -> Bool {
        if let typed = content as? String { return !typed.hasPrefix("<") }
        guard let blocks = content as? [[String: Any]], !blocks.isEmpty else { return false }
        return !blocks.contains { $0["type"] as? String == "tool_result" }
    }

    /// First line of the first user prompt in a (sidecar) transcript — the
    /// task description a subagent was spawned with.
    public static func firstUserPromptLine(atPath path: String) -> String? {
        guard let size = TranscriptIndex.statSize(path) else { return nil }
        var found: String?
        TranscriptLines.read(path: path, from: 0, upTo: min(size, 32 << 10)) { opening in
            TranscriptLines.forEach(in: opening) { line in
                found = firstPromptLine(of: line)
                return found == nil
            }
            return found == nil
        }
        return found
    }

    private static func firstPromptLine(of line: UnsafeRawBufferPointer) -> String? {
        guard ByteSearch.contains(line, "\"user\""), let object = TranscriptLines.object(line),
            object["type"] as? String == "user",
            let content = (object["message"] as? [String: Any])?["content"] as? String
        else { return nil }
        let first = content.split(separator: "\n").first.map(String.init) ?? content
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("<") ? nil : String(trimmed.prefix(80))
    }

    /// Whether the transcript's newest conversation line ends the turn.
    ///
    /// This decides which chats a client draws as live, so a wrong answer is either a finished
    /// conversation stuck under "live now" or a working one that looks idle. It used to look for
    /// a `system`/`turn_duration` marker, which the CLI does not write — every transcript ever
    /// read therefore answered "open", and a chat left the live section only by ageing out of a
    /// three-minute staleness window. The transcript does say when a turn ended; it says it in the
    /// API's own vocabulary, on the assistant line itself.
    ///
    /// Read backwards, and only the *conversation* is read: the CLI interleaves bookkeeping of its
    /// own — `last-prompt`, `attachment`, `queue-operation`, `mode`, `ai-title`, `permission-mode`
    /// — that says nothing about whether a turn is open, and a sidechain is a subagent's turn
    /// rather than this one's (sidecar liveness is judged separately, by the files the subagents
    /// write). The first line that actually belongs to this conversation decides, and nothing
    /// after it is consulted.
    public static func isTurnClosed(atPath path: String) -> Bool {
        newest(atPath: path, turnVerdict(of:)) ?? false
    }

    /// The turn's state as one line of conversation tells it, or nil from a line that cannot tell.
    ///
    /// A subagent's lines are its own turn: its `end_turn` does not end the parent's and its
    /// `tool_use` does not keep the parent open. A `turn_duration` is honoured from any CLI that
    /// does write one, the least ambiguous signal there is.
    static func turnVerdict(of line: [String: Any]) -> Bool? {
        guard line["isSidechain"] as? Bool != true else { return nil }
        switch line["type"] as? String {
        case "system":
            return line["subtype"] as? String == "turn_duration" ? true : nil
        case "assistant":
            return (line["message"] as? [String: Any]).flatMap(answerVerdict)
        case "user":
            guard line["isCompactSummary"] as? Bool != true,
                let message = line["message"] as? [String: Any]
            else { return nil }
            return promptVerdict(message["content"], isMeta: line["isMeta"] as? Bool == true)
        default:
            return nil
        }
    }

    /// `tool_use` means the model asked for something and is waiting on it; anything else it stops
    /// for — `end_turn`, `stop_sequence`, `max_tokens`, a refusal — is the model having finished
    /// speaking. A line still being written carries no stop reason at all, and a turn mid-write is a
    /// turn that is open.
    private static func answerVerdict(_ message: [String: Any]) -> Bool? {
        guard message["model"] as? String != "<synthetic>" else { return nil }
        let reason = message["stop_reason"] as? String
        return reason != nil && reason != "tool_use"
    }

    /// Somebody typed something, or a tool came back and the model is about to be called again: a
    /// turn is running. Unless what was "typed" is the CLI's own record of an escape, which ends one.
    ///
    /// `<local-command-stdout>`, `<task-notification>` and the rest of the CLI's angle-bracket
    /// bookkeeping are written as user lines and are not somebody typing. If one of them did start a
    /// turn, the answer is a newer line and decides; as the newest line it proves nothing but that
    /// nothing answered. The summary a compaction writes is the CLI's own line too: a manual
    /// `/compact` ends on it, and calling that a turn starting held every compacted chat live until
    /// something else was written to it.
    private static func promptVerdict(_ content: Any?, isMeta: Bool) -> Bool? {
        guard let text = content as? String else { return false }
        if text.hasPrefix("[Request interrupted") { return true }
        return isMeta || text.hasPrefix("<") ? nil : false
    }

    /// Folds appended sidecar bytes into a progress accumulator. The last TodoWrite wins whole;
    /// every other tool bumps the count and becomes "current" with a one-line description.
    static func accumulateProgress(_ progress: inout SubagentProgress, data: Data) {
        data.withUnsafeBytes { accumulateProgress(&progress, bytes: $0) }
    }

    static func accumulateProgress(_ progress: inout SubagentProgress, bytes: UnsafeRawBufferPointer) {
        TranscriptLines.forEach(in: bytes) { line in
            if progress.startedAt == nil || ByteSearch.contains(line, "\"tool_use\""),
                let object = TranscriptLines.object(line)
            {
                accumulate(&progress, line: object)
            }
            return true
        }
    }

    private static func accumulate(_ progress: inout SubagentProgress, line: [String: Any]) {
        if progress.startedAt == nil,
            let stamp = (line["timestamp"] as? String).flatMap(parseTimestamp)
        {
            progress.startedAt = stamp
        }
        guard line["type"] as? String == "assistant",
            let blocks = (line["message"] as? [String: Any])?["content"] as? [[String: Any]]
        else { return }
        for block in blocks where block["type"] as? String == "tool_use" {
            guard let name = block["name"] as? String else { continue }
            let input = block["input"] as? [String: Any]
            if name == "TodoWrite" {
                guard let todos = input?["todos"] as? [[String: Any]] else { continue }
                progress.todosTotal = todos.count
                progress.todosDone = todos.count { $0["status"] as? String == "completed" }
                progress.currentTodo =
                    todos.first { $0["status"] as? String == "in_progress" }?["content"]
                    as? String
                    ?? todos.first { $0["status"] as? String == "pending" }?["content"]
                    as? String
                continue
            }
            progress.toolCount += 1
            progress.currentTool = describeTool(name: name, input: input)
        }
    }

    private static func describeTool(name: String, input: [String: Any]?) -> String {
        let detail: String? =
            (input?["command"] as? String).map { firstLine($0) }
            ?? (input?["file_path"] as? String).map {
                URL(fileURLWithPath: $0).lastPathComponent
            }
            ?? input?["description"] as? String
            ?? (input?["pattern"] as? String)
            ?? (input?["query"] as? String)
        guard let detail, !detail.isEmpty else { return name }
        return "\(name) \(String(detail.prefix(60)))"
    }

    private static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init) ?? text
    }

    /// What these lines say about calls and background tasks — see ``TranscriptAnswers``. A line
    /// is looked at only when a byte scan finds a result or a task notification in it; everything
    /// else is skipped unread. The ids inside a notification are pulled from its own tags, which
    /// the CLI writes the same way in the prompt it hands the model and in the queue record it
    /// keeps while a turn is busy.
    static func answers(in data: Data) -> TranscriptAnswers {
        data.withUnsafeBytes { answers(in: $0) }
    }

    static func answers(in bytes: UnsafeRawBufferPointer) -> TranscriptAnswers {
        var answers = TranscriptAnswers()
        TranscriptLines.forEach(in: bytes, holding: toolUseIDKey) { line in
            let lean = TranscriptLines.withoutPictures(line, TranscriptLines.pictures(in: line))
            lean.withUnsafeBytes { line in
                guard let stamp = stamp(of: line) else { return }
                let ids = toolUseIDs(in: line)
                if let agentID = backgroundLaunch(line) {
                    answers.launched.formUnion(ids)
                    if !agentID.isEmpty { answers.launched.insert(agentID) }
                } else {
                    answers.hear(ids, at: stamp)
                }
            }
        }
        TranscriptLines.forEach(in: bytes, holding: "<task-id>") { line in
            guard let stamp = stamp(of: line) else { return }
            answers.hear(tagValues("task-id", in: line) + tagValues("tool-use-id", in: line), at: stamp)
        }
        return answers
    }

    /// When a line was written, read out of its bytes. One that holds a second `timestamp`, in the
    /// thing a tool answered, is decoded to learn which is its own.
    private static func stamp(of line: UnsafeRawBufferPointer) -> Date? {
        guard let key = ByteSearch.offset(of: timestampKey, in: line) else { return nil }
        let start = key + timestampKey.utf8.count
        let rest = UnsafeRawBufferPointer(rebasing: line[start...])
        if ByteSearch.contains(rest, timestampKey) {
            return (TranscriptLines.object(line)?["timestamp"] as? String).flatMap(parseTimestamp)
        }
        return ByteSearch.next(0x22, in: rest).flatMap {
            parseTimestamp(String(decoding: rest[..<$0], as: UTF8.self))
        }
    }

    /// A background agent's launch is answered at once with an `async_launched` result, which
    /// says it started rather than that it finished. The agent's own id, empty when the result
    /// does not name it; nil when the line is not a background launch.
    private static func backgroundLaunch(_ line: UnsafeRawBufferPointer) -> String? {
        guard ByteSearch.contains(line, "\"isAsync\"") || ByteSearch.contains(line, "async_launched"),
            let result = TranscriptLines.object(line)?["toolUseResult"] as? [String: Any],
            result["isAsync"] as? Bool == true || result["status"] as? String == "async_launched"
        else { return nil }
        return result["agentId"] as? String ?? ""
    }

    /// The id after each opening tag, up to the first byte an id cannot hold — which is the
    /// closing tag however the line's writer chose to escape its slash.
    private static func tagValues(_ tag: String, in line: UnsafeRawBufferPointer) -> [String] {
        values(after: "<\(tag)>", in: line) { !isIDByte($0) }
    }

    private static func isIDByte(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
            || (0x61...0x7A).contains(byte) || byte == 0x5F || byte == 0x2D
    }

    /// Tool-use ids that already have a result recorded in the transcript. Byte scan, never a
    /// String walk: grapheme-aware searching of a transcript this size takes minutes.
    static func toolUseIDs(in line: UnsafeRawBufferPointer) -> [String] {
        values(after: toolUseIDKey, in: line) { $0 == 0x22 }
    }

    /// What follows each mark in a line, up to the byte that ends it.
    private static func values(
        after mark: String, in line: UnsafeRawBufferPointer, until ends: (UInt8) -> Bool
    ) -> [String] {
        var values: [String] = []
        var rest = line
        while let at = ByteSearch.offset(of: mark, in: rest) {
            let value = rest[(at + mark.utf8.count)...]
            let end = value.firstIndex(where: ends) ?? rest.endIndex
            if end > value.startIndex {
                values.append(String(decoding: rest[value.startIndex..<end], as: UTF8.self))
            }
            rest = UnsafeRawBufferPointer(rebasing: rest[end...])
        }
        return values
    }

    private static let toolUseIDKey = "\"tool_use_id\":\""
    private static let timestampKey = "\"timestamp\":\""

    /// Full parse: folds transcript lines into the bridge's message model.
    public static func messages(at file: URL, includeSidechain: Bool = false) -> [Message] {
        guard let size = TranscriptIndex.statSize(file.path) else { return [] }
        var fold = TranscriptFold(
            includeSidechain: includeSidechain,
            sessionID: TranscriptIndex.sessionID(forTranscriptPath: file.path))
        _ = fold.consume(path: file.path, from: 0, upTo: size)
        return fold.snapshot
    }

    static func isRealLine(_ line: [String: Any]) -> Bool {
        line["isMeta"] as? Bool != true && line["isSidechain"] as? Bool != true
    }

    /// Human-typed prompt text; nil for command wrappers, caveats, and injected
    /// reminders. Background-task notifications condense to a one-line status
    /// instead of their raw XML payload, and a shell line typed behind `!` reads the way it was
    /// typed, without what the shell answered.
    public static func typedText(_ content: String) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("<task-notification") {
            return taskNotificationSummary(trimmed)
        }
        if let typed = tagValue("bash-input", in: trimmed), trimmed.hasPrefix("<bash-input>") {
            return "! " + typed
        }
        for marker in [
            "<command-", "<local-command", "<system-reminder", "<bash-stdout>", "<bash-stderr>",
            "Caveat:",
        ]
        where trimmed.hasPrefix(marker) {
            return nil
        }
        return ReplyStyle.strip(trimmed)
    }

    static func taskNotificationSummary(_ content: String) -> String? {
        var lead = tagValue("summary", in: content)?
            .split(separator: "\n").first.map(String.init)
        if lead == nil, tagValue("status", in: content) != nil || tagValue("usage", in: content) != nil {
            lead = "Background agent finished"
        }
        guard var text = lead else { return nil }
        var stats: [String] = []
        if let ms = WrittenNumber.milliseconds(tagValue("duration_ms", in: content).flatMap(Double.init)) {
            stats.append(compactDuration(ms / 1000))
        }
        if let tools = tagValue("tool_uses", in: content) {
            stats.append("\(tools) tools")
        }
        if let tokens = WrittenNumber.count(tagValue("subagent_tokens", in: content).flatMap { Int($0) }) {
            stats.append(tokens >= 1000 ? "\(tokens / 1000)k tokens" : "\(tokens) tokens")
        }
        if !stats.isEmpty { text += " · " + stats.joined(separator: " · ") }
        return text
    }

    static func compactDuration(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded())
        if seconds < 60 { return "\(max(seconds, 1))s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }

    /// Renders a slash-command invocation (`<command-name>/foo</command-name>…`) as `/foo args`,
    /// or nil for a command that only changes a setting (``settingCommands``): the bridge sends
    /// `/effort` itself when a prompt carries its own level, and the CLI records it as if the
    /// person had typed it, so reading it back would show a message nobody sent.
    static func commandText(_ content: String) -> String? {
        guard let name = tagValue("command-name", in: content), !settingCommands.contains(name)
        else { return nil }
        let args = tagValue("command-args", in: content) ?? ""
        return args.isEmpty ? name : "\(name) \(args)"
    }

    static let settingCommands: Set<String> = ["/effort"]

    /// Whether a line is one of the harness's background-work reports at all, answered without
    /// building anything — this is asked of every user line in every transcript.
    public static func isTaskNotification(_ content: String) -> Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<task-notification")
    }

    /// The report a `<task-notification>` line actually makes, kept whole.
    ///
    /// ``taskNotificationSummary`` renders the same line as the one sentence a reader wants in the
    /// transcript, and in doing so throws away the two ids and the returned value — which are the
    /// only proof that background work ended and the only way to say which call it belonged to.
    /// This reads them out instead of paraphrasing them, so the fold can seat the ending on the
    /// call that started it.
    ///
    /// A report naming several tasks at once is the harness sweeping up orphans from a previous
    /// process; it names no call, so every task it lists is bound by task id alone.
    public static func taskNotification(_ content: String) -> TaskNotification? {
        guard isTaskNotification(content) else { return nil }
        let result = tagValue("result", in: content).map(unwrappedJSONString)
        let taskIDs = tagValues("task-id", in: content).filter { !$0.hasPrefix("__orphan_summary") }
        return TaskNotification(
            taskIDs: taskIDs, toolUseID: tagValue("tool-use-id", in: content),
            status: status(named: tagValue("status", in: content), hasResult: result != nil),
            summary: tagValue("summary", in: content), result: result)
    }

    /// A report with no status word said what happened by whether it returned anything; a word this
    /// bridge does not know means the work ended without claiming success, which is a failure.
    private static func status(named raw: String?, hasResult: Bool) -> BackgroundOutcome.Status {
        guard let raw = raw?.lowercased() else { return hasResult ? .completed : .failed }
        switch raw {
        case "completed", "success", "succeeded", "ok": return .completed
        case "stopped", "cancelled", "canceled", "killed", "timeout": return .stopped
        default: return .failed
        }
    }

    /// The harness writes a returned value as JSON, so work answering in prose arrives wrapped in
    /// quotes with its newlines escaped. A value that is not a JSON string is already its own.
    private static func unwrappedJSONString(_ body: String) -> String {
        guard body.hasPrefix("\""), let data = body.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(String.self, from: data)
        else { return body }
        return decoded
    }

    private static func tagValues(_ tag: String, in content: String) -> [String] {
        var found: [String] = []
        var search = content.startIndex
        while let open = content.range(of: "<\(tag)>", range: search..<content.endIndex),
            let close = content.range(
                of: "</\(tag)>", range: open.upperBound..<content.endIndex)
        {
            let value = content[open.upperBound..<close.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { found.append(value) }
            search = close.upperBound
        }
        return found
    }

    private static func tagValue(_ tag: String, in content: String) -> String? {
        guard let open = content.range(of: "<\(tag)>"),
            let close = content.range(of: "</\(tag)>", range: open.upperBound..<content.endIndex)
        else { return nil }
        let value = content[open.upperBound..<close.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func deriveTitle(_ text: String) -> String {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return String(firstLine.prefix(60))
    }

    public static func flatten(_ content: Any?) -> String {
        if let string = content as? String { return string }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    /// The first `limit` characters of a text, held as the bytes a Swift string is made of: what JSON
    /// decoding hands over on Apple's systems is a bridged string, and walking one of those costs
    /// fifty times as much.
    static func clipped(_ text: String, to limit: Int) -> String {
        var text = text
        text.makeContiguousUTF8()
        return text.utf8.count > limit ? String(text.prefix(limit)) : text
    }

    /// Whether a text says some plain words, by its bytes.
    static func says(_ words: String, _ text: String) -> Bool {
        var text = text
        return text.withUTF8 { ByteSearch.contains(UnsafeRawBufferPointer($0), words) }
    }

    public static let fractionalTimestamp = Date.ISO8601FormatStyle(
        includingFractionalSeconds: true)

    public static func parseTimestamp(_ raw: String) -> Date? {
        var raw = raw
        return raw.withUTF8(plainTimestamp)
            ?? (try? Date(raw, strategy: fractionalTimestamp)) ?? (try? Date(raw, strategy: .iso8601))
    }

    /// The moment a stamp in the CLI's own shape names, `2026-12-23T04:59:12.345Z`, by arithmetic:
    /// every line of every transcript carries one, and reading it with a format costs more than
    /// everything else that is done with the line. Nil for any other shape, which a format reads.
    static func plainTimestamp(_ text: UnsafeBufferPointer<UInt8>) -> Date? {
        guard text.count == 24, text[4] == 0x2D, text[7] == 0x2D, text[10] == 0x54, text[13] == 0x3A,
            text[16] == 0x3A, text[19] == 0x2E, text[23] == 0x5A
        else { return nil }
        var valid = true
        func number(_ range: Range<Int>) -> Int {
            range.reduce(0) { value, index in
                let digit = Int(text[index]) - 0x30
                valid = valid && (0...9).contains(digit)
                return value * 10 + digit
            }
        }
        let (year, month, day) = (number(0..<4), number(5..<7), number(8..<10))
        let (hour, minute, second) = (number(11..<13), number(14..<16), number(17..<19))
        let thousandths = number(20..<23)
        guard valid, year >= 1970, (1...12).contains(month), (1...28).contains(day) || day <= monthDays(month, year),
            day > 0, hour < 24, minute < 60, second < 60
        else { return nil }
        let days = daysSinceReference(year: year, month: month, day: day)
        let seconds = ((days * 24 + hour) * 60 + minute) * 60 + second
        return Date(timeIntervalSinceReferenceDate: Double(seconds) + Double(thousandths) / 1000)
    }

    private static func monthDays(_ month: Int, _ year: Int) -> Int {
        switch month {
        case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days from the first of January 2001, counted in years that begin in March so that a leap day
    /// is the last of its year.
    private static func daysSinceReference(year: Int, month: Int, day: Int) -> Int {
        let shifted = month > 2 ? year : year - 1
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return shifted * 365 + shifted / 4 - shifted / 100 + shifted / 400 + dayOfYear - 730_791
    }
}
