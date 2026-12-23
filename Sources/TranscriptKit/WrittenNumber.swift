import Foundation

/// A number as a transcript holds it, nil where it cannot be what it says it is.
///
/// Other programs write those files, and a person can edit one. A count nobody ever reached runs over
/// in the first sum it goes into and a length of time without an end is no whole number of seconds,
/// and either of them stops the app that reads the file, at every launch.
enum WrittenNumber {
    private static let mostCounted = 1_000_000_000_000
    private static let longest: Double = 100 * 365 * 24 * 3600 * 1000

    static func count(_ value: Any?) -> Int? {
        (value as? Int).flatMap { (0...mostCounted).contains($0) ? $0 : nil }
    }

    static func milliseconds(_ value: Any?) -> Double? {
        (value as? Double).flatMap { (0...longest).contains($0) ? $0 : nil }
    }
}
