import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

@Suite("A board row as tailscode-server reads it", .serialized)
struct LiveActivityBoardTests {
    private static func backend() -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WaitBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://boards.test:4098")!)
        return BridgeBackend(config: config, http: http)
    }

    private static let row = LiveActivityRegistration(
        token: "board", environment: "production", startedAt: Date(timeIntervalSince1970: 0),
        title: "Fix it", deviceID: "D1")

    @Test("A server that pushes boards takes the row")
    func taken() async throws {
        WaitBridge.shared.publish(200, #"{"ok":true}"#, at: "/sessions/s1/live-activity/board")
        #expect(try await Self.backend().registerLiveActivityRow(Self.row, for: "s1"))
    }

    @Test("A server from before boards says so with a 404, which is not a failure")
    func older() async throws {
        WaitBridge.shared.publish(404, nil, at: "/sessions/s2/live-activity/board")
        #expect(try await Self.backend().registerLiveActivityRow(Self.row, for: "s2") == false)
    }

    @Test("A starter for a board says so, and one for cards sends the body every bridge reads")
    func starter() throws {
        let board = LiveActivityStarter(
            token: "s", deviceID: "D1", profileID: "p", profileName: "studio", follows: true,
            board: true)
        let data = try BridgeCoding.encoder.encode(board)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["board"] as? Bool == true)
        let cards = LiveActivityStarter(
            token: "s", deviceID: "D1", profileID: "p", profileName: "studio", follows: true)
        let plain = try BridgeCoding.encoder.encode(cards)
        let plainObject = try #require(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        #expect(plainObject["board"] == nil)
    }
}
