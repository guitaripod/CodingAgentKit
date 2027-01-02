import Foundation

/// How far a horizon has come, as one number its machine reads by itself: a command, and which
/// number of what it prints counts.
public struct HorizonMeasure: Codable, Sendable, Hashable {
    public var command: String
    /// What the number counts, in the person's words: "first downloads a day".
    public var label: String?
    public var unit: String?
    /// Which number of the output is meant; its first group where it has one. The last number
    /// printed without it.
    public var pattern: String?
    public var directory: String?
    /// A number that should fall, such as a loading time.
    public var lowerIsBetter: Bool?
    /// Seconds the command is given.
    public var timeout: Int?

    public init(
        command: String, label: String? = nil, unit: String? = nil, pattern: String? = nil, directory: String? = nil,
        lowerIsBetter: Bool? = nil, timeout: Int? = nil
    ) {
        self.command = command
        self.label = label
        self.unit = unit
        self.pattern = pattern
        self.directory = directory
        self.lowerIsBetter = lowerIsBetter
        self.timeout = timeout
    }

    /// Whether `value` is at the target or past it.
    public func meets(_ target: Double, with value: Double) -> Bool {
        lowerIsBetter == true ? value <= target : value >= target
    }
}

public struct HorizonReading: Codable, Sendable, Hashable {
    public var at: Date
    public var value: Double

    public init(at: Date, value: Double) {
        self.at = at
        self.value = value
    }
}

/// Something a horizon needs from the person before it can go on with one of its roads. The rest
/// of its work does not wait for it.
public struct HorizonAsk: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var round: Int
    public var text: String
    public var choices: [String]
    public var askedAt: Date
    public var answer: String?
    public var answeredAt: Date?
    /// The round that went on with the answer. It may be changed until then.
    public var readIn: Int?

    public init(
        id: String, round: Int, text: String, choices: [String] = [], askedAt: Date, answer: String? = nil,
        answeredAt: Date? = nil, readIn: Int? = nil
    ) {
        self.id = id
        self.round = round
        self.text = text
        self.choices = choices
        self.askedAt = askedAt
        self.answer = answer
        self.answeredAt = answeredAt
        self.readIn = readIn
    }

    public var isOpen: Bool { answer == nil }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        round = (try? values.decode(Int.self, forKey: .round)) ?? 0
        text = try values.decode(String.self, forKey: .text)
        choices = (try? values.decode([String].self, forKey: .choices)) ?? []
        askedAt = (try? values.decode(Date.self, forKey: .askedAt)) ?? .distantPast
        answer = try? values.decodeIfPresent(String.self, forKey: .answer)
        answeredAt = try? values.decodeIfPresent(Date.self, forKey: .answeredAt)
        readIn = try? values.decodeIfPresent(Int.self, forKey: .readIn)
    }

    private enum CodingKeys: String, CodingKey {
        case id, round, text, choices, askedAt, answer, answeredAt, readIn
    }
}

/// A word from the person that no round has read yet.
public struct HorizonNote: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var at: Date
    public var readIn: Int?

    public init(id: String, text: String, at: Date, readIn: Int? = nil) {
        self.id = id
        self.text = text
        self.at = at
        self.readIn = readIn
    }
}

/// One wake of a horizon: a fresh conversation that read where things stood, did what moved them
/// most and left a report.
public struct HorizonRound: Codable, Sendable, Hashable, Identifiable {
    /// What woke it: the clock, the person, an answer to what it had asked, the number meeting the
    /// target, or the day it was due.
    public enum Cause: String, Codable, Sendable, Hashable {
        case clock, person, answer, target, date
    }

    public enum Outcome: String, Codable, Sendable, Hashable {
        case running, reported, quiet, failed
    }

    public var number: Int
    public var cause: Cause
    public var startedAt: Date
    public var endedAt: Date?
    public var sessionID: String?
    public var outcome: Outcome
    public var headline: String?
    public var did: [String]
    public var learned: [String]
    public var next: String?
    /// The measure as the round began.
    public var value: Double?
    public var failure: String?

    public var id: Int { number }

    public init(
        number: Int, cause: Cause = .clock, startedAt: Date, endedAt: Date? = nil, sessionID: String? = nil,
        outcome: Outcome = .reported, headline: String? = nil, did: [String] = [], learned: [String] = [],
        next: String? = nil, value: Double? = nil, failure: String? = nil
    ) {
        self.number = number
        self.cause = cause
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sessionID = sessionID
        self.outcome = outcome
        self.headline = headline
        self.did = did
        self.learned = learned
        self.next = next
        self.value = value
        self.failure = failure
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = try values.decode(Int.self, forKey: .number)
        cause = (try? values.decode(String.self, forKey: .cause)).flatMap(Cause.init(rawValue:)) ?? .clock
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        endedAt = try? values.decodeIfPresent(Date.self, forKey: .endedAt)
        sessionID = try? values.decodeIfPresent(String.self, forKey: .sessionID)
        outcome = (try? values.decode(String.self, forKey: .outcome)).flatMap(Outcome.init(rawValue:)) ?? .reported
        headline = try? values.decodeIfPresent(String.self, forKey: .headline)
        did = (try? values.decode([String].self, forKey: .did)) ?? []
        learned = (try? values.decode([String].self, forKey: .learned)) ?? []
        next = try? values.decodeIfPresent(String.self, forKey: .next)
        value = try? values.decodeIfPresent(Double.self, forKey: .value)
        failure = try? values.decodeIfPresent(String.self, forKey: .failure)
    }

    private enum CodingKeys: String, CodingKey {
        case number, cause, startedAt, endedAt, sessionID, outcome, headline, did, learned, next, value, failure
    }
}

/// A goal that takes weeks, kept by a machine: what it should come to, the number that shows how
/// far it is, by when, how often a round wakes to work on it, and what a round may do alone.
public struct MachineHorizon: Codable, Sendable, Hashable, Identifiable {
    public enum State: String, Codable, Sendable, Hashable {
        case active, paused, reached, ended
    }

    public var id: String
    public var name: String
    /// `blue`, `orange`, `green`, `purple`, `pink`, `teal`, `indigo`, `red`, `yellow` or `gray`.
    public var hue: String
    public var goal: String
    public var charter: String
    public var directory: String?
    public var model: String?
    public var effort: String?
    public var measure: HorizonMeasure?
    /// The measure when the horizon began.
    public var start: Double?
    public var target: Double?
    public var by: Date?
    public var rule: ScheduleRule
    public var timeZone: String
    public var state: State
    public var stateAt: Date
    public var next: Date?
    public var createdAt: Date
    public var updatedAt: Date
    /// Open ones first, then those answered lately.
    public var asks: [HorizonAsk]
    public var notes: [HorizonNote]
    /// Why the measure could not be read the last time, until it can be.
    public var measureFailure: String?
    public var measuring: Bool
    /// One a day, oldest first.
    public var readings: [HorizonReading]
    /// The latest rounds, newest first.
    public var rounds: [HorizonRound]
    public var roundCount: Int
    public var running: HorizonRound?
    public var notebookPath: String
    public var notebookAt: Date?

    public init(
        id: String, name: String, hue: String = "orange", goal: String, charter: String = "", directory: String? = nil,
        model: String? = nil, effort: String? = nil, measure: HorizonMeasure? = nil, start: Double? = nil,
        target: Double? = nil, by: Date? = nil, rule: ScheduleRule = ScheduleRule(kind: .daily, hour: 9, minute: 0),
        timeZone: String = TimeZone.current.identifier, state: State = .active, stateAt: Date = Date(),
        next: Date? = nil, createdAt: Date = Date(), updatedAt: Date = Date(), asks: [HorizonAsk] = [],
        notes: [HorizonNote] = [], measureFailure: String? = nil, measuring: Bool = false,
        readings: [HorizonReading] = [], rounds: [HorizonRound] = [], roundCount: Int? = nil,
        running: HorizonRound? = nil, notebookPath: String = "", notebookAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.hue = hue
        self.goal = goal
        self.charter = charter
        self.directory = directory
        self.model = model
        self.effort = effort
        self.measure = measure
        self.start = start
        self.target = target
        self.by = by
        self.rule = rule
        self.timeZone = timeZone
        self.state = state
        self.stateAt = stateAt
        self.next = next
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.asks = asks
        self.notes = notes
        self.measureFailure = measureFailure
        self.measuring = measuring
        self.readings = readings
        self.rounds = rounds
        self.roundCount = roundCount ?? rounds.count
        self.running = running
        self.notebookPath = notebookPath
        self.notebookAt = notebookAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        hue = (try? values.decode(String.self, forKey: .hue)) ?? "orange"
        goal = (try? values.decode(String.self, forKey: .goal)) ?? ""
        charter = (try? values.decode(String.self, forKey: .charter)) ?? ""
        directory = try? values.decodeIfPresent(String.self, forKey: .directory)
        model = try? values.decodeIfPresent(String.self, forKey: .model)
        effort = try? values.decodeIfPresent(String.self, forKey: .effort)
        measure = try? values.decodeIfPresent(HorizonMeasure.self, forKey: .measure)
        start = try? values.decodeIfPresent(Double.self, forKey: .start)
        target = try? values.decodeIfPresent(Double.self, forKey: .target)
        by = try? values.decodeIfPresent(Date.self, forKey: .by)
        rule = (try? values.decode(ScheduleRule.self, forKey: .rule)) ?? ScheduleRule(kind: .daily, hour: 9, minute: 0)
        timeZone = (try? values.decode(String.self, forKey: .timeZone)) ?? TimeZone.current.identifier
        state = (try? values.decode(String.self, forKey: .state)).flatMap(State.init(rawValue:)) ?? .active
        createdAt = (try? values.decode(Date.self, forKey: .createdAt)) ?? .distantPast
        updatedAt = (try? values.decode(Date.self, forKey: .updatedAt)) ?? createdAt
        stateAt = (try? values.decode(Date.self, forKey: .stateAt)) ?? createdAt
        next = try? values.decodeIfPresent(Date.self, forKey: .next)
        asks = (try? values.decode([Lenient<HorizonAsk>].self, forKey: .asks))?.compactMap(\.value) ?? []
        notes = (try? values.decode([Lenient<HorizonNote>].self, forKey: .notes))?.compactMap(\.value) ?? []
        measureFailure = try? values.decodeIfPresent(String.self, forKey: .measureFailure)
        measuring = (try? values.decode(Bool.self, forKey: .measuring)) ?? false
        readings = (try? values.decode([Lenient<HorizonReading>].self, forKey: .readings))?.compactMap(\.value) ?? []
        rounds = (try? values.decode([Lenient<HorizonRound>].self, forKey: .rounds))?.compactMap(\.value) ?? []
        roundCount = (try? values.decode(Int.self, forKey: .roundCount)) ?? rounds.count
        running = try? values.decodeIfPresent(HorizonRound.self, forKey: .running)
        notebookPath = (try? values.decode(String.self, forKey: .notebookPath)) ?? ""
        notebookAt = try? values.decodeIfPresent(Date.self, forKey: .notebookAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, hue, goal, charter, directory, model, effort, measure, start, target, by, rule, timeZone
        case state, stateAt, next, createdAt, updatedAt, asks, notes, measureFailure, measuring, readings, rounds
        case roundCount, running, notebookPath, notebookAt
    }

    public var openAsks: [HorizonAsk] { asks.filter(\.isOpen) }

    /// The latest round that had something to say.
    public var lastNews: HorizonRound? { rounds.first { $0.outcome == .reported && $0.headline != nil } }
}

public struct HorizonNotebook: Codable, Sendable, Hashable {
    public var path: String
    public var text: String
    public var updatedAt: Date?

    public init(path: String, text: String, updatedAt: Date? = nil) {
        self.path = path
        self.text = text
        self.updatedAt = updatedAt
    }
}

/// A horizon to make, or a draft of one to look over before making it.
public struct HorizonDraft: Codable, Sendable, Hashable {
    public var name: String?
    public var hue: String?
    public var goal: String
    public var charter: String?
    public var directory: String?
    public var model: String?
    public var effort: String?
    public var measure: HorizonMeasure?
    public var start: Double?
    public var target: Double?
    public var by: Date?
    public var rule: ScheduleRule?
    public var timeZone: String?
    /// What the measure said on earlier days, where the person knows.
    public var readings: [HorizonReading]?
    /// What the first round should already know.
    public var notebook: String?
    /// Whether the first round begins at once. It does unless this is false.
    public var wake: Bool?

    public init(
        name: String? = nil, hue: String? = nil, goal: String, charter: String? = nil, directory: String? = nil,
        model: String? = nil, effort: String? = nil, measure: HorizonMeasure? = nil, start: Double? = nil,
        target: Double? = nil, by: Date? = nil, rule: ScheduleRule? = nil, timeZone: String? = nil,
        readings: [HorizonReading]? = nil, notebook: String? = nil, wake: Bool? = nil
    ) {
        self.name = name
        self.hue = hue
        self.goal = goal
        self.charter = charter
        self.directory = directory
        self.model = model
        self.effort = effort
        self.measure = measure
        self.start = start
        self.target = target
        self.by = by
        self.rule = rule
        self.timeZone = timeZone
        self.readings = readings
        self.notebook = notebook
        self.wake = wake
    }
}

/// What changes about a horizon; nil leaves a part as it is. An empty string clears a folder,
/// model or effort.
public struct HorizonChange: Codable, Sendable, Hashable {
    /// The parts that can be taken away altogether.
    public enum Part: String, Codable, Sendable, Hashable {
        case measure, target, by, readings
    }

    public var name: String?
    public var hue: String?
    public var goal: String?
    public var charter: String?
    public var directory: String?
    public var model: String?
    public var effort: String?
    public var measure: HorizonMeasure?
    public var target: Double?
    public var by: Date?
    public var rule: ScheduleRule?
    public var timeZone: String?
    public var state: MachineHorizon.State?
    public var clear: [Part]?

    public init(
        name: String? = nil, hue: String? = nil, goal: String? = nil, charter: String? = nil,
        directory: String? = nil, model: String? = nil, effort: String? = nil, measure: HorizonMeasure? = nil,
        target: Double? = nil, by: Date? = nil, rule: ScheduleRule? = nil, timeZone: String? = nil,
        state: MachineHorizon.State? = nil, clear: [Part]? = nil
    ) {
        self.name = name
        self.hue = hue
        self.goal = goal
        self.charter = charter
        self.directory = directory
        self.model = model
        self.effort = effort
        self.measure = measure
        self.target = target
        self.by = by
        self.rule = rule
        self.timeZone = timeZone
        self.state = state
        self.clear = clear
    }
}

/// What a measure said when it was tried.
public struct HorizonTrial: Codable, Sendable, Hashable {
    public var value: Double?
    public var failure: String?
    public var output: String?
    public var seconds: Double

    public init(value: Double? = nil, failure: String? = nil, output: String? = nil, seconds: Double = 0) {
        self.value = value
        self.failure = failure
        self.output = output
        self.seconds = seconds
    }
}

/// A server that keeps horizons. tailscode-server does from 1.111.0.
public protocol MachineHorizons: Sendable {
    /// Nil when this server keeps no horizons.
    func machineHorizons() async throws -> [MachineHorizon]?
    func machineHorizon(_ id: String) async throws -> MachineHorizon
    func createHorizon(_ draft: HorizonDraft) async throws -> MachineHorizon
    func updateHorizon(_ id: String, _ change: HorizonChange) async throws -> MachineHorizon
    func deleteHorizon(_ id: String) async throws
    /// A draft made from a sentence by an agent that reads the folder. Nothing is saved.
    func draftHorizon(_ text: String, directory: String?) async throws -> HorizonDraft
    func tryHorizonMeasure(_ measure: HorizonMeasure, directory: String?) async throws -> HorizonTrial
    /// Every round the machine kept, newest first.
    func horizonRounds(_ id: String) async throws -> [HorizonRound]
    func horizonNotebook(_ id: String) async throws -> HorizonNotebook
    /// Begins a round now.
    func wakeHorizon(_ id: String) async throws -> MachineHorizon
    /// Reads the number now.
    func measureHorizon(_ id: String) async throws -> MachineHorizon
    /// A word for the next round; `wake` begins one for it now.
    func tellHorizon(_ id: String, _ text: String, wake: Bool) async throws -> MachineHorizon
    /// Takes back a word no round has read yet.
    func untellHorizon(_ id: String, note: String) async throws -> MachineHorizon
    func answerHorizon(_ id: String, ask: String, _ answer: String) async throws -> MachineHorizon
}
