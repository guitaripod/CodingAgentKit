import AgentCore
import Foundation

extension MockBackend: MachineScheduling {
    public func machineSchedules() async throws -> [MachineSchedule]? {
        withMachine { $0.machineSchedules }
    }

    public func createSchedule(_ draft: ScheduleDraft) async throws -> MachineSchedule {
        try withMachine { state in
            guard state.machineSchedules != nil else { throw AgentError.unsupported("schedules") }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = draft.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
            let made = MachineSchedule(
                id: UUID().uuidString, text: draft.text,
                title: draft.title ?? String(draft.text.prefix(48)), model: draft.model,
                effort: draft.effort, directory: draft.directory, rule: draft.rule,
                timeZone: calendar.timeZone.identifier,
                next: draft.rule.next(after: Date(), calendar: calendar),
                thread: draft.thread ?? .continue, quiet: draft.quiet ?? draft.rule.isRepeating,
                sessionID: draft.sessionID, createdAt: Date(), createdBy: draft.createdBy)
            state.machineSchedules?.append(made)
            return made
        }
    }

    public func updateSchedule(_ id: String, _ change: ScheduleChange) async throws -> MachineSchedule {
        try withMachine { state in
            guard let index = state.machineSchedules?.firstIndex(where: { $0.id == id }),
                var schedule = state.machineSchedules?[index]
            else { throw AgentError.http(status: 404, body: "no such schedule") }
            if let text = change.text { schedule.text = text }
            if let title = change.title { schedule.title = title }
            if let model = change.model { schedule.model = model }
            if let effort = change.effort { schedule.effort = effort }
            if let paused = change.paused { schedule.paused = paused }
            if let thread = change.thread { schedule.thread = thread }
            if let quiet = change.quiet { schedule.quiet = quiet }
            if let rule = change.rule {
                schedule.rule = rule
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(identifier: schedule.timeZone) ?? .current
                schedule.next = rule.next(after: Date(), calendar: calendar)
            }
            state.machineSchedules?[index] = schedule
            return schedule
        }
    }

    public func deleteSchedule(_ id: String) async throws {
        withMachine { $0.machineSchedules?.removeAll { $0.id == id } }
    }

    public func runSchedule(_ id: String) async throws -> MachineSchedule {
        try withMachine { state in
            guard let index = state.machineSchedules?.firstIndex(where: { $0.id == id }),
                var schedule = state.machineSchedules?[index]
            else { throw AgentError.http(status: 404, body: "no such schedule") }
            schedule.runs.insert(
                ScheduleRun(
                    id: UUID().uuidString, scheduledFor: Date(), startedAt: Date(), endedAt: Date(),
                    sessionID: schedule.sessionID, outcome: .answered),
                at: 0)
            state.machineSchedules?[index] = schedule
            return schedule
        }
    }
}

extension MockBackend: MachineAgentHosting {
    public func machineAgents(refreshBrains: Bool) async throws -> MachineAgentsReport? {
        withMachine { $0.machineAgents }
    }

    public func agentRegistry() async throws -> [RegistryAgent] { agentRegistry }

    public func formerIDs(of agentID: String) async throws -> [String: String] {
        withMachine { $0.formerIDs[agentID] ?? [:] }
    }

    /// The ids an earlier server listed an agent's conversations under, each with the
    /// conversation it is here, the way a bridge that took that server over answers.
    public func hold(formerIDs: [String: String], of agentID: String) {
        withMachine { $0.formerIDs[agentID] = formerIDs }
    }

    /// A running former server is turned off, any other state is answered as it is, and a
    /// machine told nothing of the agent's former server cannot be asked, as an older bridge.
    public func retireFormerServer(of agentID: String) async throws -> FormerServerState? {
        withMachine { state in
            state.formerServerRetirements.append(agentID)
            guard let held = state.formerServers[agentID] else { return nil }
            if held == .running { state.formerServers[agentID] = .off }
            return state.formerServers[agentID]
        }
    }

    /// What the service of an agent's former server is doing on this machine.
    public func hold(formerServer state: FormerServerState, of agentID: String) {
        withMachine { $0.formerServers[agentID] = state }
    }

    public func formerServer(of agentID: String) -> FormerServerState? {
        withMachine { $0.formerServers[agentID] }
    }

    /// The agents whose former server this machine was asked to turn off, in the order asked.
    public var formerServerRetirements: [String] {
        withMachine { $0.formerServerRetirements }
    }

    public func key(provingFormerPassword password: String, of agentID: String) async throws -> String? {
        withMachine { state in
            guard let proof = state.formerProofs[agentID], proof.password == password else { return nil }
            return proof.key
        }
    }

    /// The key this server gives a device that proves it held `password` for the agent's former
    /// server.
    public func hold(key: String, forFormerPassword password: String, of agentID: String) {
        withMachine { $0.formerProofs[agentID] = (password, key) }
    }

    public func addAgent(_ id: String) async throws -> MachineAgent {
        try settle(id) { agent in
            agent.added = true
            if agent.state == .notAdded { agent.state = agent.models.isEmpty ? .needsBrain : .ready }
        }
    }

    public func removeAgent(_ id: String) async throws {
        _ = try? settle(id) { agent in
            agent.added = false
            agent.state = .notAdded
        }
    }

    public func checkAgent(_ id: String) async throws -> MachineAgent {
        try settle(id) { _ in }
    }

    public func installAgent(_ id: String) async throws -> MachineAgent {
        if withMachine({ $0.machineAgents?.agents.contains { $0.id == id } }) != true,
            let entry = agentRegistry.first(where: { $0.id == id })
        {
            withMachine {
                $0.machineAgents?.agents.append(
                    MachineAgent(
                        id: entry.id, name: entry.name, version: entry.version,
                        description: entry.description, icon: entry.icon, source: "installed",
                        added: true, state: .ready,
                        models: [MachineAgent.Choice(id: "default", name: entry.name)],
                        distribution: entry.distribution))
            }
        }
        return try settle(id) { $0.added = true }
    }

    public func setAgentKey(_ id: String, env: String, value: String) async throws -> MachineAgent {
        try settle(id) { agent in
            agent.keys = agent.keys.map { key in
                var kept = key
                if key.env == env { kept.set = true }
                return kept
            }
            agent.added = true
            agent.state = .ready
            if agent.models.isEmpty { agent.models = [MachineAgent.Choice(id: "default", name: agent.name)] }
        }
    }

    public func setAgentBrain(_ id: String, _ choice: AgentBrainChoice) async throws -> MachineAgent {
        let brains = withMachine { $0.machineAgents?.brains ?? [] }
        return try settle(id) { agent in
            let server = brains.first { $0.id == choice.brain } ?? brains.first
            agent.brain = MachineAgent.Brain(
                kind: choice.kind, name: choice.kind == "local" ? (server?.name ?? "local") : (choice.provider ?? "key"),
                baseURL: server?.baseURL, model: choice.model, provider: choice.provider)
            if choice.kind == "local", let server {
                agent.models = server.models.map { MachineAgent.Choice(id: "custom:\($0.id)", name: $0.name) }
                agent.currentModel = choice.model.map { "custom:\($0)" }
            }
            agent.added = true
            agent.state = .ready
        }
    }

    public func startAgentSignIn(_ id: String, method: String) async throws -> AgentSignInRelay {
        let relay = AgentSignInRelay(
            agent: id, method: method, state: .running,
            lines: ["Open this link to sign in:", "https://example.com/device", "and enter the code ABCD-1234"],
            links: ["https://example.com/device"], codes: ["ABCD-1234"])
        withMachine { $0.signIns[id] = relay }
        return relay
    }

    public func agentSignIn(_ id: String) async throws -> AgentSignInRelay? {
        withMachine { $0.signIns[id] }
    }

    public func sendAgentSignIn(_ id: String, text: String) async throws {
        withMachine { $0.signIns[id]?.state = .succeeded }
        _ = try? settle(id) { agent in
            agent.state = .ready
            agent.added = true
            if agent.models.isEmpty { agent.models = [MachineAgent.Choice(id: "default", name: agent.name)] }
        }
    }

    public func cancelAgentSignIn(_ id: String) async throws {
        withMachine { $0.signIns[id]?.state = .cancelled }
    }

    private func settle(_ id: String, _ change: (inout MachineAgent) -> Void) throws -> MachineAgent {
        try withMachine { state in
            guard let index = state.machineAgents?.agents.firstIndex(where: { $0.id == id }),
                var agent = state.machineAgents?.agents[index]
            else { throw AgentError.http(status: 422, body: "no such agent") }
            change(&agent)
            agent.checkedAt = Date()
            state.machineAgents?.agents[index] = agent
            return agent
        }
    }
}

extension MockBackend: CoreYieldingBackend {
    /// Gives the demo machine processors to show; nil keeps it a server too old for the routes.
    public func setMachineCores(_ cores: MachineCores?) {
        withMachine { $0.machineCores = cores }
    }

    public func machineCores() async throws -> MachineCores? {
        withMachine { $0.machineCores }
    }

    public func setCoreYield(_ enabled: Bool) async throws -> MachineCores? {
        withMachine { state in
            guard var cores = state.machineCores, cores.canYield else { return state.machineCores }
            cores.yielding = enabled
            cores.agents = Self.agents(of: cores)
            state.machineCores = cores
            return cores
        }
    }

    public func setCoreLend(_ lent: Int) async throws -> MachineCores? {
        withMachine { state in
            guard var cores = state.machineCores, cores.canYield else { return state.machineCores }
            cores.fastCores = cores.fastCores ?? cores.fastCoreCount
            cores.lend = min(max(lent, 0), cores.mostLent)
            cores.agents = Self.agents(of: cores)
            state.machineCores = cores
            return cores
        }
    }

    /// Where a real server would put agents: the efficient cores and the last `lend` fast physical
    /// cores while the person is here, every core otherwise.
    private static func agents(of cores: MachineCores) -> [Int] {
        if cores.isPlayingNow { return cores.efficient.map(\.id).sorted() }
        guard cores.yielding, cores.away?.isAway != true else { return cores.cpus.map(\.id) }
        let lentCores = Set(Set(cores.fast.map(\.core)).sorted(by: >).prefix(cores.lend ?? 0))
        return (cores.efficient + cores.fast.filter { lentCores.contains($0.core) }).map(\.id).sorted()
    }

    public func setCoreAway(enabled: Bool?, after: Int?, onLock: Bool?, holds: Bool?) async throws -> MachineCores? {
        withMachine { state in
            guard var cores = state.machineCores, cores.canYield else { return state.machineCores }
            var away = cores.away ?? MachineCores.Away(available: true, enabled: false, after: 300, isAway: false)
            if let enabled { away.enabled = enabled }
            if let after {
                away.after = away.offeredTimes.min { abs($0 - after) < abs($1 - after) } ?? 300
            }
            if let onLock { away.onLock = onLock }
            if let holds { away.holds = holds }
            if !away.enabled { away.isAway = false }
            cores.away = away
            cores.agents = Self.agents(of: cores)
            state.machineCores = cores
            return cores
        }
    }

    public func setCoreGame(_ enabled: Bool) async throws -> MachineCores? {
        withMachine { state in
            guard var cores = state.machineCores, cores.canYield else { return state.machineCores }
            var game = cores.game ?? MachineCores.Game(enabled: true, playing: false)
            game.enabled = enabled
            if !enabled {
                game.playing = false
                game.title = nil
                game.since = nil
            }
            cores.game = game
            cores.agents = Self.agents(of: cores)
            state.machineCores = cores
            return cores
        }
    }

    /// Answers after as long as a real machine takes, with a fast core at one and an efficient
    /// one at about two thirds of it, each a little apart from its neighbours.
    public func probeCores() async throws -> MachineCores? {
        try await Task.sleep(for: .milliseconds(1800))
        return withMachine { state in
            guard var cores = state.machineCores else { return nil }
            let scores = cores.cpus.map { cpu in
                let wobble = Double((cpu.id * 37) % 9) / 1000
                return MachineCores.Score(id: cpu.id, score: cpu.isEfficient ? 0.645 + wobble : 0.99 + wobble / 9)
            }
            cores.probe = MachineCores.Probe(at: Date(), scores: scores)
            state.machineCores = cores
            return cores
        }
    }
}
