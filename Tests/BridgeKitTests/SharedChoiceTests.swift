import AgentCore
import Foundation
import Testing

#if canImport(Darwin)
    import Darwin
#else
    import Glibc
#endif

@testable import BridgeKit

@Suite struct SharedChoiceTests {
    @Test func theLaterStandsAndATieIsSettledAlikeFromBothSides() {
        let early = SharedChoice(value: "moth", at: 5), late = SharedChoice(value: nil, at: 6)
        let tie = SharedChoice(value: "koala", at: 5)
        #expect(late.stands(over: early) && !early.stands(over: late))
        #expect(early.stands(over: tie) && !tie.stands(over: early))
        #expect(!early.stands(over: early))
        var here = ["a": early, "b": late], there = ["a": tie, "c": early]
        let sent = here
        let changes = [here.merge(there), there.merge(sent), here.merge(there)]
        #expect(changes == [true, true, false])
        #expect(here == there)
    }

    @Test func aSlowClockCanStillChangeItsMind() {
        let held = SharedChoice(value: "moth", at: 2_000_000_000_000)
        let made = SharedChoice.made("fox", over: held, now: Date(timeIntervalSince1970: 0))
        #expect(made.stands(over: held))
        #expect(SharedChoice.made(nil, over: SharedChoice(value: "x", at: SharedChoice.latest)).at == SharedChoice.latest)
    }

    @Test func aShelfDecodesPastWhatItCannotRead() throws {
        let json = #"{"house:claude":{"value":"{\"mark\":\"hermes\"}","at":1798100000123},"corner":{"at":7},"new":{"when":1}}"#
        let shelf = try BridgeCoding.decoder.decode([String: BRLenient<SharedChoice>].self, from: Data(json.utf8))
            .compactMapValues(\.value)
        #expect(shelf["house:claude"] == SharedChoice(value: #"{"mark":"hermes"}"#, at: 1_798_100_000_123))
        #expect(shelf["corner"] == SharedChoice(value: nil, at: 7))
        #expect(shelf.count == 2)
    }

    /// Who follows the machine alone has the stream dialled for it all the same.
    @Test func followingTheMachineAloneOpensTheStream() async throws {
        let server = try PlainServer([
            "/status": #"{"proto":2}"#,
            "/stream": """
                id: e:1\nevent: hello\ndata: {"epoch":"e","seq":1}\n
                id: e:2\nevent: machine\ndata: {"topic":"choices"}\n\n
                """,
        ])
        defer { server.stop() }
        let backend = BridgeBackend(
            config: ServerConfig(baseURL: URL(string: "http://127.0.0.1:\(server.port)")!))
        let events = try #require(await backend.machineEvents())
        let first = await withTaskGroup(of: String?.self) { group in
            group.addTask { for await topic in events { return topic }; return nil }
            group.addTask { try? await Task.sleep(for: .seconds(10)); return "nothing in ten seconds" }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        #expect(first == "choices")
    }
}

/// A server on a port of its own that answers each path with one body and hangs up. The stream is read
/// by clients no `URLProtocol` can stand in for, on either platform.
private final class PlainServer: Sendable {
    let port: UInt16
    private let listener: Int32

    init(_ bodies: [String: String]) throws {
        #if canImport(Darwin)
            let kind = SOCK_STREAM
        #else
            let kind = Int32(SOCK_STREAM.rawValue)
        #endif
        let listener = socket(AF_INET, kind, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isBound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        guard isBound else { throw CocoaError(.fileReadUnknown) }
        self.listener = listener
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                Self.answer(client, bodies)
                close(client)
            }
        }
    }

    func stop() {
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
    }

    private static func answer(_ client: Int32, _ bodies: [String: String]) {
        var head = [UInt8](repeating: 0, count: 8192)
        let count = read(client, &head, head.count)
        guard count > 0 else { return }
        let path = String(decoding: head[..<count], as: UTF8.self).split(separator: " ").dropFirst().first ?? ""
        let body = bodies[String(path.split(separator: "?").first ?? "")] ?? "{}"
        let answer = Array("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
        _ = write(client, answer, answer.count)
    }
}
