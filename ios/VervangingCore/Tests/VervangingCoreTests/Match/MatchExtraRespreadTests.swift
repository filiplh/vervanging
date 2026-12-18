import Foundation
import Testing
@testable import VervangingCore

// #280 (audit F001), the twin of the "extra minuten then uit or terug" tests in public/js/match.test.js: a later uit
// or terug re-spreads the plan with the Extra minuten blocks not counted, so the rewarded player ends at the share the
// re-spread levels them to, plus the reward; when only the repair fits, they are moved back up where the sub rule
// allows it. The shared examples match-equal-8-extra-uit, match-equal-8-extra-terug and
// match-five-12-extra-uit-repair check the exact output.

private func range(_ n: Int) -> [Int] { Array(1...n) }

private func planFor(_ schedule: String, _ n: Int, seed: Int = 1) throws -> Plan {
    try Planner.makePlan(players: range(n), start: [1, 2, 3, 4, 5], schedule: schedule, seed: seed)
}

private func times(_ state: MatchState, _ n: Int) throws -> MatchState {
    var s = state
    for _ in 0..<n { s = try s.wissel() }
    return s
}

private func applyAll(_ state: MatchState, _ actions: [MatchAction]) throws -> MatchState {
    try actions.reduce(state) { try $0.applying($1) }
}

@Suite struct MatchExtraRespreadTests {
    @Test(arguments: ["equal", "five"])
    func extraMinutenThenUitOrTerugTheRewardStaysOnTopOfTheLevelledShare(schedule: String) throws {
        var replanned = 0, cases = 0
        for n in 8...12 {
            let plan = try planFor(schedule, n)
            for kind in ["uit", "terug"] {
                for c in 1...(plan.blocks - 2) {
                    for delay in [0, 1] {
                        var state = MatchState.start(plan)
                        let back = n // terug: the highest number is out from block 1 and comes back after the reward
                        if kind == "terug" { state = try state.uit(back) }
                        state = try times(state, c - 1)
                        let keep = state.nextChange!.off.first { $0 != back }!
                        state = try times(try state.wissel(keep: keep, extra: true), delay)
                        if state.block >= plan.blocks { continue }
                        let label = "\(schedule) \(n) \(kind) reward at change \(c) for \(keep), \(delay) later"
                        let after: MatchState
                        if kind == "terug" {
                            after = try state.terug(back)
                        } else {
                            // A bench player planned later, so the plan is re-spread from the current block.
                            let court = state.onCourt
                            let later = state.grid.dropFirst(state.block)
                            guard let x = state.players.first(where: { p in
                                p != keep && !court.contains(p) && later.contains { $0.contains(p) }
                            }) else { continue }
                            after = try state.uit(x)
                        }
                        let available = after.players.filter { !after.out.contains($0) }
                        let targets = try Planner.evenTargets(grid: after.grid, players: after.players,
                                                              available: available, fromBlock: after.block,
                                                              bonus: [keep: 1])
                        let planned = Planner.blockCounts(after.grid, players: after.players)
                        let met = available.allSatisfy { planned[$0] == targets[$0] }
                        let end = try times(after, plan.blocks)
                        let total = end.minutesSoFar[keep]! / plan.blockSeconds
                        cases += 1
                        // The replan meets every target; after the repair, the rewarded player is moved back up.
                        if met {
                            replanned += 1
                            #expect(total == targets[keep], Comment(rawValue: label))
                        } else {
                            #expect(total >= targets[keep]!, Comment(rawValue: label))
                        }
                        #expect(end.extraSeconds[keep] == plan.blockSeconds, Comment(rawValue: label))
                        #expect(Match.capHolds(after.livePlan, fromChange: after.block - 1, out: after.out),
                                Comment(rawValue: label))
                        // Whatever the targets: without the reward block, the player is never below every teammate
                        // who stayed.
                        let stayed = end.players.filter { $0 != keep && $0 != back && !end.out.contains($0) }
                        let lowest = stayed.map { end.minutesSoFar[$0]! / plan.blockSeconds }.min()!
                        #expect(total - 1 >= lowest, "\(label): the reward is not levelled away (\(total) vs \(lowest))")
                    }
                }
            }
        }
        #expect(Double(replanned) > 0.8 * Double(cases), "most cases replan to the targets (\(replanned) of \(cases))")
    }

    @Test func extraMinutenThenUitOrTerugTheIssuesReproductionsEndOneBlockAboveTheSameMatchWithoutIt() throws {
        let plan = try planFor("equal", 8)
        func run(_ actions: [MatchAction]) throws -> MatchState {
            try times(try applyAll(MatchState.start(plan), actions), plan.blocks)
        }
        let withUit = try run([.wissel(), .wissel(keep: 2, extra: true), .uit(3)])
        let withoutUit = try run([.wissel(), .wissel(), .uit(3)])
        #expect(withUit.minutesSoFar[2] == 1800)
        #expect(withoutUit.minutesSoFar[2] == 1600)
        #expect(withUit.extraSeconds[2] == 200)
        let withTerug = try run([.uit(6), .wissel(), .wissel(keep: 1, extra: true), .wissel(), .terug(6)])
        let withoutTerug = try run([.uit(6), .wissel(), .wissel(), .wissel(), .terug(6)])
        #expect(withTerug.minutesSoFar[1] == 1800)
        #expect(withoutTerug.minutesSoFar[1] == 1600)
        #expect(withTerug.extraSeconds[1] == 200)
    }

    @Test func extraMinutenThenUitWhereOnlyTheRepairFitsMovesTheRewardedPlayerBackUp() throws {
        // The repair case from #280 (owner decision 17 Dec 2026): 12 players, 5-minute schedule, seed 2.
        let plan = try planFor("five", 12, seed: 2)
        var state = try times(try MatchState.start(plan).wissel(keep: 2, extra: true), 3)
        let available = state.players.filter { $0 != 10 }
        let after = try state.uit(10)
        #expect(Match.capHolds(after.livePlan, fromChange: after.block - 1, out: after.out))
        #expect(after.grid.dropFirst(after.block).allSatisfy { !$0.contains(10) })
        // The targets the replan could not meet under the sub rule: player 2 is levelled to 4 blocks, plus the reward.
        let targets = try Planner.evenTargets(grid: after.grid, players: state.players, available: available,
                                              fromBlock: state.block + 1, bonus: [2: 1])
        #expect(targets[2] == 5)
        state = try times(after, plan.blocks)
        #expect(state.minutesSoFar[2] == 1500, "without the move-back the repair gave this block to player 4")
        #expect(state.extraSeconds[2] == 300)
    }

    // #280 exception (owner decision 18 Dec 2026): the rewarded player already plays every block left. After the uit
    // on court, the next wissel stays as planned without player 3; player 3 then plays every block after it and still
    // ends level with the others. The difference shows in the minutes; the history keeps the reward.
    @Test func extraMinutenThenUitTheRewardedPlayerAlreadyPlaysEveryBlockLeftSoTheOthersCatchUp() throws {
        let plan = try planFor("equal", 9, seed: 2)
        let state = try times(try MatchState.start(plan).wissel(keep: 3, extra: true), 6)
        let after = try state.uit(2)
        let fixedNext = after.block // 0-based index of the next block, which stays as planned
        #expect(!after.grid[fixedNext].contains(3))
        for k in (fixedNext + 1)..<plan.blocks { #expect(after.grid[k].contains(3), "block \(k + 1)") }
        let end = try times(after, plan.blocks)
        for p in end.players where !end.out.contains(p) { #expect(end.minutesSoFar[p] == 1400, "player \(p)") }
        #expect(end.extraSeconds[3] == 200)
    }

    // #280 (owner decision 18 Dec 2026): the move-back after the repair never takes a block from another player who
    // got Extra minuten. Here players 3 and 7 both got it; lifting 7 could legally replace 3 (most blocks on court),
    // but player 1 gives up the block instead, and both keep their share plus the reward.
    @Test func extraMinutenTwiceThenUitWhereOnlyTheRepairFitsARewardedPlayerIsNeverTheOneWhoGivesUpTheBlock() throws {
        let plan = try planFor("five", 11, seed: 3)
        var state = try MatchState.start(plan).wissel()
        state = try state.wissel(keep: 3, extra: true)
        state = try times(try state.wissel(keep: 7, extra: true), 2)
        let after = try state.uit(6)
        let available = after.players.filter { !after.out.contains($0) }
        let targets = try Planner.evenTargets(grid: after.grid, players: after.players, available: available,
                                              fromBlock: after.block, bonus: [3: 1, 7: 1])
        #expect(targets[3] == 5 && targets[7] == 5)
        #expect(Match.capHolds(after.livePlan, fromChange: after.block - 1, out: after.out))
        let end = try times(after, plan.blocks)
        #expect(end.minutesSoFar[3] == 1500, "player 3 keeps the share plus the reward")
        #expect(end.minutesSoFar[7] == 1500)
        #expect(end.minutesSoFar[1] == 900, "player 1 gave up the block")
        #expect(end.extraSeconds[3] == 300 && end.extraSeconds[7] == 300)
    }

    // #289 (owner decision 18 Dec 2026, option 1): the rewarded player who is later taken uit keeps the reward as
    // earned. The Extra minuten block is the block right after the change and counts for the player who started it, so
    // it is always played; the player ends one block above the same match without the reward, and the history
    // (extraSeconds) keeps the full reward, also when the player comes back with terug. The shared examples
    // match-equal-8-extra-uit-rewarded and match-equal-8-extra-uit-terug-rewarded check the exact output.
    @Test func extraMinutenThenUitOfTheRewardedPlayerTheRewardWasPlayedAndStaysInExtraSecondsWithOrWithoutTerug() throws {
        let plan = try planFor("equal", 8)
        func run(_ actions: [MatchAction]) throws -> MatchState {
            try times(try applyAll(MatchState.start(plan), actions), plan.blocks)
        }
        let a = try run([.wissel(), .wissel(keep: 2, extra: true), .uit(2)])
        let a0 = try run([.wissel(), .wissel(), .uit(2)])
        #expect(a.minutesSoFar[2] == 600)
        #expect(a0.minutesSoFar[2] == 400)
        #expect(a.minutesSoFar[2]! == a0.minutesSoFar[2]! + plan.blockSeconds,
                "one block above the match without the reward")
        #expect(a.extraSeconds[2] == 200)
        #expect(a0.extraSeconds[2] == 0)
        let c = try run([.wissel(), .wissel(keep: 2, extra: true), .uit(2), .wissel(), .terug(2)])
        let c0 = try run([.wissel(), .wissel(), .uit(2), .wissel(), .terug(2)])
        #expect(c.minutesSoFar[2] == 1800)
        #expect(c0.minutesSoFar[2] == 1600)
        #expect(c.minutesSoFar[2]! == c0.minutesSoFar[2]! + plan.blockSeconds,
                "one block above the match without the reward")
        #expect(c.extraSeconds[2] == 200)
        #expect(c.players.filter { $0 != 2 }.allSatisfy { c.minutesSoFar[$0]! < 1800 },
                "after terug the rewarded player ends above everyone")
    }
}
