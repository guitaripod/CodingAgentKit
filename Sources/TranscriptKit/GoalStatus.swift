import Foundation

/// A `/goal` — Claude Code's session-scoped stop-hook condition — as recorded in the transcript.
///
/// The CLI appends a `goal_status` attachment when a goal is set (`met: false`), cleared
/// (`met: true`), or achieved (`met: true` plus the judge's reasoning and turn stats). Its own
/// `findGoalToRestore` reads the *last* such record and resumes the condition unless it is met or
/// failed, which is why a goal survives the bridge respawning `claude -p --resume` per message.
/// ``isActive`` reproduces that rule exactly.
public struct GoalStatus: Codable, Sendable, Equatable {
    public var condition: String
    public var met: Bool
    public var failed: Bool?
    public var reason: String?
    public var iterations: Int?
    public var durationMs: Double?
    public var tokens: Int?
    public var updatedAt: Date?

    public var isActive: Bool { !met && failed != true }

    public init?(attachment: [String: Any], timestamp: Date?) {
        guard attachment["type"] as? String == "goal_status",
            let condition = attachment["condition"] as? String, !condition.isEmpty
        else { return nil }
        self.condition = condition
        met = attachment["met"] as? Bool ?? false
        failed = attachment["failed"] as? Bool
        reason = attachment["reason"] as? String
        iterations = WrittenNumber.count(attachment["iterations"])
        durationMs = WrittenNumber.milliseconds(attachment["durationMs"])
        tokens = WrittenNumber.count(attachment["tokens"])
        updatedAt = timestamp
    }
}
