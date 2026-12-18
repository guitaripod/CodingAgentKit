import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private struct BRPeerGrantAsk: Encodable {
    let leadSession: String
    let leadMachine: String?
}

/// Model peers on a bridge (tailscode-server 1.72): the leave a lead on another server asks this
/// one for, and the ■ on a run's card.
extension BridgeBackend: PeerHostingBackend {
    public func peerGrant(leadSession: String, leadMachine: String?) async throws -> PeerGrant {
        let body = try BridgeCoding.encoder.encode(BRPeerGrantAsk(leadSession: leadSession, leadMachine: leadMachine))
        let data = try await http.send(builder.request(.post, "/peers/grant", body: body))
        do {
            return try BridgeCoding.decoder.decode(PeerGrant.self, from: data)
        } catch {
            throw AgentError.decoding("peer grant: \(error)")
        }
    }

    public func stopPeerRun(sessionID: String, run: String) async throws {
        let escaped = run.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["#", "/"])) ?? run
        _ = try await http.send(builder.request(.post, "/sessions/\(sessionID)/peers/\(escaped)/stop"))
    }

    public func abortKeepingPeers(sessionID: String) async throws {
        _ = try await http.send(
            builder.request(.post, "/sessions/\(sessionID)/abort", query: [URLQueryItem(name: "peers", value: "keep")]))
    }
}
