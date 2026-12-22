import Foundation

/// When a reasoning level sent without a message is taken in
/// (``CodingAgentBackend/setLiveEffort(sessionID:effort:)``).
public enum LiveEffort: String, Sendable, Hashable, Codable {
    /// By the turn under way, at its next step: once the tools it waits on have answered and
    /// before the model is asked again.
    case nextStep = "step"
    /// By the conversation's next turn, because none is under way.
    case nextTurn = "turn"
}
