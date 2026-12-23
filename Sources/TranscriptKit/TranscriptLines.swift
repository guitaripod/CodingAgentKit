import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Darwin)
    import Darwin
#endif

/// The lines of a transcript as the bytes they are, and what one says once those bytes say it is
/// worth decoding.
///
/// Most of a transcript is not conversation. On a machine that is worked on all day seven tenths
/// of it are the pictures the model was shown, in base64, and a sixth is the CLI's own record of
/// its requests. Decoding either to learn what a chat is called is what makes a first look at such
/// a machine slow, so a record is stepped over and a picture is cut out before a line is decoded.
enum TranscriptLines {
    /// Every line in order, until the caller has what it came for.
    /// - Parameter body: answers whether to keep going.
    static func forEach(
        in bytes: UnsafeRawBufferPointer, dropIncompleteTail: Bool = false,
        _ body: (UnsafeRawBufferPointer) -> Bool
    ) {
        var start = 0
        while start < bytes.count {
            let newline = ByteSearch.next(newline, in: bytes, from: start)
            if newline == nil, dropIncompleteTail { return }
            let end = newline ?? bytes.count
            if end > start, !body(UnsafeRawBufferPointer(rebasing: bytes[start..<end])) { return }
            start = end + 1
        }
    }

    /// How far into the bytes it was handed out of a line begins.
    static func offset(of line: UnsafeRawBufferPointer, in bytes: UnsafeRawBufferPointer) -> Int {
        guard let line = line.baseAddress, let bytes = bytes.baseAddress else { return 0 }
        return bytes.distance(to: line)
    }

    /// Every whole line that holds `word`, found by looking for the word rather than for the lines.
    static func forEach(
        in bytes: UnsafeRawBufferPointer, holding word: String,
        _ body: (UnsafeRawBufferPointer) -> Void
    ) {
        var rest = bytes
        while let hit = ByteSearch.offset(of: word, in: rest) {
            guard let end = ByteSearch.next(newline, in: rest, from: hit) else { return }
            let start = ByteSearch.last(newline, in: rest, before: hit).map { $0 + 1 } ?? 0
            body(UnsafeRawBufferPointer(rebasing: rest[start..<end]))
            rest = UnsafeRawBufferPointer(rebasing: rest[(end + 1)...])
        }
    }

    /// What the file at `path` holds from one offset to another, handed over as stretches of whole
    /// lines a few megabytes long until the caller has enough. Answers where the next look should
    /// begin: past the last stretch handed over, at the start of a line `end` cut or somebody is
    /// still writing.
    /// - Parameters:
    ///   - longest: the longest line held in memory. Past it a line is given up on, and what follows
    ///     of it is handed over as a line that decodes to nothing.
    ///   - includingTail: hands over that last line as well, for what it already says.
    @discardableResult
    static func read(
        path: String, from offset: Int, upTo end: Int, stretch: Int = 4 << 20,
        longest: Int = Self.longest, includingTail: Bool = false,
        _ body: (UnsafeRawBufferPointer) -> Bool
    ) -> Int {
        guard end > offset else { return offset }
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return offset }
        defer { close(file) }
        var capacity = min(stretch, end - offset)
        var buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var held = 0
        var position = offset
        while position < end {
            if held == capacity {
                guard capacity < longest else {
                    held = 0
                    continue
                }
                let wider = UnsafeMutableRawPointer.allocate(byteCount: capacity * 2, alignment: 16)
                wider.copyMemory(from: buffer, byteCount: held)
                buffer.deallocate()
                buffer = wider
                capacity *= 2
            }
            let count = pread(file, buffer + held, min(capacity - held, end - position), off_t(position))
            guard count > 0 else { return position - held }
            let fresh = UnsafeRawBufferPointer(start: buffer + held, count: count)
            position += count
            held += count
            guard let last = ByteSearch.last(newline, in: fresh, before: count) else { continue }
            let whole = held - count + last + 1
            let goesOn = pooled { body(UnsafeRawBufferPointer(start: buffer, count: whole)) }
            held -= whole
            if held > 0 { memmove(buffer, buffer + whole, held) }
            guard goesOn else { return position - held }
        }
        if includingTail, held > 0 {
            _ = pooled { body(UnsafeRawBufferPointer(start: buffer, count: held)) }
        }
        return position - held
    }

    /// Whether what was read of the file at `path` up to `offset`, the start of a line, is still how it
    /// begins, as far as its size and the end of the line before can tell. Claude Code takes back the end
    /// of a transcript it is writing, and what it writes there instead may be longer by the next look.
    static func continues(path: String, from offset: Int, size: Int) -> Bool {
        guard offset > 0 else { return true }
        guard size >= offset else { return false }
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return false }
        defer { close(file) }
        var last: UInt8 = 0
        return pread(file, &last, 1, off_t(offset - 1)) == 1 && last == newline
    }

    /// The lines of the file at `path` newest first, read back from its end only as far as the
    /// caller goes on asking and never past `reach` bytes. Each comes with how far from the end of
    /// the file it begins. Nearly every question a list asks is answered by the last few lines, and
    /// the few that are not should not cost a megabyte to the rest.
    /// - Parameter body: answers whether to keep going.
    static func readBack(
        path: String, reach: Int, _ body: (_ line: UnsafeRawBufferPointer, _ depth: Int) -> Bool
    ) {
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return }
        defer { close(file) }
        let size = Int(lseek(file, 0, SEEK_END))
        let span = min(size, reach)
        guard span > 0 else { return }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: span, alignment: 16)
        defer { buffer.deallocate() }
        var held = 0
        var end = span
        var unsearched = span
        while true {
            let known = UnsafeRawBufferPointer(start: buffer + (span - held), count: unsearched - (span - held))
            if let found = ByteSearch.last(newline, in: known, before: known.count) {
                let start = span - held + found + 1
                if end > start,
                    !body(UnsafeRawBufferPointer(start: buffer + start, count: end - start), span - start)
                {
                    return
                }
                end = start - 1
                unsearched = end
                continue
            }
            unsearched = span - held
            guard held < span else {
                if span == size, end > 0 { _ = body(UnsafeRawBufferPointer(start: buffer, count: end), span) }
                return
            }
            let step = min(span - held, max(firstLook, held * 3))
            var got = 0
            while got < step {
                let count = pread(
                    file, buffer + (span - held - step + got), step - got,
                    off_t(size - held - step + got))
                guard count > 0 else { return }
                got += count
            }
            held += step
        }
    }

    /// What a line says, with every picture in it left out as an empty string: nothing that lists,
    /// folds or searches a conversation reads one, and ``TranscriptImage`` goes back for the bytes.
    static func object(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        guard let base = line.baseAddress, !line.isEmpty else { return nil }
        let pictures = pictures(in: line)
        guard !pictures.isEmpty else { return decoded(base, count: line.count) }
        return withoutPictures(line, pictures).withUnsafeBytes { bytes in
            bytes.baseAddress.flatMap { decoded($0, count: bytes.count) }
        }
    }

    private static func decoded(_ base: UnsafeRawPointer, count: Int) -> [String: Any]? {
        let data = Data(
            bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: count, deallocator: .none)
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Whether a line is one of the CLI's own records rather than conversation. Those say their kind
    /// before anything else, and a line of conversation opens with where it hangs.
    static func isRecord(_ line: UnsafeRawBufferPointer) -> Bool {
        guard line.starts(with: opening) else { return false }
        let kind = UnsafeRawBufferPointer(rebasing: line[opening.count...])
        return !conversationKinds.contains { kind.starts(with: $0) }
    }

    /// Where the pictures of a line lie: the long unbroken run of base64 under a `data` or a
    /// `base64` key. Found by hopping from quote to quote, which crosses a picture in one hop.
    static func pictures(in line: UnsafeRawBufferPointer) -> [Range<Int>] {
        guard line.count > smallestPicture, var open = ByteSearch.next(quote, in: line) else { return [] }
        var found: [Range<Int>] = []
        while let close = ByteSearch.next(quote, in: line, from: open + 1) {
            if close - open > smallestPicture, isPicture(line, from: open + 1, to: close) {
                found.append(open + 1..<close)
            }
            open = close
        }
        return found
    }

    private static func isPicture(_ line: UnsafeRawBufferPointer, from start: Int, to end: Int) -> Bool {
        let before = UnsafeRawBufferPointer(rebasing: line[..<start])
        guard pictureKeys.contains(where: { before.suffix($0.count).elementsEqual($0) }) else { return false }
        let value = UnsafeRawBufferPointer(rebasing: line[start..<end])
        return ByteSearch.next(0x5C, in: value) == nil && ByteSearch.next(0x20, in: value) == nil
    }

    static func withoutPictures(_ line: UnsafeRawBufferPointer, _ pictures: [Range<Int>]) -> [UInt8] {
        var lean: [UInt8] = []
        lean.reserveCapacity(line.count - pictures.reduce(0) { $0 + $1.count })
        var from = 0
        for picture in pictures {
            lean.append(contentsOf: UnsafeRawBufferPointer(rebasing: line[from..<picture.lowerBound]))
            from = picture.upperBound
        }
        lean.append(contentsOf: UnsafeRawBufferPointer(rebasing: line[from...]))
        return lean
    }

    /// Lets go of what decoding leaves behind on Apple's systems as the work goes along. Without it
    /// a transcript of hundreds of megabytes stays in memory as dictionaries until the last line.
    static func pooled<Result>(_ work: () -> Result) -> Result {
        #if canImport(ObjectiveC)
            return autoreleasepool(invoking: work)
        #else
            return work()
        #endif
    }

    /// The longest line worth holding in memory, far past a turn's worth of full-screen pictures.
    static let longest = 256 << 20
    private static let firstLook = 64 << 10
    private static let smallestPicture = 8 << 10
    private static let newline: UInt8 = 0x0A
    private static let quote: UInt8 = 0x22
    private static let opening = Array(#"{"type":""#.utf8)
    private static let conversationKinds = [#"user""#, #"assistant""#, #"system""#, #"attachment""#]
        .map { Array($0.utf8) }
    private static let pictureKeys = [#""data":""#, #""base64":""#].map { Array($0.utf8) }
}
