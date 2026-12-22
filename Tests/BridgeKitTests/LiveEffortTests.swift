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
    return BridgeBackend(
        config: ServerConfig(baseURL: URL(string: "http://\(host):4098")!), http: http)
}

@Suite struct LiveEffortTests {
    @Test func aBridgeThatSaysSoTakesALevelWithoutAMessage() async throws {
        let bridge = QueueBridge.named("effort-yes")
        bridge.publish(200, #"{"version":"1.82.0","queue":1,"effort":1}"#, at: "/status")
        bridge.publish(200, #"{"applies":"step"}"#, method: "POST", at: "/sessions/s1/effort")
        let backend = backend(host: "effort-yes")

        #expect(try await backend.setLiveEffort(sessionID: "s1", effort: "xhigh") == .nextStep)
        #expect(bridge.lastBody("POST", "/sessions/s1/effort")?["effort"] as? String == "xhigh")
        #expect(backend.capabilities.supportsLiveEffort)
    }

    @Test func aTurnThatIsOverTakesItNextTime() async throws {
        let bridge = QueueBridge.named("effort-turn")
        bridge.publish(200, #"{"effort":1}"#, at: "/status")
        bridge.publish(200, #"{"applies":"turn"}"#, method: "POST", at: "/sessions/s1/effort")

        #expect(try await backend(host: "effort-turn").setLiveEffort(sessionID: "s1", effort: "low") == .nextTurn)
    }

    @Test func anOlderBridgeIsNeverAsked() async throws {
        let bridge = QueueBridge.named("effort-old")
        bridge.publish(200, #"{"version":"1.81.0","queue":1}"#, at: "/status")
        let backend = backend(host: "effort-old")

        await #expect(throws: AgentError.self) {
            _ = try await backend.setLiveEffort(sessionID: "s1", effort: "high")
        }
        #expect(bridge.hits("POST", "/sessions/s1/effort") == 0)
        #expect(!backend.capabilities.supportsLiveEffort)
    }

    @Test func anAnswerItCannotReadIsAnError() async throws {
        let bridge = QueueBridge.named("effort-odd")
        bridge.publish(200, #"{"effort":1}"#, at: "/status")
        bridge.publish(200, #"{"applies":"someday"}"#, method: "POST", at: "/sessions/s1/effort")

        await #expect(throws: AgentError.self) {
            _ = try await backend(host: "effort-odd").setLiveEffort(sessionID: "s1", effort: "high")
        }
    }
}
