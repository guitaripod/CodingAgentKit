import AgentCore
import Foundation
import Testing

@testable import BridgeKit

/// The horizon payloads in the shape tailscode-server writes them, with a few fields from a later
/// bridge this client does not know, which must be read past.
@Suite struct HorizonWireTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BridgeCoding.decoder.decode(type, from: Data(json.utf8))
    }

    private static let horizons = """
        [{"asks":[{"askedAt":"2027-01-03T07:40:00Z","choices":["Yes","Wait"],"id":"q1","round":2,"text":"Change the subtitle?"},
                  {"answer":"Only in English","answeredAt":"2027-01-02T10:00:00Z","askedAt":"2027-01-02T07:40:00Z","choices":[],"id":"q0","readIn":2,"round":1,"text":"All languages?"}],
          "by":"2027-04-02T06:30:00Z","charter":"Ask before prices.","createdAt":"2027-01-02T07:30:00Z","directory":"/srv/store","effort":"high",
          "goal":"Twelve first downloads a day.","hue":"orange","id":"H1","measure":{"command":"./downloads.py","label":"first downloads a day","unit":"/day"},
          "model":"opus","name":"Be found","next":"2027-01-04T07:30:00Z","notebookAt":"2027-01-03T07:40:00Z","notebookPath":"/srv/h/notebook.md",
          "notes":[{"at":"2027-01-03T09:00:00Z","id":"n1","text":"Look at Japan."}],
          "readings":[{"at":"2027-01-02T07:30:00Z","value":5},{"at":"2027-01-03T07:30:00Z","value":6.5},{"at":"soon"}],
          "roundCount":2,
          "rounds":[{"cause":"clock","did":["Read the places."],"endedAt":"2027-01-03T07:40:00Z","headline":"Three places won.","learned":["Words in the name count most."],"next":"Wait a week.","number":2,"outcome":"reported","sessionID":"S2","startedAt":"2027-01-03T07:30:00Z","told":true,"value":6.5},
                    {"cause":"moonrise","number":1,"outcome":"dreamt","startedAt":"2027-01-02T07:30:00Z"}],
          "rule":{"hour":9,"kind":"daily","minute":30},"start":5,"state":"active","stateAt":"2027-01-02T07:30:00Z","target":12,
          "timeZone":"Europe/Helsinki","updatedAt":"2027-01-03T07:40:00Z","weather":{"x":1}},
         {"id":"broken"}]
        """

    @Test func horizonsDecodeAsTheBridgeWritesThemAndAnUnreadableOneIsLeftOut() throws {
        let decoded = try decode([BRLenient<MachineHorizon>].self, Self.horizons).compactMap(\.value)
        #expect(decoded.map(\.id) == ["H1"])
        let horizon = try #require(decoded.first)
        #expect(horizon.state == .active)
        #expect(horizon.measure?.label == "first downloads a day")
        #expect(horizon.measure?.meets(12, with: 12.5) == true)
        #expect(horizon.start == 5 && horizon.target == 12)
        #expect(horizon.rule == ScheduleRule(kind: .daily, hour: 9, minute: 30))
        #expect(horizon.openAsks.map(\.id) == ["q1"])
        #expect(horizon.asks[1].readIn == 2)
        #expect(horizon.notes.map(\.text) == ["Look at Japan."])
        #expect(horizon.readings.map(\.value) == [5, 6.5])
        #expect(horizon.rounds.map(\.number) == [2, 1])
        #expect(horizon.rounds[0].learned == ["Words in the name count most."])
        #expect(horizon.rounds[1].cause == .clock && horizon.rounds[1].outcome == .reported)
        #expect(horizon.lastNews?.headline == "Three places won.")
        #expect(!horizon.measuring && horizon.running == nil)
    }

    @Test func aSessionNamesItsHorizonInAListingAndWhenRead() throws {
        let row = try decode(
            BRSummary.self,
            #"{"id":"S2","title":"Round 2 · Be found","createdAt":"2027-01-03T07:30:00Z","updatedAt":"2027-01-03T07:40:00Z","horizon":"H1"}"#)
        #expect(row.session(agentType: .claudeCode).horizonID == "H1")
        let session = try decode(
            BRSession.self,
            #"{"id":"S2","title":"Round 2 · Be found","messages":[],"horizonID":"H1"}"#)
        #expect(session.session(agentType: .claudeCode).horizonID == "H1")
    }

    @Test func aChangeSendsOnlyWhatChanges() throws {
        let json = String(
            decoding: try BridgeCoding.encoder.encode(HorizonChange(state: .paused, clear: [.target])), as: UTF8.self)
        #expect(json.contains(#""state":"paused""#))
        #expect(json.contains(#""clear":["target"]"#))
        #expect(!json.contains("goal") && !json.contains("rule"))
    }
}
