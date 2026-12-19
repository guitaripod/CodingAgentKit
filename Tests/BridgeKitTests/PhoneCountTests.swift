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
    return BridgeBackend(config: ServerConfig(baseURL: URL(string: "http://\(host):4098")!), http: http)
}

/// A bridge says how many phones carry the iOS app, which a desk reads to stop offering it.
@Suite struct PhoneCountTests {
    @Test func aBridgeSaysHowManyPhonesRegistered() async throws {
        let host = "phones.test"
        QueueBridge.named(host).publish(
            200, #"{"agent":"claude","model":"sonnet","version":"1.76.0","phones":2}"#, at: "/status")
        #expect(try await backend(host: host).health().phones == 2)
    }

    @Test func aBridgeFromBeforeSaysNothingAboutPhones() async throws {
        let host = "phones-old.test"
        QueueBridge.named(host).publish(
            200, #"{"agent":"claude","model":"sonnet","version":"1.75.0"}"#, at: "/status")
        #expect(try await backend(host: host).health().phones == nil)
    }
}
