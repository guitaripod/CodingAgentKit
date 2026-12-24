import Foundation

/// One thing a person chose in the app, in the app's own words, and when.
///
/// A server keeps it without reading it, so what a newer app chose reaches the next one whole. Without
/// a value the choice was taken back, which is kept as well: a device that was away would otherwise
/// bring it in again.
public struct SharedChoice: Codable, Sendable, Hashable {
    public var value: String?
    /// Milliseconds since 1970 by the clock of the device that chose.
    public var at: Int

    /// The largest whole number every reader of JSON keeps exactly, and the latest a server takes.
    public static let latest = 1 << 53

    public init(value: String?, at: Int) {
        self.value = value
        self.at = at
    }

    /// Whether this one stands over `other`: the later does, and of two made in the same millisecond the
    /// one with the greater words, so every device and every server settles them alike.
    public func stands(over other: SharedChoice) -> Bool {
        at != other.at ? at > other.at : (value ?? "") > (other.value ?? "")
    }

    /// The choice made now over `held`: later than it whatever the two clocks say, or a device whose
    /// clock is slow could not change what another one chose.
    public static func made(_ value: String?, over held: SharedChoice?, now: Date = Date()) -> SharedChoice {
        let clock = Int(min(max(now.timeIntervalSince1970 * 1000, 0), Double(latest)))
        return SharedChoice(value: value, at: min(max(clock, (held?.at ?? 0) + 1), latest))
    }
}

extension [String: SharedChoice] {
    /// Folds another keeper's choices in, each key on its own. Returns whether anything changed.
    @discardableResult
    public mutating func merge(_ others: [String: SharedChoice]) -> Bool {
        var changed = false
        for (key, theirs) in others {
            if let held = self[key], !theirs.stands(over: held) { continue }
            self[key] = theirs
            changed = true
        }
        return changed
    }
}

/// A server that keeps what a person's devices share. tailscode-server does from 1.89.0, and says
/// `choices` in ``MachineStreaming/machineEvents()`` when another device changed something.
public protocol SharedChoiceKeeping: Sendable {
    /// Folds this device's copy of a shelf in and answers the shelf as the server holds it then. Nil
    /// when this server keeps none.
    func mergeChoices(_ choices: [String: SharedChoice], into shelf: String) async throws -> [String: SharedChoice]?
}
