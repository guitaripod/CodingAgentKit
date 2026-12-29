import Foundation

/// A conversation whose work its server ended to free memory, and what becomes of it.
///
/// The machine ran out of memory, the server ended the chat that held the most to keep the rest
/// alive, and the chat did not finish. It is not at work and it is not over: the server goes on with
/// it by itself once there is room (``picksUp``), or, after that has failed several times in a row,
/// leaves it to the person. Reported by a tailscode-server from 1.104.0.
public struct PendingWork: Sendable, Hashable, Codable {
    public enum Reason: String, Sendable, Hashable, Codable {
        /// Its processes were ended to free memory.
        case memory
        /// Something a later server sets work aside for.
        case other
    }

    /// When its work was ended.
    public let since: Date
    public let reason: Reason
    /// What its processes held together when they were ended, where the server measured it.
    public let bytes: Int64?
    /// Whether the server goes on with it by itself. False means it waits for the person.
    public let picksUp: Bool

    public init(since: Date, reason: Reason = .memory, bytes: Int64? = nil, picksUp: Bool = true) {
        self.since = since
        self.reason = reason
        self.bytes = bytes
        self.picksUp = picksUp
    }

    private enum CodingKeys: String, CodingKey {
        case since, reason, bytes, picksUp
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            since: try values.decode(Date.self, forKey: .since),
            reason: (try? values.decode(Reason.self, forKey: .reason)) ?? .other,
            bytes: try? values.decodeIfPresent(Int64.self, forKey: .bytes),
            picksUp: try values.decodeIfPresent(Bool.self, forKey: .picksUp) ?? false)
    }
}
