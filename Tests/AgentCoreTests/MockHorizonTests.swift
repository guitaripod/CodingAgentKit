import AgentCore
import AgentTestSupport
import Testing

@Suite struct MockHorizonTests {
    @Test func aMockMachineKeepsHorizonsTheWayABridgeDoes() async throws {
        let mock = MockBackend(horizons: MockHorizons(horizons: []))
        #expect(mock.capabilities.supportsHorizons)
        let made = try await mock.createHorizon(HorizonDraft(name: "Be found", goal: "Twelve a day"))
        #expect(made.running?.number == 1 && made.roundCount == 1)
        await #expect(throws: AgentError.self) { try await mock.wakeHorizon(made.id) }
        let paused = try await mock.updateHorizon(made.id, HorizonChange(state: .paused))
        #expect(paused.state == .paused && paused.next == nil)
        let told = try await mock.tellHorizon(made.id, "Look at Japan.", wake: false)
        #expect(told.notes.count == 1)
        #expect(try await mock.untellHorizon(made.id, note: told.notes[0].id).notes.isEmpty)
        try await mock.deleteHorizon(made.id)
        #expect(try await mock.machineHorizons()?.isEmpty == true)
    }
}
