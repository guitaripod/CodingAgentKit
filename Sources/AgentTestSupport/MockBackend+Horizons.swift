import AgentCore
import Foundation

/// The horizons a mock machine keeps, with their notebooks and every round they had.
public struct MockHorizons: Sendable {
    public var horizons: [MachineHorizon]
    public var notebooks: [String: String]
    /// Rounds beyond the ones a horizon carries itself, by horizon.
    public var rounds: [String: [HorizonRound]]

    public init(
        horizons: [MachineHorizon], notebooks: [String: String] = [:], rounds: [String: [HorizonRound]] = [:]
    ) {
        self.horizons = horizons
        self.notebooks = notebooks
        self.rounds = rounds
    }
}

extension MockBackend: MachineHorizons {
    public func machineHorizons() async throws -> [MachineHorizon]? { withMachine { $0.machineHorizons } }

    public func machineHorizon(_ id: String) async throws -> MachineHorizon { try changing(id) { _, _ in } }

    public func createHorizon(_ draft: HorizonDraft) async throws -> MachineHorizon {
        try withMachine { state in
            guard state.machineHorizons != nil else { throw AgentError.unsupported("horizons") }
            let now = Date()
            let rule = draft.rule ?? ScheduleRule(kind: .daily, hour: 9, minute: 0)
            var horizon = MachineHorizon(
                id: UUID().uuidString, name: draft.name ?? String(draft.goal.prefix(40)), hue: draft.hue ?? "orange",
                goal: draft.goal, charter: draft.charter ?? "", directory: draft.directory, model: draft.model,
                effort: draft.effort, measure: draft.measure, start: draft.start ?? draft.readings?.first?.value,
                target: draft.target, by: draft.by, rule: rule, stateAt: now,
                next: rule.next(after: now, calendar: .current), createdAt: now, updatedAt: now,
                readings: draft.readings ?? [], notebookPath: "~/.tailscode-server/horizons/notebook.md")
            if draft.wake != false { Self.begin(&horizon, cause: .person, at: now) }
            state.machineHorizons?.append(horizon)
            state.horizonNotebooks[horizon.id] = draft.notebook
            return horizon
        }
    }

    public func updateHorizon(_ id: String, _ change: HorizonChange) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in
            if let name = change.name { horizon.name = name }
            if let hue = change.hue { horizon.hue = hue }
            if let goal = change.goal { horizon.goal = goal }
            if let charter = change.charter { horizon.charter = charter }
            if let directory = change.directory { horizon.directory = directory.isEmpty ? nil : directory }
            if let model = change.model { horizon.model = model.isEmpty ? nil : model }
            if let effort = change.effort { horizon.effort = effort.isEmpty ? nil : effort }
            if let measure = change.measure { horizon.measure = measure }
            if let target = change.target { horizon.target = target }
            if let by = change.by { horizon.by = by }
            if let rule = change.rule { horizon.rule = rule }
            for part in change.clear ?? [] {
                switch part {
                case .measure: horizon.measure = nil
                case .target: horizon.target = nil
                case .by: horizon.by = nil
                case .readings: horizon.readings = []
                }
            }
            if let state = change.state, state != horizon.state { (horizon.state, horizon.stateAt) = (state, Date()) }
            horizon.next = horizon.state == .active ? horizon.rule.next(after: Date(), calendar: .current) : nil
        }
    }

    public func deleteHorizon(_ id: String) async throws {
        withMachine { $0.machineHorizons?.removeAll { $0.id == id } }
    }

    public func draftHorizon(_ text: String, directory: String?) async throws -> HorizonDraft {
        HorizonDraft(
            name: "Faster first screen", hue: "teal", goal: text,
            charter: "Change one thing at a time and measure before and after. Ask before anything is published.",
            directory: directory,
            measure: HorizonMeasure(command: "scripts/cold-start.sh", label: "seconds to the first screen", lowerIsBetter: true),
            target: 0.8, by: Date().addingTimeInterval(60 * 86_400),
            rule: ScheduleRule(kind: .weekdays, hour: 9, minute: 30))
    }

    public func tryHorizonMeasure(_ measure: HorizonMeasure, directory: String?) async throws -> HorizonTrial {
        HorizonTrial(value: 1.9, output: "1.9", seconds: 2)
    }

    public func horizonRounds(_ id: String) async throws -> [HorizonRound] {
        withMachine { state in
            let carried = state.machineHorizons?.first { $0.id == id }?.rounds ?? []
            let numbers = Set(carried.map(\.number))
            return carried + (state.horizonRounds[id] ?? []).filter { !numbers.contains($0.number) }
        }
    }

    public func horizonNotebook(_ id: String) async throws -> HorizonNotebook {
        withMachine { state in
            HorizonNotebook(
                path: state.machineHorizons?.first { $0.id == id }?.notebookPath ?? "",
                text: state.horizonNotebooks[id] ?? "", updatedAt: Date())
        }
    }

    public func wakeHorizon(_ id: String) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in
            guard horizon.running == nil else {
                throw AgentError.http(status: 409, body: "A round is already at work.")
            }
            if horizon.state != .active { (horizon.state, horizon.stateAt) = (.active, Date()) }
            Self.begin(&horizon, cause: .person, at: Date())
        }
    }

    public func measureHorizon(_ id: String) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in
            guard let last = horizon.readings.last else { return }
            horizon.readings.append(HorizonReading(at: Date(), value: last.value))
        }
    }

    public func tellHorizon(_ id: String, _ text: String, wake: Bool) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in
            horizon.notes.append(HorizonNote(id: UUID().uuidString, text: text, at: Date()))
            if wake, horizon.running == nil { Self.begin(&horizon, cause: .person, at: Date()) }
        }
    }

    public func untellHorizon(_ id: String, note: String) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in horizon.notes.removeAll { $0.id == note } }
    }

    public func answerHorizon(_ id: String, ask: String, _ answer: String) async throws -> MachineHorizon {
        try changing(id) { horizon, _ in
            guard let index = horizon.asks.firstIndex(where: { $0.id == ask }) else {
                throw AgentError.http(status: 404, body: "There is no such question.")
            }
            (horizon.asks[index].answer, horizon.asks[index].answeredAt) = (answer, Date())
        }
    }

    private func changing(
        _ id: String, _ change: (inout MachineHorizon, inout Mutable) throws -> Void
    ) throws -> MachineHorizon {
        try withMachine { state in
            guard let index = state.machineHorizons?.firstIndex(where: { $0.id == id }),
                var horizon = state.machineHorizons?[index]
            else { throw AgentError.http(status: 404, body: "There is no such horizon on this machine.") }
            try change(&horizon, &state)
            horizon.updatedAt = Date()
            state.machineHorizons?[index] = horizon
            return horizon
        }
    }

    private static func begin(_ horizon: inout MachineHorizon, cause: HorizonRound.Cause, at moment: Date) {
        let round = HorizonRound(
            number: horizon.roundCount + 1, cause: cause, startedAt: moment, outcome: .running,
            value: horizon.readings.last?.value)
        horizon.running = round
        horizon.rounds.insert(round, at: 0)
        horizon.roundCount += 1
    }
}
