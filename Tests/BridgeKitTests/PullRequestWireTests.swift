import AgentCore
import Foundation
import Testing

@testable import BridgeKit

@Suite("A listing row carries the pull requests its conversation opened")
struct PullRequestWireTests {
    private func row(_ json: String) throws -> AgentSession {
        try BridgeCoding.decoder.decode(BRSummary.self, from: Data(json.utf8)).session(agentType: .claudeCode)
    }

    @Test("every word the server says is read, and the newest open one is the one a list shows")
    func reads() throws {
        let session = try row(
            #"{"id":"s1","title":"Hi","pullRequests":[{"url":"https://github.com/a/b/pull/2","repository":"a/b","number":2,"state":"merged"},{"url":"https://github.com/a/b/pull/9","repository":"a/b","number":9,"title":"Rotate","state":"open","draft":true,"checks":"failing","review":"changes"}]}"#
        )
        #expect(session.pullRequests?.count == 2)
        let open = try #require(session.openPullRequest)
        #expect(open.number == 9 && open.title == "Rotate" && open.draft)
        #expect(open.checks == .failing && open.review == .changes)
    }

    @Test("a word this client does not know reads as the quietest it does, and a broken entry costs only itself")
    func tolerates() throws {
        let session = try row(
            #"{"id":"s1","title":"Hi","pullRequests":[{"url":"https://github.com/a/b/pull/3","number":3,"state":"queued","checks":"flaky","review":"maybe"},{"number":"x"}]}"#
        )
        let only = try #require(session.pullRequests?.first)
        #expect(session.pullRequests?.count == 1)
        #expect(only.state == .closed && only.checks == nil && only.review == nil && !only.draft)
        #expect(session.openPullRequest == nil)
    }

    @Test("a server that follows none says nothing, and a row it lists has none")
    func absent() throws {
        #expect(try row(#"{"id":"s1","title":"Hi"}"#).pullRequests == nil)
        #expect(try row(#"{"id":"s1","title":"Hi","pullRequests":[]}"#).pullRequests == nil)
    }

    @Test("what a device keeps reads back the same")
    func roundTrips() throws {
        let pull = PullRequest(
            url: "https://github.com/a/b/pull/9", repository: "a/b", number: 9, state: .open, checks: .pending)
        let back = try JSONDecoder().decode(PullRequest.self, from: JSONEncoder().encode(pull))
        #expect(back == pull)
    }
}
