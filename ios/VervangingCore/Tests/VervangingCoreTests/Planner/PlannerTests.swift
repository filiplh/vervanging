import Testing
@testable import VervangingCore

// Ported from public/js/planner.test.js (plan decisions #6 schedules, #7 grid and swaps, #20 starting five, #21 and
// #22 the sub rule). The exact expected grids below are what public/js/planner.js gives for the same input, printed by
// Node; the shared examples check the rest through `vervanging-sim check-examples`.

private func range(_ n: Int) -> [Int] { Array(1...n) }

private func plan(_ n: Int, start: [Int] = [1, 2, 3, 4, 5], schedule: String = "equal", seed: Int = 1,
                  extraPriority: [Int] = [], moves: [[Int]] = []) throws -> Plan {
    try Planner.makePlan(players: range(n), start: start, schedule: schedule, seed: seed,
                         extraPriority: extraPriority, moves: moves)
}

private let starts = [[1, 2, 3, 4, 5], [3, 5, 7, 8, 2], [4, 5, 6, 7, 8]]
private let a3Cases: [(String, Int, [Int])] = ["equal", "five"].flatMap { schedule in
    (8...12).flatMap { n in starts.map { (schedule, n, $0) } }
}

@Suite struct PlannerTests {
    // Plan assumption A3: a plan that meets decision #21 exists for 8 to 12 players, both schedules, any starting five.
    @Test(arguments: a3Cases)
    func meetsTheSubRule(schedule: String, n: Int, start: [Int]) throws {
        let plan = try plan(n, start: start, schedule: schedule, seed: 7)
        let stats = Planner.planStats(plan)
        let shape = Planner.schedules[schedule]!

        #expect(plan.grid.count == shape.blocks)
        #expect(plan.grid[0] == start.sorted())
        for court in plan.grid { #expect(Set(court).count == 5) }

        let minutes = Array(stats.minutes.values)
        #expect(minutes.reduce(0, +) == 5 * shape.blocks * shape.blockSeconds)
        #expect(minutes.max()! - minutes.min()! <= shape.blockSeconds, "shares differ by at most one block")

        #expect(stats.subsPerChange.max()! <= 3, "never more than 3 subs per change")
        #expect(plan.sitLimitRelaxed == false, "no case from 8 to 12 players needs the sit limit relaxed")
        #expect(stats.longestBenchSeconds <= 900, "nobody sits more than 15:00 in a row")
        if schedule == "equal" && n == 12 {
            #expect(stats.subsPerChange.allSatisfy { $0 == 2 }, "equal minutes with 12 players: 2 subs at every change")
            #expect(minutes.allSatisfy { $0 == 1000 }, "equal minutes with 12 players: 16:40 each")
        }
    }

    @Test func fiveMinuteScheduleWithTwelveGivesFourPlayersAnExtraBlock() throws {
        let minutes = Array(Planner.planStats(try plan(12, schedule: "five", seed: 3)).minutes.values)
        #expect(minutes.filter { $0 == 1200 }.count == 4)
        #expect(minutes.filter { $0 == 900 }.count == 8)
    }

    @Test func theSameSeedGivesTheSamePlan() throws {
        #expect(try plan(11, schedule: "five", seed: 5).grid == plan(11, schedule: "five", seed: 5).grid)
    }

    @Test func extraBlocksGoToThePlayersInExtraPriorityFirst() {
        var random = SeededRandom(seed: 1)
        let targets = Planner.blockTargets(range(12), totalPlaces: 40, random: &random, extraPriority: [9, 10, 11, 12])
        #expect([9, 10, 11, 12].map { targets[$0]! } == [4, 4, 4, 4])
        #expect(targets.values.filter { $0 == 4 }.count == 4)
    }

    @Test func swappingTwoBenchPlayersExchangesTheirRowsAndKeepsTheTotals() throws {
        let original = try plan(12)
        let swapped = try Planner.swapPlayers(original, 6, 7)
        for (i, court) in original.grid.enumerated() {
            #expect(swapped.grid[i] == court.map { $0 == 6 ? 7 : $0 == 7 ? 6 : $0 }.sorted())
        }
        #expect(Planner.planStats(swapped).subsPerChange == Planner.planStats(original).subsPerChange)
    }

    @Test func aSwapBetweenAStarterAndABenchPlayerIsRefused() throws {
        let original = try plan(12)
        #expect(throws: PlanError.self) { try Planner.swapPlayers(original, 1, 6) }
        #expect(throws: PlanError.self) { try Planner.swapPlayers(original, 6, 6) }
        #expect(throws: PlanError.self) { try Planner.swapPlayers(original, 6, 13) }
    }

    @Test(arguments: [
        (12, [1, 2, 3, 4], "equal", "starting five"),
        (12, [1, 1, 2, 3, 4], "equal", "starting five"),
        (12, [1, 2, 3, 4, 13], "equal", "not present"),
        (4, [1, 2, 3, 4, 5], "equal", "at least 5"),
        (12, [1, 2, 3, 4, 5], "six", "unknown schedule"),
    ])
    func invalidInputIsRefusedWithAPlanError(n: Int, start: [Int], schedule: String, message: String) {
        let error = #expect(throws: PlanError.self) {
            try Planner.makePlan(players: range(n), start: start, schedule: schedule)
        }
        #expect(error?.message.contains(message) == true, "\(error?.message ?? "no error")")
    }

    @Test func exactlyFivePlayersPlayEveryBlock() throws {
        let stats = Planner.planStats(try plan(5))
        #expect(stats.minutes.values.allSatisfy { $0 == 2400 })
        #expect(stats.subsPerChange.allSatisfy { $0 == 0 })
    }

    // #169: 13 players in the 5-minute schedule can keep every sit at 15:00, every stint at 15:00 (the planner's stint
    // limit there: 3 blocks) and the cap of 3, with 3 subs at every change. The quick search ran out of nodes before
    // it found such a plan and relaxed the sit limit (25:00 sits); the complete search finds it. extraPriority [6]
    // gives no starter an extra block, [1] gives one starter one.
    @Test(arguments: [[Int](), [6], [1]])
    func thirteenPlayersInTheFiveMinuteScheduleKeepTheSitLimit(extraPriority: [Int]) throws {
        for seed in 1...5 {
            let plan = try plan(13, schedule: "five", seed: seed, extraPriority: extraPriority)
            let stats = Planner.planStats(plan)
            #expect(plan.sitLimitRelaxed == false, "seed \(seed)")
            #expect(stats.longestBenchSeconds <= 900, "seed \(seed): nobody sits more than 15:00 in a row")
            #expect(stats.longestStintSeconds <= 900, "seed \(seed): nobody plays more than 15:00 in a row")
            #expect(stats.subsPerChange.max()! <= 3, "seed \(seed): never more than 3 subs per change")
            let minutes = Array(stats.minutes.values)
            #expect(minutes.max()! - minutes.min()! <= 300, "seed \(seed): shares differ by at most one block")
        }
    }

    // With 14 or 15 players in the 5-minute schedule no plan keeps 15:00 sits under the cap of 3 (an exact search
    // over every split of the extra blocks, #169): the complete search proves it, and the planner relaxes the sit
    // limit (never the cap) and says so. #281: it relaxes the limit one block at a time, so the longest sit is 20:00,
    // the shortest there is once 15:00 is proven impossible for these targets; the single step to no limit gave 25:00
    // and 30:00.
    @Test(arguments: [14, 15])
    func fourteenOrFifteenPlayersInTheFiveMinuteScheduleRelaxTheSitLimitTo20MinutesNotTheSubCap(n: Int) throws {
        for start in [[1, 2, 3, 4, 5], [6, 7, 8, 9, 10], Array(range(n).suffix(5)), [1, 4, 7, 10, 13]] {
            for seed in 1...5 {
                let at = "start \(start), seed \(seed)"
                let plan = try plan(n, start: start, schedule: "five", seed: seed)
                let stats = Planner.planStats(plan)
                #expect(plan.sitLimitRelaxed == true, "\(at)")
                #expect(stats.subsPerChange.max()! <= 3, "\(at)")
                #expect(stats.longestBenchSeconds == 1200, "\(at)")
                var random = SeededRandom(seed: seed)
                let targets = Planner.blockTargets(range(n), totalPlaces: 40, random: &random)
                let strict = Planner.completeFill(prefix: [plan.start], players: range(n), targets: targets,
                                                  blocks: 8, maxSit: 3, maxStint: 8)
                #expect(strict.outcome == .impossible, "\(at): no plan keeps 15:00 sits")
                let minutes = Array(stats.minutes.values)
                #expect(minutes.max()! - minutes.min()! <= 300, "\(at): shares differ by at most one block")
            }
        }
    }

    /// The 5-minute schedule from start 1-5 with the strict walls (sit and stint 3 blocks), targets as makePlan gives
    /// them, and the random generator after those targets.
    private func fiveMinuteTargets(_ n: Int, _ extraPriority: [Int]) -> (targets: [Int: Int], random: SeededRandom) {
        var random = SeededRandom(seed: 1)
        let targets = Planner.blockTargets(range(n), totalPlaces: 40, random: &random, extraPriority: extraPriority)
        return (targets, random)
    }

    // The node counts dropped with the bounds of #187 (on the changes to come and on how the match can end): 1,007
    // and 1,091 nodes for 13 players, 286 and 466 to prove none for 14 and 15. The plans found are the same.
    @Test func completeFillFindsTheThirteenPlayerPlansTheQuickOneMissesAndProvesNoneForFourteenAndFifteen() {
        for (extraPriority, nodes) in [([6], 22), ([1], 18)] {
            let start = fiveMinuteTargets(13, extraPriority)
            let targets = start.targets
            var random = start.random
            #expect(Planner.fillGrid(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: targets, blocks: 8,
                                     maxSit: 3, maxStint: 3, random: &random) == nil,
                    "the quick search runs out of nodes")
            let result = Planner.completeFill(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: targets,
                                              blocks: 8, maxSit: 3, maxStint: 3)
            #expect(result.outcome == .found)
            #expect(result.nodes == nodes, "the JS uses the same number of nodes")
            if let grid = result.grid {
                let stats = Planner.planStats(Plan(schedule: "five", blocks: 8, blockSeconds: 300, blocksPerQuarter: 2,
                                                   players: range(13), start: [1, 2, 3, 4, 5], grid: grid,
                                                   sitLimitRelaxed: false))
                #expect(stats.longestBenchSeconds <= 900 && stats.longestStintSeconds <= 900)
                #expect(stats.subsPerChange == [3, 3, 3, 3, 3, 3, 3])
            }
        }
        for (n, nodes) in [(14, 1), (15, 1)] {
            let (targets, _) = fiveMinuteTargets(n, [])
            #expect(Planner.completeFill(prefix: [[1, 2, 3, 4, 5]], players: range(n), targets: targets, blocks: 8,
                                         maxSit: 3, maxStint: 3)
                == CompleteFillResult(outcome: .impossible, grid: nil, nodes: nodes))
        }
    }

    // The live replan from #170's review: 11 players, equal schedule, seed 6, the sim actions wissel:keep=2, uit=1,
    // terug=1, uit=9, terug=9, wissel:keep=2, uit=11, terug=11, uit=3, wissel:keep=2:extra, wissel:keep=2, terug=3,
    // uit=10, uit=4; at the last uit, the match replans from these five blocks. With a budget of 50,000 nodes the
    // complete search with the strict walls used to run out (it needed 57,800 nodes) and the stint wall was dropped
    // without a proof. The bound on what each player can still reach proves it at once; only then is it dropped.
    // Since #187 the cap of 2 goes without the stint wall before the cap of 3, and its complete search finds a plan
    // there.
    @Test func completeFillProvesTheReviewsLiveReplanImpossibleSoTheStintWallDropsWithAProof() throws {
        let prefix = [[1, 2, 3, 4, 5], [1, 2, 3, 5, 8], [2, 3, 7, 8, 10], [2, 6, 7, 8, 10], [2, 6, 7, 9, 11]]
        let available = [1, 2, 3, 5, 6, 7, 8, 9, 11]
        let targets = [1: 7, 2: 7, 3: 6, 4: 1, 5: 6, 6: 6, 7: 6, 8: 6, 9: 7, 10: 2, 11: 6]
        #expect(Planner.completeFill(prefix: prefix, players: range(11), available: available, targets: targets,
                                     blocks: 12, maxSit: 4, maxStint: 3)
            == CompleteFillResult(outcome: .impossible, grid: nil, nodes: 1))
        var random = SeededRandom(seed: 5)
        let result = try Planner.searchGrid(prefix: prefix, players: range(11), available: available,
                                            targets: targets, blocks: 12, blockSeconds: 200, random: &random)
        #expect(result?.level == 1, "the complete search at the cap of 2 without the stint wall")
        #expect(result?.sitLimitRelaxed == false)
        #expect(Planner.maxSubsFrom(result?.grid ?? [], fromChange: prefix.count - 1) <= 2)
    }

    // The contract when the complete search runs out of nodes: nothing is known, and searchGrid still drops the limit
    // so a plan or a live change never fails; it can then miss a plan that keeps the limit.
    @Test func whenCompleteFillRunsOutOfNodesItSaysExhaustedAndSearchGridDropsTheLimitWithoutAProof() throws {
        let start = fiveMinuteTargets(13, [6])
        let targets = start.targets
        var random = start.random
        #expect(Planner.completeFill(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: targets, blocks: 8,
                                     maxSit: 3, maxStint: 3, budget: 10)
            == CompleteFillResult(outcome: .exhausted, grid: nil, nodes: 11))
        var again = random
        let tight = try Planner.searchGrid(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: targets, blocks: 8,
                                           blockSeconds: 300, random: &random, completeBudget: 10)
        #expect(tight?.level == 6, "the complete search with the sit limit relaxed by one block (#281)")
        #expect(tight?.sitLimitRelaxed == true, "a plan that keeps the sit limit exists, but this budget cannot find it")
        if let grid = tight?.grid {
            let stats = Planner.planStats(Plan(schedule: "five", blocks: 8, blockSeconds: 300, blocksPerQuarter: 2,
                                               players: range(13), start: [1, 2, 3, 4, 5], grid: grid,
                                               sitLimitRelaxed: true))
            #expect(stats.longestBenchSeconds == 1200)
        }
        let usual = try Planner.searchGrid(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: targets, blocks: 8,
                                           blockSeconds: 300, random: &again)
        #expect(usual?.sitLimitRelaxed == false, "the default budget finds it")
    }

    // #281: once the complete search without a sit limit proves that no plan exists, the last level (the quick search
    // at the same limits) cannot find one, so it is skipped; it took most of a live change's time for 14 and 15
    // players in the 5-minute schedule. Each quick level draws one number per player, so the generator shows which
    // ones ran. The input is a live change of plan-five-15-seed-2: player 7 goes uit at the 3rd quarter, and every
    // level is proven impossible.
    @Test func searchGridSkipsTheLastQuickLevelWhenTheCompleteSearchWithoutASitLimitProvedNoPlanExists() throws {
        let players = range(15)
        let plan = try plan(15, schedule: "five", seed: 2)
        let available = players.filter { $0 != 7 }
        let targets = try Planner.evenTargets(grid: plan.grid, players: players, available: available, fromBlock: 5)
        let prefix = Array(plan.grid.prefix(5))
        #expect(Planner.completeFill(prefix: prefix, players: players, available: available, targets: targets,
                                     blocks: 8, maxSit: 8, maxStint: 8).outcome == .impossible)
        var random = SeededRandom(seed: 5)
        var refusal: PlanError?
        do {
            _ = try Planner.searchGrid(prefix: prefix, players: players, available: available, targets: targets,
                                       blocks: 8, blockSeconds: 300, random: &random)
        } catch {
            refusal = error
        }
        // The JS twin writes the limit as a literal and Swift builds it from maxSubs: the text must not drift (#294).
        #expect(refusal?.message == "no plan found within the substitution limit of 3", "no level finds a plan")
        var expected = SeededRandom(seed: 5)
        for _ in 0..<(3 * 15) { _ = expected.next() }
        #expect(random.next() == expected.next(), "only the three quick levels with the 15:00 sit limit drew")
    }

    // #187: decision 21 allows a 3rd sub only where 2 cannot keep every sit at 15:00. With 11 players in the equal
    // schedule, start 2,4,6,8,10 and seed 1, the quick search at the cap of 2 found no plan, so the planner took a 3rd
    // sub at the last two changes; the complete search at the cap of 2 finds a plan with 2 subs at every change (and
    // it even keeps the stint limit).
    @Test func aPlanWithTwoSubsAtEveryChangeIsFoundWhenOneExists() throws {
        let plan = try plan(11, start: [2, 4, 6, 8, 10], seed: 1)
        let stats = Planner.planStats(plan)
        #expect(stats.subsPerChange == Array(repeating: 2, count: 11))
        #expect(stats.longestBenchSeconds <= 900)
        #expect(plan.sitLimitRelaxed == false)
        // The quick search at the cap of 2 misses it; the complete search at the cap of 2 finds it (level 1).
        var random = SeededRandom(seed: 1)
        let targets = Planner.blockTargets(range(11), totalPlaces: 60, random: &random)
        let found = try Planner.searchGrid(prefix: [[2, 4, 6, 8, 10]], players: range(11), targets: targets, blocks: 12,
                                           blockSeconds: 200, random: &random)
        #expect(found?.level == 1)
        #expect(found?.grid == plan.grid)
    }

    // #187 (b): the stint limit is no reason for a 3rd sub. 13 players, equal, start 2,4,6,8,10, seed 2: a plan with
    // 2 subs at every change exists only with a stint over 10:00, and it is taken rather than a plan with 3 subs.
    @Test func aTwoSubPlanWithAStintOverTenMinutesIsTakenRatherThanAThreeSubPlan() throws {
        let plan = try plan(13, start: [2, 4, 6, 8, 10], seed: 2)
        let stats = Planner.planStats(plan)
        #expect(stats.subsPerChange == Array(repeating: 2, count: 11))
        #expect(stats.longestStintSeconds > 600, "a stint over 10:00")
        #expect(stats.longestBenchSeconds <= 900)
        #expect(plan.sitLimitRelaxed == false)
    }

    // #187 (a): before the cap of 3, the complete search at the cap of 2 within the sit limit must find no plan. With
    // 13 players in the equal schedule it proves that for start 1-5 and seed 1 (in 1 node), and finds the plan for
    // seed 4.
    @Test func theCapOfThreeComesOnlyAfterTheCompleteSearchProvesNoTwoSubPlanKeepsTheSitLimit() throws {
        func fill(_ seed: Int) -> (targets: [Int: Int], random: SeededRandom) {
            var random = SeededRandom(seed: seed)
            return (Planner.blockTargets(range(13), totalPlaces: 60, random: &random), random)
        }
        var proof = fill(1)
        #expect(Planner.completeFill(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: proof.targets, blocks: 12,
                                     maxSit: 4, maxStint: 12, maxSubs: 2)
            == CompleteFillResult(outcome: .impossible, grid: nil, nodes: 1))
        let plan = try Planner.searchGrid(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: proof.targets,
                                          blocks: 12, blockSeconds: 200, random: &proof.random)
        #expect(plan?.level == 2, "the quick search at the cap of 3 with the stint limit")
        #expect(Planner.maxSubsFrom(plan?.grid ?? []) == 3)
        var found = fill(4)
        #expect(Planner.completeFill(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: found.targets, blocks: 12,
                                     maxSit: 4, maxStint: 12, maxSubs: 2).outcome == .found)
        let twoSubs = try Planner.searchGrid(prefix: [[1, 2, 3, 4, 5]], players: range(13), targets: found.targets,
                                             blocks: 12, blockSeconds: 200, random: &found.random)
        #expect(Planner.maxSubsFrom(twoSubs?.grid ?? []) == 2)
    }

    // The catch-up contract (#41, #187): with maxLevel, searchGrid only uses the levels that keep every limit of that
    // level. The cap of 2 without the stint limit (level 1) is looser in the stint than level 2 (the cap of 3 with the
    // stint limit), so catch-up for a plain plan at level 2 never drops the stint limit to stay at 2 subs.
    @Test func searchGridWithMaxLevelLeavesOutTheLevelsThatAreLooserInAnyLimit() throws {
        func search(_ maxLevel: Int) throws -> GridSearchResult? {
            var random = SeededRandom(seed: 1)
            let targets = Planner.blockTargets(range(11), totalPlaces: 60, random: &random)
            return try Planner.searchGrid(prefix: [[2, 4, 6, 8, 10]], players: range(11), targets: targets, blocks: 12,
                                          blockSeconds: 200, random: &random, maxLevel: maxLevel)
        }
        #expect(try search(1)?.level == 1)
        let kept = try search(2)
        #expect(kept?.level == 2, "level 1 is left out")
        #expect(Planner.maxSubsFrom(kept?.grid ?? []) == 3)
        let stats = Planner.planStats(Plan(schedule: "equal", blocks: 12, blockSeconds: 200, blocksPerQuarter: 3,
                                           players: range(11), start: [2, 4, 6, 8, 10], grid: kept?.grid ?? [],
                                           sitLimitRelaxed: false))
        #expect(stats.longestStintSeconds <= 600)
        #expect(try search(0) == nil, "level 0 finds no plan")
    }

    @Test func evenTargetsGivesThePlacesLeftToTheFewestBlocksFirstNothingToPlayersWhoAreOut() throws {
        let plan = try plan(12)
        let available = range(12).filter { $0 != 1 }
        let targets = try Planner.evenTargets(grid: plan.grid, players: plan.players, available: available, fromBlock: 4)
        let played = Planner.blockCounts(Array(plan.grid.prefix(4)), players: plan.players)
        #expect(targets[1] == played[1], "an out player gets no more blocks")
        let others = available.map { targets[$0]! }
        #expect(others.max()! - others.min()! <= 1)
        #expect(targets.values.reduce(0, +) == 60)
    }

    // #280: the twin of "evenTargets keeps the Extra minuten blocks on top of the levelled share" in planner.test.js.
    @Test func evenTargetsKeepsTheExtraMinutenBlocksOnTopOfTheLevelledShare() throws {
        // 7 players, 5 blocks, 2 played: players 1-4 have 2 blocks, 5 and 6 one, 7 none; 15 places left, at most 3 each.
        let grid = [[1, 2, 3, 4, 5], [1, 2, 3, 4, 6], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5]]
        func targets(available: [Int] = range(7), players: [Int] = range(7),
                     bonus: [Int: Int] = [:]) throws -> [Int: Int] {
            try Planner.evenTargets(grid: grid, players: players, available: available, fromBlock: 2, bonus: bonus)
        }
        #expect(try targets() == [1: 4, 2: 4, 3: 4, 4: 4, 5: 3, 6: 3, 7: 3])
        // Player 4's second block was Extra minuten: levelled as one block (share 4), plus the reward; player 3 got
        // the last place without a reward, so that place goes back.
        #expect(try targets(bonus: [4: 1]) == [1: 4, 2: 4, 3: 3, 4: 5, 5: 3, 6: 3, 7: 3])
        #expect(try targets(bonus: [1: 1]) == [1: 5, 2: 4, 3: 4, 4: 3, 5: 3, 6: 3, 7: 3])
        // An empty or zero bonus changes nothing; the places still add up.
        #expect(try targets(bonus: [2: 0]) == targets())
        #expect(try targets(bonus: [1: 1, 4: 1]).values.reduce(0, +) == 25)
        // A rewarded player who is out gets nothing more, and their reward takes no place from the others.
        #expect(try targets(available: [2, 3, 4, 5, 6, 7], bonus: [1: 1]) == targets(available: [2, 3, 4, 5, 6, 7]))
        // No room for the reward's place (every available player plays every block left): the targets are those blocks.
        #expect(try targets(available: range(5), players: range(6), bonus: [1: 1]) == [1: 5, 2: 5, 3: 5, 4: 5, 5: 4, 6: 1])
    }

    @Test func replanRemainingKeepsTheFixedBlocksMeetsTheTargetsAndTheCapOfThree() throws {
        let plan = try plan(12, seed: 2)
        let available = range(12).filter { $0 != 3 }
        let targets = try Planner.evenTargets(grid: plan.grid, players: plan.players, available: available, fromBlock: 5)
        let grid = try Planner.replanRemaining(grid: plan.grid, players: plan.players, available: available,
                                               fromBlock: 5, targets: targets, blockSeconds: 200)
        #expect(Array(grid.prefix(5)) == Array(plan.grid.prefix(5)))
        #expect(Planner.blockCounts(grid, players: plan.players) == targets)
        #expect(grid.dropFirst(5).allSatisfy { !$0.contains(3) })
        #expect(Planner.maxSubsFrom(grid, fromChange: 4) <= 3)
        #expect(throws: PlanError.self) {
            try Planner.replanRemaining(grid: plan.grid, players: plan.players, available: [1, 2, 3, 4], fromBlock: 5,
                                        targets: targets, blockSeconds: 200)
        }
    }

    @Test func repairRemainingHoldsTheCapAndDropsPlayersWhoAreNotAvailable() throws {
        let plan = try plan(12, seed: 4)
        let available = range(12).filter { $0 != 2 && $0 != 7 }
        let grid = try Planner.repairRemaining(grid: plan.grid, players: plan.players, available: available, fromBlock: 3)
        #expect(Array(grid.prefix(3)) == Array(plan.grid.prefix(3)))
        #expect(grid.dropFirst(3).allSatisfy { $0.count == 5 && !$0.contains(2) && !$0.contains(7) })
        #expect(Planner.maxSubsFrom(grid, fromChange: 2) <= 3)
        #expect(throws: PlanError.self) {
            try Planner.repairRemaining(grid: plan.grid, players: plan.players, available: [1, 2, 3, 4], fromBlock: 3)
        }
    }

    @Test func movesShiftOneBlockPerPair() throws {
        let minutes = Planner.planStats(try plan(12, moves: [[12, 6]])).minutes
        #expect(minutes[12] == 1200)
        #expect(minutes[6] == 800)
    }

    // The JS test also refuses a list that is not an array and pairs that hold strings or fractions; Swift's types
    // rule those out, so only the lists that type-check are ported.
    @Test(arguments: [
        [[12]], [[12, 6, 7]], [[12, 12]], [[12, 6], [12, 7]], [[12, 6], [11, 6]], [[13, 6]], [[12, 0]],
    ] as [[[Int]]])
    func aBadMoveListIsRefusedWithAPlanError(moves: [[Int]]) {
        #expect(throws: PlanError.self) { try plan(12, moves: moves) }
    }

    // #41: when the plain plan only fits with the sit limit relaxed, catch-up moves are tried up to that level only; a
    // move list that does not fit there gives no error. #281: the plain plan's longest sit is 20:00 here; the move
    // [1, 2] fits only with 35:00 sits, so it is left out ([3, 5] fits within 20:00 since #281, so it no longer shows
    // this).
    @Test func whenThePlainPlanRelaxesTheSitLimitAndNoMoveFitsItIsThePlainPlan() throws {
        let plain = try plan(16, start: [1, 2, 14, 11, 4], schedule: "five", seed: 3)
        #expect(plain.sitLimitRelaxed == true)
        #expect(Planner.planStats(plain).longestBenchSeconds == 1200)
        #expect(try plan(16, start: [1, 2, 14, 11, 4], schedule: "five", seed: 3, moves: [[1, 2]]) == plain)
    }

    // The contract from #40's review: the plan takes as many moves from the front as still fit. Its case (the
    // catch-up for scripts/fixtures/history-sit-relaxed.json, which took three of four moves) has needed 30:00 sits
    // since #281, and none of its moves fits within them; here [3, 5] fits within the plain plan's 20:00 sits and
    // [1, 2] does not.
    @Test func whenThePlainPlanRelaxesTheSitLimitItTakesTheMovesFromTheFrontThatStillFit() throws {
        let plain = try plan(16, start: [1, 2, 14, 11, 4], schedule: "five", seed: 3)
        let first = try plan(16, start: [1, 2, 14, 11, 4], schedule: "five", seed: 3, moves: [[3, 5]])
        #expect(first != plain, "the first move fits")
        #expect(Planner.planStats(first).longestBenchSeconds == 1200, "within the plain plan's sit limit")
        #expect(try plan(16, start: [1, 2, 14, 11, 4], schedule: "five", seed: 3, moves: [[3, 5], [1, 2]]) == first)
    }
}

/// The same input through public/js/planner.js and the Swift planner gives the same grid (decision #35). The priority
/// and moves are what catchUp in public/js/history.js gives for the named fixture in scripts/fixtures/, so these cover
/// the planner's half of the plan examples that use --use-history, which the Swift sim runs once #97 ports catchUp.
@Suite struct PlannerMatchesJavaScriptTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let fixture: String
        let n: Int
        let start: [Int]
        let schedule: String
        let seed: Int
        let priority: [Int]
        let moves: [[Int]]
        let grid: [[Int]]
        let relaxed: Bool
        var testDescription: String { "\(fixture), \(schedule), \(n) players" }
    }

    static let cases: [Case] = [
        Case(fixture: "history-catchup", n: 12, start: [1, 2, 3, 4, 5], schedule: "equal", seed: 1,
             priority: [12, 5, 11, 3, 7, 10, 4, 2, 9, 6, 1, 8], moves: [[12, 8]],
             grid: [[1, 2, 3, 4, 5], [1, 4, 5, 10, 12], [4, 7, 10, 11, 12], [6, 7, 9, 11, 12], [3, 6, 7, 8, 9],
                    [2, 3, 5, 8, 9], [1, 2, 5, 8, 10], [1, 4, 5, 10, 12], [4, 7, 10, 11, 12], [3, 6, 7, 11, 12],
                    [2, 3, 6, 9, 11], [1, 2, 6, 8, 9]], relaxed: false),
        Case(fixture: "history-catchup", n: 12, start: [1, 2, 3, 4, 5], schedule: "five", seed: 1,
             priority: [12, 5, 11, 3, 7, 10, 4, 2, 9, 6, 1, 8], moves: [],
             grid: [[1, 2, 3, 4, 5], [2, 3, 5, 11, 12], [5, 7, 8, 11, 12], [6, 7, 8, 9, 10], [1, 4, 8, 9, 10],
                    [1, 2, 3, 4, 12], [3, 5, 6, 11, 12], [6, 7, 9, 10, 11]], relaxed: false),
        Case(fixture: "history-reward", n: 12, start: [1, 2, 3, 4, 5], schedule: "equal", seed: 1,
             priority: [5, 11, 3, 7, 10, 4, 2, 12, 9, 6, 1, 8], moves: [],
             grid: [[1, 2, 3, 4, 5], [1, 4, 5, 8, 10], [4, 7, 8, 10, 12], [7, 9, 10, 11, 12], [3, 6, 7, 9, 11],
                    [2, 3, 5, 6, 11], [1, 2, 4, 5, 6], [1, 2, 4, 8, 10], [1, 7, 8, 10, 12], [3, 7, 8, 9, 12],
                    [3, 6, 9, 11, 12], [2, 5, 6, 9, 11]], relaxed: false),
        Case(fixture: "history-sample", n: 12, start: [1, 2, 3, 4, 5], schedule: "equal", seed: 1,
             priority: [3, 4, 2, 1, 5, 11, 7, 10, 12, 9, 6, 8], moves: [[3, 8], [4, 6], [2, 9], [1, 12]],
             grid: [[1, 2, 3, 4, 5], [3, 4, 5, 7, 10], [3, 7, 10, 11, 12], [6, 9, 10, 11, 12], [1, 6, 8, 9, 12],
                    [1, 2, 4, 8, 9], [2, 4, 5, 7, 8], [3, 4, 5, 7, 10], [3, 5, 10, 11, 12], [1, 3, 6, 11, 12],
                    [1, 2, 6, 9, 11], [2, 6, 7, 8, 9]], relaxed: false),
        Case(fixture: "history-sit-relaxed", n: 16, start: [15, 8, 16, 7, 13], schedule: "five", seed: 3,
             priority: [14, 9, 4, 2, 5, 6, 10, 1, 3, 12, 11, 13, 7, 16, 8, 15],
             moves: [[3, 15], [12, 8], [11, 16], [13, 7]],
             grid: [[7, 8, 13, 15, 16], [1, 2, 13, 15, 16], [1, 2, 4, 5, 6], [4, 5, 6, 9, 10], [6, 7, 9, 10, 14],
                    [3, 8, 9, 10, 14], [1, 3, 11, 12, 14], [2, 4, 5, 11, 12]], relaxed: true),
        // #169: the complete search's plans for 13 players in the 5-minute schedule (no history fixture).
        Case(fixture: "none (h=0)", n: 13, start: [1, 2, 3, 4, 5], schedule: "five", seed: 1, priority: [6], moves: [],
             grid: [[1, 2, 3, 4, 5], [4, 5, 6, 7, 8], [6, 8, 9, 10, 11], [1, 10, 11, 12, 13], [1, 2, 3, 4, 13],
                    [2, 3, 5, 6, 7], [6, 7, 8, 9, 12], [9, 10, 11, 12, 13]], relaxed: false),
        Case(fixture: "none (h=1)", n: 13, start: [1, 2, 3, 4, 5], schedule: "five", seed: 1, priority: [1], moves: [],
             grid: [[1, 2, 3, 4, 5], [1, 5, 6, 7, 8], [7, 8, 9, 10, 11], [2, 10, 11, 12, 13], [2, 3, 4, 5, 13],
                    [1, 3, 4, 6, 7], [1, 6, 8, 9, 12], [9, 10, 11, 12, 13]], relaxed: false),
    ]

    @Test(arguments: cases)
    func planWithPriorityAndMovesMatchesTheJavaScript(_ c: Case) throws {
        let plan = try plan(c.n, start: c.start, schedule: c.schedule, seed: c.seed, extraPriority: c.priority,
                            moves: c.moves)
        #expect(plan.grid == c.grid)
        #expect(plan.sitLimitRelaxed == c.relaxed)
    }

    @Test func liveChangesMatchTheJavaScript() throws {
        let plan2 = try plan(12, seed: 2)
        let available = range(12).filter { $0 != 3 }
        let targets = try Planner.evenTargets(grid: plan2.grid, players: plan2.players, available: available,
                                              fromBlock: 5)
        #expect(targets == [1: 6, 2: 6, 3: 3, 4: 5, 5: 5, 6: 5, 7: 5, 8: 5, 9: 5, 10: 5, 11: 5, 12: 5])
        #expect(try Planner.replanRemaining(grid: plan2.grid, players: plan2.players, available: available,
                                            fromBlock: 5, targets: targets, blockSeconds: 200, seed: 9)
            == [[1, 2, 3, 4, 5], [2, 3, 4, 8, 10], [3, 6, 7, 8, 10], [6, 7, 8, 11, 12], [1, 6, 9, 11, 12],
                [1, 2, 5, 9, 11], [1, 2, 4, 5, 10], [2, 4, 7, 8, 10], [4, 6, 7, 8, 12], [6, 7, 9, 11, 12],
                [1, 5, 9, 11, 12], [1, 2, 5, 9, 10]])

        let plan4 = try plan(12, seed: 4)
        #expect(plan4.grid == [[1, 2, 3, 4, 5], [2, 3, 5, 9, 10], [3, 7, 8, 9, 10], [6, 7, 8, 10, 11],
                               [4, 6, 8, 11, 12], [1, 4, 5, 11, 12], [1, 2, 4, 5, 9], [2, 3, 5, 7, 9],
                               [3, 6, 7, 9, 10], [6, 7, 8, 10, 12], [1, 6, 8, 11, 12], [1, 2, 4, 11, 12]])
        // Five players uit at once from block 3: only seven are left.
        #expect(try Planner.repairRemaining(grid: plan4.grid, players: plan4.players,
                                            available: range(12).filter { ![2, 7, 1, 3, 4].contains($0) },
                                            fromBlock: 3)
            == [[1, 2, 3, 4, 5], [2, 3, 5, 9, 10], [3, 7, 8, 9, 10], [6, 8, 9, 10, 11], [6, 8, 9, 11, 12],
                [5, 6, 8, 11, 12], [5, 6, 8, 9, 11], [5, 6, 8, 9, 11], [5, 6, 8, 9, 10], [5, 6, 8, 10, 12],
                [5, 6, 8, 11, 12], [5, 6, 8, 11, 12]])
        #expect(try Planner.repairRemaining(grid: plan4.grid, players: plan4.players,
                                            available: range(12).filter { $0 != 2 && $0 != 7 }, fromBlock: 3)
            == [[1, 2, 3, 4, 5], [2, 3, 5, 9, 10], [3, 7, 8, 9, 10], [3, 6, 8, 10, 11], [4, 6, 8, 11, 12],
                [1, 4, 5, 11, 12], [1, 4, 5, 9, 11], [1, 3, 4, 5, 9], [1, 3, 6, 9, 10], [1, 6, 8, 10, 12],
                [1, 6, 8, 11, 12], [1, 4, 6, 11, 12]])
    }
}

@Suite struct PlannerHelperTests {
    @Test func combinationsComeInTheOrderOfTheJavaScriptRecursion() {
        var seen: [[Int]] = []
        Planner.forEachCombination(of: [7, 3, 9, 1], 2) { seen.append($0) }
        #expect(seen == [[7, 3], [7, 9], [7, 1], [3, 9], [3, 1], [9, 1]])
        var none: [[Int]] = []
        Planner.forEachCombination(of: [7, 3], 0) { none.append($0) }
        #expect(none == [[]])
        var tooMany = 0
        Planner.forEachCombination(of: [7, 3], 3) { _ in tooMany += 1 }
        #expect(tooMany == 0)
    }

    @Test func stableSortedKeepsTheOrderOfEqualKeys() {
        let key: [Double] = [0.5, 0.1, 0.5, 0.9, 0.1]
        #expect(Planner.stableSorted([0, 1, 2, 3, 4], by: key, increasing: true) == [1, 4, 0, 2, 3])
        #expect(Planner.stableSorted([0, 1, 2, 3, 4], by: key, increasing: false) == [3, 0, 2, 1, 4])
    }

    @Test func planStatsCountsSecondsSubsAndTheLongestSitAndStint() {
        let plan = Plan(schedule: "five", blocks: 3, blockSeconds: 300, blocksPerQuarter: 2, players: range(6),
                        start: [1, 2, 3, 4, 5], grid: [[1, 2, 3, 4, 5], [1, 2, 3, 4, 6], [1, 2, 3, 4, 6]],
                        sitLimitRelaxed: false)
        let stats = Planner.planStats(plan)
        #expect(stats.minutes == [1: 900, 2: 900, 3: 900, 4: 900, 5: 300, 6: 600])
        #expect(stats.subsPerChange == [1, 0])
        #expect(stats.longestBenchSeconds == 600)
        #expect(stats.longestStintSeconds == 900)
    }
}
