import Foundation

/// Words said in a video, and where in it they start.
public struct ClipWords: Codable, Sendable, Hashable {
    /// Seconds from the video's start.
    public var at: Double
    public var text: String

    public init(at: Double, text: String) {
        self.at = at
        self.text = text
    }
}

/// A file a person sent with a message, kept by the server under a mark of its own so two of one
/// name never meet.
public enum SentFile {
    /// The name the person gave it, without the mark.
    public static func name(of path: String) -> String {
        let parts = path.split(separator: "/")
        guard let kept = parts.last else { return path }
        let (mark, name) = (kept.prefix(8), kept.dropFirst(9))
        guard parts.dropLast(2).last == "attachments", !name.isEmpty, kept.dropFirst(8).first == "-",
            mark.allSatisfy(\.isHexDigit)
        else { return String(kept) }
        return String(name)
    }
}

/// A video a person sent with a message, as the agent is told of it.
///
/// A model reads pictures and words, never a film, so the message carries the video as stills with
/// their times on them, what is said in it, and the way to look at any other moment. It rides after
/// the person's words as one block, which every reader of a transcript takes back out: the person
/// sees the video they sent and never the block.
public struct AttachedClip: Sendable, Equatable {
    /// One frame on its own, at full size.
    public struct Still: Codable, Sendable, Equatable {
        public var at: Double
        public var path: String

        public init(at: Double, path: String) {
            self.at = at
            self.path = path
        }
    }

    public var path: String
    public var seconds: Double?
    public var width: Int?
    public var height: Int?
    public var hasSound: Bool
    /// Pictures that lay the stills out in order.
    public var sheets: [String]
    public var stills: [Still]
    public var words: [ClipWords]
    /// The command that looks at another moment, up to where the times go.
    public var closer: String?
    /// Why there are no stills, in words for the agent.
    public var trouble: String?

    public init(
        path: String, seconds: Double? = nil, width: Int? = nil, height: Int? = nil,
        hasSound: Bool = false, sheets: [String] = [], stills: [Still] = [],
        words: [ClipWords] = [], closer: String? = nil, trouble: String? = nil
    ) {
        self.path = path
        self.seconds = seconds
        self.width = width
        self.height = height
        self.hasSound = hasSound
        self.sheets = sheets
        self.stills = stills
        self.words = words
        self.closer = closer
        self.trouble = trouble
    }

    private static let opening = "<attached-video "
    private static let closing = "</attached-video>"

    /// The block the agent is handed.
    public var note: String {
        var attributes = "path=\"\(Self.escaped(path))\""
        if let seconds { attributes += " length=\"\(Self.clock(seconds))\"" }
        if let width, let height { attributes += " size=\"\(width)x\(height)\"" }
        var lines = ["\(Self.opening)\(attributes)>"]
        if sheets.isEmpty {
            lines.append("\(sent) \(trouble ?? "It has no stills.")")
        } else {
            lines.append(
                "\(sent) A video cannot be opened with the Read tool, so its frames are laid out in order in these pictures, each with its time printed on it. Read them before you answer:")
            lines += sheets
            lines.append(
                "There is a frame wherever the picture changed most. Something small or very short can fall between two of them, so look at that stretch before you say it is not there.")
        }
        if let first = stills.first {
            lines.append(
                "The same frames one by one at full size, for small print, are in \((first.path as NSString).deletingLastPathComponent)/: \(stills.map { ($0.path as NSString).lastPathComponent }.joined(separator: " "))")
        }
        if let closer {
            lines.append(
                "To see another moment run `\(closer) 3.2`, and to see a stretch laid out in up to a dozen frames or more `\(closer) 3.2 4.5`; it prints the path of a picture to read. The shorter the stretch, the closer its frames stand.")
        }
        if !words.isEmpty {
            lines.append("What is said in it, as the person's own device heard it:")
            lines += words.map { "[\(Self.clock($0.at))] \(Self.oneLine($0.text))" }
        } else if hasSound {
            lines.append("It has sound that nobody has written down.")
        }
        lines.append(Self.closing)
        return lines.joined(separator: "\n")
    }

    private var sent: String {
        "The person sent this video with the message and knows it as \(Self.oneLine(SentFile.name(of: path)))."
    }

    /// Takes every block out of a prompt: the words around them, and the videos' paths in order.
    public static func split(_ text: String) -> (rest: String, paths: [String]) {
        guard text.contains(opening) else { return (text, []) }
        var rest: [Substring] = []
        var paths: [String] = []
        var inside = false
        var held: [Substring] = []
        var path: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if inside {
                held.append(line)
                guard line == closing else { continue }
                if let path { paths.append(path) }
                (inside, held, path) = (false, [], nil)
            } else if let found = openedPath(line) {
                (inside, held, path) = (true, [line], found)
            } else {
                rest.append(line)
            }
        }
        rest += held
        guard !paths.isEmpty else { return (text, []) }
        return (
            rest.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), paths
        )
    }

    private static func openedPath(_ line: Substring) -> String? {
        guard line.hasPrefix(opening), line.hasSuffix(">"),
            let start = line.range(of: "path=\"/")?.upperBound,
            let end = line[start...].firstIndex(of: "\"")
        else { return nil }
        return "/" + unescaped(String(line[start..<end]))
    }

    /// `0:07.4`, and `1:02:07.4` from an hour on.
    public static func clock(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        let (whole, tenth) = (tenths / 10, tenths % 10)
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        let tail = (rest < 10 ? "0" : "") + "\(rest).\(tenth)"
        guard hours > 0 else { return "\(minutes):\(tail)" }
        return "\(hours):" + (minutes < 10 ? "0" : "") + "\(minutes):\(tail)"
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    private static let escapes = [
        ("&", "&amp;"), ("\"", "&quot;"), ("<", "&lt;"), (">", "&gt;"), ("\n", "&#10;"),
    ]

    private static func escaped(_ text: String) -> String {
        escapes.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static func unescaped(_ text: String) -> String {
        escapes.reversed().reduce(text) { $0.replacingOccurrences(of: $1.1, with: $1.0) }
    }
}
