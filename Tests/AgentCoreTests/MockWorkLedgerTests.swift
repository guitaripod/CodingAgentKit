import AgentCore
import AgentTestSupport
import Foundation
import Testing

@Suite("The mock backend's work ledger")
struct MockWorkLedgerTests {
    @Test("the mock answers the same questions")
    func mock() async throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let ledger = WorkLedger(commits: [
            WorkCommit(hash: "aaaa1111", short: "aaaa1111", subject: "One", at: at, root: "/r", sessionID: "s1", title: "A"),
            WorkCommit(hash: "bbbb2222", short: "bbbb2222", subject: "Two", at: at.addingTimeInterval(-90), root: "/r", sessionID: "s2", title: "B"),
        ])
        let mock = MockBackend(work: ledger)
        #expect(try await mock.work()?.commits.count == 2)
        #expect(try await mock.work(since: nil, limit: 9, sessionID: "s2", hash: nil)?.commits.map(\.hash) == ["bbbb2222"])
        #expect(try await mock.work(since: at, limit: 9, sessionID: nil, hash: nil)?.commits.map(\.hash) == ["aaaa1111"])
        #expect(try await mock.work(since: nil, limit: 9, sessionID: nil, hash: "bbbb")?.commits.count == 1)
        #expect(try await MockBackend().work() == nil)
    }
}
