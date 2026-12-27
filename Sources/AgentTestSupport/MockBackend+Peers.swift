import AgentCore
import Foundation

extension MockBackend: PeerHostingBackend {
    public func peerGrant(leadSession: String, leadMachine: String?, chats: [String]) async throws -> PeerGrant {
        let count = withMachine { state -> Int in
            state.peerGrants += 1
            return state.peerGrants
        }
        return PeerGrant(grant: "mock-grant-\(count)", expires: Date().addingTimeInterval(3600))
    }

    public func stopPeerRun(sessionID: String, run: String) async throws {
        withMachine { $0.stoppedPeerRuns[sessionID, default: []].insert(run) }
    }

    public func abortKeepingPeers(sessionID: String) async throws {
        try await endTurn(sessionID)
    }

    /// The runs a test or the demo stopped, as many times as it asked.
    public func stoppedPeerRuns(in sessionID: String) -> Set<String> {
        withMachine { $0.stoppedPeerRuns[sessionID] ?? [] }
    }

    /// Stopping a lead's turn stops every run of it still going, the way the bridge does.
    func stopLivePeerRuns(_ sessionID: String) {
        let listed = subagentOwners(sessionID)
        let live = listed.compactMap(\.peer).filter { !$0.state.isSettled }.map(\.run)
        guard !live.isEmpty else { return }
        withMachine { $0.stoppedPeerRuns[sessionID, default: []].formUnion(live) }
    }

    /// Summaries with each stopped run settled as stopped.
    static func stoppedPeers(_ listed: [SubagentSummary], in sessionID: String, state: inout Mutable) -> [SubagentSummary] {
        guard let stopped = state.stoppedPeerRuns[sessionID], !stopped.isEmpty else { return listed }
        return listed.map { summary in
            guard var run = summary.peer, stopped.contains(run.run), !run.state.isSettled else { return summary }
            var settled = summary
            run.state = .stopped
            run.settledAt = Date()
            run.asks = nil
            settled.peer = run
            settled.isActive = false
            return settled
        }
    }
}
