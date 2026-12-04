import Foundation
import Testing

@testable import AgentCore

@Suite("What each server is told the app can show", .serialized)
struct ClientFeaturesTests {
    private static let studio = URL(string: "http://studio.example.ts.net:4098")!
    private static let attic = URL(string: "http://attic.example.ts.net:4098")!

    /// Whether a request to this server says the app shows hosted agents' chats. Asked of the
    /// header itself, and of this one feature only: what the whole app declares belongs to
    /// whichever suite is running beside this one.
    private func tellsAgentSessions(_ config: ServerConfig) -> Bool {
        let request = try? RequestBuilder(config: config).request(.get, "status")
        let header = request?.value(forHTTPHeaderField: ClientFeatures.header) ?? ""
        return header.split(separator: ",").contains("agent-sessions")
    }

    private func forgetting(_ body: () -> Void) {
        defer { ClientFeatures.declare([], to: []) }
        body()
    }

    @Test("A feature declared to one server is told to that server and to no other")
    func declaredToOneServer() {
        forgetting {
            ClientFeatures.declare([ClientFeatures.agentSessions], to: [Self.studio])
            #expect(tellsAgentSessions(ServerConfig(baseURL: Self.studio)))
            #expect(!tellsAgentSessions(ServerConfig(baseURL: Self.attic)))
        }
    }

    @Test("A server is the same server however its address is written, and another port is another server")
    func addressSpelling() {
        forgetting {
            ClientFeatures.declare(
                [ClientFeatures.agentSessions], to: [URL(string: "http://Studio.Example.ts.net.:4098")!])
            let same = URL(string: "http://studio.example.ts.net:4098/")!
            let other = URL(string: "http://studio.example.ts.net:4096")!
            #expect(tellsAgentSessions(ServerConfig(baseURL: same)))
            #expect(!tellsAgentSessions(ServerConfig(baseURL: other)))
        }
    }

    @Test("Declaring per server again replaces what was declared per server before")
    func redeclared() {
        forgetting {
            ClientFeatures.declare([ClientFeatures.agentSessions], to: [Self.studio])
            ClientFeatures.declare([ClientFeatures.agentSessions], to: [Self.attic])
            #expect(!tellsAgentSessions(ServerConfig(baseURL: Self.studio)))
            #expect(tellsAgentSessions(ServerConfig(baseURL: Self.attic)))
        }
    }

    @Test("A feature is told once, even when the app and the server's own list both name it")
    func toldOnce() {
        forgetting {
            ClientFeatures.declare([ClientFeatures.agentSessions], to: [Self.studio])
            let told = ClientFeatures.declared(to: Self.studio) + [ClientFeatures.agentSessions]
            let merged = ServerConfig(baseURL: Self.studio, features: Array(Set(told)))
            #expect(tellsAgentSessions(merged))
            #expect(ClientFeatures.declared(to: Self.studio).filter { $0 == "agent-sessions" }.count == 1)
        }
    }

    @Test("A connection that names its own features says those, whatever the app declared")
    func connectionOverride() {
        forgetting {
            ClientFeatures.declare([ClientFeatures.agentSessions], to: [Self.studio])
            #expect(!tellsAgentSessions(ServerConfig(baseURL: Self.studio, features: [])))
            let named = ServerConfig(baseURL: Self.attic, features: [ClientFeatures.agentSessions])
            #expect(tellsAgentSessions(named))
        }
    }
}
