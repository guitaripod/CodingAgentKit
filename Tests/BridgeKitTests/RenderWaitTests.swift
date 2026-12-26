import AgentCore
import Foundation
import Testing

@testable import BridgeKit

@Suite struct RenderWaitTests {
    private let backend = BridgeBackend(
        config: ServerConfig(baseURL: URL(string: "http://renders.test:4098")!))

    @Test func theWaitIsAPlainGetNamingTheJobsAndThePort() async throws {
        let wait = try #require(try await backend.renderWaitRequest(for: ["a-1", "b-2"], port: 8188))
        let url = try #require(wait.request.url)
        #expect(wait.request.httpMethod == "GET")
        #expect(url.path == "/renders/wait")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "ids" }?.value == "a-1,b-2")
        #expect(query.first { $0.name == "port" }?.value == "8188")
        #expect(wait.uploadsEmptyBody == false)
        #expect(try await backend.renderWaitRequest(for: [], port: 8188) == nil)
    }

    @Test func theAnswerReadsPastTheHeartbeats() throws {
        #expect(try RenderWaitState.decode(status: 200, body: Data("\n\n{\"state\":\"ended\"}".utf8)) == .ended)
        #expect(try RenderWaitState.decode(status: 200, body: Data(#"{"state":"running"}"#.utf8)) == .running)
        #expect(try RenderWaitState.decode(status: 200, body: Data(#"{"state":"later"}"#.utf8)) == .unknown)
        #expect(throws: AgentError.self) { try RenderWaitState.decode(status: 404, body: Data()) }
        #expect(throws: AgentError.self) { try RenderWaitState.decode(status: 200, body: Data("\n".utf8)) }
    }
}
