import Foundation

/// A folder a test writes its transcripts into, held by its suite and gone with it.
final class ScratchFolder: Sendable {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("transcript-tests-\(UUID().uuidString)", isDirectory: true)

    init() {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
