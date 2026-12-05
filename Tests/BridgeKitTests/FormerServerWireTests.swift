import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

/// What a bridge is asked about the server an agent used to be reached through: to turn its
/// service off, and for its own password against the former server's.
@Suite(.serialized) struct FormerServerWireTests {
    private static func backend() -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WaitBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        return BridgeBackend(config: ServerConfig(baseURL: URL(string: "http://former.test:4098")!), http: http)
    }

    @Test func aRetiredServerIsReadAsTheBridgeSaysIt() async throws {
        WaitBridge.shared.publish(200, #"{"agent":"opencode","state":"off"}"#, at: "/former-servers/opencode/retire")
        #expect(try await Self.backend().retireFormerServer(of: "opencode") == .off)
        WaitBridge.shared.publish(200, #"{"agent":"omp","state":"kept"}"#, at: "/former-servers/omp/retire")
        let kept = try await Self.backend().retireFormerServer(of: "omp")
        #expect(kept == .kept)
        #expect(kept?.isSettled == true)
        #expect(FormerServerState.running.isSettled == false)
        #expect(FormerServerState.busy.isSettled == false)
    }

    @Test func aServerInTheMiddleOfATurnIsReadAsBusyAndNotSettled() async throws {
        WaitBridge.shared.publish(200, #"{"agent":"omp","state":"busy"}"#, at: "/former-servers/omp/retire")
        let busy = try await Self.backend().retireFormerServer(of: "omp")
        #expect(busy == .busy)
        #expect(busy?.isSettled == false)
    }

    @Test func aBridgeFromBeforeTheRouteCannotRetire() async throws {
        WaitBridge.shared.publish(404, nil, at: "/former-servers/opencode/retire")
        #expect(try await Self.backend().retireFormerServer(of: "opencode") == nil)
    }

    @Test func aBridgeThatDoesNotHostTheAgentYetRefusesAndThatIsAnError() async throws {
        WaitBridge.shared.publish(409, #"{"error":"not hosted"}"#, at: "/former-servers/opencode/retire")
        await #expect(throws: AgentError.self) {
            _ = try await Self.backend().retireFormerServer(of: "opencode")
        }
    }

    @Test func aProofTakenIsAnsweredWithTheKey() async throws {
        WaitBridge.shared.publish(200, #"{"key":"bridge-secret"}"#, at: "/pairing/former")
        #expect(try await Self.backend().key(provingFormerPassword: "old", of: "opencode") == "bridge-secret")
    }

    @Test(arguments: [401, 403, 404, 429])
    func aProofNotTakenIsNoKey(status: Int) async throws {
        WaitBridge.shared.publish(status, #"{"error":"refused"}"#, at: "/pairing/former")
        #expect(try await Self.backend().key(provingFormerPassword: "old", of: "opencode") == nil)
    }

    @Test func aMachineThatDoesNotAnswerIsAnErrorAndNotARefusal() async throws {
        WaitBridge.shared.publishTransportFailure(at: "/pairing/former")
        await #expect(throws: (any Error).self) {
            _ = try await Self.backend().key(provingFormerPassword: "old", of: "opencode")
        }
    }
}
