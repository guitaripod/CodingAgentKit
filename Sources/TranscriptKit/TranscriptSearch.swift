import Foundation

/// One place in one conversation where the words were said.
public struct SearchMatch: Codable, Sendable {
    public var role: Role
    /// Which register the words were in: prose, the model's reasoning, a tool's input, or what a
    /// tool answered. A search for a shell command and a search for a sentence are different
    /// searches, and only the client knows which one this was.
    public var kind: String
    /// The words, with enough either side to recognise them by.
    public var text: String
    public var at: Date?

    public init(role: Role, kind: String, text: String, at: Date?) {
        self.role = role
        self.kind = kind
        self.text = text
        self.at = at
    }
}

/// One conversation that has the words in it, with the places it has them.
public struct SearchHit: Codable, Sendable {
    public var sessionID: String
    public var title: String
    public var directory: String?
    public var updatedAt: Date
    public var matches: [SearchMatch]
    /// How many places matched in total, which is usually more than were returned.
    public var total: Int

    public init(
        sessionID: String, title: String, directory: String?, updatedAt: Date, matches: [SearchMatch],
        total: Int
    ) {
        self.sessionID = sessionID
        self.title = title
        self.directory = directory
        self.updatedAt = updatedAt
        self.matches = matches
        self.total = total
    }
}

public struct SearchResponse: Codable, Sendable {
    public var query: String
    public var hits: [SearchHit]
    /// Transcripts actually opened. A search that gave up early has to say so rather than let an
    /// absence read as an answer.
    public var scanned: Int
    public var truncated: Bool
}

/// Search across every conversation this machine has had.
///
/// A chat list can only match titles, which means everything actually said — the answer, the diff,
/// the command that worked — stops being findable the moment it scrolls off. This reads the CLI's
/// own transcripts, which are already on disk and already the truth about what happened.
///
/// It searches a conversation's subagents as part of the conversation, because that is what they
/// are: a subagent is never its own chat, so its words are found under the chat that spawned it
/// rather than as a row nobody can open. On a machine that has been used they are most of the
/// corpus, and leaving them out would make the fleet's one search quietly miss half of it.
///
/// Three things keep it honest at that size. A line is byte-scanned for the rarest term before it is
/// parsed, stepping over the pictures and the CLI's own records that are most of the corpus, so
/// nearly every file is rejected without decoding a single line of JSON; matching a passage allocates
/// nothing, because every term is folded once up front and carries its own skip table; and the whole
/// search is bounded by a deadline it both reports and actually obeys — the work inside a file
/// watches the clock too, so a transcript the size of a book cannot spend the budget after the
/// answer is already known.
public enum TranscriptSearch {
    public static let defaultLimit = 40
    public static let matchesPerSession = 4
    static let snippetRadius = 90
    static let budget: TimeInterval = 3.0
    /// How much of a transcript is read between two looks at the clock. Little enough that a huge
    /// file cannot outlive the budget, enough that the check costs nothing.
    private static let stretch = 4 << 20

    /// One word to look for, in each spelling its case can take. A byte scan folds only the letters of
    /// ASCII, so a word with others in it is looked for as it stands inside a sentence, at the start of
    /// one and in capitals, each with its accents in their letters and written on their own, as a Mac
    /// names a file; every other word is one spelling.
    struct Term: Sendable {
        let spellings: [Spelling]

        init(_ word: String) {
            let cases = [word, word.prefix(1).uppercased() + word.dropFirst(), word.uppercased()]
            let forms = cases.flatMap {
                [$0.precomposedStringWithCanonicalMapping, $0.decomposedStringWithCanonicalMapping]
            }
            spellings = forms.map(Spelling.init).reduce(into: []) { all, next in
                if !all.contains(where: { $0.bytes == next.bytes }) { all.append(next) }
            }
        }
    }

    /// One spelling, folded to lowercase ASCII once and carrying its own Boyer–Moore–Horspool skip
    /// table. Both are computed when the query is parsed rather than per file or per passage: the
    /// parsed pass tests millions of passages, and a table rebuilt each time would cost more than the
    /// search.
    struct Spelling: Sendable {
        let bytes: [UInt8]
        let skip: [Int]

        init(_ raw: String) {
            let bytes = raw.utf8.map(TranscriptSearch.fold)
            var skip = [Int](repeating: bytes.count, count: 256)
            if bytes.count > 1 {
                for index in 0..<(bytes.count - 1) {
                    skip[Int(bytes[index])] = bytes.count - 1 - index
                }
            }
            self.bytes = bytes
            self.skip = skip
        }
    }

    /// The words to look for. Every term must appear somewhere in the same passage — several words
    /// are a narrowing, not a wider net.
    public struct Query: Sendable {
        let terms: [Term]
        /// What to byte-scan a whole file for: the longest run of a word that JSON writes as it was
        /// said. The rarest of them, near enough, and the cheapest way to reject a file that cannot
        /// possibly match. Nil for a search of nothing but quotes and backslashes, which rejects none.
        let rarest: Term?

        public init?(_ raw: String) {
            let words =
                raw.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { !$0.isEmpty }
            guard !words.isEmpty else { return nil }
            terms = words.map(Term.init)
            rarest = words.flatMap { $0.split { $0 == "\"" || $0 == "\\" } }
                .max { $0.utf8.count < $1.utf8.count }
                .map { Term(String($0)) }
        }

        public func matches(_ haystack: String) -> Bool {
            var copy = haystack
            return copy.withUTF8 { buffer in
                terms.allSatisfy {
                    TranscriptSearch.contains($0, in: UnsafeRawBufferPointer(buffer))
                }
            }
        }

        /// Where the passage first says any of the words, in bytes, and how long that word was.
        func earliest(in haystack: String) -> (offset: Int, length: Int)? {
            var copy = haystack
            return copy.withUTF8 { buffer -> (offset: Int, length: Int)? in
                var best: (offset: Int, length: Int)?
                for term in terms {
                    guard
                        let found = TranscriptSearch.first(term, in: UnsafeRawBufferPointer(buffer))
                    else { continue }
                    if best.map({ found.offset < $0.offset }) ?? true { best = found }
                }
                return best
            }
        }
    }

    /// Runs the search, newest transcript first, several at a time.
    ///
    /// The corpus is gigabytes on a machine that has been used, and almost all of it cannot match:
    /// the win is rejecting a whole file without decoding a line of it, and doing that to several
    /// files at once. Concurrency is bounded to half the machine's cores — this is one person pressing
    /// enter, not a service, and it must not starve the turn that is running while they look, nor the
    /// threads an app's own chats stream on.
    public static func run(root: URL, query raw: String, limit: Int) async -> SearchResponse {
        await run(root: root, query: raw, limit: limit, budget: budget)
    }

    static func run(root: URL, query raw: String, limit: Int, budget: TimeInterval) async -> SearchResponse {
        guard let query = Query(raw) else {
            return SearchResponse(query: raw, hits: [], scanned: 0, truncated: false)
        }
        let files = transcripts(under: root)
        let conversations = files.filter { !$0.isSubagent }
        let deadline = Date().addingTimeInterval(budget)
        let lanes = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount / 2))
        var merged: [String: SearchHit] = [:]
        var scanned = 0
        var truncated = false
        var next = 0

        await withTaskGroup(of: Finding?.self) { group in
            func enqueue() -> Bool {
                guard next < files.count else { return false }
                let file = files[next]
                next += 1
                group.addTask(priority: .userInitiated) {
                    guard let size = TranscriptIndex.statSize(file.url.path) else { return nil }
                    return search(file: file, size: size, query: query, deadline: deadline)
                }
                return true
            }
            for _ in 0..<lanes where enqueue() {}
            var considered = 0
            while let finding = await group.next() {
                considered += 1
                if finding != nil { scanned += 1 }
                if finding?.isWhole == false { truncated = true }
                if let hit = finding?.hit { absorb(hit, into: &merged) }
                if merged.count >= limit || Date() >= deadline {
                    // Truncated means transcripts nobody looked at, or not to their end — not tasks
                    // still in flight, which have been looked at by the time they answer.
                    truncated = truncated || considered < files.count
                    group.cancelAll()
                    break
                }
                _ = enqueue()
            }
        }

        var hits = Array(merged.values)
        for index in hits.indices where hits[index].title.isEmpty {
            let own = conversations.first { $0.id == hits[index].sessionID }.map(identity)
            hits[index].title = own?.title ?? "Conversation"
            hits[index].directory = own?.directory ?? hits[index].directory
        }
        hits.sort { $0.updatedAt > $1.updatedAt }
        return SearchResponse(
            query: raw, hits: Array(hits.prefix(limit)), scanned: scanned, truncated: truncated)
    }

    /// One conversation is one row, however many of its transcripts had the words in them, named and
    /// placed by its own whichever of them was read first.
    private static func absorb(_ hit: SearchHit, into merged: inout [String: SearchHit]) {
        guard var existing = merged[hit.sessionID] else {
            merged[hit.sessionID] = hit
            return
        }
        existing.total += hit.total
        existing.updatedAt = max(existing.updatedAt, hit.updatedAt)
        if existing.title.isEmpty, !hit.title.isEmpty {
            existing.title = hit.title
            existing.directory = hit.directory ?? existing.directory
        }
        if existing.matches.count < matchesPerSession {
            existing.matches.append(
                contentsOf: hit.matches.prefix(matchesPerSession - existing.matches.count))
        }
        merged[hit.sessionID] = existing
    }

    /// What one transcript gave, and whether all of it was read.
    private struct Finding: Sendable {
        let hit: SearchHit?
        let isWhole: Bool
    }

    private struct Transcript {
        let url: URL
        /// The conversation this file belongs to: itself, or the one whose subagent it is.
        let id: String
        /// Its place within the conversation, the same in every project folder that holds a copy of it.
        let place: String
        let modifiedAt: Date
        var isSubagent: Bool { !place.isEmpty }
    }

    /// Newest first: a search bounded by a deadline has to spend it where the answer probably is. Of a
    /// transcript two projects hold, the one written last, as the list has it.
    private static func transcripts(under root: URL) -> [Transcript] {
        let manager = FileManager.default
        guard
            let projects = try? manager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        else { return [] }
        var found: [Transcript] = []
        for project in projects {
            guard (try? project.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                let entries = try? manager.contentsOfDirectory(
                    at: project,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                    options: .skipsHiddenFiles)
            else { continue }
            var sessions = Set<String>()
            var nested: [URL] = []
            for entry in entries {
                if entry.pathExtension == "jsonl" {
                    let id = entry.deletingPathExtension().lastPathComponent
                    guard UUID(uuidString: id) != nil else { continue }
                    sessions.insert(id)
                    found.append(
                        Transcript(url: entry, id: id, place: "", modifiedAt: modified(entry)))
                } else if UUID(uuidString: entry.lastPathComponent) != nil,
                    (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                {
                    nested.append(entry)
                }
            }
            // A subagent whose conversation is gone would be a result nobody could open, so it is
            // left out rather than offered as a place to go back to that no longer exists.
            for directory in nested where sessions.contains(directory.lastPathComponent) {
                found.append(
                    contentsOf: subagents(under: directory, of: directory.lastPathComponent))
            }
        }
        var listed = Set<String>()
        return found.sorted { $0.modifiedAt > $1.modifiedAt }
            .filter { listed.insert($0.id + $0.place).inserted }
    }

    /// Every transcript a conversation's subagents wrote, at whatever depth the CLI filed them —
    /// straight under the conversation, or nested again per workflow.
    private static func subagents(under directory: URL, of session: String) -> [Transcript] {
        guard
            let walker = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])
        else { return [] }
        var found: [Transcript] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            let place = url.pathComponents.drop { $0 != session }.dropFirst().joined(separator: "/")
            found.append(Transcript(url: url, id: session, place: "/" + place, modifiedAt: modified(url)))
        }
        return found
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            ?? .distantPast
    }

    /// The file is read a stretch at a time and never mapped: Claude Code takes back the end of a
    /// transcript it is writing, and a mapped page that is gone from its file is a crash.
    private static func search(
        file: Transcript, size: Int, query: Query, deadline: Date
    ) -> Finding {
        var matches: [SearchMatch] = []
        var total = 0
        var read = 0
        TranscriptLines.read(
            path: file.url.path, from: 0, upTo: size, stretch: stretch, includingTail: true
        ) { lines in
            read += lines.count
            TranscriptLines.forEach(in: lines) { line in
                guard !TranscriptLines.isRecord(line), query.rarest.map({ mentions($0, in: line) }) ?? true
                else { return true }
                TranscriptLines.pooled {
                    guard let object = TranscriptLines.object(line) else { return }
                    let stamp = (object["timestamp"] as? String).flatMap(TranscriptParser.parseTimestamp)
                    for passage in passages(in: object) where query.matches(passage.text) {
                        total += 1
                        guard matches.count < matchesPerSession else { continue }
                        matches.append(
                            SearchMatch(
                                role: passage.role, kind: passage.kind,
                                text: snippet(passage.text, around: query), at: stamp))
                    }
                }
                return true
            }
            return !Task.isCancelled && Date() < deadline
        }
        let isWhole = read >= size
        guard !matches.isEmpty else { return Finding(hit: nil, isWhole: isWhole) }
        let (title, directory) = identity(of: file)
        let hit = SearchHit(
            sessionID: file.id, title: title ?? "", directory: directory,
            updatedAt: file.modifiedAt, matches: matches, total: total)
        return Finding(hit: hit, isWhole: isWhole)
    }

    /// What to call the conversation a match was found in, and where it was held: its opening words
    /// and the first folder it names. A subagent's first words are the errand it was sent on, not
    /// the conversation's own opening line, so it never names the row it is folded into. Both stand at
    /// the start of a file or nowhere in it.
    private static func identity(of file: Transcript) -> (title: String?, directory: String?) {
        guard let size = TranscriptIndex.statSize(file.url.path) else { return (nil, nil) }
        var title: String?
        var directory: String?
        var isKnown: Bool { directory != nil && (title != nil || file.isSubagent) }
        TranscriptLines.read(
            path: file.url.path, from: 0, upTo: min(size, TranscriptParser.openingLimit), stretch: 256 << 10,
            includingTail: true
        ) { lines in
            TranscriptLines.forEach(in: lines) { line in
                TranscriptLines.pooled {
                    guard !TranscriptLines.isRecord(line), let object = TranscriptLines.object(line)
                    else { return }
                    if directory == nil { directory = object["cwd"] as? String }
                    if title == nil, !file.isSubagent {
                        title = passages(in: object).first { $0.role == .user && $0.kind == "text" }
                            .map { String($0.text.prefix(80)) }
                    }
                }
                return !isKnown
            }
            return !isKnown
        }
        return (title, directory)
    }

    /// Whether a line says the word outside the pictures in it. The same skip-table scan that
    /// matches a passage: a file holds one line in ten thousand that says the word, and decoding the
    /// other nine thousand nine hundred and ninety-nine into dictionaries is the whole cost of a
    /// search.
    private static func mentions(_ term: Term, in line: UnsafeRawBufferPointer) -> Bool {
        var from = 0
        for picture in TranscriptLines.pictures(in: line) {
            if contains(term, in: UnsafeRawBufferPointer(rebasing: line[from..<picture.lowerBound])) {
                return true
            }
            from = picture.upperBound
        }
        return contains(term, in: UnsafeRawBufferPointer(rebasing: line[from...]))
    }

    private static func contains(_ term: Term, in bytes: UnsafeRawBufferPointer) -> Bool {
        term.spellings.contains { firstOffset(of: $0, in: bytes) != nil }
    }

    /// Where the bytes first say a word, and how long it is in the spelling found there.
    private static func first(
        _ term: Term, in bytes: UnsafeRawBufferPointer
    ) -> (offset: Int, length: Int)? {
        term.spellings.compactMap { spelling in
            firstOffset(of: spelling, in: bytes).map { ($0, spelling.bytes.count) }
        }.min { $0.offset < $1.offset }
    }

    private struct Passage {
        let role: Role
        let kind: String
        let text: String
    }

    /// Everything in one transcript line that a person could be looking for. Tool input and output
    /// are in here on purpose: a command that worked and a diff that was applied are exactly the
    /// things worth finding again, and neither is prose.
    private static func passages(in line: [String: Any]) -> [Passage] {
        guard line["isMeta"] as? Bool != true, let message = line["message"] as? [String: Any]
        else { return [] }
        let role: Role = line["type"] as? String == "assistant" ? .assistant : .user
        if let content = message["content"] as? String {
            guard let text = TranscriptParser.typedText(content) else { return [] }
            return [Passage(role: role, kind: "text", text: text)]
        }
        guard let blocks = message["content"] as? [[String: Any]] else { return [] }
        var found: [Passage] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String, !text.isEmpty {
                    let typed = role == .user ? TranscriptParser.typedText(text) : text
                    if let typed { found.append(Passage(role: role, kind: "text", text: typed)) }
                }
            case "thinking":
                if let text = block["thinking"] as? String, !text.isEmpty {
                    found.append(Passage(role: role, kind: "reasoning", text: text))
                }
            case "tool_use":
                let name = block["name"] as? String ?? "tool"
                if let input = block["input"] as? [String: Any] {
                    // The values, not the JSON. What someone is looking for is the command they
                    // ran or the path they edited, and re-encoding the object buries both under
                    // key names and escape sequences that were never on anybody's screen.
                    let text = input.keys.sorted()
                        .compactMap { TranscriptParser.flatten(input[$0]) }
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                    if !text.isEmpty { found.append(Passage(role: role, kind: name, text: text)) }
                }
            case "tool_result":
                let text = TranscriptParser.flatten(block["content"])
                if !text.isEmpty {
                    found.append(Passage(role: role, kind: "result", text: text))
                }
            default:
                continue
            }
        }
        return found
    }

    /// Enough of the passage to recognise the match by, cut on whole characters and marked with an
    /// ellipsis where it was cut, so a client can render it as one line without measuring anything.
    ///
    /// The window is taken before the whitespace is flattened, never after: a passage can be a file
    /// a tool read, and rewriting megabytes of it to quote two lines is the one place this could
    /// spend real time for nothing.
    public static func snippet(_ text: String, around query: Query) -> String {
        guard let match = query.earliest(in: text) else {
            return flattened(String(text.prefix(snippetRadius * 2)))
        }
        let anchor = character(at: match.offset, in: text)
        let tail = character(at: match.offset + match.length, in: text)
        let start =
            text.index(anchor, offsetBy: -snippetRadius, limitedBy: text.startIndex)
            ?? text.startIndex
        let end =
            text.index(tail, offsetBy: snippetRadius, limitedBy: text.endIndex) ?? text.endIndex
        var out = flattened(String(text[start..<end]))
        if start > text.startIndex { out = "…" + out }
        if end < text.endIndex { out += "…" }
        return out
    }

    /// The character a byte of the text belongs to. A word can end inside one: an accent written on its
    /// own after the letter it stands on is part of that letter.
    private static func character(at offset: Int, in text: String) -> String.Index {
        let utf8 = text.utf8
        guard var byte = utf8.index(utf8.startIndex, offsetBy: offset, limitedBy: utf8.endIndex)
        else { return text.endIndex }
        while byte > text.startIndex, String.Index(byte, within: text) == nil { byte = utf8.index(before: byte) }
        return byte
    }

    private static func flattened(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// Case-insensitive byte search, Boyer–Moore–Horspool over a folded alphabet.
    ///
    /// This is the whole performance story: a machine that has been used has gigabytes of
    /// transcript, and a byte-at-a-time scan cannot read that inside anyone's patience. Horspool
    /// skips the length of the term on almost every step, so most of the corpus is never actually
    /// looked at. ASCII-folded on purpose — rejecting a file only has to be right about whether it
    /// is worth parsing, and the parsed pass decides for real.
    private static func firstOffset(of spelling: Spelling, in bytes: UnsafeRawBufferPointer) -> Int? {
        let length = spelling.bytes.count
        guard length > 0, bytes.count >= length else { return nil }
        return spelling.bytes.withUnsafeBufferPointer { word in
            spelling.skip.withUnsafeBufferPointer { skip in
                var offset = 0
                while offset <= bytes.count - length {
                    var index = length - 1
                    while index >= 0, fold(bytes[offset + index]) == word[index] { index -= 1 }
                    if index < 0 { return offset }
                    offset += skip[Int(fold(bytes[offset + length - 1]))]
                }
                return nil
            }
        }
    }

    @inline(__always)
    private static func fold(_ byte: UInt8) -> UInt8 {
        byte >= 65 && byte <= 90 ? byte + 32 : byte
    }
}
