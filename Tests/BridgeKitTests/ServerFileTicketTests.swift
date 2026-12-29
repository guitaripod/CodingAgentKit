import AgentCore
import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@testable import BridgeKit

/// A stand-in bridge for the ticket route: a new one answers with a URL, one that cannot read the
/// file says so in JSON, and one from before tickets answers 404 with nothing.
final class TicketBridgeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let sent = request.httpBody ?? request.httpBodyStream.map(Self.drain) ?? Data()
        TicketBridge.shared.record(sent, features: request.value(forHTTPHeaderField: ClientFeatures.header))
        let (status, body) = TicketBridge.shared.answer(host: url.host ?? "", path: url.path)
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func drain(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

final class TicketBridge: @unchecked Sendable {
    static let shared = TicketBridge()
    private let lock = NSLock()
    private var bodies: [Data] = []
    private var features: [String?] = []

    func record(_ body: Data, features value: String?) {
        lock.withLock {
            bodies.append(body)
            features.append(value)
        }
    }

    var lastBody: [String: String]? {
        lock.withLock { bodies.last.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } }
    }

    var lastFeatures: String? { lock.withLock { features.last ?? nil } }

    func answer(host: String, path: String) -> (Int, String) {
        if path == "/files/model" { return modelAnswer(host: host) }
        guard path == "/files/ticket" else { return (404, "") }
        switch host {
        case "new.test":
            return (200, #"{"url":"/files/raw?ticket=abc123","size":42,"mime":"video/mp4"}"#)
        case "convert.test":
            return (422, #"{"error":"cannot convert","reason":"no ffmpeg"}"#)
        case "missing.test":
            return (404, #"{"error":"not readable"}"#)
        default:
            return (404, "")
        }
    }
}

extension TicketBridge {
    fileprivate func modelAnswer(host: String) -> (Int, String) {
        switch host {
        case "new.test":
            return (
                200,
                #"""
                {"model":{"url":"/files/raw?ticket=m1","size":900,"mime":"model/vnd.usdz+zip"},
                 "still":{"url":"/files/raw?ticket=s1","size":80,"mime":"image/jpeg"},"clear":false,
                 "camera":{"from":[3.6,3,4.4],"at":[0,1,0],"up":[0,1,0],"angle":30.2},
                 "light":{"lamps":[
                    {"at":[4,6,-1],"light":[80,78,70],"width":0.2,"shadow":true},
                    {"at":[0,5,0],"light":[9,9,9],"width":0,"facing":[0,-1,0],"cone":[0.5,0.7]},
                    {"at":[0,5],"light":[9,9,9],"width":0}],
                  "room":[0.05,0.05,0.06],"film":"filmic","exposure":-0.5},
                 "size":[4.4,2,4.4],"middle":[0,1,0],"parts":6,"triangles":7288,"thinned":false,
                 "whole":true,"seconds":2.5,"names":{"root/Teapot_Lid":"Teapot Lid"},"later":[1]}
                """#
            )
        case "bare.test":
            return (200, #"{"model":{"url":"/files/raw?ticket=m1"},"camera":{"from":[1],"at":[],"up":[],"angle":0},"light":{"lamps":[],"room":[1]},"seconds":0}"#)
        case "convert.test": return (422, #"{"error":"cannot show","reason":"no-blender"}"#)
        case "strange.test": return (422, #"{"error":"cannot show","reason":"later-reason"}"#)
        case "missing.test": return (404, #"{"error":"not readable"}"#)
        default: return (404, "")
        }
    }
}

@Suite(.serialized) struct ServerFileTicketTests {
    private static func backend(_ host: String) -> BridgeBackend {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TicketBridgeProtocol.self]
        let http = HTTPClient(session: URLSession(configuration: configuration))
        let config = ServerConfig(baseURL: URL(string: "http://\(host):4098")!)
        return BridgeBackend(config: config, http: http)
    }

    private static let clip = ServerFile.reference(
        path: "/home/me/Clips/demo cut.mp4", mime: "video/mp4", revision: "m7")

    @Test func aReferenceCarriesItsPathUnderTheRawRoute() {
        let file = Self.clip
        #expect(file.url == "/files/raw?path=%2Fhome%2Fme%2FClips%2Fdemo%20cut.mp4&rev=m7")
        #expect(file.filename == "demo cut.mp4")
        #expect(ServerFile.path(of: file) == "/home/me/Clips/demo cut.mp4")
    }

    @Test func theRevisionTellsTheSamePathApart() {
        let earlier = ServerFile.reference(path: "/tmp/a.png", mime: "image/png", revision: "m1")
        let later = ServerFile.reference(path: "/tmp/a.png", mime: "image/png", revision: "m9")
        #expect(earlier.url != later.url)
        #expect(ServerFile.path(of: earlier) == ServerFile.path(of: later))
    }

    @Test func otherReferencesNameNoServerPath() {
        #expect(ServerFile.path(of: FileReference(path: "/tmp/a.png", mime: "image/png")) == nil)
        #expect(ServerFile.path(of: FileReference(url: "data:image/png;base64,AAAA")) == nil)
        #expect(ServerFile.path(of: FileReference(url: "/attachments/s1/a.png")) == nil)
    }

    @Test func aNewBridgeHandsBackAnAbsoluteTicketURL() async throws {
        let url = try await Self.backend("new.test").streamingURL(for: Self.clip)
        #expect(url?.absoluteString == "http://new.test:4098/files/raw?ticket=abc123")
    }

    @Test func anAppleClientAsksForAPlayableCopyAndReadsWhatCameBack() async throws {
        let stream = try await Self.backend("new.test").mediaStream(for: Self.clip, playback: .apple)
        #expect(TicketBridge.shared.lastBody == ["path": "/home/me/Clips/demo cut.mp4", "playable": "apple"])
        #expect(stream?.mime == "video/mp4")
        #expect(stream?.size == 42)
        _ = try await Self.backend("new.test").mediaStream(for: Self.clip, playback: .any)
        #expect(TicketBridge.shared.lastBody == ["path": "/home/me/Clips/demo cut.mp4"])
    }

    @Test func aFileThatCannotBeConvertedIsAnError() async {
        await #expect(throws: AgentError.self) {
            _ = try await Self.backend("convert.test").mediaStream(for: Self.clip, playback: .apple)
        }
    }

    @Test func everyRequestSaysWhatTheAppDraws() async throws {
        ClientFeatures.declare([ClientFeatures.mediaByPath])
        defer { ClientFeatures.declare([]) }
        _ = try await Self.backend("new.test").streamingURL(for: Self.clip)
        #expect(TicketBridge.shared.lastFeatures == "media-by-path")
    }

    @Test func aBridgeFromBeforeTicketsAnswersNil() async throws {
        let url = try await Self.backend("old.test").streamingURL(for: Self.clip)
        #expect(url == nil)
    }

    @Test func aMissingFileIsAnErrorNotAnOldBridge() async {
        await #expect(throws: AgentError.self) {
            _ = try await Self.backend("missing.test").streamingURL(for: Self.clip)
        }
    }

    @Test func aPreviewAsksTheSameFileNoLongerThanTheFit() {
        let file = ServerFile.reference(path: "/tmp/a b.png", mime: "image/png", revision: "t1")
        #expect(ServerFile.preview(of: file, fit: 1280)?.url == file.url! + "&fit=1280")
        #expect(ServerFile.preview(of: FileReference(url: "/files/raw?ticket=x"), fit: 1280) == nil)
        #expect(ServerFile.preview(of: FileReference(url: "https://x/y.png"), fit: 1280) == nil)
    }

    private static let pot = ServerFile.reference(path: "/home/me/tea pot.blend", mime: "model/x-blend", revision: "t4")

    @Test func aModelComesReadyToBeTurnedWithWhatIsInIt() async throws {
        let view = try #require(try await Self.backend("new.test").modelView(for: Self.pot, format: .usdz, again: false))
        #expect(TicketBridge.shared.lastBody == ["path": "/home/me/tea pot.blend", "rev": "t4", "format": "usdz"])
        #expect(view.model.url.absoluteString == "http://new.test:4098/files/raw?ticket=m1")
        #expect(view.still?.url.absoluteString == "http://new.test:4098/files/raw?ticket=s1")
        #expect(!view.isClear && view.isWhole && !view.isThinned)
        #expect(view.camera?.from == SIMD3(3.6, 3, 4.4) && view.camera?.angle == 30.2)
        #expect(view.parts == 6 && view.triangles == 7288 && view.seconds == 2.5)
        #expect(view.names["root/Teapot_Lid"] == "Teapot Lid")
    }

    @Test func aModelComesWithTheLightOfItsScene() async throws {
        let view = try #require(try await Self.backend("new.test").modelView(for: Self.pot, format: .glb, again: false))
        let light = try #require(view.light)
        #expect(light.lamps.count == 2, "a lamp without a place is left out")
        #expect(light.lamps[0].isShadowing && light.lamps[0].cone == nil)
        #expect(light.lamps[1].facing == SIMD3(0, -1, 0) && light.lamps[1].cone == SIMD2(0.5, 0.7))
        #expect(light.room == SIMD3(0.05, 0.05, 0.06) && light.film == .filmic && light.exposure == -0.5)
    }

    @Test func aModelFromAMachineWithoutBlenderIsStillAModel() async throws {
        let view = try #require(try await Self.backend("bare.test").modelView(for: Self.pot, format: .usdz, again: false))
        #expect(view.still == nil && view.camera == nil && view.seconds == nil && view.names.isEmpty)
        #expect(view.isClear && view.light == nil)
    }

    @Test func aBridgeSaysWhyAModelCannotBeShown() async throws {
        await #expect(throws: ModelViewFailure.noBlender) {
            _ = try await Self.backend("convert.test").modelView(for: Self.pot, format: .usdz, again: false)
        }
        await #expect(throws: ModelViewFailure.unreadable) {
            _ = try await Self.backend("strange.test").modelView(for: Self.pot, format: .glb, again: true)
        }
        await #expect(throws: AgentError.self) {
            _ = try await Self.backend("missing.test").modelView(for: Self.pot, format: .usdz, again: false)
        }
        #expect(try await Self.backend("old.test").modelView(for: Self.pot, format: .usdz, again: false) == nil)
    }
}
