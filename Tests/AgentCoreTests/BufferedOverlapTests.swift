import Foundation
import Testing

@testable import AgentCore

@Suite struct BufferedOverlapTests {
    private static func byTryingEveryLength(of buffered: String, alreadyIn served: String) -> Int {
        for length in stride(from: min(buffered.count, served.count), to: 0, by: -1)
        where served.hasSuffix(buffered.prefix(length)) {
            return length
        }
        return 0
    }

    /// A small alphabet makes repeats, false starts and overlaps of overlaps common, which is where
    /// a one-pass search goes wrong when it goes wrong.
    @Test func onePassFindsWhatTryingEveryLengthFinds() {
        var random = SystemRandomNumberGenerator()
        let letters: [Character] = ["a", "b", "é", "👩‍💻"]
        func word(_ most: Int) -> String {
            String((0..<Int.random(in: 0...most, using: &random)).map { _ in letters.randomElement(using: &random)! })
        }
        for _ in 0..<5_000 {
            let buffered = word(9)
            let served = word(12) + (Bool.random() ? String(buffered.prefix(4)) : "")
            #expect(
                AgentConversation.overlap(of: buffered, alreadyIn: served)
                    == Self.byTryingEveryLength(of: buffered, alreadyIn: served),
                "\(buffered) in \(served)")
        }
    }

    @Test func aLongAnswerThatSharesNothingIsAnsweredAtOnce() {
        let buffered = String(repeating: "a", count: 40_000) + "b"
        let served = String(repeating: "a", count: 400_000)
        let started = ContinuousClock.now
        #expect(AgentConversation.overlap(of: buffered, alreadyIn: served) == 40_000)
        #expect(AgentConversation.overlap(of: "b" + buffered, alreadyIn: served) == 0)
        #expect(ContinuousClock.now - started < .seconds(2))
    }
}
