import Foundation

extension Compaction {
    /// The last compaction the CLI recorded in a transcript, read off the tail of the file.
    ///
    /// Only the transcript carries a compaction's numbers and its summary — the `-p` event stream
    /// says nothing but "compacting" and "done" — so a turn that compacted has to come back here
    /// for them. Reads a bounded tail: transcripts run to hundreds of megabytes, and the record we
    /// want was written seconds ago.
    public static func lastRecorded(atPath path: String) -> Compaction? {
        guard let size = TranscriptIndex.statSize(path) else { return nil }
        var compaction: Compaction?
        TranscriptLines.read(
            path: path, from: max(0, size - (8 << 20)), upTo: size, includingTail: true
        ) { lines in
            TranscriptLines.forEach(in: lines) { line in
                guard
                    ByteSearch.contains(line, "compact_boundary")
                        || ByteSearch.contains(line, "isCompactSummary"),
                    let object = TranscriptLines.object(line)
                else { return true }
                if let boundary = Compaction(boundary: object) {
                    compaction = boundary
                } else if object["isCompactSummary"] as? Bool == true, compaction != nil,
                    let message = object["message"] as? [String: Any]
                {
                    let text = TranscriptParser.flatten(message["content"])
                    if !text.isEmpty { compaction?.summary = text }
                }
                return true
            }
            return true
        }
        return compaction
    }

    /// The record the CLI writes where it compacted: the numbers, without the summary that follows.
    init?(boundary line: [String: Any]) {
        guard line["subtype"] as? String == "compact_boundary",
            let metadata = line["compactMetadata"] as? [String: Any]
        else { return nil }
        let preserved = (metadata["preservedMessages"] as? [String: Any])?["uuids"] as? [Any]
        self.init(
            trigger: metadata["trigger"] as? String,
            tokensBefore: WrittenNumber.count(metadata["preTokens"]),
            tokensAfter: WrittenNumber.count(metadata["postTokens"]),
            durationMs: WrittenNumber.milliseconds(metadata["durationMs"]),
            preservedMessages: preserved?.count,
            summary: nil)
    }
}

/// Incrementally folds transcript bytes into bridge messages, reporting which message ids each
/// chunk changed so a live watcher can emit precise upserts. Consecutive assistant API messages
/// (interleaved with tool results) merge into one turn, mirroring the bridge's own runner; the
/// open turn is part of ``snapshot`` so an in-flight response is visible mid-turn.
public struct TranscriptFold: Sendable {
    private var messages: [Message] = []
    private var turn: Message?
    private var toolLocation: [String: (messageIndex: Int?, partIndex: Int)] = [:]
    private var toolStarted: [String: Date] = [:]
    private var cwd: String?
    private var pending: [UInt8] = []
    /// The compaction boundary still waiting for the summary record that always follows it.
    private var openCompactionIndex: Int?
    /// API message ids already charged, so a call whose usage the CLI repeats on every line it
    /// writes is counted once. Held for the whole fold rather than per turn: the same id never
    /// spans two turns, and a set that outlives them cannot be reset in the wrong place.
    private var chargedMessages: Set<String> = []
    /// Which call launched which piece of background work, read off the launch banner the tool
    /// answered with. A report that names the call needs none of this; one sweeping up orphaned
    /// tasks from a dead process names only their ids, and this is how those still find their call.
    private var taskLaunches: [String: String] = [:]
    /// When the person last pressed return. A turn begins there rather than at its own first line,
    /// because the queue and the model's first thought are part of what the wait was.
    private var lastPromptAt: Date?
    private let includeSidechain: Bool
    private let findsMadeFiles: Bool
    /// The session whose transcript this is, carried into image URLs so the
    /// bytes can be recovered from the transcript when the file is gone.
    private let sessionID: String?
    /// Latest `/goal` record seen. Folded here rather than scanned separately because these bytes
    /// are already being read and parsed — goal tracking costs nothing on top of it.
    public private(set) var goal: GoalStatus?

    public init(
        includeSidechain: Bool = false, sessionID: String? = nil, findsMadeFiles: Bool = true
    ) {
        self.includeSidechain = includeSidechain
        self.sessionID = sessionID
        self.findsMadeFiles = findsMadeFiles
    }

    public var snapshot: [Message] {
        var all = messages
        if let turn { all.append(turn) }
        return all.filter { !$0.parts.isEmpty }
    }

    public mutating func reset() {
        self = TranscriptFold(
            includeSidechain: includeSidechain, sessionID: sessionID, findsMadeFiles: findsMadeFiles)
    }

    /// Folds the file at `path` from byte `offset` up to `end`, a few megabytes at a time so that a
    /// transcript of hundreds never lies in memory whole, and says what changed and how many bytes
    /// it read.
    /// - Parameter skippingCutLine: whether `offset` may lie inside a line, whose rest says nothing.
    public mutating func consume(
        path: String, from offset: Int, upTo end: Int, skippingCutLine: Bool = false
    ) -> (changed: Set<String>, read: Int) {
        var changed = Set<String>()
        var skips = skippingCutLine
        let reached = TranscriptLines.read(path: path, from: offset, upTo: end) { lines in
            var lines = lines
            if skips, let cut = ByteSearch.next(0x0A, in: lines) {
                lines = UnsafeRawBufferPointer(rebasing: lines[(cut + 1)...])
                skips = false
            }
            consume(lines, changed: &changed)
            return true
        }
        return (changed, reached - offset)
    }

    /// Folds bytes that may begin and end anywhere: the rest of a line is kept until it arrives.
    public mutating func consume(_ data: Data) -> Set<String> {
        var changed = Set<String>()
        data.withUnsafeBytes { bytes in consume(bytes, changed: &changed) }
        return changed
    }

    private mutating func consume(_ bytes: UnsafeRawBufferPointer, changed: inout Set<String>) {
        var start = 0
        while let newline = ByteSearch.next(0x0A, in: bytes, from: start) {
            let rest = UnsafeRawBufferPointer(rebasing: bytes[start..<newline])
            if pending.isEmpty {
                ingest(rest, changed: &changed)
            } else {
                let whole = pending + rest
                pending = []
                whole.withUnsafeBytes { ingest($0, changed: &changed) }
            }
            start = newline + 1
        }
        if start < bytes.count {
            pending.append(contentsOf: UnsafeRawBufferPointer(rebasing: bytes[start...]))
        }
    }

    private mutating func ingest(_ line: UnsafeRawBufferPointer, changed: inout Set<String>) {
        guard line.count > 1, !TranscriptLines.isRecord(line), let object = TranscriptLines.object(line)
        else { return }
        ingest(object, changed: &changed)
    }

    private mutating func ingest(_ line: [String: Any], changed: inout Set<String>) {
        if line["type"] as? String == "system" {
            ingestCompactBoundary(line, changed: &changed)
            return
        }
        if line["isCompactSummary"] as? Bool == true {
            ingestCompactSummary(line, changed: &changed)
            return
        }
        if line["type"] as? String == "attachment" {
            if let report = queuedReport(in: line) {
                let stamp = (line["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp) ?? Date()
                ingestTaskNotification(report, at: stamp, changed: &changed)
                return
            }
            if let words = saidMidTurn(in: line) {
                ingestPrompt(words, line: line, changed: &changed)
                return
            }
            guard let attachment = line["attachment"] as? [String: Any],
                let status = GoalStatus(
                    attachment: attachment,
                    timestamp: (line["timestamp"] as? String).flatMap(
                        TranscriptParser.parseTimestamp))
            else { return }
            goal = status
            return
        }
        guard line["isMeta"] as? Bool != true,
            includeSidechain || line["isSidechain"] as? Bool != true,
            let type = line["type"] as? String,
            let message = line["message"] as? [String: Any]
        else { return }
        let uuid = line["uuid"] as? String ?? UUID().uuidString
        let stamp =
            (line["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp) ?? Date()
        if let folder = line["cwd"] as? String, !folder.isEmpty { cwd = folder }

        openCompactionIndex = nil
        switch type {
        case "user":
            if let content = message["content"] as? String {
                let notice = notice(in: content)
                ingestTaskNotification(content, at: stamp, changed: &changed)
                guard let text = TranscriptParser.typedText(content)
                        ?? TranscriptParser.commandText(content)
                else { return }
                flushTurn()
                lastPromptAt = stamp
                place(
                    Message(
                        id: uuid, role: .user, parts: Self.userParts(text), createdAt: stamp,
                        notice: notice))
                changed.insert(uuid)
            } else if let blocks = message["content"] as? [[String: Any]] {
                var texts: [String] = []
                var notice: Notice?
                for block in blocks {
                    switch block["type"] as? String {
                    case "tool_result":
                        guard let toolID = block["tool_use_id"] as? String else { continue }
                        resolveTool(
                            toolID, output: TranscriptParser.flatten(block["content"]),
                            isError: block["is_error"] as? Bool == true, at: stamp,
                            changed: &changed)
                        attachImage(
                            toolID,
                            mime: ImageResult.mime(block: block, result: line["toolUseResult"]),
                            at: stamp, changed: &changed)
                    case "text":
                        guard let raw = block["text"] as? String else { continue }
                        let said = self.notice(in: raw)
                        ingestTaskNotification(raw, at: stamp, changed: &changed)
                        if let text = TranscriptParser.typedText(raw) {
                            texts.append(text)
                            notice = texts.count == 1 ? said : nil
                        }
                    default:
                        break
                    }
                }
                if !texts.isEmpty {
                    flushTurn()
                    lastPromptAt = stamp
                    place(
                        Message(
                            id: uuid, role: .user,
                            parts: Self.userParts(texts.joined(separator: "\n\n")),
                            createdAt: stamp, notice: notice))
                    changed.insert(uuid)
                }
            }
        case "assistant":
            guard let blocks = message["content"] as? [[String: Any]] else { return }
            if turn == nil {
                turn = Message(id: uuid, role: .assistant, parts: [], createdAt: stamp)
            }
            charge(message, at: stamp, changed: &changed)
            if turn?.effort == nil, let effort = line["effort"] as? String, !effort.isEmpty {
                turn?.effort = effort
            }
            for block in blocks {
                switch block["type"] as? String {
                case "thinking":
                    if let thinking = block["thinking"] as? String, !thinking.isEmpty {
                        turn?.parts.append(.reasoning(thinking))
                        markTurnChanged(&changed)
                    }
                case "text":
                    if let text = block["text"] as? String, !text.isEmpty {
                        turn?.parts.append(.text(text))
                        markTurnChanged(&changed)
                    }
                case "tool_use":
                    guard let toolID = block["id"] as? String else { continue }
                    let call = ToolCall(
                        id: toolID, name: block["name"] as? String ?? "tool",
                        input: Self.input(block["input"]), status: .running)
                    turn?.parts.append(.tool(call))
                    toolLocation[toolID] = (nil, (turn?.parts.count ?? 1) - 1)
                    toolStarted[toolID] = stamp
                    markTurnChanged(&changed)
                default:
                    break
                }
            }
        default:
            return
        }
    }

    /// Turns the CLI's `compact_boundary` record into a message of its own. Everything above it is
    /// still readable but no longer in the model's context, so it has to be a visible seam in the
    /// conversation rather than a silent gap between two unrelated-looking turns.
    private mutating func ingestCompactBoundary(_ line: [String: Any], changed: inout Set<String>) {
        guard let compaction = Compaction(boundary: line) else { return }
        let uuid = line["uuid"] as? String ?? UUID().uuidString
        let stamp =
            (line["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp) ?? Date()
        flushTurn()
        messages.append(
            Message(
                id: uuid, role: .system, parts: [.compaction(compaction)], createdAt: stamp))
        openCompactionIndex = messages.count - 1
        changed.insert(uuid)
    }

    /// Folds the summary the CLI wrote into the boundary that precedes it. It is a machine-facing
    /// artifact tens of thousands of words long — as a user bubble it buries the conversation, so
    /// it belongs behind the compaction row, on demand.
    private mutating func ingestCompactSummary(_ line: [String: Any], changed: inout Set<String>) {
        guard let message = line["message"] as? [String: Any],
            case let text = TranscriptParser.flatten(message["content"]),
            !text.isEmpty
        else { return }
        if let index = openCompactionIndex,
            case .compaction(var compaction) = messages[index].parts.first
        {
            compaction.summary = text
            messages[index].parts = [.compaction(compaction)]
            changed.insert(messages[index].id)
            openCompactionIndex = nil
            return
        }
        let uuid = line["uuid"] as? String ?? UUID().uuidString
        let stamp =
            (line["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp) ?? Date()
        flushTurn()
        messages.append(
            Message(
                id: uuid, role: .system,
                parts: [.compaction(Compaction(summary: text))], createdAt: stamp))
        changed.insert(uuid)
    }

    /// Splits the attachment markers the bridge appends to a prompt back out of
    /// the text they were glued onto. The transcript is the only record a
    /// reloaded (or CLI-started) session has, so parsing them here is what makes
    /// an image the user sent still render as an image tomorrow — and keeps the
    /// machine-facing "use the Read tool" line out of the chat bubble.
    public static func userParts(_ raw: String) -> [Part] {
        let whole = ReplyStyle.strip(raw)
        let (text, clips) = AttachedClip.split(whole)
        guard !clips.isEmpty || text.contains(Self.attachmentMarker) else { return [.text(text)] }
        var prose: [String] = []
        var files: [FileRef] = []
        for line in text.components(separatedBy: "\n") {
            guard let path = Self.attachmentPath(in: line) else {
                prose.append(line)
                continue
            }
            files.append(Self.sentFile(path))
        }
        files += clips.map(Self.sentFile)
        guard !files.isEmpty else { return [.text(text)] }
        let remainder = prose.joined(separator: "\n").trimmingCharacters(
            in: .whitespacesAndNewlines)
        return files.map { Part.file($0) } + (remainder.isEmpty ? [] : [.text(remainder)])
    }

    private static func sentFile(_ path: String) -> FileRef {
        FileRef(
            path: path, mime: Self.mime(forPath: path),
            filename: SentFile.name(of: path), url: Self.attachmentURL(forPath: path))
    }

    private static let attachmentMarker = "(use the Read tool to view it): "

    private static func attachmentPath(in line: String) -> String? {
        guard line.hasPrefix("Attached "), let range = line.range(of: Self.attachmentMarker)
        else { return nil }
        let path = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        return path.hasPrefix("/") ? path : nil
    }

    /// Only files the bridge itself stored are fetchable; anything else the CLI
    /// was pointed at stays a path with no bytes behind it.
    private static func attachmentURL(forPath path: String) -> String? {
        let parts = path.components(separatedBy: "/")
        guard let root = parts.firstIndex(of: "attachments"), parts.count == root + 3 else {
            return nil
        }
        return "/attachments/\(parts[root + 1])/\(parts[root + 2])"
    }

    private static func mime(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        default: return MadeMedia.mime(of: path) ?? "application/octet-stream"
        }
    }

    /// Docks a picture at the tool call that read it, so an image the agent
    /// looked at is an image the person reading along sees too. The bytes stay
    /// on the host and the part carries a bridge URL: a transcript keeps a
    /// base64 copy of every image ever read, and streaming those to a phone
    /// costs megabytes per scrollback.
    private mutating func attachImage(
        _ toolID: String, mime: String?, at stamp: Date, changed: inout Set<String>
    ) {
        guard let mime, let location = toolLocation[toolID],
            let file = imageRef(at: location, mime: mime, toolID: toolID)
        else { return }
        if findsMadeFiles { MadeMedia.keeper?.keep(file.path, by: toolID, at: stamp) }
        let insertAt = location.partIndex + 1
        if let index = location.messageIndex {
            guard !isAttached(file, to: messages[index], at: insertAt) else { return }
            messages[index].parts.insert(.file(file), at: insertAt)
            changed.insert(messages[index].id)
            shiftToolLocations(inMessage: index, from: insertAt)
        } else if var open = turn {
            guard !isAttached(file, to: open, at: insertAt) else { return }
            open.parts.insert(.file(file), at: insertAt)
            turn = open
            markTurnChanged(&changed)
            shiftToolLocations(inMessage: nil, from: insertAt)
        }
    }

    private func imageRef(
        at location: (messageIndex: Int?, partIndex: Int), mime: String, toolID: String
    ) -> FileRef? {
        guard let parts = location.messageIndex.map({ messages[$0].parts }) ?? turn?.parts,
            parts.indices.contains(location.partIndex),
            case .tool(let call) = parts[location.partIndex],
            let path = ImageResult.path(toolInput: call.input)
        else { return nil }
        return FileRef(
            path: path, mime: mime, filename: (path as NSString).lastPathComponent,
            url: ImageResult.url(path: path, toolID: toolID, session: sessionID))
    }

    private func isAttached(_ file: FileRef, to message: Message, at index: Int) -> Bool {
        guard message.parts.indices.contains(index), case .file(let existing) = message.parts[index]
        else { return false }
        return existing.path == file.path
    }

    private mutating func shiftToolLocations(inMessage messageIndex: Int?, from index: Int) {
        for (id, location) in toolLocation
        where location.messageIndex == messageIndex && location.partIndex >= index {
            toolLocation[id] = (location.messageIndex, location.partIndex + 1)
        }
    }

    private mutating func markTurnChanged(_ changed: inout Set<String>) {
        if let id = turn?.id { changed.insert(id) }
    }

    /// What a call was given, its keys in one order: a dictionary's own is another in every process,
    /// and the same call then read as a changed one wherever two reads of it met.
    private static func input(_ given: Any?) -> String {
        guard let object = given as? [String: Any],
            let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// What the open turn's API calls consumed, priced, with each call charged exactly once — and,
    /// beside the sum, what the latest call alone was handed, which is the window's fill. The
    /// footprint is taken from every line rather than the first, because the CLI's later lines for
    /// one call carry the fuller output count.
    ///
    /// The CLI writes a line per content block and repeats that call's `usage` on every one of
    /// them, so a turn counted line by line reads nearly twice what it cost. The API message id is
    /// what identifies a call; a line without one is charged, because a call seen once is closer
    /// to the truth than a call dropped.
    private mutating func charge(_ message: [String: Any], at stamp: Date, changed: inout Set<String>) {
        guard var open = turn else { return }
        open.seconds = max(0, stamp.timeIntervalSince(lastPromptAt ?? open.createdAt))
        let model = message["model"] as? String
        if open.model == nil, let model { open.model = model }
        defer { turn = open }
        guard let usage = message["usage"] as? [String: Any] else { return }
        let counts = TokenCounts(usage: usage)
        open.context = counts
        changed.insert(open.id)
        guard (message["id"] as? String).map({ chargedMessages.insert($0).inserted }) ?? true
        else { return }
        open.usage = (open.usage ?? TokenCounts()) + counts
        open.costUSD = (open.costUSD ?? 0) + Rate.forModel(model ?? "").cost(of: counts)
        changed.insert(open.id)
    }

    /// Seats a prompt where its own stamp says it was typed. The CLI writes the record of a
    /// `/compact` after the compaction it caused, stamped when it was typed — so read in file
    /// order the seam comes first and the prompt that asked for it second, which is not the order
    /// anyone saw, nor the order the bridge streamed it in. A prompt stamped before the seam it
    /// follows goes above it.
    private mutating func place(_ prompt: Message) {
        var at = messages.count
        while at > 0, isSeam(messages[at - 1]), prompt.createdAt < messages[at - 1].createdAt {
            at -= 1
        }
        messages.insert(prompt, at: at)
        guard at < messages.count - 1 else { return }
        for (toolID, location) in toolLocation {
            guard let index = location.messageIndex, index >= at else { continue }
            toolLocation[toolID] = (index + 1, location.partIndex)
        }
    }

    private func isSeam(_ message: Message) -> Bool {
        guard message.parts.count == 1, case .compaction = message.parts[0] else { return false }
        return true
    }

    private mutating func flushTurn() {
        guard var done = turn else { return }
        for index in done.parts.indices {
            guard case .tool(var call) = done.parts[index], call.status == .running else { continue }
            call.status = .stopped
            done.parts[index] = .tool(call)
            if let location = toolLocation[call.id], location.messageIndex == nil {
                toolLocation[call.id] = (nil, location.partIndex)
            }
        }
        messages.append(done)
        for (toolID, location) in toolLocation where location.messageIndex == nil {
            toolLocation[toolID] = (messages.count - 1, location.partIndex)
        }
        turn = nil
    }

    private mutating func resolveTool(
        _ toolID: String, output: String, isError: Bool, at stamp: Date,
        changed: inout Set<String>
    ) {
        guard let location = toolLocation[toolID] else { return }
        let output = TranscriptParser.clipped(output, to: Self.outputRead)
        let launched = rememberLaunchedTask(in: output, of: toolID) ? toolStarted[toolID] : nil
        let started = toolStarted[toolID] ?? stamp
        let folder = cwd
        let looks = findsMadeFiles
        let update: (inout Message) -> Void = { message in
            guard case .tool(var call) = message.parts[location.partIndex] else { return }
            call.output = TranscriptParser.clipped(output, to: TranscriptParser.toolOutputLimit)
            call.status = isError ? .error : .completed
            call.launchedAt = launched
            call.made =
                looks
                ? MadeMedia.files(
                    tool: call.name, input: call.input, output: output, cwd: folder, toolID: toolID,
                    from: started, to: stamp) : nil
            message.parts[location.partIndex] = .tool(call)
        }
        if let index = location.messageIndex {
            update(&messages[index])
            changed.insert(messages[index].id)
        } else if turn != nil {
            update(&turn!)
            markTurnChanged(&changed)
        }
    }

    /// A tool that hands its work to the background answers with a banner naming the task it just
    /// started. Reading that one line here is what lets a report arriving minutes later — possibly
    /// in another process, naming no call at all — find the call it belongs to.
    /// Says whether the output was such a banner.
    private mutating func rememberLaunchedTask(in output: String, of toolID: String) -> Bool {
        let banner = TranscriptParser.clipped(output, to: Self.launchBannerLimit)
        guard TranscriptParser.says("Task ID:", banner), let range = banner.range(of: "Task ID:")
        else { return false }
        let id = banner[range.upperBound...].prefix { $0 != "\n" }
            .trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return false }
        taskLaunches[id] = toolID
        return true
    }

    /// How far into a tool's output a launch banner is looked for. Every tool result in every
    /// transcript is offered to this, and a banner announces itself in its first line or two — so
    /// the bound is what keeps a megabyte of `Read` output from being scanned for a phrase that
    /// only ever appears at the top of something else.
    private static let launchBannerLimit = 2_048
    /// How much of what a tool answered is looked at: as much as the longest reader of it wants.
    private static let outputRead = max(TranscriptParser.toolOutputLimit, MadeMedia.outputLimit)

    /// What a line is when it is the harness reporting work back rather than somebody typing: the
    /// kind of work, how it ended and what it was called. Asked before the report is seated on
    /// its call, and of the call itself when the report names one: a command is whatever `Bash`
    /// set running and everything else an agent, and a report naming no call this fold has seen
    /// is read from its own sentence.
    private func notice(in content: String) -> Notice? {
        guard let notification = TranscriptParser.taskNotification(content) else { return nil }
        let summary = notification.summary?.split(separator: "\n").first.map(String.init) ?? ""
        let launcher =
            notification.toolUseID.flatMap(call(for:))
            ?? notification.taskIDs.lazy.compactMap { self.taskLaunches[$0] }
                .compactMap(self.call(for:)).first
        let work: Notice.Work
        if let launcher {
            work = launcher.name == "Bash" ? .command : .agent
        } else {
            work = summary.lowercased().contains("command") ? .command : .agent
        }
        let title = Self.quoted(in: summary) ?? Self.described(by: launcher) ?? summary
        guard !title.isEmpty else { return nil }
        return Notice(work: work, outcome: notification.status, title: title)
    }

    private func call(for toolID: String) -> ToolCall? {
        guard let location = toolLocation[toolID] else { return nil }
        let parts = location.messageIndex.map { messages[$0].parts } ?? turn?.parts ?? []
        guard parts.indices.contains(location.partIndex),
            case .tool(let call) = parts[location.partIndex]
        else { return nil }
        return call
    }

    /// The name the harness put in quotes in its sentence, which is the work's own description.
    private static func quoted(in sentence: String) -> String? {
        guard let open = sentence.firstIndex(of: "\""), let close = sentence.lastIndex(of: "\""),
            open < close
        else { return nil }
        let name = sentence[sentence.index(after: open)..<close]
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The description a launching call was given, when the sentence names nothing.
    private static func described(by call: ToolCall?) -> String? {
        guard let call, let data = call.input.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let said = object["description"] as? String
        else { return nil }
        let name = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// The report in a line the harness queued for a turn that was still running. Work that ends
    /// between turns is reported in a line of its own; work that ends during one is handed to the
    /// agent as an attachment, and nothing else in the transcript says that it ended.
    private func queuedReport(in line: [String: Any]) -> String? {
        guard includeSidechain || line["isSidechain"] as? Bool != true,
            let attachment = line["attachment"] as? [String: Any],
            attachment["type"] as? String == "queued_command"
        else { return nil }
        let said =
            attachment["prompt"] as? String
            ?? (attachment["prompt"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return said.flatMap { TranscriptParser.isTaskNotification($0) ? $0 : nil }
    }

    /// What a person typed while a turn was running. The CLI hands it to the agent inside that turn
    /// as an attachment and never writes it as a prompt, so read any other way the conversation
    /// shows an answer to words nobody can see. Words another session sent are not the person's.
    private func saidMidTurn(in line: [String: Any]) -> String? {
        guard includeSidechain || line["isSidechain"] as? Bool != true,
            let attachment = line["attachment"] as? [String: Any],
            attachment["type"] as? String == "queued_command",
            attachment["commandMode"] as? String ?? "prompt" == "prompt",
            attachment["isMeta"] as? Bool != true,
            (attachment["origin"] as? [String: Any])?["kind"] as? String ?? "human" == "human"
        else { return nil }
        let words = attachment["prompt"] as? String ?? TranscriptParser.flatten(attachment["prompt"])
        return TranscriptParser.typedText(words)
    }

    private mutating func ingestPrompt(
        _ words: String, line: [String: Any], changed: inout Set<String>
    ) {
        let uuid = line["uuid"] as? String ?? UUID().uuidString
        let stamp =
            (line["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp) ?? Date()
        flushTurn()
        lastPromptAt = stamp
        place(Message(id: uuid, role: .user, parts: Self.userParts(words), createdAt: stamp))
        changed.insert(uuid)
    }

    /// The harness's report that background work ended, seated back on the call that started it.
    ///
    /// The line itself still becomes the one sentence a reader wants — this runs beside that, not
    /// instead of it. What it adds is the part prose cannot carry: which call ended, and with what.
    private mutating func ingestTaskNotification(
        _ content: String, at stamp: Date, changed: inout Set<String>
    ) {
        guard TranscriptParser.isTaskNotification(content),
            let notification = TranscriptParser.taskNotification(content)
        else { return }
        if let toolID = notification.toolUseID, toolLocation[toolID] != nil {
            resolveBackground(
                toolID, outcome: notification.outcome(taskID: nil, at: stamp), changed: &changed)
            return
        }
        for taskID in notification.taskIDs {
            guard let toolID = taskLaunches[taskID] else { continue }
            resolveBackground(
                toolID, outcome: notification.outcome(taskID: taskID, at: stamp), changed: &changed)
        }
    }

    private mutating func resolveBackground(
        _ toolID: String, outcome: BackgroundOutcome, changed: inout Set<String>
    ) {
        guard let location = toolLocation[toolID] else { return }
        let started = findsMadeFiles ? toolStarted[toolID] : nil
        let folder = cwd
        let update: (inout Message) -> Void = { message in
            guard case .tool(var call) = message.parts[location.partIndex] else { return }
            call.background = outcome
            if let started, let ended = outcome.reportedAt {
                call.made = MadeMedia.files(
                    tool: call.name, input: call.input, output: outcome.result ?? call.output,
                    cwd: folder, toolID: toolID, from: started, to: ended) ?? call.made
            }
            message.parts[location.partIndex] = .tool(call)
        }
        if let index = location.messageIndex {
            update(&messages[index])
            changed.insert(messages[index].id)
        } else if turn != nil {
            update(&turn!)
            markTurnChanged(&changed)
        }
    }
}
