import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Darwin)
    import Darwin
#endif

/// The pictures, videos, songs and 3D models a tool call wrote, proved by the disk rather than by the words.
///
/// An agent asked to change a picture runs a command and says it saved the result, and the person
/// on a phone sees a sentence and no picture: the app shows a file only when the reply names its
/// path, and a reply does not always. The call itself names the file: the file tool's path, the
/// output a command was told to write, the path a script printed. A named media file counts as
/// made by the call when the disk last changed it while the call ran, so an input the command
/// only read is never shown, a file rewritten by a later call belongs to that later call, and a
/// moved one still counts because a rename changes the file's status time.
///
/// A 3D model is seldom named by the call that makes it, so for one the call is followed to where it
/// must have put it (``ModelTrail``), and the disk is asked the same question there.
///
/// The disk proves a file only for as long as it stands. An agent that draws a picture again and
/// again at one path, or clears its scratch folder when it is done, took every earlier picture out
/// of the conversation the next time it was read, so whoever can hold on to a copy says so
/// (``keeper``): it is offered each picture as it is proved, and a file it still holds for a call
/// counts as made by that call whatever has happened to the path since.
public enum MadeMedia {
    /// How far a file's time may sit outside the call: a transcript stamps a line when it is
    /// written, not when the tool touched the disk.
    public static let slack: TimeInterval = 2
    /// The most files one call shows. A command that cuts a hundred frames named them by pattern,
    /// and a list of them is a gallery nobody asked for.
    static let most = 8
    /// How much of a call's output is read for paths it printed.
    static let outputLimit = 16_384
    /// How far outside the call a model nobody named may have changed. The next call is seldom more
    /// than a few seconds away, and what it makes must not be put down to this one.
    static let closeSlack: TimeInterval = 0.25

    /// Tools that look and never write: their paths are things read, not things made.
    static let readers: Set<String> = [
        "Read", "Glob", "Grep", "LS", "WebFetch", "WebSearch", "TodoWrite", "Task", "Agent",
        "ToolSearch", "Skill", "AskUserQuestion", "ExitPlanMode", "BashOutput", "KillShell",
        "KillBash", "TaskOutput", "TaskStop",
    ]

    /// Tools that write the one file they are pointed at. A script handed to one of them names the
    /// files it will make once somebody runs it, and that run is the call that makes them.
    static let writers: Set<String> = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

    /// The media files a finished call made, newest-named last, or nil when it made none. `shell` is
    /// where the agent's shell stood when that is known to be somewhere else than `cwd`.
    public static func files(
        tool name: String, input: String, output: String?, cwd: String?, shell: String? = nil,
        toolID: String, from start: Date, to end: Date
    ) -> [FileRef]? {
        guard !readers.contains(name) else { return nil }
        let call = Call(toolID: toolID, start: start, end: end)
        if writers.contains(name) {
            let made = proved(written(by: input, cwd: cwd), by: call)
            return made.isEmpty ? nil : made
        }
        var made: [FileRef] = []
        if mayNameMedia(input) || output.map({ mayNameMedia($0) }) == true {
            made = proved(paths(input: input, output: output, cwd: cwd), by: call)
        }
        if made.count < most, !made.contains(where: { ModelTrail.isModel($0.path) }),
            ModelTrail.mayLead(tool: name, input: input, output: output)
        {
            let trail = ModelTrail(
                tool: name, input: input, output: output, folders: [shell, cwd].compactMap { $0 })
            var models = proved(trail.named, by: call)
            if models.isEmpty, trail.ranBlender {
                models = proved(trail.standing, by: call, slack: closeSlack)
            }
            made += models.prefix(most - made.count)
        }
        made = withoutExports(made)
        return made.isEmpty ? nil : made
    }

    /// Leaves out the copies a call exported from a Blender file it also saved, which go by its name:
    /// they are the same thing, and Blender's own file shows the most of it.
    private static func withoutExports(_ made: [FileRef]) -> [FileRef] {
        func stem(_ file: FileRef) -> String { ((file.filename ?? file.path) as NSString).deletingPathExtension }
        let own = Set(made.filter { $0.mime == types["blend"] }.map(stem))
        guard !own.isEmpty else { return made }
        return made.filter { $0.mime == types["blend"] || !ModelTrail.isModel($0.path) || !own.contains(stem($0)) }
    }

    /// Where a shell that keeps its folder from one command to the next stands after this one, or nil
    /// when the command leaves it where it was.
    public static func folder(after input: String, in folder: String?) -> String? {
        ModelTrail.stands(after: input, in: folder)
    }

    private struct Call {
        let toolID: String
        let start: Date
        let end: Date
    }

    /// The files among `candidates` the disk last changed while the call ran, or that somebody holds
    /// as that call left them.
    private static func proved(
        _ candidates: [String], by call: Call, slack: TimeInterval = slack
    ) -> [FileRef] {
        let earliest = call.start.addingTimeInterval(-slack).timeIntervalSince1970
        let latest = call.end.addingTimeInterval(slack).timeIntervalSince1970
        let keeper = keeper
        var made: [FileRef] = []
        for path in candidates {
            guard let mime = mime(of: path) else { continue }
            if let changed = changedAt(path), changed >= earliest, changed <= latest {
                keeper?.keep(path, by: call.toolID, at: call.end)
            } else if keeper?.holds(path, by: call.toolID) != true {
                continue
            }
            made.append(
                FileRef(
                    path: path, mime: mime, filename: (path as NSString).lastPathComponent,
                    url: url(path: path, toolID: call.toolID)))
            if made.count == most { break }
        }
        return made
    }

    /// The file a file tool was pointed at.
    private static func written(by input: String, cwd: String?) -> [String] {
        guard mayNameMedia(input),
            let object = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any],
            let path = (object["file_path"] ?? object["notebook_path"]) as? String
        else { return [] }
        return resolved(Substring(path), cwd: cwd).map { [$0] } ?? []
    }

    /// Who remembers the pictures calls made, or nil for a reader that only looks at the disk.
    public static var keeper: (any PictureKeeper)? {
        get { keeperLock.withLock { heldKeeper } }
        set { keeperLock.withLock { heldKeeper = newValue } }
    }

    private static let keeperLock = NSLock()
    nonisolated(unsafe) private static var heldKeeper: (any PictureKeeper)?

    /// Whether a media file's ending stands anywhere in a text: a dot, then letters that name a kind of
    /// media, then something that is neither. Nearly no call names one, and splitting every command
    /// and everything it printed into words to learn that is most of what reading a long
    /// conversation used to cost.
    static func mayNameMedia(_ text: String, where isSought: (String) -> Bool = { _ in true }) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            let bytes = UnsafeRawBufferPointer(bytes)
            var from = 0
            while let dot = ByteSearch.next(0x2E, in: bytes, from: from) {
                from = dot + 1
                let ending = bytes[from..<min(from + longestEnding + 1, bytes.count)].prefix(while: isLetterOrDigit)
                guard ending.count > 1, ending.count <= longestEnding else { continue }
                if let mime = types[String(decoding: ending, as: UTF8.self).lowercased()], isSought(mime) { return true }
            }
            return false
        }
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
    }

    /// Every absolute media path the call's input names, relative ones read against the folder it
    /// ran in, then the absolute ones its output printed, each once.
    static func paths(input: String, output: String?, cwd: String?) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        func keep(_ word: Substring, relative: Bool) {
            guard let path = resolved(word, cwd: relative ? cwd : nil), seen.insert(path).inserted
            else { return }
            found.append(path)
        }
        for text in strings(inJSON: input) {
            for word in words(in: text) { keep(word, relative: true) }
        }
        if let output {
            for word in words(in: output.prefix(outputLimit)) { keep(word, relative: false) }
        }
        return found
    }

    /// The string values anywhere in a call's input, which is where a tool is told what to write:
    /// a file tool's path, a command's words, an MCP tool's `output` or `filename`.
    static func strings(inJSON input: String) -> [String] {
        guard let data = input.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else { return [input] }
        var found: [String] = []
        func walk(_ value: Any) {
            if let string = value as? String {
                found.append(string)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            } else if let dictionary = value as? [String: Any] {
                dictionary.values.forEach(walk)
            }
        }
        walk(object)
        return found
    }

    private static let separators: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for byte in " \t\n\r\"'`=,;()[]{}|&<>".utf8 { table[Int(byte)] = true }
        return table
    }()

    /// What stands between the separators, found byte by byte: every one of them is a single byte,
    /// and a long command is split on each read of the conversation it is in.
    static func words<S: StringProtocol>(in text: S) -> [Substring] {
        let table = separators
        return Substring(text).utf8.split(whereSeparator: { table[Int($0)] }).map { Substring($0) }
    }

    /// The path a word names, standardized, or nil when it is not a media file's name: a glob, a
    /// pattern for numbered frames, a URL, or a relative name with no folder to read it in.
    private static func resolved(_ word: Substring, cwd: String?) -> String? {
        var raw = String(word)
        while let last = raw.last, ".:!?".contains(last) { raw.removeLast() }
        guard raw.count > 2, raw.count <= 1024, mime(of: raw) != nil,
            !raw.contains("://"), !raw.contains(where: { "*?%$\\".contains($0) })
        else { return nil }
        let absolute: String
        if raw.hasPrefix("/") {
            absolute = raw
        } else if raw.hasPrefix("~/") {
            absolute = NSHomeDirectory() + raw.dropFirst()
        } else if let cwd, !raw.hasPrefix("-") {
            absolute = (cwd as NSString).appendingPathComponent(raw)
        } else {
            return nil
        }
        return (absolute as NSString).standardizingPath
    }

    /// When the disk last changed a regular, non-empty file: its contents or, for a file moved or
    /// copied into place with its old times, its status.
    public static func changedAt(_ path: String) -> TimeInterval? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0 else {
            return nil
        }
        #if canImport(Darwin)
            let modified = info.st_mtimespec
            let status = info.st_ctimespec
        #else
            let modified = info.st_mtim
            let status = info.st_ctim
        #endif
        let seconds = { (spec: timespec) in
            TimeInterval(spec.tv_sec) + TimeInterval(spec.tv_nsec) / 1_000_000_000
        }
        return max(seconds(modified), seconds(status))
    }

    /// Whether a file is no longer the one that stood there at `moment`.
    public static func changed(_ path: String, after moment: Date) -> Bool {
        guard let changed = changedAt(path) else { return true }
        return changed > moment.addingTimeInterval(slack).timeIntervalSince1970
    }

    /// The same address a client builds for a file a reply names, carrying the call's id so a
    /// file made again by a later call is a new address and never the picture already cached.
    public static func url(path: String, toolID: String) -> String? {
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: unreserved),
            let rev = toolID.addingPercentEncoding(withAllowedCharacters: unreserved)
        else { return nil }
        return "/files/raw?path=\(encoded)&rev=\(rev)"
    }

    public static func mime(of path: String) -> String? {
        guard let dot = path.lastIndex(of: "."), path.index(after: dot) < path.endIndex else {
            return nil
        }
        let ext = path[path.index(after: dot)...].lowercased()
        guard !ext.contains("/") else { return nil }
        return types[ext]
    }

    private static let longestEnding = types.keys.map(\.utf8.count).max() ?? 0

    private static let types: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "heic": "image/heic", "heif": "image/heif", "avif": "image/avif",
        "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff",
        "mp4": "video/mp4", "m4v": "video/x-m4v", "mov": "video/quicktime", "webm": "video/webm",
        "mkv": "video/x-matroska",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav",
        "flac": "audio/flac", "ogg": "audio/ogg", "oga": "audio/ogg", "opus": "audio/ogg",
        "aif": "audio/aiff", "aiff": "audio/aiff", "caf": "audio/x-caf",
        "blend": "model/x-blend", "usdz": "model/vnd.usdz+zip", "usd": "model/vnd.usd",
        "usda": "model/vnd.usd", "usdc": "model/vnd.usd", "glb": "model/gltf-binary",
        "gltf": "model/gltf+json", "fbx": "model/x-fbx", "obj": "model/obj", "stl": "model/stl",
        "ply": "model/x-ply",
    ]

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

/// Holds on to the pictures of a conversation past the life of their files (``MadeMedia/keeper``).
/// Asked while a transcript is read, many times over for the same call, so both answers are quick
/// and keeping what is already kept costs nothing.
public protocol PictureKeeper: Sendable {
    /// A call made the file at `path`, or handed it to the model, and ended at `end`.
    func keep(_ path: String, by toolID: String, at end: Date)

    /// Whether a copy of `path` as that call left it is still held.
    func holds(_ path: String, by toolID: String) -> Bool
}
