import Foundation
import Testing

@testable import AgentCore

@Suite("What finished work came to, told by the person's own model")
struct FinishedWorkTests {
    private let writer = NoticeWriter(address: "http://arch:8081", model: "big")
    private let work = FinishedWork(
        title: "Now line", prompts: ["the page jumps"], notes: ["The strip grows."], steps: ["Run the tests"],
        answer: "Installed, pid 42.")

    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [(path: String, body: [String: Any])] = []
        private let answers: @Sendable (String, [String: Any]) -> (String, Int)

        init(_ answers: @escaping @Sendable (String, [String: Any]) -> (String, Int)) { self.answers = answers }

        var asks: [[String: Any]] { lock.withLock { asked.filter { $0.path.hasSuffix("completions") }.map(\.body) } }

        var teller: FinishedWorkTeller {
            FinishedWorkTeller { [self] request in
                let path = request.url?.path ?? ""
                let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                lock.withLock { asked.append((path, body)) }
                let (text, status) = answers(path, body)
                return (Data(text.utf8), status)
            }
        }
    }

    private static func said(_ text: String, finish: String = "stop") -> String {
        let object: [String: Any] = ["choices": [["finish_reason": finish, "message": ["content": text]]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private static let swap = #"{"data":[{"id":"big","owned_by":"llama-swap"}]}"#

    @Test func aLoadedModelWritesIt() async {
        let server = Server { path, _ in
            switch path {
            case "/v1/models": (Self.swap, 200)
            case "/running": (#"{"running":[{"model":"big","state":"ready"}]}"#, 200)
            default: (Self.said("\"The page holds **still** now.\""), 200)
            }
        }
        #expect(await server.teller.summary(of: work, by: writer) == "The page holds still now.")
        #expect(server.asks.count == 1)
    }

    @Test(arguments: [#"{"running":[]}"#, #"{"running":[{"model":"big","state":"stopping"}]}"#])
    func aModelOutOfMemoryIsNeverAsked(running: String) async {
        let server = Server { path, _ in path == "/v1/models" ? (Self.swap, 200) : (running, 200) }
        #expect(await server.teller.summary(of: work, by: writer) == nil)
        #expect(server.asks.isEmpty)
    }

    @Test func eachServerSaysWhatItHoldsInItsOwnWay() async throws {
        let base = try #require(PrivateAddress.base(writer.address))
        func holds(_ documents: [String: String]) async -> Bool {
            let server = Server { path, _ in documents[path].map { ($0, 200) } ?? ("", 404) }
            return await server.teller.isInMemory("big", at: base)
        }
        let listed = #"{"data":[{"id":"big"}]}"#
        #expect(await holds(["/v1/models": listed]))
        #expect(await !holds(["/v1/models": #"{"data":[{"id":"other"}]}"#]))
        #expect(await !holds(["/v1/models": #"{"data":[{"id":"big","status":{"value":"unloaded"}}]}"#]))
        #expect(await holds(["/v1/models": listed, "/api/ps": #"{"models":[{"name":"big"}]}"#]))
        #expect(await !holds(["/v1/models": listed, "/api/ps": #"{"models":[]}"#]))
        #expect(await !holds(["/v1/models": listed, "/api/v0/models": #"{"data":[{"id":"big","state":"not-loaded"}]}"#]))
    }

    @Test func aModelThatMustThinkIsAskedAgainWithRoomForIt() async {
        let server = Server { path, body in
            if path == "/v1/models" { return (#"{"data":[{"id":"big"}]}"#, 200) }
            guard path.hasSuffix("completions") else { return ("", 404) }
            return body["reasoning_effort"] as? String == "none" ? ("{}", 400) : (Self.said("Done and fixed."), 200)
        }
        #expect(await server.teller.summary(of: work, by: writer) == "Done and fixed.")
        #expect(server.asks.map { $0["reasoning_effort"] as? String } == ["none", "low"])
        #expect((server.asks.last?["max_tokens"] as? Int ?? 0) > 2_000)
    }

    @Test func nothingIsAskedOnTheInternet() async {
        let server = Server { _, _ in ("{}", 200) }
        for address in ["https://api.example.com", "http://8.8.8.8:80", "http://me:pw@arch:8081", "arch"] {
            #expect(await server.teller.summary(of: work, by: NoticeWriter(address: address, model: "big")) == nil)
        }
        #expect(server.asks.isEmpty)
    }

    @Test func aSlowModelIsNotWaitedFor() async {
        let teller = FinishedWorkTeller { _ in
            try await Task.sleep(for: .seconds(30))
            return (Data(), 200)
        }
        let start = ContinuousClock.now
        #expect(await teller.summary(of: work, by: writer, within: 0.2) == nil)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func anAnswerThatIsNotASummaryIsNone() {
        #expect(FinishedWork.read(Data(Self.said("").utf8)) == nil)
        #expect(FinishedWork.read(Data(Self.said("Half a", finish: "length").utf8)) == nil)
        #expect(FinishedWork.read(Data(Self.said(String(repeating: "word ", count: 400)).utf8)) == nil)
        #expect(FinishedWork.read(Data(Self.said("<think>hm</think>\nFixed it.").utf8)) == "Fixed it.")
        let long = String(repeating: "It works now and stays. ", count: 14)
        let cut = FinishedWork.read(Data(Self.said(long).utf8)) ?? ""
        #expect(cut.count <= FinishedWork.limit && cut.hasSuffix("stays."))
    }

    @Test func aShortAnswerToAQuestionStandsAsItIs() {
        #expect(!FinishedWork(prompts: ["2+2?"], answer: "4.").isWorthTelling)
        #expect(!FinishedWork(answer: " ").isWorthTelling)
        #expect(work.isWorthTelling)
    }

    @Test func theLogIsBoundedAndHoldsNoSecret() {
        let big = FinishedWork(
            prompts: ["API_TOKEN=abc123 go"], notes: (0..<500).map { "note \($0) " + String(repeating: "x y ", count: 100) },
            steps: (0..<900).map { "step \($0)" }, answer: String(repeating: "done ", count: 5_000))
        #expect(big.log.count < 16_000)
        #expect(!big.log.contains("abc123"))
        #expect(big.log.contains("note 499") && big.log.contains("step 899"))
    }

    @Test func aRegistrationCarriesTheWriterAndReadsWithoutOne() throws {
        let sent = try JSONEncoder().encode(DevicePushRegistration(token: "t", environment: "production", writer: writer))
        #expect(try JSONDecoder().decode(DevicePushRegistration.self, from: sent).writer == writer)
        let old = Data(#"{"token":"t","environment":"production"}"#.utf8)
        #expect(try JSONDecoder().decode(DevicePushRegistration.self, from: old).writer == nil)
    }
}
