import AgentCore
import Foundation
import Testing

@testable import BridgeKit

@Suite struct BridgeDTOToleranceTests {
    /// Decodes `json` through the same `BridgeCoding.decoder` the backend uses (iso8601 dates).
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BridgeCoding.decoder.decode(type, from: Data(json.utf8))
    }

    private static let fixedTimestamp = "2024-01-02T03:04:05Z"
    private static var fixedDate: Date {
        ISO8601DateFormatter().date(from: fixedTimestamp)!
    }

    /// A bridge that heard the limiter's verdict on a window says so beside its figure, because a
    /// refusal and a reading rounded up to 100 % are the same fraction; an older bridge, and a
    /// window no turn has spoken about, say nothing, and the gauge decodes as before.
    /// A listing tells a conversation running its own turn from one whose only activity is agents
    /// or background work left running between turns; a server that does not say leaves it nil.
    @Test func aListingRowCarriesWhetherItsOwnTurnIsOpen() throws {
        let busy = try decode(
            BRSummary.self, #"{"id":"s1","title":"Hi","active":true,"turnOpen":false,"agents":2}"#)
        #expect(busy.session(agentType: .claudeCode).turnOpen == false)
        #expect(busy.session(agentType: .claudeCode).isActive == true)
        let running = try decode(BRSummary.self, #"{"id":"s2","title":"Hi","active":true,"turnOpen":true}"#)
        #expect(running.session(agentType: .claudeCode).turnOpen == true)
        let older = try decode(BRSummary.self, #"{"id":"s3","title":"Hi","active":true}"#)
        #expect(older.session(agentType: .claudeCode).turnOpen == nil)
        let receipt = try decode(BRPushReceipt.self, #"{"ok":true,"delivers":true,"startsCards":true}"#)
        #expect(receipt.startsCards == true)
        #expect(try decode(BRPushReceipt.self, #"{"ok":true,"delivers":true}"#).startsCards == nil)
    }

    /// A bridge that reads the turn's effort level off the agent's transcript sends it on the
    /// answer; an older bridge, and an empty word, leave the level unknown.
    @Test func anAnswerCarriesTheLevelItRanAt() throws {
        let stamped = try decode(
            BRMessage.self,
            #"""
            {"id":"a1","role":"assistant","createdAt":"\#(Self.fixedTimestamp)","parts":[],
             "model":"claude-opus-5","costUSD":0.42,"effort":"xhigh"}
            """#
        ).chat(agentType: .claudeCode)
        #expect(stamped.reasoningEffort == "xhigh")
        #expect(stamped.costUSD == 0.42)
        for body in [#""effort":"","#, ""] {
            let older = try decode(
                BRMessage.self,
                #"""
                {"id":"a2","role":"assistant","createdAt":"\#(Self.fixedTimestamp)",\#(body)"parts":[]}
                """#
            ).chat(agentType: .claudeCode)
            #expect(older.reasoningEffort == nil)
        }
    }

    /// A guest's words say who said them, the person's words say whom they are for, and the line
    /// between two models is a note that only marks the floor passing. A speaker this Kit cannot
    /// read leaves the message the plain one it is to an older app.
    @Test func aGuestsMessageSaysWhoSaidIt() throws {
        let opus = #"{"handle":"opus","name":"Opus","model":"claude-opus-5-6","machine":"arch","server":"arch","run":"opus#1"}"#
        func message(_ role: String, _ rest: String) throws -> ChatMessage {
            try decode(
                BRMessage.self,
                #"{"id":"g","role":"\#(role)","createdAt":"\#(Self.fixedTimestamp)","parts":[{"kind":"text","text":"Because."}]\#(rest)}"#
            ).chat(agentType: .claudeCode)
        }
        let answer = try message("assistant", #","speaker":\#(opus)"#)
        #expect(answer.speaker?.name == "Opus")
        #expect(answer.speaker?.run == "opus#1")
        #expect(!answer.handsFloorOver)

        let asked = try message("user", #","addressed":[\#(opus)]"#)
        #expect(asked.addressed?.map(\.handle) == ["opus"])
        #expect(asked.speaker == nil)

        let passed = try message(
            "user", #","speaker":\#(opus),"notice":{"work":"agent","outcome":"completed","title":"Opus answered"}"#)
        #expect(passed.handsFloorOver)
        #expect(passed.reportsWorkBack)

        let odd = try message("assistant", #","speaker":{"nobody":1},"addressed":[7]"#)
        #expect(odd.speaker == nil)
        #expect(odd.addressed == nil)
    }

    /// The harness's line about work coming back used to reach every client as a prompt. A bridge
    /// that says whose line it is sends a notice beside the sentence, and the message becomes the
    /// note the transcript already draws; an older bridge, and a word this Kit does not know,
    /// leave it the prompt it always was.
    @Test func aMessageTheHarnessWroteBecomesANote() throws {
        let noted = try decode(
            BRMessage.self,
            #"""
            {"id":"n1","role":"user","createdAt":"\#(Self.fixedTimestamp)",
             "parts":[{"kind":"text","text":"Background command \"Wait for the release\" completed (exit code 0)"}],
             "notice":{"work":"command","outcome":"completed","title":"Wait for the release"}}
            """#
        ).chat(agentType: .claudeCode)
        #expect(noted.role == .system)
        #expect(noted.parts.count == 1)
        #expect(noted.parts.first?.id == "n1/note")
        guard case .note(let note)? = noted.parts.first?.kind else {
            Issue.record("the message is not a note")
            return
        }
        #expect(note.subject == .workFinished("Wait for the release", work: .command, outcome: .completed))

        let stopped = try decode(
            BRMessage.self,
            #"""
            {"id":"n2","role":"user","createdAt":"\#(Self.fixedTimestamp)","parts":[{"kind":"text","text":"x"}],
             "notice":{"work":"agent","outcome":"stopped","title":"Audit the auth module"}}
            """#
        ).chat(agentType: .claudeCode)
        guard case .note(let ended)? = stopped.parts.first?.kind else {
            Issue.record("a stopped agent is not a note")
            return
        }
        #expect(ended.subject == .workFinished("Audit the auth module", work: .agent, outcome: .cancelled))

        let older = try decode(
            BRMessage.self,
            #"""
            {"id":"n3","role":"user","createdAt":"\#(Self.fixedTimestamp)",
             "parts":[{"kind":"text","text":"Background command \"x\" completed"}]}
            """#
        ).chat(agentType: .claudeCode)
        #expect(older.role == .user)
        #expect(older.parts.first?.text == "Background command \"x\" completed")

        let unknown = try decode(
            BRMessage.self,
            #"""
            {"id":"n4","role":"user","createdAt":"\#(Self.fixedTimestamp)","parts":[{"kind":"text","text":"y"}],
             "notice":{"work":"ritual","outcome":"completed","title":"z"}}
            """#
        ).chat(agentType: .claudeCode)
        #expect(unknown.role == .user)
        #expect(unknown.parts.first?.text == "y")
    }

    @Test func aUsageGaugeCarriesTheLimitersVerdict() throws {
        let usage = try decode(
            BRUsage.self,
            #"""
            {"providerName":"Claude","subtitle":"Max","source":"api.anthropic.com · live","live":true,
             "gauges":[
               {"key":"weekly_all","label":"Weekly · all models","fraction":1,"resetsAt":"\#(Self.fixedTimestamp)","trustedReset":true,"refused":true},
               {"key":"session","label":"5-hour session","fraction":0.999,"trustedReset":true,"refused":false},
               {"key":"weekly_scoped","label":"Weekly · Fable","fraction":0.4,"trustedReset":true}
             ],"details":[]}
            """#)
        #expect(usage.gauges.map(\.refused) == [true, false, nil])

        let stored = try decode(
            UsageQuota.Gauge.self,
            #"{"key":"weekly_all","label":"Weekly","fraction":0.5,"trustedReset":true}"#)
        #expect(stored.refused == nil)
        let carried = UsageQuota.Gauge(
            key: "weekly_all", label: "Weekly", fraction: 1, resetsAt: nil, trustedReset: true,
            refused: true)
        let roundTrip = try BridgeCoding.decoder.decode(
            UsageQuota.Gauge.self, from: JSONEncoder().encode(carried))
        #expect(roundTrip.refused == true)
    }

    /// A call that handed its work to the background answers in milliseconds and the work runs for
    /// minutes, so the ending arrives long afterwards as its own field. A client that cannot read
    /// it is a client holding a launch with no record that anything ever stopped.
    @Test func aToolCarriesHowItsBackgroundWorkEnded() throws {
        let tool = try decode(
            BRTool.self,
            #"""
            {"id":"toolu_01","name":"Workflow","input":"{}","output":"launched","status":"completed",
             "background":{"taskID":"w2cxy65y7","status":"stopped","summary":"no record",
             "reportedAt":"\#(Self.fixedTimestamp)"}}
            """#
        ).toolCall

        #expect(tool.background?.status == .stopped)
        #expect(tool.background?.taskID == "w2cxy65y7")
        #expect(tool.background?.result == nil)
        #expect(tool.background?.summary == "no record")
        #expect(tool.background?.reportedAt == Self.fixedDate)
        #expect(tool.background?.isSuccess == false)
        #expect(tool.background?.answer == "no record")
        #expect(tool.launchedAt == nil)
    }

    /// The message a call sits in is dated by its first word, so a server that knows when the call
    /// itself was made says so and the work is timed from there.
    @Test func aToolCarriesWhenItLaunchedItsWork() throws {
        let tool = try decode(
            BRTool.self,
            #"""
            {"id":"toolu_01","name":"Workflow","input":"{}","output":"launched","status":"completed",
             "launchedAt":"\#(Self.fixedTimestamp)"}
            """#
        ).toolCall
        #expect(tool.launchedAt == Self.fixedDate)
        #expect(tool.background == nil)
    }

    /// A workflow agent names the run that fanned it out, which is the only fact that seats it on
    /// that run's card; an older bridge names none, and the agent decodes all the same.
    @Test func aWorkflowAgentNamesItsRun() throws {
        let named = try decode(
            BRSubagent.self,
            #"{"id":"ab7b","title":"review:fi","agentType":"workflow-subagent","active":false,"completed":true,"updatedAt":"\#(Self.fixedTimestamp)","runID":"wf_7a12b74a-d8f"}"#
        ).summary
        #expect(named.workflowRunID == "wf_7a12b74a-d8f")
        let older = try decode(
            BRSubagent.self,
            #"{"id":"ab7b","title":"review:fi","agentType":"workflow-subagent","active":false,"completed":true,"updatedAt":"\#(Self.fixedTimestamp)"}"#
        ).summary
        #expect(older.workflowRunID == nil)
        #expect(older.isCompleted)
    }

    /// A peer run rides its card as the lead's bridge writes it, and a state from a newer bridge
    /// reads as a run still in flight rather than losing the card.
    @Test func aPeerRunRidesItsCard() throws {
        let card = try decode(
            BRSubagent.self,
            #"{"id":"peer:pi-flash#1","title":"Fix median","agentType":"peer","active":false,"completed":true,"updatedAt":"\#(Self.fixedTimestamp)","toolUseID":"toolu_01","peer":{"run":"pi-flash#1","handle":"pi-flash","name":"Pi Flash","role":"work","model":"omp/llama-swap/optimus-crime","machine":"arch","server":"arch","local":true,"sessionID":"F1E3","state":"done","headline":"Fixed median.","files":{"files":[{"path":"stats.py","added":4,"removed":1},{"path":"test_stats.py","added":6,"removed":0}]},"applied":{"applied":["stats.py","test_stats.py"],"conflicts":[]},"checks":[{"handle":"flint","run":"flint#1","verdict":"pass","notes":"VERDICT: pass"}],"startedAt":"\#(Self.fixedTimestamp)","settledAt":"\#(Self.fixedTimestamp)"}}"#
        ).summary
        let peer = try #require(card.peer)
        #expect(peer.run == "pi-flash#1")
        #expect(peer.role == .work)
        #expect(peer.state == .done && peer.state.isSettled)
        #expect(peer.files?.added == 10 && peer.files?.removed == 1)
        #expect(peer.checks?.first?.verdict == .pass)
        #expect(peer.applied?.applied.count == 2)
        let newer = try decode(
            BRSubagent.self,
            #"{"id":"peer:qwen#1","title":"Read","agentType":"peer","active":true,"updatedAt":"\#(Self.fixedTimestamp)","peer":{"run":"qwen#1","handle":"qwen","name":"Qwen","role":"ask","model":"omp/qwen","machine":"arch","server":"arch","state":"pondering","startedAt":"\#(Self.fixedTimestamp)"}}"#
        ).summary
        #expect(newer.peer?.state == .working)
        let native = try decode(
            BRSubagent.self,
            #"{"id":"ab7b","title":"Explore","active":true,"updatedAt":"\#(Self.fixedTimestamp)"}"#
        ).summary
        #expect(native.peer == nil)
    }

    /// A send carries the models the person mentioned, and a send without any says nothing of
    /// peers, so an older bridge reads exactly what it always did.
    @Test func aSendCarriesItsPeersAndOnlyThen() throws {
        let entry = PeerRosterEntry(
            handle: "astra", name: "Astra", server: PeerServerRef(id: "arch", name: "arch", address: "http://arch:4098"),
            model: "codex/gpt-6.3-astra", label: "GPT-6.3 Astra via Codex", level: "high", role: .work, grant: "g.1")
        let with = try JSONSerialization.jsonObject(
            with: BridgeCoding.encoder.encode(
                BRSend(text: "hi", model: nil, effort: nil, mode: nil, attachments: nil, replyStyle: nil, peers: [entry])))
            as? [String: Any]
        let peers = try #require(with?["peers"] as? [[String: Any]])
        #expect(peers.first?["handle"] as? String == "astra")
        #expect((peers.first?["server"] as? [String: Any])?["address"] as? String == "http://arch:4098")
        #expect(peers.first?["role"] as? String == "work")
        let without = try JSONSerialization.jsonObject(
            with: BridgeCoding.encoder.encode(
                BRSend(text: "hi", model: nil, effort: nil, mode: nil, attachments: nil, replyStyle: nil, peers: nil)))
            as? [String: Any]
        #expect(without?["peers"] == nil)
    }

    /// A peer's conversation names the lead it works for in the listing and the read; one the
    /// client cannot read is left out rather than the row.
    @Test func aPeerChatNamesItsLead() throws {
        let row = try decode(
            BRSummary.self,
            #"{"id":"F1E3","title":"Fix median","askedBy":{"machine":"macbook","sessionID":"17532","title":"Swarm gate","model":"sonnet","run":"pi-flash#1"}}"#)
        #expect(row.session(agentType: .claudeCode).askedBy?.run == "pi-flash#1")
        let odd = try decode(BRSummary.self, #"{"id":"F1E4","title":"Fix median","askedBy":{"machine":3}}"#)
        #expect(odd.session(agentType: .claudeCode).askedBy == nil)
        let status = try decode(BRStatus.self, #"{"version":"1.72.0","peers":1}"#)
        #expect(status.peers == 1)
    }

    /// A listing says how long the machine has been at its background work and whether the
    /// server found it stuck; an older bridge says neither, and that is no work at all rather
    /// than stuck work.
    @Test func backgroundWorkCarriesItsAgeAndStall() throws {
        let row = try decode(
            BRSummary.self,
            #"{"id":"s1","title":"Hi","backgroundTasks":1,"backgroundTask":"grep -rl x","backgroundSince":"\#(Self.fixedTimestamp)","backgroundStalled":true}"#
        ).session(agentType: .claudeCode)
        #expect(row.backgroundWork?.tasks == 1)
        #expect(row.backgroundWork?.since == Self.fixedDate)
        #expect(row.backgroundWork?.stalled == true)

        let plain = try decode(
            BRSummary.self, #"{"id":"s2","title":"Hi","backgroundTasks":2}"#
        ).session(agentType: .claudeCode)
        #expect(plain.backgroundWork == BackgroundWork(tasks: 2))
        #expect(plain.backgroundWork?.stalled == false)

        let revision = try decode(
            BRRevision.self,
            #"{"updatedAt":"\#(Self.fixedTimestamp)","active":false,"turnOpen":false,"backgroundTasks":1,"backgroundSince":"\#(Self.fixedTimestamp)"}"#)
        #expect(revision.backgroundSince == Self.fixedDate)
        #expect(revision.backgroundStalled == nil)
    }

    /// A chat ended to free memory says so in the listing and in its interruption; an older bridge
    /// says nothing, a reason this build has no name for is kept as one, and one it cannot read
    /// costs the row nothing.
    @Test func workEndedForMemoryIsPending() throws {
        let row = try decode(
            BRSummary.self,
            #"{"id":"s1","title":"Hi","interrupted":true,"pending":{"since":"\#(Self.fixedTimestamp)","reason":"memory","bytes":15247170765,"picksUp":true}}"#
        ).session(agentType: .claudeCode)
        #expect(row.pending == PendingWork(since: Self.fixedDate, bytes: 15_247_170_765, picksUp: true))
        #expect(!row.isWorking)

        let later = try decode(
            BRSummary.self,
            #"{"id":"s2","title":"Hi","pending":{"since":"\#(Self.fixedTimestamp)","reason":"heat"}}"#
        ).session(agentType: .claudeCode)
        #expect(later.pending == PendingWork(since: Self.fixedDate, reason: .other, picksUp: false))

        #expect(try decode(BRSummary.self, #"{"id":"s3","title":"Hi"}"#).session(agentType: .claudeCode).pending == nil)
        #expect(
            try decode(BRSummary.self, #"{"id":"s4","title":"Hi","pending":{"since":"soon"}}"#)
                .session(agentType: .claudeCode).pending == nil)
    }

    @Test func anInterruptionSaysWhetherItGoesOnByItself() throws {
        let times = #""startedAt":"\#(Self.fixedTimestamp)","detectedAt":"\#(Self.fixedTimestamp)""#
        let freed = try decode(
            BRInterruption.self,
            #"{"turnID":"t1","prompt":"build it",\#(times),"cause":"memory","bytes":1024,"picksUp":true}"#
        ).interruption
        #expect(freed.pending == PendingWork(since: Self.fixedDate, bytes: 1024, picksUp: true))
        let resumed = freed.resumed(at: Self.fixedDate)
        #expect(resumed.isResumed && resumed.pending == freed.pending && resumed.prompt == "build it")

        let crashed = try decode(
            BRInterruption.self, #"{"turnID":"t1","prompt":"build it",\#(times)}"#
        ).interruption
        #expect(crashed.pending == nil)
    }

    /// A hosted agent's model is named agent first ("opencode/anthropic/claude-opus-5-5"), and
    /// the model's own id may carry slashes; Claude's bare "opus" has nothing to split off.
    @Test func aHostedAgentsModelNameSplitsIntoAgentAndID() throws {
        let summary = try decode(
            BRSummary.self,
            #"{"id":"s1","title":"Hi","model":"opencode/anthropic/claude-opus-5-5","effort":""}"#)
        let hosted = summary.session(agentType: .claudeCode)
        #expect(hosted.modelProviderID == "opencode")
        #expect(hosted.model == "anthropic/claude-opus-5-5")
        #expect(hosted.reasoningEffort == nil)

        let claude = try decode(BRSummary.self, #"{"id":"s2","title":"Hi","model":"opus"}"#)
            .session(agentType: .claudeCode)
        #expect(claude.modelProviderID == nil)
        #expect(claude.model == "opus")

        let message = try decode(
            BRMessage.self,
            #"{"id":"m1","role":"assistant","parts":[],"createdAt":"\#(Self.fixedTimestamp)","model":"omp/qwen38-nvfp4"}"#
        ).chat(agentType: .claudeCode)
        #expect(message.providerID == "omp")
        #expect(message.modelID == "qwen38-nvfp4")
    }

    @Test func anOrdinaryToolHasNoBackgroundEnding() throws {
        let tool = try decode(
            BRTool.self, #"{"id":"t","name":"Bash","input":"{}","status":"completed"}"#).toolCall

        #expect(tool.background == nil)
    }

    /// A status word a newer bridge invents must never read as success — an ending nobody
    /// recognises is still an ending, and calling it done would fold a wrong answer into a card.
    @Test func anUnknownBackgroundStatusIsNotSuccess() throws {
        let tool = try decode(
            BRTool.self,
            #"{"id":"t","name":"Workflow","input":"{}","status":"completed","background":{"status":"exploded"}}"#
        ).toolCall

        #expect(tool.background?.status == .failed)
        #expect(tool.background?.isSuccess == false)
    }

    @Test func summaryCarryingBackgroundWorkNamesItAndAnIdleOneHasNone() throws {
        let carrying = try decode(
            BRSummary.self,
            #"{"id":"s1","title":"t","active":false,"backgroundTasks":1,"backgroundTask":"sleep 60"}"#
        ).session(agentType: .claudeCode)
        #expect(carrying.isActive == false)
        #expect(carrying.backgroundWork == BackgroundWork(tasks: 1, task: "sleep 60"))
        let idle = try decode(BRSummary.self, #"{"id":"s1","title":"t","active":false}"#)
            .session(agentType: .claudeCode)
        #expect(idle.backgroundWork == nil)
    }

    @Test func summaryMissingAllOptionalMetadataDecodesToSaneSession() throws {
        let summary = try decode(
            BRSummary.self, #"{"id":"s1","title":"Hello","directory":"/tmp"}"#)
        let session = summary.session(agentType: .claudeCode)

        #expect(session.id == "s1")
        #expect(session.title == "Hello")
        #expect(session.directory == "/tmp")
        #expect(session.agentType == .claudeCode)
        #expect(session.model == nil)
        #expect(session.reasoningEffort == nil)
        #expect(session.isActive == nil)
        #expect(session.createdAt == .distantPast)
        #expect(session.updatedAt == .distantPast)
    }

    @Test func missingTimestampFallbackIsDeterministicAcrossRefreshes() throws {
        let json = #"{"id":"s1b","title":"Hello"}"#
        let first = try decode(BRSummary.self, json).session(agentType: .claudeCode)
        let second = try decode(BRSummary.self, json).session(agentType: .claudeCode)
        #expect(first.createdAt == second.createdAt)
        #expect(first.updatedAt == second.updatedAt)
    }

    @Test func aSummaryCarriesWhatTheLastAnswerSaidAndAnEmptyQuoteIsNone() throws {
        let quoted = try decode(
            BRSummary.self, #"{"id":"s4","title":"t","lastWords":"Shipped 1.84 (222); it is VALID."}"#)
        #expect(quoted.session(agentType: .claudeCode).lastWords == "Shipped 1.84 (222); it is VALID.")
        let silent = try decode(BRSummary.self, #"{"id":"s5","title":"t"}"#)
        #expect(silent.session(agentType: .claudeCode).lastWords == nil)
        let empty = try decode(BRSummary.self, #"{"id":"s6","title":"t","lastWords":""}"#)
        #expect(empty.session(agentType: .claudeCode).lastWords == nil)
    }

    @Test func aSummaryCarriesTheProjectAChatWithNoFolderWorkedInAndOneItCannotReadIsNone() throws {
        let placed = try decode(
            BRSummary.self,
            #"{"id":"s7","title":"t","workedIn":{"path":"/d/shop","name":"shop","others":2},"projectIcon":"ab12"}"#
        ).session(agentType: .claudeCode)
        #expect(placed.workedIn == WorkedPlace(path: "/d/shop", name: "shop", others: 2))
        #expect(placed.projectIcon == "ab12" && placed.directory == nil)
        let strange = try decode(BRSummary.self, #"{"id":"s8","title":"t","workedIn":{"path":7}}"#)
        #expect(strange.session(agentType: .claudeCode).workedIn == nil)
    }

    @Test func aSummaryCarriesTheQuestionAChatStoppedAtAndOneItCannotReadIsNone() throws {
        let asking = try decode(
            BRSummary.self,
            #"{"id":"s7","title":"t","asks":{"id":"toolu_1","text":"Which database?","since":3}}"#)
        #expect(
            asking.session(agentType: .claudeCode).asks
                == AskedQuestion(id: "toolu_1", text: "Which database?"))
        let odd = try decode(BRSummary.self, #"{"id":"s8","title":"t","asks":"yes"}"#)
        #expect(odd.session(agentType: .claudeCode).asks == nil)
        let silent = try decode(BRSummary.self, #"{"id":"s9","title":"t"}"#)
        #expect(silent.session(agentType: .claudeCode).asks == nil)
    }

    @Test func summaryEmptyEffortStringMapsToNil() throws {
        let summary = try decode(BRSummary.self, #"{"id":"s2","title":"t","effort":""}"#)
        #expect(summary.session(agentType: .claudeCode).reasoningEffort == nil)
    }

    @Test func summaryPresentEffortAndModelMapThrough() throws {
        let summary = try decode(
            BRSummary.self, #"{"id":"s3","title":"t","model":"opus","effort":"high"}"#)
        #expect(summary.session(agentType: .claudeCode).model == "opus")
        #expect(summary.session(agentType: .claudeCode).reasoningEffort == "high")
    }

    @Test func summaryCreatedAtFallsBackToUpdatedAtWhenAbsent() throws {
        let summary = try decode(
            BRSummary.self,
            #"{"id":"s4","title":"t","updatedAt":"\#(Self.fixedTimestamp)"}"#)
        let session = summary.session(agentType: .claudeCode)
        #expect(session.createdAt == Self.fixedDate)
        #expect(session.updatedAt == Self.fixedDate)
    }

    @Test func summaryUpdatedAtFallsBackToCreatedAtWhenAbsent() throws {
        let summary = try decode(
            BRSummary.self,
            #"{"id":"s5","title":"t","createdAt":"\#(Self.fixedTimestamp)"}"#)
        let session = summary.session(agentType: .claudeCode)
        #expect(session.updatedAt == Self.fixedDate)
        #expect(session.createdAt == Self.fixedDate)
    }

    @Test func lenientSessionListSurvivesVersionSkewAndDropsMalformedElement() throws {
        let json = """
            [
              {"id":"a","title":"Alpha","model":"opus","effort":"high",
               "createdAt":"\(Self.fixedTimestamp)","updatedAt":"\(Self.fixedTimestamp)","active":true},
              {"id":"b","title":"Beta"},
              {"title":"Gamma has no id"}
            ]
            """
        let sessions = try decode([BRLenient<BRSummary>].self, json)
            .compactMap(\.value).map { $0.session(agentType: .claudeCode) }

        #expect(sessions.map(\.id) == ["a", "b"])
        #expect(sessions[0].model == "opus")
        #expect(sessions[0].reasoningEffort == "high")
        #expect(sessions[0].createdAt == Self.fixedDate)
        #expect(sessions[1].model == nil)
        #expect(sessions[1].reasoningEffort == nil)
    }

    @Test func fullSessionMissingMetadataDecodesWithMessagesRequired() throws {
        let session = try decode(
            BRSession.self, #"{"id":"f1","title":"Full","messages":[]}"#)
        let mapped = session.session(agentType: .claudeCode)

        #expect(mapped.id == "f1")
        #expect(mapped.model == nil)
        #expect(mapped.reasoningEffort == nil)
        #expect(mapped.createdAt == .distantPast)
        #expect(mapped.updatedAt == .distantPast)
        #expect(session.messages.isEmpty)
    }

    @Test func fullSessionEmptyEffortMapsToNilAndTimestampFallsBack() throws {
        let session = try decode(
            BRSession.self,
            #"{"id":"f2","title":"Full","effort":"","messages":[],"updatedAt":"\#(Self.fixedTimestamp)"}"#)
        let mapped = session.session(agentType: .claudeCode)
        #expect(mapped.reasoningEffort == nil)
        #expect(mapped.createdAt == Self.fixedDate)
        #expect(mapped.updatedAt == Self.fixedDate)
    }

    @Test func toolUnknownStatusSettlesAsStopped() throws {
        let tool = try decode(
            BRTool.self,
            #"{"id":"t1","name":"Bash","input":"[1,2]","output":"done","status":"who_knows"}"#)
        let call = tool.toolCall

        #expect(call.status == .stopped)
        #expect(call.name == "Bash")
        #expect(call.output == "done")
        #expect(call.id == "t1")
        #expect(call.input == .array([.integer(1), .integer(2)]))
    }

    @Test func toolKnownStatusMapsThrough() throws {
        let tool = try decode(
            BRTool.self,
            #"{"id":"t2","name":"Read","input":"{}","output":null,"status":"completed"}"#)
        #expect(tool.toolCall.status == .completed)
    }

    @Test func toolInvalidInputJSONYieldsNilInputWithoutThrowing() throws {
        let tool = try decode(
            BRTool.self,
            #"{"id":"t3","name":"Grep","input":"not valid json {","status":"error"}"#)
        let call = tool.toolCall
        #expect(call.input == nil)
        #expect(call.status == .error)
    }

    @Test func partUnknownKindFallsBackToText() throws {
        let part = try decode(BRPart.self, #"{"kind":"totally_unknown","text":"hi"}"#).part
        #expect(part.id == "text")
        #expect(part.kind == .text("hi"))
    }

    @Test func partToolKindWithoutPayloadFallsBackToText() throws {
        let part = try decode(BRPart.self, #"{"kind":"tool"}"#).part
        #expect(part.id == "text")
        #expect(part.kind == .text(""))
    }

    @Test func partReasoningKindMapsThrough() throws {
        let part = try decode(BRPart.self, #"{"kind":"reasoning","text":"thinking"}"#).part
        #expect(part.id == "reasoning")
        #expect(part.kind == .reasoning("thinking"))
    }

    @Test func partToolKindWithPayloadMapsToToolPart() throws {
        let part = try decode(
            BRPart.self,
            #"{"kind":"tool","tool":{"id":"tc9","name":"Bash","input":"{}","status":"running"}}"#
        ).part
        #expect(part.id == "tc9")
        guard case .tool(let call) = part.kind else {
            Issue.record("expected a tool part, got \(part.kind)")
            return
        }
        #expect(call.name == "Bash")
        #expect(call.status == .running)
    }
}

@Suite struct BridgeContextFootprintTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BridgeCoding.decoder.decode(type, from: Data(json.utf8))
    }

    /// The footprint is the turn's last call; the bill is every call. A bridge too old to send the
    /// footprint leaves it nil rather than letting the bill stand in for it.
    @Test func aMessageCarriesItsFootprintApartFromItsBill() throws {
        let message = try decode(
            BRMessage.self,
            #"""
            {"id":"m1","role":"assistant","parts":[],"createdAt":"2024-01-02T03:04:05Z",
             "usage":{"input":130,"output":1000,"cacheRead":82000,"cacheWrite5m":2000},
             "context":{"input":10,"output":700,"cacheRead":42000}}
            """#
        ).chat(agentType: .claudeCode)
        #expect(message.usage?.cacheRead == 82_000)
        #expect(message.context?.cacheRead == 42_000)
        #expect(message.context?.total == 42_710)
    }

    /// The cache a request wrote lives as long as its longest write; a request that only read it
    /// says nothing about the lifetime, and nothing is guessed in its place.
    @Test func aRequestNamesHowLongItsCacheWritesLive() throws {
        func lifetime(_ context: String) throws -> TimeInterval? {
            try decode(
                BRMessage.self,
                """
                {"id":"m1","role":"assistant","parts":[],"createdAt":"2024-01-02T03:04:05Z",
                 "context":\(context)}
                """
            ).chat(agentType: .claudeCode).context?.cacheLifetime
        }
        #expect(try lifetime(#"{"cacheRead":10,"cacheWrite1h":5}"#) == 3600)
        #expect(try lifetime(#"{"cacheRead":10,"cacheWrite5m":5,"cacheWrite1h":5}"#) == 3600)
        #expect(try lifetime(#"{"cacheRead":10,"cacheWrite5m":5}"#) == 300)
        #expect(try lifetime(#"{"cacheRead":10}"#) == nil)
    }

    @Test func anOldBridgeLeavesTheFootprintUnknown() throws {
        let message = try decode(
            BRMessage.self,
            #"""
            {"id":"m1","role":"assistant","parts":[],"createdAt":"2024-01-02T03:04:05Z",
             "usage":{"input":130,"output":1000,"cacheRead":82000}}
            """#
        ).chat(agentType: .claudeCode)
        #expect(message.usage != nil)
        #expect(message.context == nil)
    }
}
