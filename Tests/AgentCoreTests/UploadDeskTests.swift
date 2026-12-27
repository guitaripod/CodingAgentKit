import AgentTestSupport
import Foundation
import Testing

@testable import AgentCore

/// A large file goes to the server while the person writes, and survives what networks do.
@Suite struct UploadDeskTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("upload-desk-\(UUID().uuidString)", isDirectory: true)

    private struct Offline: Error {}
    private static let offline = AgentError.connection("offline")

    private func desk(patience: Duration = .seconds(5)) -> UploadDesk {
        UploadDesk(folder: folder.appendingPathComponent("desk"), patience: patience) { _ in .milliseconds(2) }
    }

    private func source(_ size: Int, name: String = "clip.mp4") throws -> (url: URL, bytes: Data) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 >> 9) })
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return (url, bytes)
    }

    private func clean() { try? FileManager.default.removeItem(at: folder) }

    @Test func whatLandsIsWhatWasAttachedAndTheMessageOnlyNamesIt() async throws {
        defer { clean() }
        let desk = desk()
        let shelf = MockUploads(desk: desk, chunk: 1000)
        let (url, bytes) = try source(25_500)
        let file = try desk.keep(url, mime: "video/mp4")
        #expect(desk.progress(of: file.id)?.phase == .held)
        #expect(file.name == "clip.mp4" && file.size == bytes.count && file.isVideo)
        let backend = MockBackend(uploads: shelf)
        await desk.begin(file.id, on: backend)
        await desk.begin(file.id, on: backend)
        let landed = try await desk.landed(file.id, on: backend)
        #expect(shelf.file(landed.upload) == bytes)
        #expect(shelf.opened == 1)
        #expect(desk.progress(of: file.id) == UploadProgress(phase: .landed, fraction: 1))
        let attachment = PromptAttachment.carried(file)
        #expect(attachment.carriedID == file.id && attachment.data == nil && attachment.size == bytes.count)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aNetworkThatDropsCostsOnlyWhatWasInTheAir() async throws {
        defer { clean() }
        let desk = desk()
        let shelf = MockUploads(desk: desk, chunk: 1000) { call in call > 4 && call % 5 == 0 ? Self.offline : nil }
        let (url, bytes) = try source(40_000)
        let file = try desk.keep(url, mime: "video/mp4")
        let landed = try await desk.landed(file.id, on: MockBackend(uploads: shelf))
        #expect(shelf.file(landed.upload) == bytes)
        #expect(shelf.opened == 1)
        #expect(shelf.calls < 120, "\(shelf.calls)")
    }

    @Test func aServerThatIsGoneTooLongInterruptsAndBeginningAgainGoesOn() async throws {
        defer { clean() }
        let desk = desk(patience: .milliseconds(80))
        let away = Flag()
        let shelf = MockUploads(desk: desk, chunk: 1000) { call in
            if call == 12 { away.set(true) }
            return away.isSet ? Self.offline : nil
        }
        let (url, bytes) = try source(30_000)
        let file = try desk.keep(url, mime: "video/mp4")
        let backend = MockBackend(uploads: shelf)
        await #expect(throws: UploadFailure.interrupted) { try await desk.landed(file.id, on: backend) }
        let stopped = try #require(desk.progress(of: file.id))
        #expect(stopped.phase == .interrupted && stopped.fraction > 0)
        away.set(false)
        let landed = try await desk.landed(file.id, on: backend)
        #expect(shelf.file(landed.upload) == bytes && shelf.opened == 1)
    }

    @Test func anAppThatWasClosedGoesOnWhereItWas() async throws {
        defer { clean() }
        let away = Flag()
        let first = desk(patience: .milliseconds(50))
        let shelf = MockUploads(desk: first, chunk: 1000) { call in
            if call == 9 { away.set(true) }
            return away.isSet ? Self.offline : nil
        }
        let (url, bytes) = try source(30_000)
        let file = try first.keep(url, mime: "video/mp4")
        let backend = MockBackend(uploads: shelf)
        _ = try? await first.landed(file.id, on: backend)
        away.set(false)
        let landed = try await desk().landed(file.id, on: backend)
        #expect(shelf.file(landed.upload) == bytes && shelf.opened == 1)
    }

    @Test func aServerThatLostTheUploadIsSentItAgain() async throws {
        defer { clean() }
        let desk = desk()
        let shelf = MockUploads(desk: desk, chunk: 1000)
        let (url, bytes) = try source(5000)
        let file = try desk.keep(url, mime: "video/mp4")
        let backend = MockBackend(uploads: shelf)
        _ = try await desk.landed(file.id, on: backend)
        shelf.clear()
        await desk.forget(file.id, on: backend)
        let again = try await desk.landed(file.id, on: backend)
        #expect(shelf.file(again.upload) == bytes && shelf.opened == 2)
    }

    @Test func anOlderServerAndOneWithNoRoomSaySo() async throws {
        defer { clean() }
        let desk = desk()
        let (url, _) = try source(5000)
        let file = try desk.keep(url, mime: "video/mp4")
        await #expect(throws: UploadFailure.unsupported) { try await desk.landed(file.id, on: MockBackend()) }
        let full = MockUploads(desk: desk) { _ in AgentError.http(status: 507, body: #"{"error":"no room"}"#) }
        await #expect(throws: UploadFailure.refused("no room")) {
            try await desk.landed(file.id, on: MockBackend(uploads: full))
        }
        #expect(desk.progress(of: file.id)?.phase == .refused("no room"))
    }

    @Test func aFileTakenOutOfTheMessageLeavesTheDeviceAndTheServer() async throws {
        defer { clean() }
        let desk = desk()
        let shelf = MockUploads(desk: desk, chunk: 1000)
        let (url, _) = try source(5000)
        let file = try desk.keep(url, mime: "video/mp4")
        let backend = MockBackend(uploads: shelf)
        let landed = try await desk.landed(file.id, on: backend)
        await desk.drop(file.id, on: backend)
        #expect(desk.url(of: file.id) == nil && desk.progress(of: file.id) == nil)
        for _ in 0..<100 where shelf.dropped.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(shelf.dropped == [landed.upload])
        #expect(FileManager.default.fileExists(atPath: url.path))
        await #expect(throws: UploadFailure.gone) { try await desk.landed(file.id, on: backend) }
    }

    @Test func whatNobodySentLeavesAfterTwoDaysAndTheOldestPastTheCap() async throws {
        defer { clean() }
        let desk = desk()
        let first = try desk.keep(try source(3000, name: "a.mp4").url, mime: "video/mp4")
        try await Task.sleep(for: .milliseconds(20))
        let second = try desk.keep(try source(3000, name: "b.mp4").url, mime: "video/mp4")
        await desk.sweep(cap: 4000)
        #expect(desk.url(of: first.id) == nil && desk.url(of: second.id) != nil)
        await desk.sweep(now: Date().addingTimeInterval(UploadDesk.lifetime + 60))
        #expect(desk.url(of: second.id) == nil)
    }

    @Test func aSlowNetworkIsSentASmallerCopyAndTheBarNeverGoesBack() async throws {
        defer { clean() }
        let desk = desk()
        await desk.use(slimmer: Slimmer(bytes: 3000), hearer: nil)
        let shelf = MockUploads(desk: desk, chunk: 1000, pace: .milliseconds(200))
        let (url, _) = try source(900_000)
        let file = try desk.keep(url, mime: "video/mp4")
        let seen = Seen(desk, file.id)
        let landed = try await desk.landed(file.id, on: MockBackend(uploads: shelf))
        #expect(shelf.file(landed.upload)?.count == 3000)
        #expect(shelf.opened == 2)
        #expect(seen.fractions == seen.fractions.sorted())
    }

    @Test func aCopyIsOnlyMadeWhenItHalvesTheWait() {
        let copy = SlimEstimate(bytes: 40 << 20, seconds: 10)
        #expect(SlimPlan.isWorthMaking(left: 400 << 20, rate: 2_000_000, estimate: copy))
        #expect(!SlimPlan.isWorthMaking(left: 400 << 20, rate: 50_000_000, estimate: copy))
        #expect(!SlimPlan.isWorthMaking(left: 60 << 20, rate: 2_000_000, estimate: copy))
        #expect(!SlimPlan.isWorthMaking(left: 400 << 20, rate: 0, estimate: copy))
        #expect(SlimPlan.isWorthSending(left: 50, copy: 40) && !SlimPlan.isWorthSending(left: 45, copy: 40))
    }

    @Test func theWordsHeardInAVideoTravelWithItAndALateHearingIsLeftOut() async throws {
        defer { clean() }
        let desk = desk()
        await desk.use(slimmer: nil, hearer: Hearer(delay: .milliseconds(200)))
        let backend = MockBackend(uploads: MockUploads(desk: desk, chunk: 1000))
        let file = try desk.keep(try source(2000).url, mime: "video/mp4")
        #expect(try await desk.landed(file.id, on: backend).words == [SpokenLine(at: 1, text: "look here")])
        let log = try desk.keep(try source(2000, name: "a.log").url, mime: "text/plain")
        #expect(try await desk.landed(log.id, on: backend).words == nil)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set(_ value: Bool) { lock.withLock { self.value = value } }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        var fractions: [Double] { lock.withLock { values } }
        private var token: (any NSObjectProtocol)?

        init(_ desk: UploadDesk, _ id: String) {
            token = NotificationCenter.default.addObserver(
                forName: UploadDesk.didChange, object: nil, queue: nil
            ) { [weak self] note in
                guard let self, note.userInfo?["id"] as? String == id, let progress = desk.progress(of: id) else { return }
                lock.withLock { values.append(progress.fraction) }
            }
        }

        deinit { token.map(NotificationCenter.default.removeObserver) }
    }

    private struct Slimmer: ClipSlimming {
        let bytes: Int
        func estimate(_ file: URL) async -> SlimEstimate? { SlimEstimate(bytes: bytes, seconds: 0.1) }
        func slim(_ file: URL, to copy: URL) async throws { try Data(count: bytes).write(to: copy) }
    }

    private struct Hearer: ClipHearing {
        let delay: Duration
        func words(in file: URL) async -> [SpokenLine] {
            try? await Task.sleep(for: delay)
            return [SpokenLine(at: 1, text: "look here")]
        }
    }
}
