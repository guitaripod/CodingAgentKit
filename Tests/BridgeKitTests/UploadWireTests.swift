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

@Suite struct UploadWireTests {
    @Test func aMessageNamesTheUploadAndCarriesNoBytes() async throws {
        let bridge = QueueBridge.named("upload-yes")
        bridge.publish(200, #"{"version":"1.94.0","queue":1,"uploads":1}"#, at: "/status")
        bridge.publish(200, #"{"id":"u1","size":5,"chunk":1048576,"missing":[0]}"#, method: "POST", at: "/uploads")
        bridge.publish(200, #"{"left":0}"#, method: "PUT", at: "/uploads/u1/0")
        bridge.publish(202, #"{"queued":false}"#, method: "POST", at: "/sessions/s1/message")
        let backend = backend(host: "upload-yes")
        _ = try await backend.health()
        #expect(backend.capabilities.supportsUploads)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data("video".utf8).write(to: source)
        let file = try UploadDesk.shared.keep(source, name: "clip.mp4", mime: "video/mp4", moving: true)
        try await backend.send(
            SendPrompt(text: "look", attachments: [.carried(file), PromptAttachment(mime: "image/png", data: Data([1]))]),
            to: "s1")
        await UploadDesk.shared.drop(file.id)

        #expect(bridge.lastBody("POST", "/uploads")?["name"] as? String == "clip.mp4")
        #expect(bridge.lastBody("POST", "/uploads")?["size"] as? Int == 5)
        #expect(bridge.hits("PUT", "/uploads/u1/0") == 1)
        let sent = try #require(
            bridge.lastBody("POST", "/sessions/s1/message")?["attachments"] as? [[String: Any]])
        #expect(sent.count == 2)
        #expect(sent[0]["upload"] as? String == "u1" && sent[0]["dataBase64"] == nil)
        #expect(sent[1]["dataBase64"] as? String == "AQ==" && sent[1]["upload"] == nil)
    }

    @Test func anOlderBridgeSaysNothingOfUploads() async throws {
        let bridge = QueueBridge.named("upload-old")
        bridge.publish(200, #"{"version":"1.93.0","queue":1}"#, at: "/status")
        let backend = backend(host: "upload-old")
        _ = try await backend.health()
        #expect(!backend.capabilities.supportsUploads)
    }
}
