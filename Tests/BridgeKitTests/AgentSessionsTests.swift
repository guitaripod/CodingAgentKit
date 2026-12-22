import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

/// A bridge that lists the conversations its hosted agents hold themselves says so in `/status`
/// and marks each such row, so a client can tell a chat found in opencode's own list from one the
/// bridge started.
@Suite struct AgentSessionsTests {
    private static func backend(host: String) -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DetailBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
        return BridgeBackend(config: config, http: http)
    }

    private static let rows = #"""
        [{"id":"ses_abc","title":"Found in opencode","updatedAt":"2026-12-04T09:00:00Z",
          "agent":"opencode","agentName":"opencode","model":"opencode/default","imported":true},
         {"id":"C0FFEE","title":"Started here","updatedAt":"2026-12-04T08:00:00Z","model":"opus"}]
        """#

    @Test func aBridgeThatListsAgentSessionsSaysSoAndMarksEachOne() async throws {
        let host = "agentsessions.test"
        DetailBridge.shared.publish(#"{"agents":1,"agentSessions":1}"#, at: host + "/status")
        DetailBridge.shared.publish(Self.rows, at: host + "/sessions")
        let backend = Self.backend(host: host)

        _ = try await backend.health()
        let sessions = try await backend.listSessions()

        #expect(backend.capabilities.listsAgentSessions)
        #expect(sessions.map(\.id) == ["ses_abc", "C0FFEE"])
        #expect(sessions[0].isImported == true)
        #expect(sessions[0].agentID == "opencode")
        #expect(sessions[1].isImported == nil)
    }

    @Test func aChatWhoseLatestTurnRanAtUltracodeSaysSoBesideItsLevel() async throws {
        let host = "ultracodesessions.test"
        DetailBridge.shared.publish(#"{"agents":1}"#, at: host + "/status")
        DetailBridge.shared.publish(
            #"[{"id":"U1","title":"Fan out","model":"opus","effort":"max","ultracode":true},"#
                + #"{"id":"P1","title":"Plain","model":"opus","effort":"max"}]"#,
            at: host + "/sessions")
        let backend = Self.backend(host: host)

        _ = try await backend.health()
        let sessions = try await backend.listSessions()

        #expect(sessions.map(\.ranUltracode) == [true, nil])
        #expect(sessions.map(\.reasoningEffort) == ["max", "max"])
    }

    @Test func anOlderBridgeListsOnlyItsOwn() async throws {
        let host = "noagentsessions.test"
        DetailBridge.shared.publish(#"{"agents":1}"#, at: host + "/status")
        let backend = Self.backend(host: host)

        _ = try await backend.health()

        #expect(!backend.capabilities.listsAgentSessions)
    }
}
