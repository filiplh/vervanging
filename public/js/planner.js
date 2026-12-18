// Planner: who plays which block. Pure functions, no DOM or storage, shared by the screens and scripts/sim.mjs.
// Decisions: docs/PLAN.md #6 (schedules), #7 (grid, swaps), #20 (starting five), #21 and #22 (sub rule), ADR-001.

export const SCHEDULES = Object.freeze({
  equal: Object.freeze({ blocks: 12, blockSeconds: 200, blocksPerQuarter: 3 }),
  five: Object.freeze({ blocks: 8, blockSeconds: 300, blocksPerQuarter: 2 }),
});

export const ON_COURT = 5;
export const MAX_SUBS = 3;
export const MAX_SIT_SECONDS = 900;
export const MAX_STINT_SECONDS = 600;
const NODE_BUDGET = 50000;
const TWO_SUB_BUDGET = 3000;
const CANDIDATES_PER_K = 24;
const COMPLETE_BUDGET = 50000;

export class PlanError extends Error {}

// Small seeded generator (mulberry32), so the same seed gives the same plan.
export function seededRandom(seed) {
  let a = (Number(seed) >>> 0) || 1;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function shuffled(list, random) {
  const out = list.slice();
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

function scheduleOf(name) {
  // Own properties only: "constructor", "toString" and "__proto__" are on every object but are no schedule.
  if (!Object.hasOwn(SCHEDULES, name)) throw new PlanError(`unknown schedule "${name}": use equal or five`);
  return SCHEDULES[name];
}

function checkPlayers(players, start) {
  if (!Array.isArray(players) || players.length < ON_COURT) {
    throw new PlanError(`at least ${ON_COURT} players must be present`);
  }
  if (new Set(players).size !== players.length) throw new PlanError('players must be distinct');
  if (!Array.isArray(start) || start.length !== ON_COURT || new Set(start).size !== ON_COURT) {
    throw new PlanError(`the starting five must have ${ON_COURT} different players`);
  }
  for (const p of start) {
    if (!players.includes(p)) throw new PlanError(`starting five player ${p} is not present`);
  }
}

// Blocks per player: as equal as possible. The places that cannot be split equally go first to the players in
// `extraPriority` (in its order; history uses it, decision #10), then to players in seeded random order.
export function blockTargets(players, totalPlaces, random, extraPriority = []) {
  const base = Math.floor(totalPlaces / players.length);
  const extras = totalPlaces - base * players.length;
  const order = [
    ...extraPriority.filter((p) => players.includes(p)),
    ...shuffled(players.filter((p) => !extraPriority.includes(p)), random),
  ];
  const lucky = new Set(order.slice(0, extras));
  return Object.fromEntries(players.map((p) => [p, base + (lucky.has(p) ? 1 : 0)]));
}

function combinations(list, k) {
  if (k === 0) return [[]];
  if (list.length < k) return [];
  const [head, ...rest] = list;
  return [...combinations(rest, k - 1).map((c) => [head, ...c]), ...combinations(rest, k)];
}

// Fills blocks prefix.length .. blocks-1 so every player reaches its target, with at most MAX_SUBS changes per sub
// moment (trying 2 first, then 1, then 3, then 0), no sit longer than maxSit blocks and no stint longer than maxStint
// blocks. `available` limits who may play the remaining blocks. Returns the full grid or null. It tries only the
// CANDIDATES_PER_K best line-ups per sub count within `budget` nodes, so null means "not found", not "none exists";
// completeFill can tell the two apart.
export function fillGrid({ prefix, players, available = players, targets, blocks, maxSit, maxStint, maxSubs = MAX_SUBS, budget = NODE_BUDGET, random }) {
  return search({
    prefix, players, available, targets, blocks, maxSit, maxStint, maxSubs, budget, random, complete: false,
  }).grid;
}

// The complete search for the same limits (#169): it tries every line-up the limits allow, never searches the same
// state twice (a state is what each player still needs, their sit and stint so far and whether they may play; players
// with the same state are interchangeable) and skips a state where some player can no longer reach their target
// within the sit and stint limits. Both only leave out branches that hold no plan, so it finds the first plan in its
// order. It draws nothing from a random generator: ties keep the order of the line-ups. The result says which of
// three outcomes it reached:
// - 'found': `grid` is the plan;
// - 'impossible': the whole search ended within `budget` nodes without a plan, a proof that none exists;
// - 'exhausted': the budget ran out first, so nothing is known.
export function completeFill({ prefix, players, available = players, targets, blocks, maxSit, maxStint, maxSubs = MAX_SUBS, budget = COMPLETE_BUDGET }) {
  const { grid, nodes, exhausted } = search({
    prefix, players, available, targets, blocks, maxSit, maxStint, maxSubs, budget, random: null, complete: true,
  });
  return { outcome: grid ? 'found' : exhausted ? 'exhausted' : 'impossible', grid, nodes };
}

function search({ prefix, players, available, targets, blocks, maxSit, maxStint, maxSubs, budget, random, complete }) {
  const played = Object.fromEntries(players.map((p) => [p, 0]));
  const sit = Object.fromEntries(players.map((p) => [p, 0]));
  const stint = Object.fromEntries(players.map((p) => [p, 0]));
  for (const court of prefix) {
    for (const p of players) {
      if (court.includes(p)) {
        played[p] += 1; stint[p] += 1; sit[p] = 0;
      } else {
        sit[p] += 1; stint[p] = 0;
      }
    }
  }
  const avail = new Set(available);
  const noise = Object.fromEntries(players.map((p) => [p, complete ? 0 : random() * 1e-3]));
  const grid = prefix.map((c) => c.slice());
  let nodes = 0;
  const failed = new Set(); // complete search: the states (stateKey) from which no plan can be completed
  // Blocks fill one by one, so a player's state is enough without the grid itself; the order of players does not count.
  const playerCode = (p) => ((((targets[p] - played[p] + 64) * 128 + sit[p]) * 128 + stint[p]) * 2
    + (avail.has(p) ? 1 : 0)) * 2 + (targets[p] > 0 ? 1 : 0);
  const stateKey = () => grid.length + ':' + players.map(playerCode).sort((a, b) => a - b).join(',');
  // Complete search (#187): when the bench holds at least maxSubs * maxSit players who may play, a sit that starts in
  // a change of this search with at least maxSit blocks still to come lasts exactly maxSit blocks. Proof: every
  // player on the bench then must come on within maxSit changes (sitting out the rest would be a sit over maxSit);
  // the others on the bench, at least maxSubs * maxSit - maxSubs of them, have sat 2 blocks or more, so they must all
  // come on within maxSit - 1 changes, which take at most maxSubs * (maxSit - 1) players: no place is left for a
  // player who has just gone off before change maxSit, and they may not wait longer.
  const rigid = available.length - ON_COURT >= maxSubs * maxSit;
  // Complete search: the ways one player can still play exactly `need` of the `left` blocks to come, from a sit or
  // stint of that many blocks, without a sit over maxSit or a stint over maxStint. `forced`: the sit they are in must
  // last exactly maxSit blocks (see `rigid`). The result is a bit mask of the lengths their last sit can have at the
  // end of the match (bit 0: they play the last block); 0 when they cannot. Remembered per state.
  const reachable = new Map();
  const endings = (need, left, s, t, forced) => {
    if (need < 0 || need > left) return 0;
    if (left === 0) return need === 0 ? 2 ** s : 0;
    const key = (((need * 64 + left) * 64 + s) * 64 + t) * 2 + (forced ? 1 : 0);
    let mask = reachable.get(key);
    if (mask === undefined) {
      mask = 0;
      // Playing next ends the sit they are in, in the block just placed (blocks - 1 - left).
      const sitMustBeFull = forced || (rigid && s > 0 && blocks - 1 - left >= prefix.length + maxSit - 1);
      if (t < maxStint && !(sitMustBeFull && s < maxSit)) mask |= endings(need - 1, left - 1, 0, t + 1, false);
      if (s < maxSit) mask |= endings(need, left - 1, s + 1, 0, s === 0 ? rigid && left - 1 >= maxSit : forced);
      reachable.set(key, mask);
    }
    return mask;
  };
  // Whether a player's sit so far must last exactly maxSit blocks: it started in this search, with at least maxSit
  // blocks to come after the block it started in.
  const forcedSit = (p, left) => rigid && sit[p] > 0 && sit[p] <= grid.length - prefix.length
    && left + sit[p] - 1 >= maxSit;

  // Complete search (#187): can the `left` changes to come, each bringing on at most maxSubs players, bring on
  // everyone who must come on? A lower bound on the players brought on in changes 1..j, which must stay within
  // maxSubs * j for every j:
  // - every player on the bench who may play and still needs blocks comes on by their deadline: before their sit
  //   passes maxSit, and early enough to play what they need;
  // - every available player who goes off in change c <= j - maxSit must come on again by change c + maxSit <= j,
  //   since sitting out the rest of the match from there would be a sit over maxSit; each such return is another
  //   entry. At least as many players go off in changes 1..i as come on, minus the players who may not play and are
  //   still on court (they leave in change 1 and never come back);
  // - at least as many players go off in changes 1..i as must: a player who may not play or needs no more blocks
  //   in change 1, a player whose stint would pass maxStint, a player who has played all their blocks.
  // It only leaves out states with no plan, so the complete search still finds the first plan in its order.
  const enoughChanges = (left) => {
    const mustIn = new Array(left + 2).fill(0);
    const mustOut = new Array(left + 2).fill(0);
    const current = grid[grid.length - 1];
    let gone = 0;
    for (const p of players) {
      const need = targets[p] - played[p];
      if (current.includes(p)) {
        if (!avail.has(p)) { gone += 1; mustOut[1] += 1; continue; }
        const by = Math.min(need + 1, maxStint - stint[p] + 1);
        if (by <= left) mustOut[by] += 1;
      } else if (avail.has(p) && need > 0) {
        mustIn[Math.min(maxSit - sit[p] + 1, left - need + 1)] += 1;
      }
    }
    const least = [0];
    let ins = 0;
    let outs = 0;
    for (let j = 1; j <= left; j++) {
      ins += mustIn[j];
      outs += mustOut[j];
      const back = j > maxSit ? Math.max(0, least[j - maxSit] - gone) : 0;
      least.push(Math.max(outs, ins + back));
      if (least[j] > maxSubs * j) return false;
    }
    return true;
  };

  // Complete search (#187): a player whose last sit is t blocks long goes off for the last time in the change before
  // block `blocks - t`, and one with a last sit of 0 is among the ON_COURT players of the last block. A change takes
  // off at most maxSubs players, so for every run of last-sit lengths a..b, the players who can only end with one of
  // them must fit: maxSubs per length, plus ON_COURT when the run holds 0. `masks` holds the endings of the players
  // who play again or are on court now; the others went off for the last time before this block.
  const enoughEndings = (masks, left) => {
    const top = Math.min(left, maxSit);
    for (let a = 0; a <= top; a++) {
      for (let b = a; b <= top; b++) {
        const run = (2 ** (b + 1)) - (2 ** a);
        let count = 0;
        for (const mask of masks) if ((mask & ~run) === 0) count += 1;
        if (count > maxSubs * (b - Math.max(a, 1) + 1) + (a === 0 ? ON_COURT : 0)) return false;
      }
    }
    return true;
  };

  const feasible = (left) => {
    // left = blocks still to fill after the one just placed
    const last = complete ? [] : null; // the endings of the players who go off for the last time in a change to come
    for (const p of players) {
      const need = targets[p] - played[p];
      if (need < 0 || need > left) return false;
      if (need > 0 && !avail.has(p)) return false;
      if (sit[p] > maxSit && avail.has(p) && targets[p] > 0) return false;
      if (stint[p] > maxStint) return false;
      // a player who is done sits out the rest of the match: that tail counts as a sit too
      if (need === 0 && avail.has(p) && sit[p] + left > maxSit) return false;
      if (complete && avail.has(p) && targets[p] > 0) {
        const mask = endings(need, left, sit[p], stint[p], forcedSit(p, left));
        if (mask === 0) return false;
        if (need > 0 || sit[p] === 0) last.push(mask);
      }
    }
    return !complete || (enoughChanges(left) && enoughEndings(last, left));
  };

  const step = () => {
    if (grid.length === blocks) return true;
    const key = complete ? stateKey() : null;
    if (complete && failed.has(key)) return false;
    if (++nodes > budget) return false;
    const left = blocks - grid.length; // including the block being chosen
    const current = grid[grid.length - 1];
    const urgency = (p) => (targets[p] - played[p]) / left + sit[p] * 0.05 - stint[p] * 0.05 + noise[p];
    const need = (p) => targets[p] - played[p];
    // Forced moves: who must leave, who must stay, who must come on for the limits and targets to hold.
    const mustOut = current.filter((p) => !avail.has(p) || need(p) === 0 || stint[p] >= maxStint);
    const mustStay = current.filter((p) => !mustOut.includes(p) && need(p) === left);
    const freeOut = current
      .filter((p) => !mustOut.includes(p) && !mustStay.includes(p))
      .sort((a, b) => urgency(a) - urgency(b));
    const bench = players.filter((p) => !current.includes(p) && avail.has(p) && need(p) > 0);
    const mustIn = bench.filter((p) => need(p) === left || sit[p] >= maxSit);
    const freeIn = bench.filter((p) => !mustIn.includes(p)).sort((a, b) => urgency(b) - urgency(a));
    if (mustOut.length > maxSubs || mustIn.length > maxSubs) return false;
    const candidates = [];
    // Complete search (#187): a line-up that swaps players for others with the same state, in the same places, leads
    // to the same state and the same score as the first such line-up, which comes before it; so it can only fail as
    // that one did, and is left out. This changes neither the plan found nor the node count, only the time.
    const code = complete ? Object.fromEntries(players.map((p) => [p, playerCode(p)])) : null;
    const seen = complete ? new Set() : null;
    for (const k of [2, 1, 3, 0]) {
      if (k > maxSubs || k < mustOut.length || k < mustIn.length) continue;
      const perK = [];
      for (const outsExtra of combinations(freeOut, k - mustOut.length)) {
        const outs = mustOut.concat(outsExtra);
        for (const insExtra of combinations(freeIn, k - mustIn.length)) {
          if (complete) {
            const sig = k + ':' + outsExtra.map((p) => code[p]).join(',') + '/' + insExtra.map((p) => code[p]).join(',');
            if (seen.has(sig)) continue;
            seen.add(sig);
          }
          const ins = mustIn.concat(insExtra);
          const next = current.filter((p) => !outs.includes(p)).concat(ins);
          const score = ins.reduce((s, p) => s + urgency(p), 0) - outs.reduce((s, p) => s + urgency(p), 0);
          perK.push({ next, score });
        }
      }
      perK.sort((a, b) => b.score - a.score);
      candidates.push(...(complete ? perK : perK.slice(0, CANDIDATES_PER_K)));
    }
    for (const { next } of candidates) {
      const saved = players.map((p) => [played[p], sit[p], stint[p]]);
      for (const p of players) {
        if (next.includes(p)) {
          played[p] += 1; stint[p] += 1; sit[p] = 0;
        } else {
          sit[p] += 1; stint[p] = 0;
        }
      }
      grid.push(next.slice().sort((a, b) => a - b));
      if (feasible(left - 1) && step()) return true;
      grid.pop();
      players.forEach((p, i) => { [played[p], sit[p], stint[p]] = saved[i]; });
      if (nodes > budget) return false;
    }
    if (complete) failed.add(key);
    return false;
  };

  const found = step();
  return { grid: found ? grid : null, nodes, exhausted: !found && nodes > budget };
}

// Tries a cap of 2 subs with the strict limits, then the cap of 2 without the stint limit, then a cap of 3 with the
// strict limits, then drops the stint limit, then relaxes the sit limit (never the cap of 3; plan assumption A3).
// Before it drops a limit, or goes from the cap of 2 to the cap of 3 (#187), it runs the complete search
// (completeFill, #169): with that limit, or at the cap of 2 within the sit limit. The quick search alone gave up 15:00
// sits for 13 players in the 5-minute schedule, and took a 3rd sub for 11 players in the equal schedule, where plans
// without it exist. It moves on when that search is 'impossible' (a proof) or 'exhausted' (its budget of
// `completeBudget` nodes ran out). The sit limit is relaxed one block at a time, each with the complete search (#281):
// 20:00, then 25:00 and so on in the 5-minute schedule, up to no limit, so a relaxed plan's longest sit is the
// shortest one any plan within the cap of 3 has, unless a search ran out of budget; a single step to no limit with the quick search gave 30:00 sits to 14 and 15 players in
// the 5-minute schedule, where plans with 20:00 exist. The quick search without a sit limit stays as the last level.
// Exhausted moves on without a proof, so that a plan and a live change never fail for want of time; ⚠ no case we
// tried up to 16 players exhausts the default budget (see #169's and #187's PRs), but that is a measurement, not a
// proof for every input. The complete levels draw nothing from `random`, so every quick level draws what it drew
// before them. `level` in the result says how far it went (an index into the levels: 0 to 6 + blocks - sit limit in
// blocks). With `maxLevel`, it goes no further than that level, leaves out the levels before it that are looser in
// any limit (the cap of 2 without the stint limit is looser than the cap of 3 with it, and a longer sit limit is
// looser than a shorter one), and gives null when no plan is found up to it, the last level included (#41); without
// `maxLevel`, it throws PlanError when no level finds a plan.
export function searchGrid({ prefix, players, available, targets, blocks, blockSeconds, random, maxLevel = null, completeBudget = COMPLETE_BUDGET }) {
  const sitBlocks = Math.floor(MAX_SIT_SECONDS / blockSeconds);
  const stintBlocks = Math.max(1, Math.floor(MAX_STINT_SECONDS / blockSeconds));
  const stint = Math.max(stintBlocks, 3);
  // A cap of 2 first: 3 subs only where 2 cannot keep the 15:00 sit limit (decision #21, #187). The cap of 2 tries
  // the stint limit first (the quick search), then the complete search without it, so a 3rd sub is never taken to
  // keep a stint short, and the cap of 3 comes only after that search found no plan within the sit limit. A quick
  // search without the stint limit would add nothing there: the complete search finds a plan whenever one exists.
  const levels = [
    { maxSubs: 2, maxSit: sitBlocks, maxStint: stint, budget: TWO_SUB_BUDGET, sitLimitRelaxed: false },
    { maxSubs: 2, maxSit: sitBlocks, maxStint: blocks, budget: completeBudget, sitLimitRelaxed: false, complete: true },
    { maxSubs: 3, maxSit: sitBlocks, maxStint: stint, budget: NODE_BUDGET, sitLimitRelaxed: false },
    { maxSubs: 3, maxSit: sitBlocks, maxStint: stint, budget: completeBudget, sitLimitRelaxed: false, complete: true },
    { maxSubs: 3, maxSit: sitBlocks, maxStint: blocks, budget: NODE_BUDGET, sitLimitRelaxed: false },
    { maxSubs: 3, maxSit: sitBlocks, maxStint: blocks, budget: completeBudget, sitLimitRelaxed: false, complete: true },
    // The sit limit is relaxed one block at a time (#281), each with the complete search, so the first plan found
    // has the shortest longest sit there is (unless a search ran out of budget). Up to no limit at all: a player
    // with no blocks to play sits the whole match.
    ...Array.from({ length: blocks - sitBlocks }, (_, i) => (
      { maxSubs: 3, maxSit: sitBlocks + 1 + i, maxStint: blocks, budget: completeBudget, sitLimitRelaxed: true, complete: true }
    )),
    // The last resort when every complete search above ran out of budget: the quick search without a sit limit.
    { maxSubs: 3, maxSit: blocks, maxStint: blocks, budget: NODE_BUDGET, sitLimitRelaxed: true },
  ];
  const keep = maxLevel === null ? null : levels[maxLevel];
  const atLeastAsLoose = (a, b) => a.maxSubs >= b.maxSubs && a.maxSit >= b.maxSit && a.maxStint >= b.maxStint;
  const proven = []; // the complete levels that proved no plan exists
  for (const [index, level] of levels.entries()) {
    if (keep && index > maxLevel) return null;
    // With maxLevel, a level that is looser than that level in any limit is left out.
    if (keep && (level.maxSubs > keep.maxSubs || level.maxSit > keep.maxSit || level.maxStint > keep.maxStint)) continue;
    // A quick level can find no plan where a complete one at limits as loose proved none exists (#281: the last level
    // after the complete search without a sit limit, which took most of a live change's time for 14 and 15 players).
    if (!level.complete && proven.some((done) => atLeastAsLoose(done, level))) continue;
    const { complete, sitLimitRelaxed, ...limits } = level;
    let grid;
    if (complete) {
      const result = completeFill({ prefix, players, available, targets, blocks, ...limits });
      if (result.outcome === 'impossible') proven.push(level);
      grid = result.grid;
    } else {
      grid = fillGrid({ prefix, players, available, targets, blocks, ...limits, random });
    }
    if (grid) return { grid, sitLimitRelaxed, level: index };
  }
  if (maxLevel !== null) return null;
  throw new PlanError('no plan found within the substitution limit of 3');
}

// `moves` (optional, from the history's catch-up, decision #28): [to, from] pairs of present players, most important
// first; each moves one block from `from` to `to`, and a player is in at most one pair. The plan takes as many moves
// from the front as still plan within the limits the plain plan (without moves) keeps: the cap of 2 or 3 subs, the
// stint limit and the 15:00 sit limit (#21, #187), so catch-up never relaxes a limit the plain plan keeps; when none
// fit, it is the plain plan.
export function makePlan({ players, start, schedule = 'equal', seed = 1, extraPriority = [], moves = [] }) {
  const { blocks, blockSeconds, blocksPerQuarter } = scheduleOf(schedule);
  checkPlayers(players, start);
  checkMoves(moves, players);
  const first = start.slice().sort((a, b) => a - b);
  const attempt = (count, maxLevel = null) => {
    const random = seededRandom(seed);
    const targets = blockTargets(players, ON_COURT * blocks, random, extraPriority);
    for (const [to, from] of moves.slice(0, count)) {
      if (targets[from] < 1 || targets[to] >= blocks) return null;
      targets[to] += 1;
      targets[from] -= 1;
    }
    return searchGrid({ prefix: [first], players, targets, blocks, blockSeconds, random, maxLevel });
  };
  const plain = attempt(0);
  let found = null;
  for (let count = moves.length; count > 0 && !found; count--) found = attempt(count, plain.level);
  const { grid, sitLimitRelaxed } = found ?? plain;
  return { schedule, blocks, blockSeconds, blocksPerQuarter, players: players.slice(), start: first, grid, sitLimitRelaxed };
}

function checkMoves(moves, players) {
  if (!Array.isArray(moves)) throw new PlanError('catch-up moves must be a list of [to, from] player pairs');
  const seen = new Set();
  for (const pair of moves) {
    if (!Array.isArray(pair) || pair.length !== 2) throw new PlanError('each catch-up move is a [to, from] player pair');
    for (const p of pair) {
      if (!players.includes(p)) throw new PlanError(`catch-up move: player ${p} is not in the plan`);
      if (seen.has(p)) throw new PlanError(`catch-up move: player ${p} is in more than one move`);
      seen.add(p);
    }
  }
}

// Exchanges two players' rows. Both must be in the starting five, or both not, so the starting five stays as picked.
export function swapPlayers(plan, a, b) {
  for (const p of [a, b]) {
    if (!plan.players.includes(p)) throw new PlanError(`player ${p} is not in the plan`);
  }
  if (a === b) throw new PlanError('pick two different players to swap');
  if (plan.start.includes(a) !== plan.start.includes(b)) {
    throw new PlanError('swap two starters or two bench players, so the starting five stays as picked');
  }
  const swap = (p) => (p === a ? b : p === b ? a : p);
  const grid = plan.grid.map((court) => court.map(swap).sort((x, y) => x - y));
  return { ...plan, grid };
}

export function planStats(plan) {
  const { grid, players, blockSeconds } = plan;
  const minutes = {};
  let longestSit = 0;
  let longestStint = 0;
  for (const p of players) {
    let count = 0; let sit = 0; let stint = 0;
    for (const court of grid) {
      if (court.includes(p)) {
        count += 1; stint += 1; sit = 0;
      } else {
        sit += 1; stint = 0;
      }
      longestSit = Math.max(longestSit, sit);
      longestStint = Math.max(longestStint, stint);
    }
    minutes[p] = count * blockSeconds;
  }
  const subsPerChange = grid.slice(1).map((court, i) => court.filter((p) => !grid[i].includes(p)).length);
  return {
    minutes,
    subsPerChange,
    longestBenchSeconds: longestSit * blockSeconds,
    longestStintSeconds: longestStint * blockSeconds,
  };
}

// Live changes (decisions #8 and #11): replan the blocks after `fromBlock` (1-based count of blocks already fixed)
// so every available player reaches `targets`, under the same sub rule. Earlier blocks are never changed. Players who
// are not available get no more blocks. Returns the full grid; throws PlanError when no plan fits.
export function replanRemaining({ grid, players, available = players, fromBlock, targets, blockSeconds, seed = 1 }) {
  if (!Number.isInteger(fromBlock) || fromBlock < 1 || fromBlock > grid.length) {
    throw new PlanError('fromBlock must be between 1 and the number of blocks');
  }
  if (fromBlock === grid.length) return grid.map((court) => court.slice());
  if (available.length < ON_COURT) throw new PlanError(`at least ${ON_COURT} players must be available`);
  const prefix = grid.slice(0, fromBlock).map((court) => court.slice());
  const { grid: filled } = searchGrid({
    prefix, players, available, targets, blocks: grid.length, blockSeconds, random: seededRandom(seed),
  });
  return filled;
}

// Blocks per player for the rest of the match when who may play changes (uit, terug): the places left after
// `fromBlock` go one by one to the available player with the fewest blocks so far (ties: lowest number), so the match
// totals end as equal as the remaining blocks allow (decision #11). `bonus` holds the blocks each player got through
// Extra minuten (decision #25), which stay on top: the totals are levelled as if those blocks had gone to the team
// (not counted for the player, one more place to share per block), and then each such place is taken back from the
// player without a reward who got the last place, so the reward never costs the rewarded player their own share.
// The exception: nobody gets more blocks than are left, so a rewarded player who already plays every block left can
// end level with the others; the difference shows in the minutes and the history keeps the reward (owner decision on
// #280, 18 Dec 2026).
export function evenTargets({ grid, players, available, fromBlock, bonus = {} }) {
  const left = grid.length - fromBlock;
  const counts = Object.fromEntries(players.map((p) => [p, 0]));
  for (const court of grid.slice(0, fromBlock)) for (const p of court) counts[p] += 1;
  const reward = (p) => bonus[p] ?? 0;
  for (const p of players) counts[p] -= reward(p);
  const extra = Object.fromEntries(players.map((p) => [p, 0]));
  const pool = players.filter((p) => available.includes(p)).sort((a, b) => a - b);
  const places = ON_COURT * left;
  const shared = pool.reduce((sum, p) => sum + reward(p), 0);
  const given = []; // who got each place, in order
  for (let place = 0; place < places + shared; place++) {
    let best = null;
    for (const p of pool) {
      if (extra[p] >= left) continue;
      if (best === null || counts[p] + extra[p] < counts[best] + extra[best]) best = p;
    }
    if (best === null) {
      if (place < places) throw new PlanError(`at least ${ON_COURT} players must be available`);
      break; // no room for the reward's places: every available player plays every block left
    }
    extra[best] += 1;
    given.push(best);
  }
  // Take the reward's places back: the last ones given to a player without a reward (only when every place went to
  // rewarded players, the last ones given at all).
  let back = given.length - places;
  for (const anyone of [false, true]) {
    for (let i = given.length - 1; i >= 0 && back > 0; i--) {
      const p = given[i];
      if (p === null || (!anyone && reward(p) > 0)) continue;
      extra[p] -= 1;
      given[i] = null;
      back -= 1;
    }
  }
  return Object.fromEntries(players.map((p) => [p, counts[p] + reward(p) + extra[p]]));
}

export function blockCounts(grid, players) {
  const counts = Object.fromEntries(players.map((p) => [p, 0]));
  for (const court of grid) for (const p of court) counts[p] += 1;
  return counts;
}

export function maxSubsFrom(grid, fromChange = 0) {
  let max = 0;
  for (let i = Math.max(1, fromChange + 1); i < grid.length; i++) {
    max = Math.max(max, grid[i].filter((p) => !grid[i - 1].includes(p)).length);
  }
  return max;
}

// Last resort when no plan meets the targets under the sub rule (late in a match, after several live changes): keep
// the planned line-ups as far as possible, but put in an available player for anyone who is not available (fewest
// blocks first) and hold every change to at most MAX_SUBS subs by keeping available players on instead (fewest blocks
// so far come on first). The one exception: players who are not available must leave, so a change may need as many
// subs as the unavailable players it takes off, when that is more than MAX_SUBS (four players uit at once). Totals may
// then differ by more than a block; the minutes on screen show it. Never fails while ON_COURT players are available.
export function repairRemaining({ grid, players, available = players, fromBlock }) {
  if (available.length < ON_COURT) throw new PlanError(`at least ${ON_COURT} players must be available`);
  const out = grid.map((court) => court.slice());
  const counts = blockCounts(out.slice(0, fromBlock), players);
  const fewest = (a, b) => counts[a] - counts[b] || a - b;
  for (let k = fromBlock; k < out.length; k++) {
    const prev = out[k - 1];
    const row = out[k].filter((p) => available.includes(p));
    for (const p of [...prev.filter((q) => available.includes(q)), ...available.slice().sort(fewest)]) {
      if (row.length >= ON_COURT) break;
      if (!row.includes(p)) row.push(p);
    }
    let incoming = row.filter((p) => !prev.includes(p)).sort(fewest);
    const stayers = prev.filter((p) => available.includes(p) && !row.includes(p)).sort(fewest);
    while (incoming.length > MAX_SUBS && stayers.length > 0) {
      const drop = incoming.pop(); // the incoming player with the most blocks waits
      row.splice(row.indexOf(drop), 1, stayers.shift());
      incoming = row.filter((p) => !prev.includes(p)).sort(fewest);
    }
    out[k] = row.sort((a, b) => a - b);
    for (const p of out[k]) counts[p] += 1;
  }
  return out;
}
