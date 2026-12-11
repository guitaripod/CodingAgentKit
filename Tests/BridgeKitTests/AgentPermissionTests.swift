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
    let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
    return BridgeBackend(config: config, http: http)
}

private func frame(_ json: String) -> SSEvent { SSEvent(id: nil, type: nil, data: json) }

private func ask(_ id: String, _ title: String) -> String {
    #"{"id":"\#(id)","title":"\#(title)","tool":"Bash","toolCallID":"call-\#(id)","offers":["once","always","reject"],"askedAt":"2026-12-04T10:00:00Z"}"#
}

/// Leave a hosted agent asks for reaches a client as the cards it already draws: the bridge's
/// whole list becomes each ask that came and each that went, the session read answers the list
/// after a reconnect, and the answer goes back to the bridge.
@Suite struct AgentPermissionTests {
    @Test func aListOfAsksIsToldAsWhatCameAndWhatWent() {
        var decoder = BridgeEventDecoder()
        let first = decoder.events(
            frame(#"{"type":"permissions","permissions":[\#(ask("a", "echo one"))]}"#), sessionID: "s1")
        guard case .permission(let request)? = first.first, first.count == 1 else {
            Issue.record("expected one ask, got \(first)")
            return
        }
        #expect(request == PermissionRequest(id: "a", sessionID: "s1", title: "echo one", toolName: "Bash"))

        let second = decoder.events(
            frame(#"{"type":"permissions","permissions":[\#(ask("b", "echo two"))]}"#), sessionID: "s1")
        #expect(second.count == 2)
        guard case .permissionResolved(let gone)? = second.first, case .permission(let came)? = second.last
        else {
            Issue.record("expected one gone and one come, got \(second)")
            return
        }
        #expect(gone == "a")
        #expect(came.id == "b")

        let same = decoder.events(
            frame(#"{"type":"permissions","permissions":[\#(ask("b", "echo two"))]}"#), sessionID: "s1")
        #expect(same.isEmpty)

        let none = decoder.events(frame(#"{"type":"permissions","permissions":[]}"#), sessionID: "s1")
        guard case .permissionResolved(let last)? = none.first, none.count == 1 else {
            Issue.record("expected the last ask gone, got \(none)")
            return
        }
        #expect(last == "b")
    }

    @Test func everyOtherFrameIsTheOneEventItAlwaysWas() {
        var decoder = BridgeEventDecoder()
        let events = decoder.events(frame(#"{"type":"status","status":"running"}"#), sessionID: "s1")
        guard case .status(.running)? = events.first, events.count == 1 else {
            Issue.record("expected running, got \(events)")
            return
        }
        #expect(decoder.events(frame(#"{"type":"something-new"}"#), sessionID: "s1").isEmpty)
    }

    @Test func aBridgeThatHoldsAsksSaysSoAndAnswersThemWithTheConversation() async throws {
        let host = "permissions-held.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"agents":1,"permissions":1}"#, at: "/status")
        bridge.publish(
            200, #"{"id":"s1","title":"t","messages":[],"permissions":[\#(ask("a", "echo one"))]}"#,
            at: "/sessions/s1")
        bridge.publish(200, #"{"id":"s2","title":"t","messages":[]}"#, at: "/sessions/s2")
        let backend = backend(host: host)
        _ = try await backend.health()

        #expect(backend.capabilities.supportsPermissions)
        let asking = try await backend.transcript(for: "s1")
        #expect(asking.permissions == [PermissionRequest(id: "a", sessionID: "s1", title: "echo one", toolName: "Bash")])
        let quiet = try await backend.transcript(for: "s2")
        #expect(quiet.permissions == [])
    }

    @Test func anOlderBridgeSaysNothingAboutAsks() async throws {
        let host = "permissions-none.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"agents":1}"#, at: "/status")
        bridge.publish(200, #"{"id":"s1","title":"t","messages":[]}"#, at: "/sessions/s1")
        let backend = backend(host: host)
        _ = try await backend.health()

        #expect(!backend.capabilities.supportsPermissions)
        #expect(try await backend.transcript(for: "s1").permissions == nil)
    }

    @Test func anAnswerGoesToTheBridgeAndOneNobodyIsAskingAnyMoreIsNoFailure() async throws {
        let host = "permissions-answer.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(200, #"{"ok":true}"#, method: "POST", at: "/sessions/s1/permissions/a")
        bridge.publish(
            404, #"{"error":"Nothing is asking that any more."}"#, method: "POST",
            at: "/sessions/s1/permissions/gone")
        bridge.publish(
            404, #"{"error":"No such conversation."}"#, method: "POST", at: "/sessions/nope/permissions/a")
        let backend = backend(host: host)

        try await backend.respond(to: PermissionRequest(id: "a", sessionID: "s1"), decision: .always)
        #expect(bridge.lastBody("POST", "/sessions/s1/permissions/a")?["decision"] as? String == "always")

        try await backend.respond(to: PermissionRequest(id: "gone", sessionID: "s1"), decision: .once)
        #expect(bridge.hits("POST", "/sessions/s1/permissions/gone") == 1)

        await #expect(throws: AgentError.self) {
            try await backend.respond(to: PermissionRequest(id: "a", sessionID: "nope"), decision: .reject)
        }
    }

    @Test func aHostedAgentsConversationTakesTheAgentsOwnCommands() async throws {
        let host = "agent-commands.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(
            200, #"[{"name":"init","description":"guided setup","source":"agent","scope":"opencode"},{"name":"compact","description":"sum up","argumentHint":"[focus]","source":"agent","scope":"opencode"}]"#,
            at: "/agents/opencode/commands")
        bridge.publish(200, #"[{"name":"goal","description":"keep going","source":"builtin"}]"#, at: "/commands")
        let backend = backend(host: host)

        let agents = try await backend.availableCommands(directory: "/repo", agentID: "opencode")
        #expect(agents.map(\.name) == ["init", "compact"])
        #expect(agents.map(\.source) == [.agent, .agent])
        #expect(agents.last?.argumentHint == "[focus]")
        #expect(agents.first?.scope == "opencode")

        let own = try await backend.availableCommands(directory: "/repo", agentID: nil)
        #expect(own.map(\.name) == ["goal"])
        #expect(try await backend.availableCommands(directory: nil, agentID: "hermes").isEmpty)
    }

    @Test func aMessageCarriesTheWayOfWorkingItChose() async throws {
        let host = "agent-mode.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(202, #"{"ok":true,"queued":false}"#, method: "POST", at: "/sessions/s1/message")
        let backend = backend(host: host)

        try await backend.send(SendPrompt(text: "plan it", agent: "plan"), to: "s1")
        #expect(bridge.lastBody("POST", "/sessions/s1/message")?["mode"] as? String == "plan")
        try await backend.send(SendPrompt(text: "go"), to: "s1")
        #expect(bridge.lastBody("POST", "/sessions/s1/message")?["mode"] == nil)
    }

    @Test func aMessageCarriesTheReplyStyleItNamesOrTheAppsOwn() async throws {
        let host = "reply-style.test"
        let bridge = QueueBridge.named(host)
        bridge.publish(202, #"{"ok":true,"queued":false}"#, method: "POST", at: "/sessions/s1/message")
        let backend = backend(host: host)
        defer { ReplyStyleSource.set(nil) }

        try await backend.send(SendPrompt(text: "go"), to: "s1")
        #expect(bridge.lastBody("POST", "/sessions/s1/message")?["replyStyle"] == nil)
        ReplyStyleSource.set { $0 == "s1" ? "One line." : nil }
        try await backend.send(SendPrompt(text: "go"), to: "s1")
        #expect(bridge.lastBody("POST", "/sessions/s1/message")?["replyStyle"] as? String == "One line.")
        try await backend.send(SendPrompt(text: "go", replyStyle: ""), to: "s1")
        #expect(bridge.lastBody("POST", "/sessions/s1/message")?["replyStyle"] as? String == "")
    }

    @Test func anAgentsRowListsTheWaysItWorks() throws {
        let row = #"{"id":"opencode","name":"opencode","source":"found","added":true,"state":"ready","modes":[{"id":"build","name":"Build"},{"id":"plan","name":"Plan","description":"Read-only"}],"currentMode":"build"}"#
        let agent = try BridgeCoding.decoder.decode(MachineAgent.self, from: Data(row.utf8))
        #expect(agent.modes.map(\.id) == ["build", "plan"])
        #expect(agent.currentMode == "build")
        let bare = #"{"id":"hermes","name":"Hermes","source":"found","added":true,"state":"ready"}"#
        #expect(try BridgeCoding.decoder.decode(MachineAgent.self, from: Data(bare.utf8)).modes.isEmpty)
    }
}
