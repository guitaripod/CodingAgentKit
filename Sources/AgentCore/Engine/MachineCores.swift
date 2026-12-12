import Foundation

/// The processors of the machine a server runs on, and which of them its agents may use.
///
/// A hybrid processor has fast cores and efficient ones. The person at the machine wants the fast
/// ones for whatever they are doing; agents rarely need an answer in the next second. A server
/// that can leave the fast cores to the person says so (`canYield`), keeps the choice as the
/// machine's own (`yielding`), and can time every core alone so the choice is made on that
/// machine's numbers (`probe`).
public struct MachineCores: Sendable, Hashable, Codable {
    public struct CPU: Sendable, Hashable, Codable, Identifiable {
        public var id: Int
        /// `fast` or `efficient`; a kind this build does not know is read as fast.
        public var kind: String
        /// The lowest-numbered thread of its physical core, so a core's threads sit together.
        public var core: Int

        public var isEfficient: Bool { kind == "efficient" }

        public init(id: Int, kind: String, core: Int) {
            self.id = id
            self.kind = kind
            self.core = core
        }
    }

    public struct Score: Sendable, Hashable, Codable {
        public var id: Int
        /// Speed alone on its core, against the fastest core measured (1).
        public var score: Double

        public init(id: Int, score: Double) {
            self.id = id
            self.score = score
        }
    }

    public struct Probe: Sendable, Hashable, Codable {
        public var at: Date
        public var scores: [Score]

        public init(at: Date, scores: [Score]) {
            self.at = at
            self.scores = scores
        }
    }

    /// The second switch: while the person is away from the machine, agents get every core.
    /// What counts as away is the desktop's word: nobody at the keyboard, mouse or pad for
    /// `after` seconds with nothing holding the screen awake, or a locked screen.
    public struct Away: Sendable, Hashable, Codable {
        /// A desktop session is there to say when the person steps away; without one (a machine
        /// nobody is logged in to) the switch can be set but nothing will flip it.
        public var available: Bool
        public var enabled: Bool
        public var after: Int
        /// Away right now, so agents run on every core.
        public var isAway: Bool
        public var since: Date?
        /// A locked screen counts as away at once; absent before 1.58.0, which always counted it.
        public var onLock: Bool?
        /// A film or game keeping the screen awake counts as the person being here; absent before
        /// 1.58.0, which always counted it.
        public var holds: Bool?
        /// The desktop can tell input apart from something holding the screen awake, so `holds`
        /// can be turned off.
        public var canIgnoreHolds: Bool?

        /// The times a 1.58.0 server offers, shortest first.
        public static let choices = [60, 120, 180, 300, 600, 900, 1200, 1800, 2700, 3600, 5400, 7200]
        /// The times a server before 1.58.0 offers, which snaps anything else to one of them.
        public static let earlierChoices = [60, 120, 300, 600, 900, 1800, 3600]

        /// Whether this server takes the lock and wake-hold choices.
        public var offersChoices: Bool { onLock != nil && holds != nil }
        public var countsLock: Bool { onLock ?? true }
        public var countsHolds: Bool { holds ?? true }
        /// The times this server offers: the finer set once it takes the newer choices.
        public var offeredTimes: [Int] { offersChoices ? Self.choices : Self.earlierChoices }

        public init(
            available: Bool, enabled: Bool, after: Int, isAway: Bool, since: Date? = nil, onLock: Bool? = nil,
            holds: Bool? = nil, canIgnoreHolds: Bool? = nil
        ) {
            self.available = available
            self.enabled = enabled
            self.after = after
            self.isAway = isAway
            self.since = since
            self.onLock = onLock
            self.holds = holds
            self.canIgnoreHolds = canIgnoreHolds
        }
    }

    /// Game mode: while a game Steam started runs, agents keep to the efficient cores whatever the
    /// other switches say. Absent on a server before 1.64.0.
    public struct Game: Sendable, Hashable, Codable {
        public var enabled: Bool
        /// A game runs right now, so agents are on the efficient cores until it ends.
        public var playing: Bool
        /// The game's name, from Steam's records or its program's; nil when neither says.
        public var title: String?
        public var since: Date?

        public init(enabled: Bool, playing: Bool, title: String? = nil, since: Date? = nil) {
            self.enabled = enabled
            self.playing = playing
            self.title = title
            self.since = since
        }
    }

    public var platform: String?
    public var cpus: [CPU]
    public var canYield: Bool
    public var yielding: Bool
    /// The processors the server's work may run on right now, whoever set that.
    public var agents: [Int]
    public var probe: Probe?
    /// Absent on a server too old for the second switch.
    public var away: Away?
    /// Fast physical cores agents may also use while the person is here, counted from the last;
    /// absent on a server before 1.58.0, which lends none.
    public var lend: Int?
    /// Fast physical cores the server could lend; `lend` is at most one fewer.
    public var fastCores: Int?
    public var game: Game?

    public init(
        platform: String?, cpus: [CPU], canYield: Bool, yielding: Bool, agents: [Int], probe: Probe? = nil,
        away: Away? = nil, lend: Int? = nil, fastCores: Int? = nil, game: Game? = nil
    ) {
        self.platform = platform
        self.cpus = cpus
        self.canYield = canYield
        self.yielding = yielding
        self.agents = agents
        self.probe = probe
        self.away = away
        self.lend = lend
        self.fastCores = fastCores
        self.game = game
    }

    /// A game runs and game mode keeps agents off the fast cores until it ends.
    public var isPlayingNow: Bool { game?.enabled == true && game?.playing == true }

    /// The server can lend fast cores, and has more than one to lend from.
    public var canLend: Bool { lend != nil && (fastCores ?? 0) > 1 }
    /// The most fast cores agents may borrow: all but one, so the person always keeps a fast core.
    public var mostLent: Int { max((fastCores ?? 0) - 1, 0) }
    /// Fast processors agents use right now while the person is here.
    public var lentCPUs: [CPU] {
        guard yielding, !isAwayNow, !isPlayingNow else { return [] }
        let agents = Set(self.agents)
        return fast.filter { agents.contains($0.id) }
    }

    /// The person stepped away and agents have every core for now.
    public var isAwayNow: Bool { self.yielding && away?.isAway == true && !isPlayingNow }

    public var fast: [CPU] { cpus.filter { !$0.isEfficient } }
    public var efficient: [CPU] { cpus.filter(\.isEfficient) }

    /// Physical cores of each kind, which is what a person counts.
    public var fastCoreCount: Int { Set(fast.map(\.core)).count }
    public var efficientCoreCount: Int { Set(efficient.map(\.core)).count }

    public func score(of id: Int) -> Double? {
        probe?.scores.first { $0.id == id }?.score
    }

    /// What an efficient core is worth against a fast one, the middle of each kind's
    /// measurements; nil before a measurement or on a machine with one kind.
    public var efficientShare: Double? {
        guard let fastMiddle = Self.median(fast.compactMap { score(of: $0.id) }),
            let efficientMiddle = Self.median(efficient.compactMap { score(of: $0.id) }), fastMiddle > 0
        else { return nil }
        return efficientMiddle / fastMiddle
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        platform = try container.decodeIfPresent(String.self, forKey: .platform)
        cpus = (try? container.decodeIfPresent([CPU].self, forKey: .cpus)) ?? []
        canYield = (try? container.decodeIfPresent(Bool.self, forKey: .canYield)) ?? false
        yielding = (try? container.decodeIfPresent(Bool.self, forKey: .yielding)) ?? false
        agents = (try? container.decodeIfPresent([Int].self, forKey: .agents)) ?? []
        probe = try? container.decodeIfPresent(Probe.self, forKey: .probe)
        away = try? container.decodeIfPresent(Away.self, forKey: .away)
        lend = try? container.decodeIfPresent(Int.self, forKey: .lend)
        fastCores = try? container.decodeIfPresent(Int.self, forKey: .fastCores)
        game = try? container.decodeIfPresent(Game.self, forKey: .game)
    }
}

/// A backend whose server can say which cores its agents run on, leave the fast ones to the
/// person, and time every core. Every method returns nil for a server too old for the routes,
/// which is *cannot say* and is shown as nothing rather than as an error.
public protocol CoreYieldingBackend: CodingAgentBackend {
    func machineCores() async throws -> MachineCores?
    func setCoreYield(_ enabled: Bool) async throws -> MachineCores?
    /// How many fast physical cores agents may also use while the person is here, from the last.
    func setCoreLend(_ cores: Int) async throws -> MachineCores?
    /// Times every core alone, a few seconds on the server, and returns the whole picture.
    func probeCores() async throws -> MachineCores?
    /// The second switch, each part alone: whether agents take every core while the person is
    /// away, after how many seconds of nobody there (snapped to the server's times), whether a
    /// locked screen counts, and whether a film or game keeping the screen awake counts as there.
    func setCoreAway(enabled: Bool?, after: Int?, onLock: Bool?, holds: Bool?) async throws -> MachineCores?
    /// Game mode: whether agents keep to the efficient cores while a game Steam started runs.
    func setCoreGame(_ enabled: Bool) async throws -> MachineCores?
}

extension CoreYieldingBackend {
    public func setCoreAway(enabled: Bool?, after: Int?) async throws -> MachineCores? {
        try await setCoreAway(enabled: enabled, after: after, onLock: nil, holds: nil)
    }
}
