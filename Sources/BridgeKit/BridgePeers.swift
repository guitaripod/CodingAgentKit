import AgentCore
import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private struct BRPeerGrantAsk: Encodable {
    let leadSession: String
    let leadMachine: String?
    let chats: [String]?
}

/// Model peers on a bridge (tailscode-server 1.72): the leave a lead on another server asks this
/// one for, and the ■ on a run's card.
extension BridgeBackend: PeerHostingBackend {
    public func peerGrant(leadSession: String, leadMachine: String?, chats: [String]) async throws -> PeerGrant {
        let body = try BridgeCoding.encoder.encode(
            BRPeerGrantAsk(leadSession: leadSession, leadMachine: leadMachine, chats: chats.isEmpty ? nil : chats))
        let data = try await http.send(builder.request(.post, "/peers/grant", body: body))
        do {
            return try BridgeCoding.decoder.decode(PeerGrant.self, from: data)
        } catch {
            throw AgentError.decoding("peer grant: \(error)")
        }
    }

    /// The run's `#` goes as it is: the request builder writes the path as one component and
    /// percent-encodes it once, and encoding it here as well sent `%2523`, which named no run.
    public func stopPeerRun(sessionID: String, run: String) async throws {
        _ = try await http.send(builder.request(.post, "/sessions/\(sessionID)/peers/\(run)/stop"))
    }

    public func abortKeepingPeers(sessionID: String) async throws {
        try await stopTurn(
            sessionID,
            builder.request(.post, "/sessions/\(sessionID)/abort", query: [URLQueryItem(name: "peers", value: "keep")]))
    }
}
