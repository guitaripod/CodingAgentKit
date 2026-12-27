import Foundation

/// A file too large to ride inside a message: a video, a long log, an archive. The message names it
/// (``PromptAttachment/carried(_:)``) and the ``UploadDesk`` takes it to the server ahead of the
/// message.
public struct CarriedFile: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var mime: String
    public var size: Int

    public init(id: String = UUID().uuidString.lowercased(), name: String, mime: String, size: Int) {
        self.id = id
        self.name = name
        self.mime = mime
        self.size = size
    }

    static let scheme = "carried:"

    public var isVideo: Bool { mime.hasPrefix("video/") }
}

/// Words said in a video and the second they start at, as this device heard them.
public struct SpokenLine: Sendable, Hashable, Codable {
    public var at: Double
    public var text: String

    public init(at: Double, text: String) {
        self.at = at
        self.text = text
    }
}

/// An upload as a server holds it: which of its chunks are still to come.
public struct UploadTicket: Sendable, Hashable, Codable {
    public var id: String
    public var size: Int
    public var chunk: Int
    public var missing: [Int]

    public init(id: String, size: Int, chunk: Int, missing: [Int]) {
        self.id = id
        self.size = size
        self.chunk = chunk
        self.missing = missing
    }

    func range(of index: Int) -> Range<Int> { (index * chunk)..<min(size, (index + 1) * chunk) }
}

/// A server that takes a large file in chunks, ahead of the message that names it.
public protocol UploadingBackend: CodingAgentBackend {
    /// Names the server, so that a file goes to it once whoever asks.
    var uploadPlace: String { get }
    func openUpload(name: String, mime: String, size: Int) async throws -> UploadTicket
    func uploadTicket(_ id: String) async throws -> UploadTicket
    func upload(_ bytes: Data, chunk: Int, of id: String) async throws
    func dropUpload(_ id: String) async
}

/// How far a file has come.
public struct UploadProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// On this device and going nowhere yet.
        case held
        case moving
        /// All of it is on the server.
        case landed
        /// The server could not be reached for so long that trying stopped; beginning again goes on
        /// where it left off.
        case interrupted
        /// The server will not take it, in its own words.
        case refused(String)
    }

    public var phase: Phase
    /// 0 to 1, and never less than it was.
    public var fraction: Double
    /// How long the rest takes at the speed so far, once there is one.
    public var secondsLeft: Double?

    public init(phase: Phase, fraction: Double = 0, secondsLeft: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.secondsLeft = secondsLeft
    }
}

public enum UploadFailure: Error, Sendable, Equatable {
    /// The file is no longer on this device.
    case gone
    case interrupted
    case refused(String)
    /// This server takes no uploads: it is older than they are.
    case unsupported
}

/// Makes a video small enough for a slow network, where the platform can.
public protocol ClipSlimming: Sendable {
    /// What a smaller copy of `file` would weigh and how long making it takes, nil when there is
    /// nothing to gain.
    func estimate(_ file: URL) async -> SlimEstimate?
    func slim(_ file: URL, to copy: URL) async throws
}

public struct SlimEstimate: Sendable, Equatable {
    public var bytes: Int
    public var seconds: Double

    public init(bytes: Int, seconds: Double) {
        self.bytes = bytes
        self.seconds = seconds
    }
}

/// Writes down what is said in a video, on this device.
public protocol ClipHearing: Sendable {
    func words(in file: URL) async -> [SpokenLine]
}

/// Whether a smaller copy of a video gets there sooner than the video does.
public enum SlimPlan {
    /// A wait shorter than this is not worth a recording losing anything.
    public static let patience = 12.0

    /// Whether to start making the copy. The video goes on uploading meanwhile, so all that is
    /// staked is the device's own work, and the copy has to halve the wait to be worth it.
    public static func isWorthMaking(left: Int, rate: Double, estimate: SlimEstimate) -> Bool {
        guard rate > 0 else { return false }
        let wait = Double(left) / rate
        return wait > patience && estimate.seconds + Double(estimate.bytes) / rate < wait / 2
    }

    /// Whether to send the copy once it is made, by what is left of the video then.
    public static func isWorthSending(left: Int, copy: Int) -> Bool {
        Double(copy) * 1.2 < Double(left)
    }
}

/// Takes large files to servers while the person is still writing.
///
/// A file is kept here the moment it is attached and starts moving at once, several chunks side by
/// side, so by the time Send is pressed most videos are already there and the message only names
/// them. What has arrived stays arrived: a network that drops, a server that restarts or an app that
/// was closed costs the chunks that were in the air. Every surface that shows the file reads the
/// same progress here, and a file nobody sent leaves the device after two days.
public actor UploadDesk {
    public static let shared = UploadDesk(folder: UploadDesk.defaultFolder)

    /// Posted when a file's progress moved, its id under `"id"`, on no particular thread.
    public static let didChange = Notification.Name("AgentCore.UploadDesk.didChange")

    /// How many chunks are in the air at once: one waits out a round trip for every chunk, which on
    /// a phone network is most of the time.
    static let lanes = 4
    public static let lifetime: TimeInterval = 2 * 86400
    public static let cap = 4 << 30

    /// What the desk remembers of a file across launches.
    private struct Record: Codable {
        var file: CarriedFile
        /// The name of the bytes in the file's folder.
        var body: String
        /// The size of what is sent, which is the copy's once a smaller one is.
        var size: Int
        /// The upload on each server, by ``UploadingBackend/uploadPlace``.
        var uploads: [String: String] = [:]
        var words: [SpokenLine]?
    }

    private struct Way: Hashable {
        let file: String
        let place: String
    }

    private struct Pace {
        var began: ContinuousClock.Instant
        var arrived = 0
        var sizeSoFar = 0
        /// What the bar already showed when a smaller copy took over.
        var floor = 0.0
        var considered = false
        var landedAt: ContinuousClock.Instant
        var saidAt: ContinuousClock.Instant?
    }

    private let folder: URL
    private let patience: Duration
    private let pause: @Sendable (Int) -> Duration
    private var records: [String: Record] = [:]
    private var ways: [Way: Task<String, any Error>] = [:]
    private var paces: [Way: Pace] = [:]
    private var copies: [String: Task<Void, Never>] = [:]
    private var hearings: [String: Task<Void, Never>] = [:]
    private var slimmer: (any ClipSlimming)?
    private var hearer: (any ClipHearing)?
    private var sweeper: Task<Void, Never>?
    private nonisolated let board = Board()

    private final class Board: @unchecked Sendable {
        private let lock = NSLock()
        private var progress: [String: UploadProgress] = [:]

        subscript(id: String) -> UploadProgress? {
            get { lock.withLock { progress[id] } }
            set { lock.withLock { progress[id] = newValue } }
        }

        var isMoving: Bool { lock.withLock { progress.values.contains { $0.phase == .moving } } }
    }

    public init(folder: URL, patience: Duration = .seconds(120)) {
        self.init(folder: folder, patience: patience) { .milliseconds(min(8000, 400 << min($0, 5))) }
    }

    init(folder: URL, patience: Duration, pause: @escaping @Sendable (Int) -> Duration) {
        self.folder = folder
        self.patience = patience
        self.pause = pause
    }

    public static var defaultFolder: URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("AgentUploads", isDirectory: true)
    }

    /// What the platform brings: a way to make a smaller copy, and a way to hear what is said.
    public func use(slimmer: (any ClipSlimming)?, hearer: (any ClipHearing)?) {
        self.slimmer = slimmer
        self.hearer = hearer
    }

    /// Keeps a file for sending. It is shared with the original where the disk can do that, so this
    /// costs neither time nor room; `moving` takes the original itself, for a copy somebody made only
    /// for this. May touch the disk for as long as a copy takes when neither can be done.
    public nonisolated func keep(
        _ source: URL, name: String? = nil, mime: String, moving: Bool = false
    ) throws -> CarriedFile {
        let source = source.resolvingSymlinksInPath()
        let facts = try FileManager.default.attributesOfItem(atPath: source.path)
        let size = (facts[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, facts[.type] as? FileAttributeType == .typeRegular else { throw UploadFailure.gone }
        let file = CarriedFile(name: name ?? source.lastPathComponent, mime: mime, size: size)
        let home = folder.appendingPathComponent(file.id, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        Self.leaveOutOfBackups(folder)
        let ending = source.pathExtension
        let body = "body" + (ending.isEmpty ? "" : ".\(ending)")
        do {
            try Self.take(source, to: home.appendingPathComponent(body), moving: moving)
            try JSONEncoder().encode(Record(file: file, body: body, size: size))
                .write(to: home.appendingPathComponent("carried.json"), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: home)
            throw error
        }
        board[file.id] = UploadProgress(phase: .held)
        if file.isVideo { Task { await hear(file.id) } }
        Task { await sweepForGood() }
        return file
    }

    private static func take(_ source: URL, to target: URL, moving: Bool) throws {
        let manager = FileManager.default
        if moving {
            try manager.moveItem(at: source, to: target)
            return
        }
        #if canImport(Darwin)
            try manager.copyItem(at: source, to: target)
        #else
            if (try? manager.linkItem(at: source, to: target)) != nil { return }
            try manager.createSymbolicLink(at: target, withDestinationURL: source)
        #endif
    }

    private static func leaveOutOfBackups(_ folder: URL) {
        #if canImport(Darwin)
            var folder = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        #endif
    }

    private nonisolated func home(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

    /// Where a kept file is on this device, for its poster and for playing it.
    public nonisolated func url(of id: String) -> URL? {
        guard let record = Self.read(home(id)) else { return nil }
        return home(id).appendingPathComponent(record.body)
    }

    private nonisolated static func read(_ home: URL) -> Record? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("carried.json")) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private func record(_ id: String) throws -> Record {
        if let known = records[id] { return known }
        guard let read = Self.read(home(id)) else { throw UploadFailure.gone }
        records[id] = read
        return read
    }

    private func change(_ id: String, _ edit: (inout Record) -> Void) {
        guard var record = try? record(id) else { return }
        edit(&record)
        records[id] = record
        try? JSONEncoder().encode(record).write(
            to: home(id).appendingPathComponent("carried.json"), options: .atomic)
    }

    public nonisolated func progress(of id: String) -> UploadProgress? { board[id] }

    /// Whether any file is on its way.
    public nonisolated var isBusy: Bool { board.isMoving }

    /// Starts a file on its way, or lets it go on: asking again changes nothing while it moves and
    /// takes an interrupted one up where it stopped.
    public func begin(_ id: String, on backend: any UploadingBackend) {
        _ = way(id, backend)
    }

    /// Waits until a file is on the server and says what it is called there, with the words heard
    /// in it. A hearing that is not done by a few seconds after the file has landed is left out.
    public func landed(_ id: String, on backend: any UploadingBackend) async throws -> (
        upload: String, words: [SpokenLine]?
    ) {
        let upload = try await way(id, backend).value
        return (upload, await heard(id, within: .seconds(8)))
    }

    private func way(_ id: String, _ backend: any UploadingBackend) -> Task<String, any Error> {
        let way = Way(file: id, place: backend.uploadPlace)
        if let running = ways[way] { return running }
        let task = Task { try await self.take(way, on: backend) }
        ways[way] = task
        return task
    }

    private struct SmallerCopy: Error {}

    private func take(_ way: Way, on backend: any UploadingBackend) async throws -> String {
        let now = ContinuousClock.now
        paces[way] = Pace(began: now, landedAt: now)
        do {
            let upload = try await persist(way, on: backend)
            show(way, UploadProgress(phase: .landed, fraction: 1))
            copies.removeValue(forKey: way.file)?.cancel()
            return upload
        } catch {
            ways[way] = nil
            let failure = Self.failure(error)
            switch failure {
            case .interrupted: show(way, UploadProgress(phase: .interrupted, fraction: shown(way)))
            case .refused(let words): show(way, UploadProgress(phase: .refused(words), fraction: shown(way)))
            case .gone, .unsupported: board[way.file] = nil
            }
            throw failure
        }
    }

    private static func failure(_ error: any Error) -> UploadFailure {
        switch error {
        case let failure as UploadFailure: return failure
        case AgentError.http(let status, _) where status == 404: return .unsupported
        case let error as AgentError where !error.isRetryable: return .refused(error.localizedDescription)
        case AgentError.http(let status, _) where status == 507: return .refused(error.localizedDescription)
        default: return .interrupted
        }
    }

    /// Goes at it until it is there: from the chunks the server has, past every fault that passes.
    private func persist(_ way: Way, on backend: any UploadingBackend) async throws -> String {
        var attempt = 0
        var begun = 0
        while true {
            let arrived = paces[way]?.arrived ?? 0
            do {
                let ticket = try await ticket(way, on: backend, begun: &begun)
                try await pump(way, ticket, on: backend)
                return ticket.id
            } catch is SmallerCopy {
                attempt = 0
            } catch {
                try Task.checkCancellation()
                if case AgentError.http(let status, _) = error, status == 404 || status == 410, begun < 3,
                    records[way.file]?.uploads[way.place] != nil
                {
                    change(way.file) { $0.uploads[way.place] = nil }
                    continue
                }
                guard Self.passes(error) else { throw error }
                guard let pace = paces[way], ContinuousClock.now - pace.landedAt < patience else {
                    throw UploadFailure.interrupted
                }
                attempt = pace.arrived > arrived ? 0 : attempt + 1
                try await Task.sleep(for: pause(attempt))
            }
        }
    }

    /// Whether a fault is the kind that goes away by itself.
    private static func passes(_ error: any Error) -> Bool {
        if case AgentError.http(507, _) = error { return false }
        return (error as? AgentError)?.isRetryable == true || error is URLError
    }

    private func ticket(_ way: Way, on backend: any UploadingBackend, begun: inout Int) async throws -> UploadTicket {
        let record = try record(way.file)
        if let known = record.uploads[way.place] { return try await backend.uploadTicket(known) }
        begun += 1
        let ticket = try await backend.openUpload(
            name: record.file.name, mime: record.file.mime, size: record.size)
        change(way.file) { $0.uploads[way.place] = ticket.id }
        return ticket
    }

    private func pump(_ way: Way, _ ticket: UploadTicket, on backend: any UploadingBackend) async throws {
        let body = home(way.file).appendingPathComponent(try record(way.file).body)
        let left = ticket.missing.reduce(0) { $0 + ticket.range(of: $1).count }
        paces[way]?.sizeSoFar = ticket.size - left
        note(way, 0, of: ticket)
        var waiting = ticket.missing[...]
        let pause = pause(0)
        try await withThrowingTaskGroup(of: Int.self) { group in
            func send() {
                guard let chunk = waiting.popFirst() else { return }
                group.addTask {
                    let bytes = try Self.bytes(of: body, ticket.range(of: chunk))
                    do {
                        try await backend.upload(bytes, chunk: chunk, of: ticket.id)
                    } catch where Self.passes(error) && !Task.isCancelled {
                        try await Task.sleep(for: pause)
                        try await backend.upload(bytes, chunk: chunk, of: ticket.id)
                    }
                    return bytes.count
                }
            }
            for _ in 0..<Self.lanes { send() }
            while let count = try await group.next() {
                note(way, count, of: ticket)
                if try record(way.file).body != body.lastPathComponent {
                    group.cancelAll()
                    Task { await backend.dropUpload(ticket.id) }
                    throw SmallerCopy()
                }
                consider(way, ticket)
                send()
            }
        }
    }

    private static func bytes(of file: URL, _ range: Range<Int>) throws -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw UploadFailure.gone }
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let bytes = try handle.read(upToCount: range.count) ?? Data()
        guard bytes.count == range.count else { throw UploadFailure.gone }
        return bytes
    }

    private func note(_ way: Way, _ count: Int, of ticket: UploadTicket) {
        guard var pace = paces[way] else { return }
        let now = ContinuousClock.now
        pace.arrived += count
        pace.sizeSoFar += count
        if count > 0 { pace.landedAt = now }
        let whole = min(1, Double(pace.sizeSoFar) / Double(max(ticket.size, 1)))
        let rate = Self.rate(pace)
        let left = rate.map { Double(ticket.size - pace.sizeSoFar) / $0 }
        let due = pace.saidAt.map { now - $0 >= .milliseconds(100) } ?? true
        if due { pace.saidAt = now }
        paces[way] = pace
        show(
            way,
            UploadProgress(phase: .moving, fraction: pace.floor + (1 - pace.floor) * whole, secondsLeft: left),
            aloud: due)
    }

    /// Bytes a second since the upload began, once there is enough of it to say.
    private static func rate(_ pace: Pace) -> Double? {
        let spent = seconds(ContinuousClock.now - pace.began)
        guard pace.arrived > 0, spent > 0.3 else { return nil }
        return Double(pace.arrived) / spent
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func shown(_ way: Way) -> Double { board[way.file]?.fraction ?? 0 }

    private func show(_ way: Way, _ progress: UploadProgress, aloud: Bool = true) {
        guard board[way.file] != progress else { return }
        board[way.file] = progress
        guard aloud else { return }
        NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: ["id": way.file])
    }

    /// Starts on a smaller copy once the network has shown how slow it is, and only once.
    private func consider(_ way: Way, _ ticket: UploadTicket) {
        guard let slimmer, let pace = paces[way], !pace.considered, let rate = Self.rate(pace),
            Self.seconds(ContinuousClock.now - pace.began) > 1.5,
            let record = try? record(way.file), record.file.isVideo, record.size == record.file.size
        else { return }
        paces[way]?.considered = true
        guard copies[way.file] == nil else { return }
        let body = home(way.file).appendingPathComponent(record.body)
        copies[way.file] = Task {
            guard let estimate = await slimmer.estimate(body),
                SlimPlan.isWorthMaking(left: ticket.size - pace.sizeSoFar, rate: rate, estimate: estimate)
            else { return }
            let copy = home(way.file).appendingPathComponent("small.mp4")
            try? await slimmer.slim(body, to: copy)
            swap(way, ticket, to: copy)
        }
    }

    private func swap(_ way: Way, _ ticket: UploadTicket, to copy: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: copy.path)[.size] as? NSNumber)?.intValue ?? 0
        guard !Task.isCancelled, size > 0, let pace = paces[way], board[way.file]?.phase == .moving,
            SlimPlan.isWorthSending(left: ticket.size - pace.sizeSoFar, copy: size)
        else {
            try? FileManager.default.removeItem(at: copy)
            return
        }
        paces[way]?.floor = shown(way)
        change(way.file) {
            $0.body = copy.lastPathComponent
            $0.size = size
            $0.uploads = [:]
        }
    }

    private func hear(_ id: String) {
        guard let hearer, hearings[id] == nil, let record = try? record(id), record.words == nil else { return }
        let body = home(id).appendingPathComponent(record.body)
        hearings[id] = Task {
            let words = await hearer.words(in: body)
            change(id) { $0.words = words }
            hearings[id] = nil
        }
    }

    private func heard(_ id: String, within limit: Duration) async -> [SpokenLine]? {
        if let words = (try? record(id))?.words { return words.isEmpty ? nil : words }
        let deadline = ContinuousClock.now + limit
        while hearings[id] != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            if let words = (try? record(id))?.words { return words.isEmpty ? nil : words }
        }
        return nil
    }

    /// Forgets that a server has a file, because it said it no longer does.
    public func forget(_ id: String, on backend: any UploadingBackend) {
        ways[Way(file: id, place: backend.uploadPlace)] = nil
        change(id) { $0.uploads[backend.uploadPlace] = nil }
    }

    /// Takes a file off the desk: it was sent, or taken out of the message. A server that has some of
    /// a file nobody sent is told to let go of it.
    public func drop(_ id: String, on backend: (any UploadingBackend)? = nil) {
        for (way, task) in ways where way.file == id {
            task.cancel()
            ways[way] = nil
            paces[way] = nil
        }
        copies.removeValue(forKey: id)?.cancel()
        hearings.removeValue(forKey: id)?.cancel()
        if let backend, let upload = (try? record(id))?.uploads[backend.uploadPlace] {
            Task { await backend.dropUpload(upload) }
        }
        records[id] = nil
        board[id] = nil
        try? FileManager.default.removeItem(at: home(id))
    }

    private func sweepForGood() {
        guard sweeper == nil else { return }
        sweeper = Task(priority: .background) {
            while !Task.isCancelled {
                self.sweep()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Lets go of what nobody sent in two days, and of the oldest past the cap. A file on its way
    /// stays.
    public func sweep(now: Date = Date(), cap: Int = UploadDesk.cap) {
        let manager = FileManager.default
        var kept: [(id: String, at: Date, size: Int)] = []
        for home in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let id = home.lastPathComponent
            let at = (try? manager.attributesOfItem(atPath: home.appendingPathComponent("carried.json").path))?[.modificationDate]
            kept.append((id, at as? Date ?? .distantPast, Self.read(home)?.file.size ?? 0))
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for file in kept.sorted(by: { $0.at < $1.at })
        where board[file.id]?.phase != .moving && (now.timeIntervalSince(file.at) > Self.lifetime || total > cap) {
            total -= file.size
            drop(file.id)
        }
    }
}

extension PromptAttachment {
    /// A file the ``UploadDesk`` carries, named in a message in place of its bytes.
    public static func carried(_ file: CarriedFile) -> PromptAttachment {
        PromptAttachment(mime: file.mime, filename: file.name, url: CarriedFile.scheme + file.id, size: file.size)
    }

    /// The id of the file on the ``UploadDesk`` this names, if it names one.
    public var carriedID: String? {
        guard let url, url.hasPrefix(CarriedFile.scheme) else { return nil }
        return String(url.dropFirst(CarriedFile.scheme.count))
    }
}
