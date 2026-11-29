import AgentCore
import Testing

@testable import ClaudeCodeKit

@Suite struct WireModelTests {
    private func wire(_ provider: String, _ id: String, _ agent: AgentType, isAgent: Bool = false) -> String {
        ClaudeCodeBackend.wireModel(
            ModelSelection(providerID: provider, modelID: id), agentType: agent, isAgent: isAgent)
    }

    @Test func ohMyPiIsToldWhichProviderPays() {
        #expect(wire("xai-oauth", "grok-4.7", .omp) == "xai-oauth/grok-4.7")
        #expect(wire("opencode-go", "grok-4.7", .omp) == "opencode-go/grok-4.7")
        #expect(wire("server", "grok-4.7", .omp) == "grok-4.7")
        #expect(wire("", "grok-4.7", .omp) == "grok-4.7")
    }

    @Test func claudeKeepsItsOwnIdAndAnAgentItsPrefix() {
        #expect(wire("anthropic", "opus", .claudeCode) == "opus")
        #expect(wire("hermes", "hermes-4", .claudeCode, isAgent: true) == "hermes/hermes-4")
    }
}
