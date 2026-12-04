import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import ClaudeCodeKit

private func backend(host: String) -> ClaudeCodeBackend {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [QueueBridgeProtocol.self]
    let http = HTTPClient(session: URLSession(configuration: configuration))
    let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
    return ClaudeCodeBackend(config: config, agentType: .claudeCode, http: http)
}

private let agentModels = """
    [{"id":"omp/local/small","name":"Small","provider":"omp","providerName":"Oh My Pi"},
     {"id":"omp/local/big","name":"Big","provider":"omp","providerName":"Oh My Pi"}]
    """

/// A bridge on a machine without Claude Code works through the agents it hosts, and one that
/// took over from an earlier server says which conversation each of that server's ids was.
@Suite struct NoClaudeMachineTests {
    @Test func aBridgeWithoutClaudeCodeOffersOnlyItsAgentsModels() async throws {
        let host = "no-claude.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(
            200, #"{"agent":"claude","model":"omp/local/small","version":"1.48.0","agents":1,"claudeInstalled":false}"#,
            at: "/status")
        bridge.publish(200, agentModels, at: "/agents/models")
        let backend = backend(host: host)
        let health = try await backend.health()
        #expect(health.hasClaudeCode == false)
        let models = try await backend.availableModels()
        #expect(models.map(\.id) == ["omp/local/small", "omp/local/big"])
        #expect(try await backend.defaultModel() == models.first?.selection)
    }

    @Test func aBridgeThatSaysNothingIsTakenToHaveClaudeCode() async throws {
        let host = "has-claude.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"agent":"claude","model":"sonnet","version":"1.47.0","agents":1}"#, at: "/status")
        bridge.publish(200, agentModels, at: "/agents/models")
        let backend = backend(host: host)
        #expect(try await backend.health().hasClaudeCode)
        let models = try await backend.availableModels()
        #expect(models.count == ClaudeCodeBackend.models.count + 2)
        #expect(models.first?.id == ClaudeCodeBackend.models.first?.id)
        #expect(try await backend.defaultModel()?.modelID == ClaudeCodeBackend.models.first?.id)
    }

    @Test func formerIDsAreReadAndAnOlderBridgeHasNone() async throws {
        let host = "former-ids.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"CHAT-A":"omp-a","CHAT-B":"omp-a"}"#, at: "/agents/omp/former-ids")
        let backend = backend(host: host)
        #expect(try await backend.formerIDs(of: "omp") == ["CHAT-A": "omp-a", "CHAT-B": "omp-a"])
        #expect(try await backend.formerIDs(of: "opencode") == [:])
    }
}
