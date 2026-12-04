import Foundation

/// What a terminal's bytes spell as lines of text: colour and cursor codes taken out, and a
/// line a program drew over (a progress bar, a prompt being edited) read as it last stood.
/// Bytes arrive in pieces cut anywhere, so a line is handed over only once its end has arrived.
public struct TerminalText: Sendable {
    private var line = [UInt8]()
    private var cursor = 0
    private var escape: Escape?

    private enum Escape: Sendable {
        case begun
        case control
        case string
        case stringEnding
    }

    public init() {}

    /// The line still being written, as far as it has come.
    public var unfinished: String { Self.text(line) }

    /// Takes the next bytes and answers the lines they completed, in order.
    public mutating func take(_ bytes: Data) -> [String] {
        var finished: [String] = []
        for byte in bytes {
            if let state = escape {
                escape = after(state, byte)
                continue
            }
            switch byte {
            case 0x1b:
                escape = .begun
            case 0x0a:
                finished.append(Self.text(line))
                line.removeAll(keepingCapacity: true)
                cursor = 0
            case 0x0d:
                cursor = 0
            case 0x08:
                cursor = max(0, cursor - 1)
            case 0x00..<0x20, 0x7f:
                break
            default:
                write(byte)
            }
        }
        return finished
    }

    private mutating func write(_ byte: UInt8) {
        if cursor < line.count {
            line[cursor] = byte
        } else {
            line.append(byte)
        }
        cursor += 1
    }

    /// Where a code stands after one more of its bytes, nil once it is over. The one code that
    /// changes the text is acted on: erasing from the cursor to the end of the line.
    private mutating func after(_ state: Escape, _ byte: UInt8) -> Escape? {
        switch state {
        case .begun:
            if byte == UInt8(ascii: "[") { return .control }
            if byte == UInt8(ascii: "]") || byte == UInt8(ascii: "P") { return .string }
            return nil
        case .control:
            guard (0x40...0x7e).contains(byte) else { return .control }
            if byte == UInt8(ascii: "K"), cursor < line.count { line.removeSubrange(cursor...) }
            return nil
        case .string:
            if byte == 0x07 { return nil }
            return byte == 0x1b ? .stringEnding : .string
        case .stringEnding:
            return byte == UInt8(ascii: "\\") ? nil : .string
        }
    }

    private static func text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}

/// One command run in a shell the server holds, read until a line of its output says how it
/// ended. This is how an app does something on the machine it talks to that the server has no
/// route for: the server lends a terminal, the app types one line and reads what comes back.
/// The terminal is closed again whichever way the run goes.
public enum TerminalCommand {
    public enum Failure: Error, Sendable, Equatable {
        /// The shell ended, or the server let the terminal go, before the command said how it
        /// went.
        case ended(lastLines: [String])
        case timedOut(lastLines: [String])

        /// The last lines the command printed before the run was given up.
        public var lastLines: [String] {
            switch self {
            case .ended(let lines), .timedOut(let lines): return lines
            }
        }
    }

    /// How many of the last lines a failure carries.
    public static let keptLines = 12

    /// - Parameters:
    ///   - line: the command, typed as one line and entered.
    ///   - ending: asked of every finished line of output; the first answer that is not nil
    ///     ends the run and is returned. The typed command comes back as output too, so an
    ///     ending must be something the command prints and its own text does not spell.
    ///   - progress: each finished line, for a client that shows the run.
    public static func run<Ending: Sendable>(
        _ line: String, through backend: any TerminalHostingBackend, directory: String? = nil,
        timeout: Duration = .seconds(600),
        progress: @escaping @Sendable (String) -> Void = { _ in },
        ending: @escaping @Sendable (String) -> Ending?
    ) async throws -> Ending {
        let opened = try await backend.openTerminal(
            TerminalOpenRequest(directory: directory, cols: 240, rows: 50))
        let link = TerminalLink(backend: backend, id: opened.id)
        let tail = Tail()
        await link.start()
        await link.send(Data((line + "\n").utf8))
        let found = await withTaskGroup(of: Ending?.self) { group in
            group.addTask { await read(link, tail: tail, progress: progress, ending: ending) }
            group.addTask {
                guard (try? await Task.sleep(for: timeout)) != nil else { return nil }
                tail.timeOut()
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        await link.close()
        if let found { return found }
        throw tail.timedOut ? Failure.timedOut(lastLines: tail.lines) : Failure.ended(lastLines: tail.lines)
    }

    private static func read<Ending: Sendable>(
        _ link: TerminalLink, tail: Tail, progress: @Sendable (String) -> Void,
        ending: @Sendable (String) -> Ending?
    ) async -> Ending? {
        var text = TerminalText()
        for await event in link.events {
            guard case .output(let bytes) = event else { continue }
            for line in text.take(bytes) where !line.isEmpty {
                if let found = ending(line) { return found }
                tail.keep(line)
                progress(line)
            }
        }
        return nil
    }

    /// The last lines a run printed, held where both the reading and the clock can reach them.
    private final class Tail: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        private var expired = false

        var lines: [String] { lock.withLock { kept } }
        var timedOut: Bool { lock.withLock { expired } }

        func keep(_ line: String) {
            lock.withLock {
                kept.append(line)
                if kept.count > TerminalCommand.keptLines {
                    kept.removeFirst(kept.count - TerminalCommand.keptLines)
                }
            }
        }

        func timeOut() { lock.withLock { expired = true } }
    }
}
