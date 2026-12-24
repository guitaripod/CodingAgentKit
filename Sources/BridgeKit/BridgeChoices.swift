import AgentCore
import Foundation

extension BridgeBackend: SharedChoiceKeeping {
    public func mergeChoices(_ choices: [String: SharedChoice], into shelf: String) async throws
        -> [String: SharedChoice]?
    {
        do {
            let body = try BridgeCoding.encoder.encode(choices)
            let data = try await http.send(builder.request(.patch, "/choices/\(shelf)", body: body))
            return try BridgeCoding.decoder.decode([String: BRLenient<SharedChoice>].self, from: data)
                .compactMapValues(\.value)
        } catch AgentError.http(let status, _) where status == 404 || status == 405 {
            return nil
        }
    }
}
