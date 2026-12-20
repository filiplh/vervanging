import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  makePlan, swapPlayers, planStats, blockTargets, seededRandom, PlanError, SCHEDULES, evenTargets, replanRemaining,
  blockCounts, maxSubsFrom, repairRemaining, fillGrid, completeFill, searchGrid,
} from './planner.js';

const range = (n) => Array.from({ length: n }, (_, i) => i + 1);
const STARTS = [[1, 2, 3, 4, 5], [3, 5, 7, 8, 2], [4, 5, 6, 7, 8]];

// Plan assumption A3: a plan that meets decision #21 exists for 8 to 12 players, both schedules, any starting five.
for (const schedule of Object.keys(SCHEDULES)) {
  for (let n = 8; n <= 12; n++) {
    for (const start of STARTS) {
      test(`${schedule} schedule, ${n} players, start ${start.join(',')}`, () => {
        const plan = makePlan({ players: range(n), start, schedule, seed: 7 });
        const stats = planStats(plan);
        const { blocks, blockSeconds } = SCHEDULES[schedule];

        assert.equal(plan.grid.length, blocks);
        assert.deepEqual(plan.grid[0], start.slice().sort((a, b) => a - b));
        for (const court of plan.grid) assert.equal(new Set(court).size, 5);

        const minutes = Object.values(stats.minutes);
        assert.equal(minutes.reduce((a, b) => a + b, 0), 5 * blocks * blockSeconds);
        assert.ok(Math.max(...minutes) - Math.min(...minutes) <= blockSeconds, 'shares differ by at most one block');

        assert.ok(Math.max(...stats.subsPerChange) <= 3, 'never more than 3 subs per change');
        assert.equal(plan.sitLimitRelaxed, false, 'no case from 8 to 12 players needs the sit limit relaxed');
        assert.ok(stats.longestBenchSeconds <= 900, 'nobody sits more than 15:00 in a row');
        if (schedule === 'equal' && n === 12) {
          assert.ok(stats.subsPerChange.every((k) => k === 2), 'equal minutes with 12 players: 2 subs at every change');
          assert.ok(minutes.every((m) => m === 1000), 'equal minutes with 12 players: 16:40 each');
        }
      });
    }
  }
}

test('the 5-minute schedule with 12 players gives four players an extra block', () => {
  const stats = planStats(makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'five', seed: 3 }));
  const minutes = Object.values(stats.minutes);
  assert.equal(minutes.filter((m) => m === 1200).length, 4);
  assert.equal(minutes.filter((m) => m === 900).length, 8);
});

test('the same seed gives the same plan', () => {
  const a = makePlan({ players: range(11), start: [1, 2, 3, 4, 5], schedule: 'five', seed: 5 });
  const b = makePlan({ players: range(11), start: [1, 2, 3, 4, 5], schedule: 'five', seed: 5 });
  assert.deepEqual(a.grid, b.grid);
});

test('extra blocks go to the players named in extraPriority first', () => {
  const targets = blockTargets(range(12), 40, seededRandom(1), [9, 10, 11, 12]);
  assert.deepEqual([9, 10, 11, 12].map((p) => targets[p]), [4, 4, 4, 4]);
  assert.equal(Object.values(targets).filter((t) => t === 4).length, 4);
});

test('swapping two bench players exchanges their rows and keeps the totals', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 1 });
  const swapped = swapPlayers(plan, 6, 7);
  plan.grid.forEach((court, i) => {
    const expected = court.map((p) => (p === 6 ? 7 : p === 7 ? 6 : p)).sort((a, b) => a - b);
    assert.deepEqual(swapped.grid[i], expected);
  });
  assert.deepEqual(planStats(swapped).subsPerChange, planStats(plan).subsPerChange);
});

test('a swap between a starter and a bench player is refused', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 1 });
  assert.throws(() => swapPlayers(plan, 1, 6), PlanError);
  assert.throws(() => swapPlayers(plan, 6, 6), PlanError);
  assert.throws(() => swapPlayers(plan, 6, 13), PlanError);
});

test('invalid input is refused with a PlanError', () => {
  assert.throws(() => makePlan({ players: range(12), start: [1, 2, 3, 4], schedule: 'equal' }), /starting five/);
  assert.throws(() => makePlan({ players: range(12), start: [1, 1, 2, 3, 4], schedule: 'equal' }), /starting five/);
  assert.throws(() => makePlan({ players: range(12), start: [1, 2, 3, 4, 13], schedule: 'equal' }), /not present/);
  assert.throws(() => makePlan({ players: range(4), start: [1, 2, 3, 4, 5], schedule: 'equal' }), /at least 5/);
  assert.throws(() => makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'six' }), /unknown schedule/);
});

test('a name inherited from Object.prototype is no schedule', () => {
  for (const schedule of ['constructor', 'toString', 'hasOwnProperty', '__proto__']) {
    assert.throws(() => makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule }), PlanError, schedule);
  }
});

test('exactly five players: everyone plays every block', () => {
  const stats = planStats(makePlan({ players: range(5), start: [1, 2, 3, 4, 5], schedule: 'equal' }));
  assert.ok(Object.values(stats.minutes).every((m) => m === 2400));
  assert.ok(stats.subsPerChange.every((k) => k === 0));
});

// #169: 13 players in the 5-minute schedule can keep every sit at 15:00, every stint at 15:00 (the planner's stint
// limit there: 3 blocks) and the cap of 3, with 3 subs at every change. The quick search ran out of nodes before it
// found such a plan and relaxed the sit limit (25:00 sits); the complete search finds it. extraPriority [6] gives no
// starter an extra block, [1] gives one starter one.
for (const extraPriority of [[], [6], [1]]) {
  test(`13 players in the 5-minute schedule keep the 15:00 sit limit (extraPriority ${extraPriority.join(',') || 'none'})`, () => {
    for (let seed = 1; seed <= 5; seed++) {
      const plan = makePlan({ players: range(13), start: [1, 2, 3, 4, 5], schedule: 'five', seed, extraPriority });
      const stats = planStats(plan);
      assert.equal(plan.sitLimitRelaxed, false, `seed ${seed}`);
      assert.ok(stats.longestBenchSeconds <= 900, `seed ${seed}: nobody sits more than 15:00 in a row`);
      assert.ok(stats.longestStintSeconds <= 900, `seed ${seed}: nobody plays more than 15:00 in a row`);
      assert.ok(Math.max(...stats.subsPerChange) <= 3, `seed ${seed}: never more than 3 subs per change`);
      const minutes = Object.values(stats.minutes);
      assert.ok(Math.max(...minutes) - Math.min(...minutes) <= 300, `seed ${seed}: shares differ by at most one block`);
    }
  });
}

// With 14 or 15 players in the 5-minute schedule no plan keeps 15:00 sits under the cap of 3 (an exact search over
// every split of the extra blocks, #169): the complete search proves it, and the planner relaxes the sit limit (never
// the cap) and says so. #281: it relaxes the limit one block at a time, so the longest sit is 20:00, the shortest
// there is once 15:00 is proven impossible for these targets; the single step to no limit gave 25:00 and 30:00.
for (const n of [14, 15]) {
  test(`${n} players in the 5-minute schedule: the sit limit is relaxed to 20:00, the sub cap is not`, () => {
    for (const start of [[1, 2, 3, 4, 5], [6, 7, 8, 9, 10], range(n).slice(-5), [1, 4, 7, 10, 13]]) {
      for (let seed = 1; seed <= 5; seed++) {
        const at = `start ${start}, seed ${seed}`;
        const plan = makePlan({ players: range(n), start, schedule: 'five', seed });
        const stats = planStats(plan);
        assert.equal(plan.sitLimitRelaxed, true, at);
        assert.ok(Math.max(...stats.subsPerChange) <= 3, at);
        assert.equal(stats.longestBenchSeconds, 1200, at);
        const targets = blockTargets(range(n), 40, seededRandom(seed));
        const strict = completeFill({ prefix: [plan.start], players: range(n), targets, blocks: 8, maxSit: 3, maxStint: 8 });
        assert.equal(strict.outcome, 'impossible', `${at}: no plan keeps 15:00 sits`);
        const minutes = Object.values(stats.minutes);
        assert.ok(Math.max(...minutes) - Math.min(...minutes) <= 300, `${at}: shares differ by at most one block`);
      }
    }
  });
}

// The 5-minute schedule from start 1-5 with the strict walls (sit and stint 3 blocks), targets as makePlan gives them.
const fiveMinuteFill = (n, extraPriority) => {
  const random = seededRandom(1);
  const targets = blockTargets(range(n), 40, random, extraPriority);
  return { prefix: [[1, 2, 3, 4, 5]], players: range(n), targets, blocks: 8, maxSit: 3, maxStint: 3, random };
};

// The node counts dropped with the bounds of #187 (on the changes to come and on how the match can end): 1,007 and
// 1,091 nodes for 13 players, 286 and 466 to prove none for 14 and 15. The plans found are the same.
test('completeFill finds the 13-player plans the quick fillGrid misses, and proves none for 14 and 15 players', () => {
  for (const [extraPriority, nodes] of [[[6], 22], [[1], 18]]) {
    const { random, ...args } = fiveMinuteFill(13, extraPriority);
    assert.equal(fillGrid({ ...args, random }), null, 'the quick search runs out of nodes');
    const result = completeFill(args);
    assert.equal(result.outcome, 'found');
    assert.equal(result.nodes, nodes, 'the Swift twin uses the same number of nodes');
    const stats = planStats({ grid: result.grid, players: range(13), blockSeconds: 300 });
    assert.ok(stats.longestBenchSeconds <= 900 && stats.longestStintSeconds <= 900);
    assert.deepEqual(stats.subsPerChange, [3, 3, 3, 3, 3, 3, 3]);
  }
  for (const [n, nodes] of [[14, 1], [15, 1]]) {
    const { random, ...args } = fiveMinuteFill(n, []);
    assert.deepEqual(completeFill(args), { outcome: 'impossible', grid: null, nodes });
  }
});

// The live replan from #170's review: 11 players, equal schedule, seed 6, the sim actions wissel:keep=2, uit=1,
// terug=1, uit=9, terug=9, wissel:keep=2, uit=11, terug=11, uit=3, wissel:keep=2:extra, wissel:keep=2, terug=3,
// uit=10, uit=4; at the last uit, match.js replans from these five blocks. With a budget of 50,000 nodes the complete
// search with the strict walls used to run out (it needed 57,800 nodes) and the stint wall was dropped without a proof.
// The bound on what each player can still reach proves it at once; only then is the stint wall dropped. Since #187
// the cap of 2 goes without the stint wall before the cap of 3, and its complete search finds a plan there.
test('completeFill proves the review\'s live replan impossible with the strict walls, so the stint wall drops with a proof', () => {
  const input = {
    prefix: [[1, 2, 3, 4, 5], [1, 2, 3, 5, 8], [2, 3, 7, 8, 10], [2, 6, 7, 8, 10], [2, 6, 7, 9, 11]],
    players: range(11), available: [1, 2, 3, 5, 6, 7, 8, 9, 11],
    targets: { 1: 7, 2: 7, 3: 6, 4: 1, 5: 6, 6: 6, 7: 6, 8: 6, 9: 7, 10: 2, 11: 6 }, blocks: 12,
  };
  assert.deepEqual(completeFill({ ...input, maxSit: 4, maxStint: 3 }), { outcome: 'impossible', grid: null, nodes: 1 });
  const result = searchGrid({ ...input, blockSeconds: 200, random: seededRandom(5) });
  assert.equal(result.level, 1, 'the complete search at the cap of 2 without the stint wall');
  assert.equal(result.sitLimitRelaxed, false);
  assert.ok(maxSubsFrom(result.grid, input.prefix.length - 1) <= 2);
});

// The contract when the complete search runs out of nodes: nothing is known, and searchGrid still drops the limit so a
// plan or a live change never fails; it can then miss a plan that keeps the limit.
test('when completeFill runs out of nodes it says exhausted, and searchGrid drops the limit without a proof', () => {
  const { random, ...args } = fiveMinuteFill(13, [6]);
  assert.deepEqual(completeFill({ ...args, budget: 10 }), { outcome: 'exhausted', grid: null, nodes: 11 });
  const tight = searchGrid({ ...args, blockSeconds: 300, random, completeBudget: 10 });
  assert.equal(tight.level, 6, 'the complete search with the sit limit relaxed by one block (#281)');
  assert.equal(tight.sitLimitRelaxed, true, 'a plan that keeps the sit limit exists, but this budget cannot find it');
  assert.equal(planStats({ grid: tight.grid, players: range(13), blockSeconds: 300 }).longestBenchSeconds, 1200);
  const { random: again } = fiveMinuteFill(13, [6]);
  assert.equal(searchGrid({ ...args, blockSeconds: 300, random: again }).sitLimitRelaxed, false, 'the default budget finds it');
});

// #281: once the complete search without a sit limit proves that no plan exists, the last level (the quick search at
// the same limits) cannot find one, so it is skipped; it took most of a live change's time for 14 and 15 players in
// the 5-minute schedule. Each quick level draws one number per player, so the draws show which ones ran. The input is
// a live change of plan-five-15-seed-2: player 7 goes uit at the 3rd quarter, and every level is proven impossible.
test('searchGrid skips the last quick level when the complete search without a sit limit proved no plan exists (#281)', () => {
  const players = range(15);
  const plan = makePlan({ players, start: [1, 2, 3, 4, 5], schedule: 'five', seed: 2 });
  const available = players.filter((p) => p !== 7);
  const targets = evenTargets({ grid: plan.grid, players, available, fromBlock: 5 });
  const input = { prefix: plan.grid.slice(0, 5), players, available, targets, blocks: 8 };
  assert.equal(completeFill({ ...input, maxSit: 8, maxStint: 8 }).outcome, 'impossible');
  let draws = 0;
  const inner = seededRandom(5);
  const random = () => { draws += 1; return inner(); };
  assert.throws(
    () => searchGrid({ ...input, blockSeconds: 300, random }),
    (error) => error instanceof PlanError && error.message === 'no plan found within the substitution limit of 3',
    'the refusal says exactly this, as the Swift twin does (#294)',
  );
  assert.equal(draws, 3 * 15, 'only the three quick levels with the 15:00 sit limit drew');
});

// #187: decision 21 allows a 3rd sub only where 2 cannot keep every sit at 15:00. With 11 players in the equal
// schedule, start 2,4,6,8,10 and seed 1, the quick search at the cap of 2 found no plan, so the planner took a 3rd sub
// at the last two changes; the complete search at the cap of 2 finds a plan with 2 subs at every change (and it even
// keeps the stint limit).
test('a plan with 2 subs at every change is found when one exists (#187: 11 players, equal, start 2,4,6,8,10)', () => {
  const players = range(11);
  const plan = makePlan({ players, start: [2, 4, 6, 8, 10], schedule: 'equal', seed: 1 });
  const stats = planStats(plan);
  assert.deepEqual(stats.subsPerChange, Array(11).fill(2));
  assert.ok(stats.longestBenchSeconds <= 900);
  assert.equal(plan.sitLimitRelaxed, false);
  // The quick search at the cap of 2 misses it; the complete search at the cap of 2 finds it (level 1).
  const random = seededRandom(1);
  const targets = blockTargets(players, 60, random, []);
  const found = searchGrid({ prefix: [[2, 4, 6, 8, 10]], players, targets, blocks: 12, blockSeconds: 200, random });
  assert.equal(found.level, 1);
  assert.deepEqual(found.grid, plan.grid);
});

// #187 (b): the stint limit is no reason for a 3rd sub. 13 players, equal, start 2,4,6,8,10, seed 2: a plan with 2 subs
// at every change exists only with a stint over 10:00, and it is taken rather than a plan with 3 subs.
test('a 2-sub plan with a stint over 10:00 is taken rather than a 3-sub plan (#187)', () => {
  const plan = makePlan({ players: range(13), start: [2, 4, 6, 8, 10], schedule: 'equal', seed: 2 });
  const stats = planStats(plan);
  assert.deepEqual(stats.subsPerChange, Array(11).fill(2));
  assert.ok(stats.longestStintSeconds > 600, 'a stint over 10:00');
  assert.ok(stats.longestBenchSeconds <= 900);
  assert.equal(plan.sitLimitRelaxed, false);
});

// #187 (a): before the cap of 3, the complete search at the cap of 2 within the sit limit must find no plan. With 13
// players in the equal schedule it proves that for start 1-5 and seed 1 (in 1 node), and finds the plan for seed 4.
test('the cap of 3 comes only after the complete search proves no 2-sub plan keeps the sit limit (#187)', () => {
  const players = range(13);
  const fill = (seed) => {
    const random = seededRandom(seed);
    return { prefix: [[1, 2, 3, 4, 5]], players, targets: blockTargets(players, 60, random, []), blocks: 12, random };
  };
  const { random, ...proof } = fill(1);
  assert.deepEqual(completeFill({ ...proof, maxSit: 4, maxStint: 12, maxSubs: 2 }),
    { outcome: 'impossible', grid: null, nodes: 1 });
  const plan = searchGrid({ ...proof, blockSeconds: 200, random });
  assert.equal(plan.level, 2, 'the quick search at the cap of 3 with the stint limit');
  assert.equal(maxSubsFrom(plan.grid), 3);
  const { random: other, ...found } = fill(4);
  assert.equal(completeFill({ ...found, maxSit: 4, maxStint: 12, maxSubs: 2 }).outcome, 'found');
  assert.equal(maxSubsFrom(searchGrid({ ...found, blockSeconds: 200, random: other }).grid), 2);
});

// The catch-up contract (#41, #187): with maxLevel, searchGrid only uses the levels that keep every limit of that
// level. The cap of 2 without the stint limit (level 1) is looser in the stint than level 2 (the cap of 3 with the
// stint limit), so catch-up for a plain plan at level 2 never drops the stint limit to stay at 2 subs.
test('searchGrid with maxLevel leaves out the levels that are looser in any limit (#187)', () => {
  const players = range(11);
  const args = () => {
    const random = seededRandom(1);
    const targets = blockTargets(players, 60, random, []);
    return { prefix: [[2, 4, 6, 8, 10]], players, targets, blocks: 12, blockSeconds: 200, random };
  };
  assert.equal(searchGrid({ ...args(), maxLevel: 1 }).level, 1);
  const kept = searchGrid({ ...args(), maxLevel: 2 });
  assert.equal(kept.level, 2, 'level 1 is left out');
  assert.equal(maxSubsFrom(kept.grid), 3);
  assert.ok(planStats({ grid: kept.grid, players, blockSeconds: 200 }).longestStintSeconds <= 600);
  assert.equal(searchGrid({ ...args(), maxLevel: 0 }), null, 'level 0 finds no plan');
});

// An independent exhaustive search for the tests: does any plan exist? It tries every line-up with at most maxSubs
// players coming on, and remembers the states it has tried; no other shortcut.
function choose(list, k) {
  if (k === 0) return [[]];
  if (list.length < k) return [];
  const [head, ...rest] = list;
  return [...choose(rest, k - 1).map((c) => [head, ...c]), ...choose(rest, k)];
}

function anyPlan({ prefix, players, available = players, targets, blocks, maxSit, maxStint, maxSubs }) {
  const avail = new Set(available);
  const played = {}; const sit = {}; const stint = {};
  for (const p of players) { played[p] = 0; sit[p] = 0; stint[p] = 0; }
  const place = (court) => {
    for (const p of players) {
      if (court.includes(p)) { played[p] += 1; stint[p] += 1; sit[p] = 0; } else { sit[p] += 1; stint[p] = 0; }
    }
  };
  prefix.forEach(place);
  const tried = new Set();
  const step = (grid) => {
    if (grid.length === blocks) return true;
    const key = grid.length + ':' + players
      .map((p) => [targets[p] - played[p], sit[p], stint[p], avail.has(p) ? 1 : 0].join('.')).sort().join(',');
    if (tried.has(key)) return false;
    const current = grid[grid.length - 1];
    const stay = current.filter((p) => avail.has(p));
    const bench = available.filter((p) => !current.includes(p));
    const left = blocks - grid.length - 1;
    for (let kept = Math.max(0, 5 - maxSubs); kept <= Math.min(5, stay.length); kept++) {
      for (const keep of choose(stay, kept)) {
        for (const come of choose(bench, 5 - kept)) {
          const next = keep.concat(come);
          const saved = players.map((p) => [played[p], sit[p], stint[p]]);
          place(next);
          const ok = players.every((p) => played[p] <= targets[p] && targets[p] - played[p] <= left
            && stint[p] <= maxStint && !(avail.has(p) && sit[p] > maxSit)
            && !(avail.has(p) && targets[p] === played[p] && sit[p] + left > maxSit));
          if (ok && step([...grid, next])) return true;
          players.forEach((p, i) => { [played[p], sit[p], stint[p]] = saved[i]; });
        }
      }
    }
    tried.add(key);
    return false;
  };
  return step(prefix.map((c) => c.slice()));
}

// The bounds of #187 leave out only states with no plan. On random states the complete search gives a plan exactly
// when the exhaustive search above finds one: live changes with a player out (even targets), the plan's own blocks
// (a plan exists), and one block moved between two players. The first three rosters have maxSubs * maxSit players on
// the bench, where the rule of the full sits applies; 13 players in the equal schedule start from a 2-sub plan.
test('completeFill finds a plan exactly when one exists, on random states (#187)', () => {
  const random = seededRandom(187);
  const pick = (list) => list[Math.floor(random() * list.length)];
  const rosters = [
    ['equal', 13, 2, [1, 2, 3, 4, 5], 4], ['five', 11, 2, null, 0], ['five', 14, 3, null, 0],
    ['five', 10, 2, null, 0], ['equal', 9, 2, null, 0], ['five', 9, 2, null, 0],
  ];
  const seen = { found: 0, impossible: 0, rigidFound: 0, rigidImpossible: 0 };
  for (let round = 0; round < 10; round++) {
    for (const [schedule, n, maxSubs, fixedStart, fixedSeed] of rosters) {
      const { blocks, blockSeconds } = SCHEDULES[schedule];
      const players = range(n);
      const start = fixedStart ?? players.slice().sort(() => random() - 0.5).slice(0, 5);
      const plan = makePlan({ players, start, schedule, seed: fixedSeed || 1 + round });
      const fromBlock = Math.max(fixedStart ? 4 : 1, 1 + Math.floor(random() * (blocks - 2)));
      let available = players;
      let targets = blockCounts(plan.grid, players);
      const kind = random();
      if (kind < 0.3) {
        available = players.filter((p) => p !== pick(players));
        targets = evenTargets({ grid: plan.grid, players, available, fromBlock });
      } else if (kind < 0.65) {
        const [to, from] = [pick(players), pick(players)];
        if (to !== from && targets[from] > 1 && targets[to] < blocks) { targets[to] += 1; targets[from] -= 1; }
      }
      const maxSit = Math.floor(900 / blockSeconds);
      const input = {
        prefix: plan.grid.slice(0, fromBlock), players, available, targets, blocks, maxSit,
        maxStint: pick([3, blocks]), maxSubs,
      };
      const result = completeFill({ ...input, budget: 1000000 });
      assert.notEqual(result.outcome, 'exhausted');
      const label = JSON.stringify({ schedule, n, maxSubs, start, round, fromBlock, targets, available });
      assert.equal(result.outcome === 'found', anyPlan(input), label);
      const rigid = available.length - 5 >= maxSubs * maxSit ? 'rigid' : '';
      seen[result.outcome] += 1;
      if (rigid) seen[result.outcome === 'found' ? 'rigidFound' : 'rigidImpossible'] += 1;
    }
  }
  for (const [kind, count] of Object.entries(seen)) assert.ok(count > 0, `${kind} is covered: ${JSON.stringify(seen)}`);
});

test('evenTargets gives the places left to the fewest blocks first, nothing to players who are out', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 1 });
  const available = range(12).filter((p) => p !== 1);
  const targets = evenTargets({ grid: plan.grid, players: plan.players, available, fromBlock: 4 });
  const played = blockCounts(plan.grid.slice(0, 4), plan.players);
  assert.equal(targets[1], played[1], 'an out player gets no more blocks');
  const others = available.map((p) => targets[p]);
  assert.ok(Math.max(...others) - Math.min(...others) <= 1);
  assert.equal(Object.values(targets).reduce((a, b) => a + b, 0), 60);
});

// #280: blocks earned through Extra minuten are not counted when the totals are levelled, and the reward's place is
// taken back from the player without a reward who got the last place, so the reward stays on top.
test('evenTargets keeps the Extra minuten blocks on top of the levelled share', () => {
  // 7 players, 5 blocks, 2 played: players 1-4 have 2 blocks, 5 and 6 one, 7 none; 15 places left, at most 3 each.
  const grid = [[1, 2, 3, 4, 5], [1, 2, 3, 4, 6], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5], [1, 2, 3, 4, 5]];
  const input = { grid, players: range(7), available: range(7), fromBlock: 2 };
  assert.deepEqual(evenTargets(input), { 1: 4, 2: 4, 3: 4, 4: 4, 5: 3, 6: 3, 7: 3 });
  // Player 4's second block was Extra minuten: levelled as one block (share 4), plus the reward; player 3 got the
  // last place without a reward, so that place goes back.
  assert.deepEqual(evenTargets({ ...input, bonus: { 4: 1 } }), { 1: 4, 2: 4, 3: 3, 4: 5, 5: 3, 6: 3, 7: 3 });
  assert.deepEqual(evenTargets({ ...input, bonus: { 1: 1 } }), { 1: 5, 2: 4, 3: 4, 4: 3, 5: 3, 6: 3, 7: 3 });
  // An empty or zero bonus changes nothing; the places still add up.
  assert.deepEqual(evenTargets({ ...input, bonus: {} }), evenTargets(input));
  assert.deepEqual(evenTargets({ ...input, bonus: { 2: 0 } }), evenTargets(input));
  const total = (t) => Object.values(t).reduce((a, b) => a + b, 0);
  assert.equal(total(evenTargets({ ...input, bonus: { 1: 1, 4: 1 } })), 25);
  // A rewarded player who is out gets nothing more, and their reward takes no place from the others.
  const out = { ...input, available: [2, 3, 4, 5, 6, 7] };
  assert.deepEqual(evenTargets({ ...out, bonus: { 1: 1 } }), evenTargets(out));
  // No room for the reward's place (every available player plays every block left): the targets are those blocks.
  const five = { grid, players: range(6), available: range(5), fromBlock: 2 };
  assert.deepEqual(evenTargets({ ...five, bonus: { 1: 1 } }), { 1: 5, 2: 5, 3: 5, 4: 5, 5: 4, 6: 1 });
});

test('replanRemaining keeps the fixed blocks, meets the targets and the cap of 3', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 2 });
  const available = range(12).filter((p) => p !== 3);
  const targets = evenTargets({ grid: plan.grid, players: plan.players, available, fromBlock: 5 });
  const grid = replanRemaining({ grid: plan.grid, players: plan.players, available, fromBlock: 5, targets, blockSeconds: 200 });
  assert.deepEqual(grid.slice(0, 5), plan.grid.slice(0, 5));
  assert.deepEqual(blockCounts(grid, plan.players), targets);
  assert.ok(grid.slice(5).every((court) => !court.includes(3)));
  assert.ok(maxSubsFrom(grid, 4) <= 3);
  assert.throws(() => replanRemaining({ grid: plan.grid, players: plan.players, available: [1, 2, 3, 4], fromBlock: 5, targets, blockSeconds: 200 }), PlanError);
});

test('repairRemaining holds the cap and drops players who are not available, whatever the plan', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 4 });
  const available = range(12).filter((p) => p !== 2 && p !== 7);
  const grid = repairRemaining({ grid: plan.grid, players: plan.players, available, fromBlock: 3 });
  assert.deepEqual(grid.slice(0, 3), plan.grid.slice(0, 3));
  assert.ok(grid.slice(3).every((court) => court.length === 5 && !court.includes(2) && !court.includes(7)));
  assert.ok(maxSubsFrom(grid, 2) <= 3);
  assert.throws(() => repairRemaining({ grid: plan.grid, players: plan.players, available: [1, 2, 3, 4], fromBlock: 3 }), PlanError);
});

test('makePlan moves: each [to, from] pair moves one block; a bad list is refused with PlanError', () => {
  const plan = makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', seed: 1, moves: [[12, 6]] });
  const minutes = planStats(plan).minutes;
  assert.equal(minutes[12], 1200);
  assert.equal(minutes[6], 800);
  const bad = [null, 3, 'x', {}, { 12: 1, 6: -1 }, [[12]], [[12, 6, 7]], [12, 6], [[12, 12]], [[12, 6], [12, 7]], [[12, 6], [11, 6]],
    [['12', 6]], [[1.5, 6]], [[13, 6]], [[12, 0]]];
  for (const moves of bad) {
    assert.throws(() => makePlan({ players: range(12), start: [1, 2, 3, 4, 5], schedule: 'equal', moves }), PlanError, JSON.stringify(moves));
  }
});

// #41: when the plain plan only fits with the sit limit relaxed, catch-up moves are tried up to that level only; a
// move list that does not fit there gives no error. #281: the plain plan's longest sit is 20:00 here; the move [1, 2]
// fits only with 35:00 sits, so it is left out ([3, 5] fits within 20:00 since #281, so it no longer shows this).
const sixteenFive = { players: range(16), start: [1, 2, 14, 11, 4], schedule: 'five', seed: 3 };
test('makePlan moves: when the plain plan relaxes the sit limit and no move fits, it is the plain plan', () => {
  const plain = makePlan(sixteenFive);
  assert.equal(plain.sitLimitRelaxed, true);
  assert.equal(planStats(plain).longestBenchSeconds, 1200);
  assert.deepEqual(makePlan({ ...sixteenFive, moves: [[1, 2]] }), plain);
});

// The contract from #40's review: the plan takes as many moves from the front as still fit. Its case (the catch-up
// for scripts/fixtures/history-sit-relaxed.json, which took three of four moves) has needed 30:00 sits since #281, and
// none of its moves fits within them; here [3, 5] fits within the plain plan's 20:00 sits and [1, 2] does not.
test('makePlan moves: when the plain plan relaxes the sit limit, it takes the moves from the front that still fit', () => {
  const plain = makePlan(sixteenFive);
  const first = makePlan({ ...sixteenFive, moves: [[3, 5]] });
  assert.notDeepEqual(first, plain, 'the first move fits');
  assert.equal(planStats(first).longestBenchSeconds, 1200, 'within the plain plan\'s sit limit');
  assert.deepEqual(makePlan({ ...sixteenFive, moves: [[3, 5], [1, 2]] }), first);
});
