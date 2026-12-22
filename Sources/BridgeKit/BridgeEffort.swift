import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct BRRelevel: Encodable {
    let effort: String
}

struct BRRelevelAnswer: Decodable {
    let applies: String
}

extension BridgeBackend {
    /// `POST /sessions/:id/effort`, on a bridge whose `/status` says `effort: 1`.
    public func setLiveEffort(sessionID: String, effort: String) async throws -> LiveEffort {
        await learnQueueSupport()
        guard effortSupport.isSupported else { throw AgentError.unsupported("effort") }
        let body = try BridgeCoding.encoder.encode(BRRelevel(effort: effort))
        let data = try await http.send(
            builder.request(.post, "/sessions/\(sessionID)/effort", body: body))
        guard let answer = try? BridgeCoding.decoder.decode(BRRelevelAnswer.self, from: data),
            let applies = LiveEffort(rawValue: answer.applies)
        else { throw AgentError.decoding("effort") }
        return applies
    }
}
