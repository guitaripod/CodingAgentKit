import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Darwin)
    import Darwin
#endif

/// Follows a call to the 3D models it made without naming them in full.
///
/// A picture is made by a command that is told where to put it. A model is made by a script: the
/// call says `blender -b -P build.py`, the script joins its own folder to `mug.blend`, and Blender
/// prints `Saved "mug.blend"`, a name with no folder. Nothing in the call is a path, so the file is
/// looked for where the call was: the folders it stood in, named or read a script from, the names it
/// and its script speak of, and, for a call that ran Blender, whatever models stand in those folders.
/// This only says where to look. What was made is still for the disk's times to prove.
struct ModelTrail {
    static let folderLimit = 12
    static let nameLimit = 64
    static let lookLimit = 128
    static let scriptLimit = 4
    static let scriptSize = 128 << 10

    /// Whether the call has to do with Blender, which is what lets a model nobody named count.
    let ranBlender: Bool

    private var folders: [String] = []
    private var names: [String] = []
    private var scripts: [String] = []
    private var spoken: Set<String> = []
    private var looked: Set<String> = []
    private var standingModels: [String] = []

    /// Whether following a call can lead anywhere, asked of every call there is and so answered from
    /// its bytes.
    static func mayLead(tool: String, input: String, output: String?) -> Bool {
        speaksOfBlender(tool: tool, input: input, output: output)
            || MadeMedia.mayNameMedia(input, where: isModelEnding)
            || output.map { MadeMedia.mayNameMedia($0, where: isModelEnding) } == true
    }

    /// `folders` are where the call may have stood: the conversation's own and the shell's.
    init(tool: String, input: String, output: String?, folders: [String]) {
        ranBlender = Self.speaksOfBlender(tool: tool, input: input, output: output)
        for folder in folders { enter(folder) }
        for text in MadeMedia.strings(inJSON: input) { follow(text, from: folders) }
        if let output {
            for word in MadeMedia.words(in: output.prefix(MadeMedia.outputLimit)) { note(Self.trimmed(word)) }
        }
        readScripts()
        lookAround()
    }

    /// Every place a model the call spoke of could stand.
    var named: [String] {
        var seen = Set<String>()
        return folders.flatMap { folder in
            names.flatMap { name in [name, (name as NSString).lastPathComponent] }
                .compactMap { Self.absolute($0, in: folder) }
        }.filter { seen.insert($0).inserted }
    }

    /// The models that stand in the folders the call had to do with, Blender's own files before the
    /// copies exported from them.
    var standing: [String] {
        let own = standingModels.filter { $0.lowercased().hasSuffix(".blend") }
        return own.isEmpty ? standingModels : own
    }

    static func isModel(_ path: String) -> Bool {
        MadeMedia.mime(of: path)?.hasPrefix("model/") == true
    }

    /// Where a shell that keeps its folder stands after a command, or nil when the command leaves it
    /// where it was.
    static func stands(after input: String, in folder: String?) -> String? {
        var place: String?
        for text in MadeMedia.strings(inJSON: input) {
            for target in changes(in: text) {
                if let next = absolute(target, in: place ?? folder), isFolder(next) { place = next }
            }
        }
        return place
    }

    private static func isModelEnding(_ mime: String) -> Bool { mime.hasPrefix("model/") }

    private static func speaksOfBlender(tool: String, input: String, output: String?) -> Bool {
        speaksOfBlender(tool) || speaksOfBlender(input)
            || output.map { speaksOfBlender(String($0.prefix(MadeMedia.outputLimit))) } == true
    }

    private static func speaksOfBlender(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            let bytes = UnsafeRawBufferPointer(bytes)
            return ["blender", "Blender", "bpy"].contains { ByteSearch.contains(bytes, $0) }
        }
    }

    /// The folders a command changes to, in order.
    private static func changes(in text: String) -> [String] {
        var previous: Substring = ""
        var targets: [String] = []
        for word in MadeMedia.words(in: spelledOut(text)) {
            if previous == "cd" || previous == "pushd" { targets.append(String(word)) }
            previous = word
        }
        return targets
    }

    /// Reads a command or a script: every folder it names, every model, every script it runs.
    private mutating func follow(_ text: String, from places: [String]) {
        let text = Self.spelledOut(text)
        if text.contains("Path.home") || text.contains("expanduser") { enter(NSHomeDirectory()) }
        var places = places
        for target in Self.changes(in: text) {
            for place in places {
                guard let next = Self.absolute(target, in: place), Self.isFolder(next) else { continue }
                enter(next)
                places.append(next)
                break
            }
        }
        var seen = Set<Substring>()
        for word in MadeMedia.words(in: text) where seen.insert(word).inserted {
            guard word.utf8.contains(where: { $0 == 0x2F || $0 == 0x2E }) else {
                spoken.insert(String(word))
                continue
            }
            let word = Self.trimmed(word)
            for part in word.utf8.split(separator: 0x2F) { spoken.insert(String(Substring(part))) }
            note(word)
            if Self.isScript(word), scripts.count < Self.nameLimit { scripts.append(word) }
            guard word.utf8.contains(0x2F) else { continue }
            if word.hasPrefix("/") || word.hasPrefix("~/") {
                enterAround(word, in: nil)
            } else if Self.isScript(word) || Self.isModel(word) || word.hasPrefix("./") || word.hasPrefix("../") {
                for place in places { enterAround(word, in: place) }
            }
        }
    }

    private mutating func note(_ word: String) {
        guard names.count < Self.nameLimit, word.utf8.contains(0x2E), Self.isModel(word), !names.contains(word)
        else { return }
        names.append(word)
    }

    /// The scripts the call runs, and the ones those run, each read once.
    private mutating func readScripts() {
        var read = Set<String>()
        var next = 0
        while next < scripts.count, read.count < Self.scriptLimit {
            let script = scripts[next]
            next += 1
            for folder in folders {
                guard let path = Self.absolute(script, in: folder), !read.contains(path),
                    let text = Self.text(of: path)
                else { continue }
                read.insert(path)
                follow(text, from: [(path as NSString).deletingLastPathComponent])
                break
            }
        }
    }

    /// Lists each folder once: the models in it, and the folders in it the call or its script speaks
    /// of, which is where a script that joins `out` to its own folder puts what it makes.
    private mutating func lookAround() {
        let near = folders
        for folder in near {
            let listing = FolderListing.of(folder)
            standingModels += listing.models.map { (folder as NSString).appendingPathComponent($0) }
            for entry in spoken where listing.entries.contains(entry) && !Self.isModel(entry) {
                enter((folder as NSString).appendingPathComponent(entry))
            }
        }
        for folder in folders.dropFirst(near.count) {
            standingModels += FolderListing.of(folder).models.map { (folder as NSString).appendingPathComponent($0) }
        }
        standingModels.sort()
    }

    private mutating func enterAround(_ word: String, in place: String?) {
        guard looked.count < Self.lookLimit, let path = Self.absolute(word, in: place),
            looked.insert(path).inserted
        else { return }
        enter(Self.isFolder(path) ? path : (path as NSString).deletingLastPathComponent)
    }

    private mutating func enter(_ folder: String) {
        let folder = (folder as NSString).standardizingPath
        guard folders.count < Self.folderLimit, !folders.contains(folder), !Self.isSystem(folder),
            Self.isFolder(folder)
        else { return }
        folders.append(folder)
    }

    /// Where programs live and nobody's models do.
    private static func isSystem(_ folder: String) -> Bool {
        folder == "/"
            || ["/usr", "/bin", "/sbin", "/etc", "/dev", "/proc", "/sys", "/opt", "/System", "/Applications", "/Library"]
                .contains { folder == $0 || folder.hasPrefix($0 + "/") }
    }

    private static func isScript(_ word: String) -> Bool {
        ["py", "sh", "bash", "zsh"].contains((word as NSString).pathExtension.lowercased())
    }

    /// A command with the two folders a shell always knows put in for their names.
    private static func spelledOut(_ text: String) -> String {
        guard text.contains("$") else { return text }
        return [("${HOME}", NSHomeDirectory()), ("$HOME", NSHomeDirectory()), ("${PWD}", "."), ("$PWD", ".")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static func trimmed(_ word: Substring) -> String {
        var word = word
        while let last = word.utf8.last, [0x2E, 0x3A, 0x21, 0x3F].contains(last), word.utf8.count > 2 {
            word.removeLast()
        }
        return String(word)
    }

    private static func absolute(_ word: String, in folder: String?) -> String? {
        guard !word.isEmpty, word.utf8.count <= 1024, !word.hasPrefix("-"), !word.contains("://"),
            !word.contains(where: { "*?%$\\".contains($0) })
        else { return nil }
        if word.hasPrefix("/") { return (word as NSString).standardizingPath }
        if word == "~" || word.hasPrefix("~/") {
            return ((NSHomeDirectory() + word.dropFirst()) as NSString).standardizingPath
        }
        return folder.map { (($0 as NSString).appendingPathComponent(word) as NSString).standardizingPath }
    }

    private static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func text(of path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= Self.scriptSize,
            let data = FileManager.default.contents(atPath: path)
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// What stands in a folder, hidden names left out.
///
/// A conversation that worked with Blender asks for the same few folders at every call, each time it
/// is read, and one of them is usually the temporary folder with thousands of entries. A listing is
/// kept until the folder's own time says something came or went.
struct FolderListing: Sendable {
    static let entryLimit = 20_000
    /// How many names are kept in all, and in how many folders.
    static let kept = (names: 60_000, folders: 64)
    /// How long a folder must have been left alone for its time to tell two states apart: the disk's
    /// clock moves in steps of a few milliseconds.
    static let step: TimeInterval = 0.02
    /// How long a listing taken sooner than that is good for.
    static let brief: TimeInterval = 0.2

    let entries: Set<String>
    let models: [String]
    private let changed: TimeInterval
    private let taken: TimeInterval

    static func of(_ folder: String) -> FolderListing {
        let now = Date().timeIntervalSince1970
        let changed = changedAt(folder)
        if let known = lock.withLock({ listings[folder] }), known.changed == changed,
            known.taken - changed > step || now - known.taken < brief
        {
            return known
        }
        let fresh = FolderListing(folder, changed: changed, taken: now)
        lock.withLock {
            listings[folder] = fresh
            while listings.count > kept.folders || listings.values.reduce(0, { $0 + $1.entries.count }) > kept.names,
                let oldest = listings.min(by: { $0.value.taken < $1.value.taken })
            {
                listings[oldest.key] = nil
            }
        }
        return fresh
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var listings: [String: FolderListing] = [:]

    private init(_ folder: String, changed: TimeInterval, taken: TimeInterval) {
        self.changed = changed
        self.taken = taken
        var found = Set<String>()
        if let directory = opendir(folder) {
            defer { closedir(directory) }
            while found.count < Self.entryLimit, let entry = readdir(directory) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
                }
                if !name.hasPrefix(".") { found.insert(name) }
            }
        }
        entries = found
        models = found.filter(ModelTrail.isModel).sorted()
    }

    private static func changedAt(_ folder: String) -> TimeInterval {
        var info = stat()
        guard stat(folder, &info) == 0 else { return 0 }
        #if canImport(Darwin)
            let time = info.st_mtimespec
        #else
            let time = info.st_mtim
        #endif
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000
    }
}
