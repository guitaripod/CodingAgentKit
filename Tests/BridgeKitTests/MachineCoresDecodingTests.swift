import AgentCore
import Foundation
import Testing

@testable import BridgeKit

@Suite struct MachineCoresDecodingTests {
    private func decode(_ json: String) throws -> MachineCores {
        try BridgeCoding.decoder.decode(MachineCores.self, from: Data(json.utf8))
    }

    /// The answer an Intel hybrid machine gives after a measurement, cut to two cores of each kind.
    @Test func aHybridMachineCountsItsCoresAndWeighsThem() throws {
        let cores = try decode(
            #"""
            {"platform":"linux","canYield":true,"yielding":true,"agents":[4,5],
             "cpus":[{"id":0,"kind":"fast","core":0},{"id":1,"kind":"fast","core":0},
                     {"id":2,"kind":"fast","core":2},{"id":3,"kind":"fast","core":2},
                     {"id":4,"kind":"efficient","core":4},{"id":5,"kind":"efficient","core":5}],
             "probe":{"at":"2026-12-06T12:47:08Z","scores":[
               {"id":0,"score":1},{"id":1,"score":0.98},{"id":2,"score":0.99},{"id":3,"score":0.97},
               {"id":4,"score":0.65},{"id":5,"score":0.64}]}}
            """#)

        #expect(cores.fastCoreCount == 2)
        #expect(cores.efficientCoreCount == 2)
        #expect(cores.efficient.map(\.id) == [4, 5])
        let share = try #require(cores.efficientShare)
        #expect(abs(share - 0.645 / 0.985) < 0.0001)
    }

    /// A server that has not measured, or a Mac that cannot yield, says less and still reads.
    @Test func anAnswerWithoutAMeasurementHasNoShare() throws {
        let cores = try decode(#"{"platform":"macos","cpus":[],"canYield":false,"yielding":false,"agents":[]}"#)
        #expect(!cores.canYield)
        #expect(cores.efficientShare == nil)
        #expect(cores.probe == nil)
    }

    /// A kind this build has never heard of is not efficient, so it is never counted as freed.
    @Test func anUnknownKindIsNotEfficient() throws {
        let cores = try decode(
            #"{"cpus":[{"id":0,"kind":"turbo","core":0}],"canYield":false,"yielding":false,"agents":[0]}"#)
        #expect(cores.efficient.isEmpty)
        #expect(cores.fast.map(\.id) == [0])
    }

    /// The second switch as a 1.55.0 server reports it while the person is away.
    @Test func theAwaySwitchReadsBack() throws {
        let cores = try decode(
            #"""
            {"canYield":true,"yielding":true,"agents":[0,1],
             "cpus":[{"id":0,"kind":"fast","core":0},{"id":1,"kind":"efficient","core":1}],
             "away":{"available":true,"enabled":true,"after":300,"isAway":true,"since":"2026-12-06T14:37:29Z"}}
            """#)
        let away = try #require(cores.away)
        #expect(away.enabled && away.isAway && away.after == 300 && away.since != nil)
        #expect(cores.isAwayNow)
        #expect(!away.offersChoices && away.countsLock && away.countsHolds)
        #expect(away.offeredTimes == MachineCores.Away.earlierChoices)
        #expect(!cores.canLend && cores.lentCPUs.isEmpty)
    }

    /// A 1.58.0 server lending one fast core while the person is here, with input-only idle on.
    @Test func lentCoresAndTheAwayChoicesReadBack() throws {
        let cores = try decode(
            #"""
            {"canYield":true,"yielding":true,"agents":[2,3,4],"lend":1,"fastCores":2,
             "cpus":[{"id":0,"kind":"fast","core":0},{"id":1,"kind":"fast","core":0},
                     {"id":2,"kind":"fast","core":2},{"id":3,"kind":"fast","core":2},
                     {"id":4,"kind":"efficient","core":4}],
             "away":{"available":true,"enabled":true,"after":180,"isAway":false,
                     "onLock":false,"holds":false,"canIgnoreHolds":true}}
            """#)
        #expect(cores.canLend && cores.lend == 1 && cores.mostLent == 1)
        #expect(cores.lentCPUs.map(\.id) == [2, 3])
        let away = try #require(cores.away)
        #expect(away.offersChoices && !away.countsLock && !away.countsHolds && away.canIgnoreHolds == true)
        #expect(away.offeredTimes.contains(180))
    }

    /// A 1.64.0 server while a game runs: agents on the efficient cores, the away and lent cores
    /// set aside until the game ends, and an older server's answer reads as no game mode.
    @Test func aGameInPlayOutranksAwayAndLending() throws {
        let cores = try decode(
            #"""
            {"canYield":true,"yielding":true,"agents":[4],"lend":1,"fastCores":2,
             "cpus":[{"id":0,"kind":"fast","core":0},{"id":2,"kind":"fast","core":2},
                     {"id":4,"kind":"efficient","core":4}],
             "away":{"available":true,"enabled":true,"after":180,"isAway":true},
             "game":{"enabled":true,"playing":true,"title":"ELDEN RING","since":"2026-12-12T08:00:00Z"}}
            """#)
        #expect(cores.isPlayingNow && !cores.isAwayNow && cores.lentCPUs.isEmpty)
        #expect(cores.game?.title == "ELDEN RING" && cores.game?.since != nil)

        let older = try decode(#"{"canYield":true,"yielding":false,"agents":[0,4],"cpus":[]}"#)
        #expect(older.game == nil && !older.isPlayingNow)
    }
}
