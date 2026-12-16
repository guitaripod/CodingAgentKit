import Foundation

public protocol ComposerPredictionBackend: CodingAgentBackend {
    /// The bridge's ghosted guess at the person's next message, or nil when it stays silent:
    /// no warm prediction model, a skip, a busy or failed ask, or a bridge too old for the route.
    func composerPrediction(sessionID: String) async throws -> String?
}
