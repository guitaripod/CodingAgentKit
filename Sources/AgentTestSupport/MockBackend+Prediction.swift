import AgentCore
import Foundation

extension MockBackend: ComposerPredictionBackend {
    public func composerPrediction(sessionID: String) async throws -> String? {
        let messages = try await messages(for: sessionID)
        guard let last = messages.last, last.role == .assistant, !last.isStreaming else { return nil }
        return "Run the tests and show me the result."
    }
}
