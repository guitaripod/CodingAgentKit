import AgentCore
import Testing

@testable import BridgeKit

@Suite struct WireModelTests {
    private func wire(_ provider: String, _ id: String, isAgent: Bool = false) -> String {
        BridgeBackend.wireModel(ModelSelection(providerID: provider, modelID: id), isAgent: isAgent)
    }

    @Test func claudeKeepsItsOwnIdAndAnAgentItsPrefix() {
        #expect(wire("anthropic", "opus") == "opus")
        #expect(wire("hermes", "hermes-4", isAgent: true) == "hermes/hermes-4")
        #expect(wire("opencode", "anthropic/claude-opus-5-5", isAgent: true) == "opencode/anthropic/claude-opus-5-5")
    }
}
