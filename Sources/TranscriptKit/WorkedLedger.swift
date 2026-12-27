import Foundation

/// How long each transcript on the machine was worked in (``WorkedTime``), counted once and then only
/// carried on.
///
/// Counting reads a transcript from its first line, and a machine that is used all day holds many
/// gigabytes of them, so it happens beside the list and never in it: a conversation nobody has
/// counted yet has no figure, and gets one when its turn comes. What was counted is kept in a file,
/// so a start does not begin again; the file holds one short entry for each transcript there is, and
/// one that is gone from the disk is gone from it at the next writing.
public final class WorkedLedger: @unchecked Sendable {
    struct Entry: Codable, Equatable {
        var offset: Int
        var size: Int
        var work: WorkedTime
    }

    private struct Book: Codable {
        var version: Int
        var entries: [String: Entry]
    }

    /// Raised when the counting changes, so what an older one counted is counted again.
    private static let version = 1
    private static let writesEvery: TimeInterval = 30

    private let file: URL?
    private let lock = NSLock()
    private var entries: [String: Entry]
    private var isCounting = false
    private var wanted: [(path: String, size: Int)] = []
    private var isUnwritten = false
    private var writtenAt = Date.distantPast
    private let counter: @Sendable (inout WorkedTime, UnsafeRawBufferPointer) -> Void

    /// - Parameters:
    ///   - file: where the count is kept between runs. Nil keeps it in memory only.
    ///   - counter: reads whole lines on into a count. Claude Code's own transcripts by default.
    public init(
        file: URL?,
        counter: (@Sendable (inout WorkedTime, UnsafeRawBufferPointer) -> Void)? = nil
    ) {
        self.file = file
        self.counter = counter ?? { TranscriptParser.accumulateWork(&$0, bytes: $1) }
        entries = file.flatMap(Self.read) ?? [:]
    }

    /// What has been counted of a transcript, nil before its first counting is over.
    public func work(atPath path: String) -> WorkedTime? {
        lock.withLock { entries[path]?.work }
    }

    /// Asks for these transcripts, given newest first, to be counted up to the sizes they have now. It
    /// answers at once; at most one count runs at a time and what is asked for meanwhile follows it.
    public func count(_ files: [(path: String, size: Int)]) {
        let starts = lock.withLock {
            let owed = files.filter { entries[$0.path]?.size != $0.size }
            guard !owed.isEmpty else { return false }
            wanted = owed
            guard !isCounting else { return false }
            isCounting = true
            return true
        }
        guard starts else { return }
        DispatchQueue.global(qos: .utility).async { self.run() }
    }

    /// The same, over when the count is.
    public func countNow(_ files: [(path: String, size: Int)]) {
        for file in files { carryOn(file.path, to: file.size) }
        write(evenIfRecent: true)
    }

    private func run() {
        while let next = takeNext() {
            for file in next { carryOn(file.path, to: file.size) }
            write(evenIfRecent: false)
        }
    }

    /// The next few files owed. A long first count hands them out a handful at a time, so the
    /// conversation somebody is in is carried on between the old ones.
    private func takeNext() -> [(path: String, size: Int)]? {
        lock.withLock {
            guard !wanted.isEmpty else {
                isCounting = false
                return nil
            }
            let next = Array(wanted.prefix(8))
            wanted.removeFirst(next.count)
            return next
        }
    }

    private func carryOn(_ path: String, to size: Int) {
        var entry = lock.withLock { entries[path] } ?? Entry(offset: 0, size: 0, work: WorkedTime())
        guard entry.size != size else { return }
        if !TranscriptLines.continues(path: path, from: entry.offset, size: size) {
            entry = Entry(offset: 0, size: 0, work: WorkedTime())
        }
        entry.offset = TranscriptLines.read(path: path, from: entry.offset, upTo: size) { lines in
            counter(&entry.work, lines)
            return true
        }
        entry.size = size
        lock.withLock {
            entries[path] = entry
            isUnwritten = true
        }
    }

    private func write(evenIfRecent: Bool) {
        guard let file else { return }
        let due = lock.withLock {
            isUnwritten && (evenIfRecent || Date().timeIntervalSince(writtenAt) > Self.writesEvery)
        }
        guard due else { return }
        let held = lock.withLock { entries }
        let kept = held.filter { TranscriptIndex.statSize($0.key) != nil }
        guard let data = try? JSONEncoder().encode(Book(version: Self.version, entries: kept)) else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        lock.withLock {
            for path in held.keys where kept[path] == nil { entries[path] = nil }
            isUnwritten = false
            writtenAt = Date()
        }
    }

    private static func read(_ file: URL) -> [String: Entry]? {
        guard let data = try? Data(contentsOf: file),
            let book = try? JSONDecoder().decode(Book.self, from: data), book.version == version
        else { return nil }
        return book.entries
    }
}
