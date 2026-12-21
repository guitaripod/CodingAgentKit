import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

private func backend(host: String) -> BridgeBackend {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [QueueBridgeProtocol.self]
    let http = HTTPClient(session: URLSession(configuration: configuration))
    let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
    return BridgeBackend(config: config, http: http)
}

private let agentModels = """
    [{"id":"omp/local/small","name":"Small","provider":"omp","providerName":"Oh My Pi"},
     {"id":"omp/local/big","name":"Big","provider":"omp","providerName":"Oh My Pi",
      "family":"Qwen4-35B-A3B-Optimus-Crime"}]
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
        #expect(models.map(\.family) == [nil, "Qwen4-35B-A3B-Optimus-Crime"])
        #expect(try await backend.defaultModel() == models.first?.selection)
    }

    @Test func aCatalogRowCarriesItsProvidersRefusal() async throws {
        let host = "refused.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(
            200, #"{"agent":"claude","model":"omp/x","version":"1.73.0","agents":1,"claudeInstalled":false}"#,
            at: "/status")
        bridge.publish(
            200,
            #"[{"id":"opencode-go/glm-5.3","name":"GLM-5.3","provider":"opencode","providerName":"opencode","agent":true,"refusal":{"kind":"balance","provider":"opencode-go","providerName":"OpenCode Go","resetsAt":"2027-01-01T08:42:02Z","at":"2026-12-18T05:42:02Z","words":"OpenCode Go has no balance."}},{"id":"xai/grok-5","name":"Grok 5","provider":"opencode","providerName":"opencode","agent":true,"refusal":{"kind":"newKind","at":"2026-12-18T05:42:02Z","words":"Something new."}},{"id":"opencode/flint-free","name":"Flint","provider":"opencode","providerName":"opencode","agent":true},{"id":"opencode/nova-free","name":"Nova","provider":"opencode","providerName":"opencode","agent":true,"refusal":{"kind":"free","provider":"opencode","providerName":"OpenCode Zen","at":"2026-12-18T05:42:02Z","words":"OpenCode Zen's free models have reached their usage limit."}}]"#,
            at: "/agents/models")
        let models = try await backend(host: host).availableModels()
        #expect(models[0].refusal?.kind == .balance)
        #expect(models[0].refusal?.providerName == "OpenCode Go")
        #expect(models[0].refusal?.resetsAt != nil)
        #expect(models[1].refusal?.kind == .other)
        #expect(models[1].refusal?.words == "Something new.")
        #expect(models[2].refusal == nil)
        #expect(models[3].refusal?.kind == .free)
        #expect(models[3].refusal?.blocks == true)
    }

    @Test func aBridgeThatSaysNothingIsTakenToHaveClaudeCode() async throws {
        let host = "has-claude.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"agent":"claude","model":"sonnet","version":"1.47.0","agents":1}"#, at: "/status")
        bridge.publish(200, agentModels, at: "/agents/models")
        let backend = backend(host: host)
        #expect(try await backend.health().hasClaudeCode)
        let models = try await backend.availableModels()
        #expect(models.count == BridgeBackend.models.count + 2)
        #expect(models.first?.id == BridgeBackend.models.first?.id)
        #expect(try await backend.defaultModel()?.modelID == BridgeBackend.models.first?.id)
    }

    @Test func aMachineIsAskedWhatItHostsBeforeItsModelsAreListed() async throws {
        let host = "asked-first.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"agent":"claude","model":"sonnet","version":"1.50.0","agents":1}"#, at: "/status")
        bridge.publish(200, agentModels, at: "/agents/models")
        let models = try await backend(host: host).availableModels()
        #expect(models.count == BridgeBackend.models.count + 2, "no health check came first, and none was needed")
        #expect(bridge.hits("GET", "/status") == 1)
    }

    @Test func aMachineThatCannotBeAskedDoesNotAnswerWithClaudesShortlistAlone() async throws {
        let asleep = "asleep.test"
        QueueBridge.named(asleep).publishTransportFailure(at: "/status")
        QueueBridge.named(asleep).publishTransportFailure(at: "/health")
        await #expect(throws: (any Error).self) { try await backend(host: asleep).availableModels() }

        let dropped = "dropped.test"
        let bridge = QueueBridge.named(dropped)
        bridge.publish(200, #"{"agent":"claude","model":"sonnet","version":"1.50.0","agents":1}"#, at: "/status")
        bridge.publishTransportFailure(at: "/agents/models")
        await #expect(throws: (any Error).self) { try await backend(host: dropped).availableModels() }
    }

    @Test func aBridgeTooOldToSayWhatItHostsListsClaudesShortlist() async throws {
        let host = "silent.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, "ok", at: "/health")
        let backend = backend(host: host)
        #expect(try await backend.availableModels().map(\.id) == BridgeBackend.models.map(\.id))
        #expect(try await backend.availableModels().count == BridgeBackend.models.count)
        #expect(bridge.hits("GET", "/health") == 1, "asked once, not before every list")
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
