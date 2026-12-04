import AgentCore
import Foundation
import Testing

@Suite("Whose an uncommitted change is, as a bridge says it")
struct GitOwnerTests {
    @Test("an owner and the snapshot's flag are read, and an older bridge's snapshot says it could not look")
    func reads() throws {
        let newer = """
            {"root":"/r","branch":"main","ownersTraced":true,"changes":[
            {"path":"a.swift","worktree":"M","owner":{"sessionID":"s1","title":"Fix it","active":true}},
            {"path":"b.swift","worktree":"M"},
            {"path":"c.swift","worktree":"M","owner":{"title":"no id"}}]}
            """
        let snapshot = try JSONDecoder().decode(GitSnapshot.self, from: Data(newer.utf8))
        #expect(snapshot.ownersTraced)
        #expect(snapshot.changes.map(\.path) == ["a.swift", "b.swift", "c.swift"])
        #expect(snapshot.changes[0].owner == GitOwner(sessionID: "s1", title: "Fix it", active: true))
        #expect(snapshot.changes[1].owner == nil)
        #expect(snapshot.changes[2].owner == nil)
        let older = try JSONDecoder().decode(
            GitSnapshot.self, from: Data(#"{"root":"/r","changes":[{"path":"a.swift"}]}"#.utf8))
        #expect(!older.ownersTraced && older.changes[0].owner == nil)
        let again = try JSONDecoder().decode(GitSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(again == snapshot)
    }
}
