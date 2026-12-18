import Foundation
import Testing

@testable import AgentCore

@Suite struct ComposerPredictionRulesTests {
    private let longAnswer = """
        Fixed the crash: the split view laid out before viewDidLoad installed the columns, so the \
        layout pass force-unwrapped a nil chat controller. I guarded the layout and added a test \
        that lays the view out before load. The tests pass on the iPhone XS and the build is \
        committed and pushed to master. The remaining question is whether to ship 1.12.2 now or \
        wait for the nightly TestFlight build to land and check it on the iPad first.
        """

    @Test func shortAnswersThatReuseTheAssistantsWordsStillShow() {
        for guess in ["Ship it now", "yes ship 1.12.2 now", "Wait for the nightly build", "Commit and push it"] {
            #expect(ComposerPredictionRules.clean(guess, assistant: longAnswer) == guess)
        }
    }

    @Test func repeatsOfTheAssistantStaySilent() {
        #expect(
            ComposerPredictionRules.clean(
                "What would you like to change?", assistant: "I can help — what would you like to change?")
                == nil)
        #expect(ComposerPredictionRules.clean("Glad it worked!", assistant: "Glad it worked.") == nil)
        #expect(
            ComposerPredictionRules.clean(
                "The tests pass on the iPhone XS", assistant: longAnswer) == nil)
    }

    @Test func similarityMatchesDifflib() {
        #expect(ComposerPredictionRules.isEcho("Run the tests again", of: "Run the test again") == true)
        #expect(ComposerPredictionRules.isEcho("Run the tests", of: "Deploy the canary") == false)
        #expect(ComposerPredictionRules.isEcho("abc", of: "") == false)
    }

    @Test func anUnclosedReasoningBlockIsNotAGuess() {
        #expect(ComposerPredictionRules.clean("<think>The user probably wants tests") == nil)
        #expect(ComposerPredictionRules.clean("<think>maybe tests</think>\nRun the tests") == "Run the tests")
    }
}
