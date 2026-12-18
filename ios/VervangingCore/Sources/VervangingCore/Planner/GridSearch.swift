import Foundation

/// What `searchGrid` gives: the grid, whether the 15:00 sit limit had to go, and the level that found it (0 to 6).
public struct GridSearchResult: Equatable, Sendable {
    public var grid: [[Int]]
    public var sitLimitRelaxed: Bool
    public var level: Int
}

/// What `completeFill` gives (#169): the outcome, the grid when found, and the search nodes it used.
public struct CompleteFillResult: Equatable, Sendable {
    public enum Outcome: String, Equatable, Sendable {
        /// `grid` is the plan.
        case found
        /// The whole search ended within the budget without a plan: a proof that none exists.
        case impossible
        /// The budget ran out first, so nothing is known.
        case exhausted
    }
    public var outcome: Outcome
    public var grid: [[Int]]?
    public var nodes: Int
}

extension Planner {
    /// `list` sorted by `key`, in increasing order when `increasing`, else decreasing; equal keys keep their order.
    /// This is what JavaScript's stable `Array.prototype.sort` gives with `(a, b) => key(a) - key(b)` (or
    /// `key(b) - key(a)`). An insertion sort: the lists are a handful of players.
    static func stableSorted(_ list: [Int], by key: [Double], increasing: Bool) -> [Int] {
        var out = list
        for i in out.indices.dropFirst() {
            let item = out[i]
            var j = i
            while j > 0 && (increasing ? key[item] < key[out[j - 1]] : key[item] > key[out[j - 1]]) {
                out[j] = out[j - 1]
                j -= 1
            }
            out[j] = item
        }
        return out
    }
}

extension Planner {
    /// Calls `body` with every way to pick `k` items from `list`, in the order of the JS `combinations`: those with
    /// the head first, then those without it, which is the lexicographic order of the picked places. The array passed
    /// to `body` is reused between calls.
    static func forEachCombination(of list: [Int], _ k: Int, _ body: ([Int]) -> Void) {
        if k < 0 || k > list.count { return }
        var places = Array(0..<k)
        var picked = places.map { list[$0] }
        while true {
            body(picked)
            // Move the last place that can still move one step on, and put the places after it right behind it.
            var i = k - 1
            while i >= 0 && places[i] == list.count - k + i { i -= 1 }
            if i < 0 { return }
            places[i] += 1
            picked[i] = list[places[i]]
            for j in (i + 1)..<k {
                places[j] = places[j - 1] + 1
                picked[j] = list[places[j]]
            }
        }
    }

    /// Fills blocks prefix.count ..< blocks so every player reaches its target, with at most `maxSubs` changes per sub
    /// moment (trying 2 first, then 1, then 3, then 0), no sit longer than `maxSit` blocks and no stint longer than
    /// `maxStint` blocks. `available` limits who may play the remaining blocks (nil: every player). Every player needs
    /// a target, and every player on the prefix must be in `players`. Returns the full grid, or nil when none is found
    /// within `budget` search nodes.
    ///
    /// It tries only the `candidatesPerK` best line-ups per sub count, so nil means "not found", not "none exists";
    /// `completeFill` can tell the two apart.
    ///
    /// Draws one value per player from `random` for the tie-breaking noise, as the JS does. The search works on each
    /// player's place in `players` rather than the number, which keeps the debug build quick; the order in which it
    /// tries line-ups is the JS order.
    public static func fillGrid(prefix: [[Int]], players: [Int], available: [Int]? = nil, targets: [Int: Int],
                                blocks: Int, maxSit: Int, maxStint: Int, maxSubs: Int = Planner.maxSubs,
                                budget: Int = Planner.nodeBudget, random: inout SeededRandom) -> [[Int]]? {
        let noise = players.map { _ in random.next() * 1e-3 }
        return search(prefix: prefix, players: players, available: available, targets: targets, blocks: blocks,
                      maxSit: maxSit, maxStint: maxStint, maxSubs: maxSubs, budget: budget, noise: noise,
                      complete: false).grid
    }

    /// The complete search for the same limits (#169): it tries every line-up the limits allow, never searches the
    /// same state twice (a state is what each player still needs, their sit and stint so far and whether they may
    /// play; players with the same state are interchangeable) and skips a state where some player can no longer reach
    /// their target within the sit and stint limits. Both only leave out branches that hold no plan, so it finds the
    /// first plan in its order. It draws nothing from a random generator: ties keep the order of the line-ups. The
    /// outcome is `found`, `impossible` (a proof) or `exhausted` (the budget ran out, nothing is known), as in the JS.
    public static func completeFill(prefix: [[Int]], players: [Int], available: [Int]? = nil, targets: [Int: Int],
                                    blocks: Int, maxSit: Int, maxStint: Int, maxSubs: Int = Planner.maxSubs,
                                    budget: Int = Planner.completeBudget) -> CompleteFillResult {
        let found = search(prefix: prefix, players: players, available: available, targets: targets, blocks: blocks,
                           maxSit: maxSit, maxStint: maxStint, maxSubs: maxSubs, budget: budget,
                           noise: [Double](repeating: 0, count: players.count), complete: true)
        let outcome: CompleteFillResult.Outcome = found.grid != nil ? .found
            : found.exhausted ? .exhausted : .impossible
        return CompleteFillResult(outcome: outcome, grid: found.grid, nodes: found.nodes)
    }

    /// The search behind `fillGrid` (quick: the best `candidatesPerK` per sub count) and `completeFill` (complete).
    static func search(prefix: [[Int]], players: [Int], available: [Int]?, targets: [Int: Int], blocks: Int,
                       maxSit: Int, maxStint: Int, maxSubs: Int, budget: Int, noise: [Double],
                       complete: Bool) -> (grid: [[Int]]?, nodes: Int, exhausted: Bool) {
        let n = players.count
        var index: [Int: Int] = [:]
        for (i, p) in players.enumerated() where index[p] == nil { index[p] = i }
        let target = players.map { targets[$0] ?? 0 }
        var played = [Int](repeating: 0, count: n)
        var sit = [Int](repeating: 0, count: n)
        var stint = [Int](repeating: 0, count: n)
        for court in prefix {
            for i in 0..<n {
                if court.contains(players[i]) {
                    played[i] += 1; stint[i] += 1; sit[i] = 0
                } else {
                    sit[i] += 1; stint[i] = 0
                }
            }
        }
        let availableSet = Set(available ?? players)
        let avail = players.map { availableSet.contains($0) }
        var grid = prefix
        var nodes = 0
        // Complete search: the states from which no plan can be completed. Blocks fill one by one, so the players'
        // states are enough without the grid itself; their order does not count. The JS keys the same states.
        var failed = Set<[Int]>()
        func playerCode(_ i: Int) -> Int {
            ((((target[i] - played[i] + 64) * 128 + sit[i]) * 128 + stint[i]) * 2 + (avail[i] ? 1 : 0)) * 2
                + (target[i] > 0 ? 1 : 0)
        }
        func stateKey() -> [Int] {
            var codes = (0..<n).map(playerCode)
            codes.sort()
            return [grid.count] + codes
        }
        // Complete search (#187): when the bench holds at least maxSubs * maxSit players who may play, a sit that
        // starts in a change of this search with at least maxSit blocks still to come lasts exactly maxSit blocks.
        // Proof: every player on the bench then must come on within maxSit changes (sitting out the rest would be a
        // sit over maxSit); the others on the bench, at least maxSubs * maxSit - maxSubs of them, have sat 2 blocks
        // or more, so they must all come on within maxSit - 1 changes, which take at most maxSubs * (maxSit - 1)
        // players: no place is left for a player who has just gone off before change maxSit, and they may not wait
        // longer. The JS has the same rule.
        let rigid = (available ?? players).count - onCourt >= maxSubs * maxSit
        // Complete search: the ways one player can still play exactly `need` of the `left` blocks to come, from a sit
        // `s` or stint `t` of that many blocks, without a sit over maxSit or a stint over maxStint. `forced`: the sit
        // they are in must last exactly maxSit blocks (see `rigid`). The result is a bit mask of the lengths their
        // last sit can have at the end of the match (bit 0: they play the last block); 0 when they cannot.
        // Remembered per state.
        var reachable: [Int: Int] = [:]
        func endings(_ need: Int, _ left: Int, _ s: Int, _ t: Int, _ forced: Bool) -> Int {
            if need < 0 || need > left { return 0 }
            if left == 0 { return need == 0 ? 1 << s : 0 }
            let key = (((need * 64 + left) * 64 + s) * 64 + t) * 2 + (forced ? 1 : 0)
            if let known = reachable[key] { return known }
            var mask = 0
            // Playing next ends the sit they are in, in the block just placed (blocks - 1 - left).
            let sitMustBeFull = forced || (rigid && s > 0 && blocks - 1 - left >= prefix.count + maxSit - 1)
            if t < maxStint && !(sitMustBeFull && s < maxSit) {
                mask |= endings(need - 1, left - 1, 0, t + 1, false)
            }
            if s < maxSit {
                mask |= endings(need, left - 1, s + 1, 0, s == 0 ? rigid && left - 1 >= maxSit : forced)
            }
            reachable[key] = mask
            return mask
        }
        // Whether a player's sit so far must last exactly maxSit blocks: it started in this search, with at least
        // maxSit blocks to come after the block it started in.
        func forcedSit(_ i: Int, _ left: Int) -> Bool {
            rigid && sit[i] > 0 && sit[i] <= grid.count - prefix.count && left + sit[i] - 1 >= maxSit
        }

        // Complete search (#187): can the `left` changes to come, each bringing on at most maxSubs players, bring on
        // everyone who must come on? A lower bound on the players brought on in changes 1...j, which must stay within
        // maxSubs * j for every j:
        // - every player on the bench who may play and still needs blocks comes on by their deadline: before their
        //   sit passes maxSit, and early enough to play what they need;
        // - every available player who goes off in change c <= j - maxSit must come on again by change
        //   c + maxSit <= j, since sitting out the rest of the match from there would be a sit over maxSit; each such
        //   return is another entry. At least as many players go off in changes 1...i as come on, minus the players
        //   who may not play and are still on court (they leave in change 1 and never come back);
        // - at least as many players go off in changes 1...i as must: a player who may not play or needs no more
        //   blocks in change 1, a player whose stint would pass maxStint, a player who has played all their blocks.
        // It only leaves out states with no plan, so the complete search still finds the first plan in its order.
        func enoughChanges(_ left: Int) -> Bool {
            var mustIn = [Int](repeating: 0, count: left + 2)
            var mustOut = [Int](repeating: 0, count: left + 2)
            let current = grid[grid.count - 1]
            var gone = 0
            for i in 0..<n {
                let need = target[i] - played[i]
                if current.contains(players[i]) {
                    if !avail[i] {
                        gone += 1
                        mustOut[1] += 1
                        continue
                    }
                    let by = min(need + 1, maxStint - stint[i] + 1)
                    if by <= left { mustOut[by] += 1 }
                } else if avail[i] && need > 0 {
                    mustIn[min(maxSit - sit[i] + 1, left - need + 1)] += 1
                }
            }
            var least = [0]
            var ins = 0
            var outs = 0
            for j in stride(from: 1, through: left, by: 1) {
                ins += mustIn[j]
                outs += mustOut[j]
                let back = j > maxSit ? max(0, least[j - maxSit] - gone) : 0
                least.append(max(outs, ins + back))
                if least[j] > maxSubs * j { return false }
            }
            return true
        }

        // Complete search (#187): a player whose last sit is t blocks long goes off for the last time in the change
        // before block `blocks - t`, and one with a last sit of 0 is among the onCourt players of the last block. A
        // change takes off at most maxSubs players, so for every run of last-sit lengths a...b, the players who can
        // only end with one of them must fit: maxSubs per length, plus onCourt when the run holds 0. `masks` holds
        // the endings of the players who play again or are on court now; the others went off for the last time
        // before this block.
        func enoughEndings(_ masks: [Int], _ left: Int) -> Bool {
            let top = min(left, maxSit)
            for a in 0...top {
                for b in a...top {
                    let run = (1 << (b + 1)) - (1 << a)
                    var count = 0
                    for mask in masks where mask & ~run == 0 { count += 1 }
                    if count > maxSubs * (b - max(a, 1) + 1) + (a == 0 ? onCourt : 0) { return false }
                }
            }
            return true
        }

        // left = blocks still to fill after the one just placed
        func feasible(_ left: Int) -> Bool {
            var last: [Int] = [] // complete search: the endings of the players who go off for the last time later
            for i in 0..<n {
                let need = target[i] - played[i]
                if need < 0 || need > left { return false }
                if need > 0 && !avail[i] { return false }
                if sit[i] > maxSit && avail[i] && target[i] > 0 { return false }
                if stint[i] > maxStint { return false }
                // a player who is done sits out the rest of the match: that tail counts as a sit too
                if need == 0 && avail[i] && sit[i] + left > maxSit { return false }
                if complete && avail[i] && target[i] > 0 {
                    let mask = endings(need, left, sit[i], stint[i], forcedSit(i, left))
                    if mask == 0 { return false }
                    if need > 0 || sit[i] == 0 { last.append(mask) }
                }
            }
            return !complete || (enoughChanges(left) && enoughEndings(last, left))
        }

        func step() -> Bool {
            if grid.count == blocks { return true }
            let key = complete ? stateKey() : []
            if complete && failed.contains(key) { return false }
            nodes += 1
            if nodes > budget { return false }
            let left = blocks - grid.count // including the block being chosen
            // The current line-up as places in `players`, in its order on the grid.
            let current = grid[grid.count - 1].map { index[$0]! }
            var isCurrent = [Bool](repeating: false, count: n)
            for i in current { isCurrent[i] = true }
            // The JS computes urgency inside its comparators and sums; the state does not change while the candidates
            // are built, so computing it once per player gives the same values.
            var need = [Int](repeating: 0, count: n)
            var urgency = [Double](repeating: 0, count: n)
            for i in 0..<n {
                need[i] = target[i] - played[i]
                urgency[i] = Double(need[i]) / Double(left) + Double(sit[i]) * 0.05 - Double(stint[i]) * 0.05
                    + noise[i]
            }
            // Forced moves: who must leave, who must stay, who must come on for the limits and targets to hold.
            let mustOut = current.filter { !avail[$0] || need[$0] == 0 || stint[$0] >= maxStint }
            let mustStay = current.filter { !mustOut.contains($0) && need[$0] == left }
            let freeOut = stableSorted(current.filter { !mustOut.contains($0) && !mustStay.contains($0) },
                                       by: urgency, increasing: true)
            let bench = (0..<n).filter { !isCurrent[$0] && avail[$0] && need[$0] > 0 }
            let mustIn = bench.filter { need[$0] == left || sit[$0] >= maxSit }
            let freeIn = stableSorted(bench.filter { !mustIn.contains($0) }, by: urgency, increasing: false)
            if mustOut.count > maxSubs || mustIn.count > maxSubs { return false }
            var candidates: [[Int]] = []
            for k in [2, 1, 3, 0] {
                if k > maxSubs || k < mustOut.count || k < mustIn.count { continue }
                // Each side's picks with their urgency sums, summed in the JS order (the forced players first).
                var outPicks: [[Int]] = [], outSums: [Double] = []
                forEachCombination(of: freeOut, k - mustOut.count) { extra in
                    let outs = mustOut + extra
                    outPicks.append(outs)
                    outSums.append(outs.reduce(0.0) { $0 + urgency[$1] })
                }
                var inPicks: [[Int]] = [], inSums: [Double] = []
                forEachCombination(of: freeIn, k - mustIn.count) { extra in
                    let ins = mustIn + extra
                    inPicks.append(ins)
                    inSums.append(ins.reduce(0.0) { $0 + urgency[$1] })
                }
                // Candidate c pairs outPicks[c / inPicks.count] with inPicks[c % inPicks.count], in the JS order.
                if complete {
                    // #187: a line-up that swaps players for others with the same state, in the same places, leads to
                    // the same state and the same score as the first such line-up, which comes before it; so it can
                    // only fail as that one did, and is left out, as in the JS. That first one pairs the first pick
                    // with its states on each side. This changes neither the plan found nor the node count.
                    func firsts(_ picks: [[Int]], _ forced: Int) -> [Bool] {
                        var seen = Set<[Int]>()
                        return picks.map { seen.insert($0.dropFirst(forced).map(playerCode)).inserted }
                    }
                    let outFirst = firsts(outPicks, mustOut.count)
                    let inFirst = firsts(inPicks, mustIn.count)
                    // Every candidate left, best score first; ties keep the JS order, as its stable sort does.
                    let all = (0..<(outPicks.count * inPicks.count)).compactMap { c in
                        outFirst[c / inPicks.count] && inFirst[c % inPicks.count]
                            ? (c: c, score: inSums[c % inPicks.count] - outSums[c / inPicks.count]) : nil
                    }
                    for (c, _) in all.sorted(by: { $0.score > $1.score || ($0.score == $1.score && $0.c < $1.c) }) {
                        let outs = outPicks[c / inPicks.count]
                        candidates.append(current.filter { !outs.contains($0) } + inPicks[c % inPicks.count])
                    }
                    continue
                }
                // The JS sorts them all, best score first with ties in that order (its sort is stable), and keeps the
                // first candidatesPerK; keeping the best ones in a short ordered list gives the same ones in the same
                // order without sorting them all.
                var best: [Int] = [], bestScores: [Double] = []
                best.reserveCapacity(candidatesPerK + 1)
                bestScores.reserveCapacity(candidatesPerK + 1)
                for c in 0..<(outPicks.count * inPicks.count) {
                    let score = inSums[c % inPicks.count] - outSums[c / inPicks.count]
                    // A tie goes after the candidates already kept, which come earlier in the JS order.
                    if best.count == candidatesPerK && score <= bestScores[best.count - 1] { continue }
                    var at = best.count
                    while at > 0 && bestScores[at - 1] < score { at -= 1 }
                    best.insert(c, at: at)
                    bestScores.insert(score, at: at)
                    if best.count > candidatesPerK {
                        best.removeLast()
                        bestScores.removeLast()
                    }
                }
                for c in best {
                    let outs = outPicks[c / inPicks.count]
                    candidates.append(current.filter { !outs.contains($0) } + inPicks[c % inPicks.count])
                }
            }
            var onNext = [Bool](repeating: false, count: n)
            for next in candidates {
                let saved = (played, sit, stint)
                for i in 0..<n { onNext[i] = false }
                for i in next { onNext[i] = true }
                for i in 0..<n {
                    if onNext[i] {
                        played[i] += 1; stint[i] += 1; sit[i] = 0
                    } else {
                        sit[i] += 1; stint[i] = 0
                    }
                }
                grid.append(next.map { players[$0] }.sorted())
                if feasible(left - 1) && step() { return true }
                grid.removeLast()
                (played, sit, stint) = saved
                if nodes > budget { return false }
            }
            if complete { failed.insert(key) }
            return false
        }

        let found = step()
        return (found ? grid : nil, nodes, !found && nodes > budget)
    }

    /// Tries a cap of 2 subs with the strict limits, then the cap of 2 without the stint limit, then a cap of 3 with
    /// the strict limits, then drops the stint limit, then relaxes the sit limit (never the cap of 3; plan assumption
    /// A3). Before it drops a limit, or goes from the cap of 2 to the cap of 3 (#187), it runs the complete search
    /// (`completeFill`, #169): with that limit, or at the cap of 2 within the sit limit. The quick search alone gave
    /// up 15:00 sits for 13 players in the 5-minute schedule, and took a 3rd sub for 11 players in the equal schedule,
    /// where plans without it exist. It moves on when that search is `impossible` (a proof) or `exhausted` (its
    /// budget of `completeBudget` nodes ran out). The sit limit is relaxed one block at a time, each with the
    /// complete search (#281): 20:00, then 25:00 and so on in the 5-minute schedule, up to no limit, so a relaxed
    /// plan's longest sit is the shortest one any plan within the cap of 3 has, unless a search ran out of budget; a
    /// single step to no limit with the quick search gave
    /// 30:00 sits to 14 and 15 players in the 5-minute schedule, where plans with 20:00 exist. The quick search
    /// without a sit limit stays as the last level. Exhausted moves on without a proof, so that a plan and a live
    /// change never fail for want of time; ⚠ no case tried up to 16 players exhausts the default budget (see #169's
    /// and #187's PRs), but that is a measurement, not a proof for every input. The complete levels draw nothing from
    /// `random`, so every quick level draws what it drew before them. `level` in the result says how far it went (an
    /// index into the levels: 0 to 6 + blocks - sit limit in blocks). With `maxLevel`, it goes no further than that
    /// level, leaves out the levels before it that are looser in any limit (the cap of 2 without the stint limit is
    /// looser than the cap of 3 with it, and a longer sit limit is looser than a shorter one), and gives nil when no
    /// plan is found up to it, the last level included (#41); without `maxLevel`, it throws PlanError when no level
    /// finds a plan. The quick levels draw from the same `random`.
    public static func searchGrid(prefix: [[Int]], players: [Int], available: [Int]? = nil, targets: [Int: Int],
                                  blocks: Int, blockSeconds: Int, random: inout SeededRandom,
                                  maxLevel: Int? = nil,
                                  completeBudget: Int = Planner.completeBudget) throws(PlanError)
        -> GridSearchResult? {
        let sitBlocks = maxSitSeconds / blockSeconds
        let stintBlocks = max(1, maxStintSeconds / blockSeconds)
        let stint = max(stintBlocks, 3)
        // A cap of 2 first: 3 subs only where 2 cannot keep the 15:00 sit limit (decision #21, #187). The cap of 2
        // tries the stint limit first (the quick search), then the complete search without it, so a 3rd sub is never
        // taken to keep a stint short, and the cap of 3 comes only after that search found no plan within the sit
        // limit. A quick search without the stint limit would add nothing there: the complete search finds a plan
        // whenever one exists.
        typealias Level = (maxSubs: Int, maxSit: Int, maxStint: Int, budget: Int, sitLimitRelaxed: Bool,
                           complete: Bool)
        let strict: [Level] = [
            (2, sitBlocks, stint, twoSubBudget, false, false),
            (2, sitBlocks, blocks, completeBudget, false, true),
            (3, sitBlocks, stint, nodeBudget, false, false),
            (3, sitBlocks, stint, completeBudget, false, true),
            (3, sitBlocks, blocks, nodeBudget, false, false),
            (3, sitBlocks, blocks, completeBudget, false, true),
        ]
        // The sit limit is relaxed one block at a time (#281), each with the complete search, so the first plan found
        // has the shortest longest sit there is (unless a search ran out of budget). Up to no limit at all: a player
        // with no blocks to play sits the whole match.
        let relaxed: [Level] = stride(from: sitBlocks + 1, through: blocks, by: 1).map {
            (3, $0, blocks, completeBudget, true, true)
        }
        // The last resort when every complete search above ran out of budget: the quick search without a sit limit.
        let levels: [Level] = strict + relaxed + [(3, blocks, blocks, nodeBudget, true, false)]
        let keep = maxLevel.map { levels[$0] }
        func atLeastAsLoose(_ a: Level, _ b: Level) -> Bool {
            a.maxSubs >= b.maxSubs && a.maxSit >= b.maxSit && a.maxStint >= b.maxStint
        }
        var proven: [Level] = [] // the complete levels that proved no plan exists
        for (index, level) in levels.enumerated() {
            if let maxLevel, index > maxLevel { return nil }
            // With maxLevel, a level that is looser than that level in any limit is left out.
            if let keep, level.maxSubs > keep.maxSubs || level.maxSit > keep.maxSit || level.maxStint > keep.maxStint {
                continue
            }
            // A quick level can find no plan where a complete one at limits as loose proved none exists (#281: the
            // last level after the complete search without a sit limit, which took most of a live change's time for
            // 14 and 15 players).
            if !level.complete && proven.contains(where: { atLeastAsLoose($0, level) }) { continue }
            let grid: [[Int]]?
            if level.complete {
                let result = completeFill(prefix: prefix, players: players, available: available, targets: targets,
                                          blocks: blocks, maxSit: level.maxSit, maxStint: level.maxStint,
                                          maxSubs: level.maxSubs, budget: level.budget)
                if result.outcome == .impossible { proven.append(level) }
                grid = result.grid
            } else {
                grid = fillGrid(prefix: prefix, players: players, available: available, targets: targets,
                                blocks: blocks, maxSit: level.maxSit, maxStint: level.maxStint,
                                maxSubs: level.maxSubs, budget: level.budget, random: &random)
            }
            if let grid {
                return GridSearchResult(grid: grid, sitLimitRelaxed: level.sitLimitRelaxed, level: index)
            }
        }
        if maxLevel != nil { return nil }
        throw PlanError("no plan found within the substitution limit of \(maxSubs)")
    }
}
