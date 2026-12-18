// Match engine: which block is being played, and the live actions on it. Pure functions, no DOM or storage: a state
// goes in, a new state comes out, and every state is plain JSON, so the live screen saves it after every tap and
// scripts/sim.mjs drives the same code. Decisions: docs/PLAN.md #4 (blocks, minutes = blocks × length), #8 and #9
// (in the zone), #11 (uit and terug), #12 (live screen), #17 (undo, one step), #18 (saved after every tap).
//
// The state carries the plan as set up (`base`) and its own live plan (`grid`), which in the zone, uit and terug change from the next block on, and
// the players who are out. `previous` is the whole state before the last action (block, ended, grid, out), so undo
// puts back exactly one step, whatever the action was.

import {
  replanRemaining, repairRemaining, evenTargets, blockCounts, maxSubsFrom, MAX_SUBS, ON_COURT, PlanError,
  seededRandom,
} from './planner.js';

export const MATCH_VERSION = 2;

export class MatchError extends Error {}

const sorted = (list) => list.slice().sort((a, b) => a - b);
const copyGrid = (grid) => grid.map((court) => court.slice());
const copyPairs = (pairs) => pairs.map(([a, b]) => [a, b]);
const snapshot = (state) => ({
  block: state.block, ended: state.ended, grid: copyGrid(state.grid), out: state.out.slice(),
  replaced: copyPairs(state.replaced), extra: (state.extra ?? []).slice(),
});

// The current block as it is on court: a player marked uit there has left at once and a replacement came on
// (decision on #9, 22 Nov 2026). `replaced` holds [starter, replacement] pairs for the current block only; the grid
// keeps the starter, because the block's minutes count for the player who started it.
function actualRow(row, replaced) {
  return sorted(row.map((p) => { const pair = replaced.find(([a]) => a === p); return pair ? pair[1] : p; }));
}

// The grid with the current block as it is on court: the one to count subs on and to plan from.
function actualGrid(grid, block, replaced) {
  const actual = copyGrid(grid);
  actual[block - 1] = actualRow(grid[block - 1], replaced);
  return actual;
}

// A new match from a plan (planner.js › makePlan, after swaps): block 1 is being played, nothing to undo.
// `setupSavedAt` ties the state to the saved match setup, so a state from an older setup is never restored.
export function startMatch(plan, setupSavedAt = null) {
  const { schedule, blocks, blockSeconds, blocksPerQuarter, players, grid } = plan;
  return {
    version: MATCH_VERSION,
    setupSavedAt,
    schedule,
    blocks,
    blockSeconds,
    blocksPerQuarter,
    players: players.slice(),
    base: copyGrid(grid), // the plan as set up; ties a saved state to its plan
    grid: copyGrid(grid),
    out: [],
    replaced: [],
    extra: [], // one entry per block a player got through Extra minuten (decision #25)
    block: 1,
    ended: false,
    previous: null,
  };
}

const available = (state) => state.players.filter((p) => !state.out.includes(p));

// The sub rule for a live plan (decision #21): at most MAX_SUBS subs per change, except that a player marked uit who
// is on court must leave at the next change whatever the count, so a change may have as many subs as the players it
// takes off for being uit, when that is more than MAX_SUBS. Checked for every change after block `fromChange`
// (0-based index of the block the change starts from).
export function subsAllowed(grid, k, out) {
  const forced = grid[k - 1].filter((p) => out.includes(p) && !grid[k].includes(p)).length;
  return Math.max(MAX_SUBS, forced);
}

export function capHolds(grid, fromChange, out) {
  for (let k = Math.max(1, fromChange + 1); k < grid.length; k++) {
    const subs = grid[k].filter((p) => !grid[k - 1].includes(p)).length;
    if (subs > subsAllowed(grid, k, out)) return false;
  }
  return true;
}

// The incoming player the app proposes to keep on the bench when `keep` stays on: the one with the most minutes so
// far, ties to the lowest number (decision #9).
export function proposedBench(state) {
  const change = nextChange(state);
  if (!change || change.on.length === 0) return null;
  const minutes = minutesSoFar(state);
  return change.on.slice().sort((a, b) => minutes[b] - minutes[a] || a - b)[0];
}

// In the zone at the coming change: `keep` (due off) stays on for the next block, `bench` (due on; the proposal by
// default) stays off. The benched player gets back the zone player's next planned block where the benched player is
// not on yet. When that would break the sub cap, the blocks after the next one are replanned to the original totals;
// with no later block, the difference stays.
function keepOn(state, keep, bench, extra = false) {
  const change = nextChange(state);
  if (!change) throw new MatchError('no change left: this is the last block');
  if (state.out.includes(keep)) throw new MatchError(`player ${keep} is out and cannot stay on`);
  if (!change.off.includes(keep)) throw new MatchError(`player ${keep} is not due off at this change`);
  const q = bench ?? proposedBench(state);
  if (!change.on.includes(q)) throw new MatchError(`player ${q} is not due on at this change`);
  const next = state.block; // 0-based index of the next block
  const totals = blockCounts(state.grid, state.players);
  const kept = copyGrid(state.grid);
  kept[next] = sorted(kept[next].filter((p) => p !== q).concat(keep));
  const fixed = next + 1; // blocks 1..next+1 are now fixed
  if (fixed >= state.blocks) return kept; // the last change: the difference stays
  if (extra) return extraOn(state, kept, keep, totals, fixed);

  for (let k = fixed; k < state.blocks; k++) {
    if (!kept[k].includes(keep) || kept[k].includes(q)) continue;
    const swapped = copyGrid(kept);
    swapped[k] = sorted(swapped[k].filter((p) => p !== keep).concat(q));
    if (capHolds(actualGrid(swapped, state.block, state.replaced), next, state.out)) return swapped;
  }
  const replan = (targets) => {
    try {
      return replanRemaining({
        grid: kept, players: state.players, available: available(state), fromBlock: fixed, targets,
        blockSeconds: state.blockSeconds, seed: state.block,
      });
    } catch (error) {
      if (error instanceof PlanError) return null;
      throw error;
    }
  };
  // Original totals (zone player one block back, benched player one block more); else keep the difference; else the
  // last-resort repair, which holds the sub cap whatever the totals.
  return replan(totals) ?? replan(blockCounts(kept, state.players))
    ?? repairRemaining({ grid: kept, players: state.players, available: available(state), fromBlock: fixed });
}

// Extra minuten (decision #25): the kept player plays the block on top and gives nothing back. Their match total
// becomes the planned total plus one block (never more); the places left after the next block go to the other
// available players, fewest blocks first, under the sub rule. Ties are tried in several orders, then with the others
// up to two blocks apart; only when no plan fits does the last-resort repair run, after which the kept player is
// swapped out of later blocks until their total is exactly planned plus one (where the sub rule allows it).
function extraOn(state, kept, keep, totals, fixed) {
  const avail = available(state);
  const prefix = blockCounts(kept.slice(0, fixed), state.players);
  const left = state.blocks - fixed;
  const target = Math.min(totals[keep] + 1, prefix[keep] + left);
  const others = avail.filter((p) => p !== keep);
  const shareOut = (order, spread) => {
    const targets = Object.fromEntries(state.players.map((p) => [p, prefix[p]]));
    targets[keep] = target;
    let places = ON_COURT * left - (target - prefix[keep]);
    while (places > 0) {
      let best = null;
      for (const p of order) {
        if (targets[p] - prefix[p] >= left) continue;
        if (best === null || targets[p] < targets[best] - (spread - 1)) best = p;
      }
      if (best === null) return null;
      targets[best] += 1;
      places -= 1;
    }
    return targets;
  };
  const random = seededRandom(state.block * 31 + keep);
  const orders = [others.slice().sort((a, b) => a - b)];
  for (let i = 0; i < 12; i++) orders.push(others.slice().sort(() => random() - 0.5));
  for (const spread of [1, 2]) {
    for (const order of orders) {
      const targets = shareOut(order, spread);
      if (!targets) continue;
      try {
        return replanRemaining({
          grid: kept, players: state.players, available: avail, fromBlock: fixed, targets,
          blockSeconds: state.blockSeconds, seed: state.block,
        });
      } catch (error) {
        if (!(error instanceof PlanError)) throw error;
      }
    }
  }
  const repaired = repairRemaining({ grid: kept, players: state.players, available: avail, fromBlock: fixed });
  return holdTotal(repaired, keep, target, fixed, avail, state);
}

// Swaps `keep` out of later blocks (latest first) for an available bench player with the fewest blocks, while their
// total is above `target` and the sub rule still holds, so a reward is never more than the one block recorded.
function holdTotal(grid, keep, target, fixed, avail, state) {
  let out = copyGrid(grid);
  for (let k = out.length - 1; k >= fixed && blockCounts(out, state.players)[keep] > target; k--) {
    if (!out[k].includes(keep)) continue;
    const counts = blockCounts(out, state.players);
    const bench = avail.filter((p) => p !== keep && !out[k].includes(p)).sort((a, b) => counts[a] - counts[b] || a - b);
    for (const p of bench) {
      const swapped = copyGrid(out);
      swapped[k] = sorted(swapped[k].filter((q) => q !== keep).concat(p));
      if (capHolds(actualGrid(swapped, state.block, state.replaced), state.block - 1, state.out)) {
        out = swapped;
        break;
      }
    }
  }
  return out;
}

// "wissel": on to the next block; at the last block it ends the match. After the end it changes nothing.
// `keep` (and optionally `bench`) apply in the zone at this change; with `extra`, as Extra minuten (decision #25).
export function wissel(state, { keep = null, bench = null, extra = false } = {}) {
  if (state.ended) return state;
  const previous = snapshot(state);
  if (state.block >= state.blocks) {
    if (keep != null) throw new MatchError('no change left: this is the last block');
    return { ...state, ended: true, previous }; // the last block's replacements stay: they finished the match
  }
  if (extra && keep == null) throw new MatchError('extra minuten needs a player to keep on');
  const grid = keep == null ? state.grid : keepOn(state, keep, bench, extra);
  const extraList = (state.extra ?? []).concat(extra ? [keep] : []);
  return { ...state, grid, block: state.block + 1, replaced: [], extra: extraList, previous };
}

// Seconds each player got through Extra minuten in this match.
export function extraSeconds(state) {
  const seconds = Object.fromEntries(state.players.map((p) => [p, 0]));
  for (const p of state.extra ?? []) seconds[p] += state.blockSeconds;
  return seconds;
}

// Re-spreads the blocks after the current one over the players who are not out (uit and terug, decision #11).
// Targets come from the credited grid (minutes); the search plans from the current block as it is on court, so a
// replacement already on is not counted as coming on, and the current block keeps its credited line-up afterwards.
// With `fixedNext`, the next block is set to that line-up first and only the blocks after it are planned.
function respread(state, out, replaced, fixedNext = null) {
  const avail = state.players.filter((p) => !out.includes(p));
  if (avail.length < ON_COURT) throw new MatchError(`at least ${ON_COURT} players must be available`);
  const base = copyGrid(state.grid);
  if (fixedNext) base[state.block] = sorted(fixedNext);
  const fromBlock = fixedNext ? state.block + 1 : state.block;
  // The blocks earned through Extra minuten stay on top of the levelled totals (decision #25).
  const bonus = {};
  for (const p of state.extra ?? []) bonus[p] = (bonus[p] ?? 0) + 1;
  const targets = evenTargets({ grid: base, players: state.players, available: avail, fromBlock, bonus });
  const actual = actualGrid(base, state.block, replaced);
  const credited = blockCounts(base.slice(0, fromBlock), state.players);
  const onCourtCounts = blockCounts(actual.slice(0, fromBlock), state.players);
  const searchTargets = Object.fromEntries(state.players.map((p) => [p, targets[p] + onCourtCounts[p] - credited[p]]));
  let planned;
  try {
    planned = replanRemaining({
      grid: actual, players: state.players, available: avail, fromBlock, targets: searchTargets,
      blockSeconds: state.blockSeconds, seed: state.block,
    });
  } catch (error) {
    if (!(error instanceof PlanError)) throw error;
    // No plan meets the targets under the sub rule: never refuse a player who is out, repair instead. The repair
    // ignores the targets, so a rewarded player is moved back up to theirs where the sub rule allows it.
    planned = repairRemaining({ grid: actual, players: state.players, available: avail, fromBlock });
    planned = liftRewarded(planned, bonus, searchTargets, fromBlock, avail, out, state);
  }
  planned[state.block - 1] = state.grid[state.block - 1].slice();
  return planned;
}

// After the repair in a re-spread (owner decision on #280, 17 Dec 2026): each available player with Extra minuten
// (lowest number first) who is below their target is moved back into later blocks, latest first, in place of the
// available player with the most blocks in that block (ties: lowest number), as long as the sub rule still holds. A
// player who got Extra minuten in this match is never the one who gives up the block (owner decision, 18 Dec 2026).
// Whatever the sub rule leaves stays, and the minutes on screen show it. The mirror of holdTotal.
function liftRewarded(grid, bonus, targets, fromBlock, avail, out, state) {
  let result = copyGrid(grid);
  const rewarded = avail.filter((p) => (bonus[p] ?? 0) > 0).sort((a, b) => a - b);
  for (const keep of rewarded) {
    for (let k = result.length - 1; k >= fromBlock && blockCounts(result, state.players)[keep] < targets[keep]; k--) {
      if (result[k].includes(keep)) continue;
      const counts = blockCounts(result, state.players);
      const court = result[k].filter((p) => avail.includes(p) && !((bonus[p] ?? 0) > 0))
        .sort((a, b) => counts[b] - counts[a] || a - b);
      for (const p of court) {
        const swapped = copyGrid(result);
        swapped[k] = sorted(swapped[k].filter((q) => q !== p).concat(keep));
        if (capHolds(swapped, state.block - 1, out)) {
          result = swapped;
          break;
        }
      }
    }
  }
  return result;
}

// "uit": `player` plays no more this match (decision on #9, 22 Nov 2026). On court, they leave at once and a
// replacement comes on: a player due on at the next wissel when there is one, else a bench player; fewest minutes
// first, ties to the lowest number. The current block still counts for the player who started it. The rest of the
// plan is recalculated only when `player` was planned in a later block. Possible in the last block too.
export function uit(state, player) {
  if (state.ended) throw new MatchError('the match has ended');
  if (!state.players.includes(player)) throw new MatchError(`player ${player} is not in this match`);
  if (state.out.includes(player)) throw new MatchError(`player ${player} is already out`);
  const out = sorted(state.out.concat(player));
  if (state.players.length - out.length < ON_COURT) throw new MatchError(`at least ${ON_COURT} players must be available`);
  const court = onCourt(state);
  const minutes = minutesSoFar(state);
  const fewest = (a, b) => minutes[a] - minutes[b] || a - b;
  const nextRow = state.block < state.blocks ? state.grid[state.block] : null;
  let replaced = copyPairs(state.replaced);
  let fromNext = false;
  if (court.includes(player)) {
    // A starter of this block who already left it (uit, even when back with terug, which counts from the next block)
    // does not come back on in the same block.
    const startedHere = state.grid[state.block - 1];
    const pick = (list) => list.filter((p) => !out.includes(p) && !court.includes(p) && !startedHere.includes(p))
      .sort(fewest)[0];
    const early = nextRow ? pick(nextRow) : undefined;
    const replacement = early ?? pick(state.players);
    if (replacement === undefined) throw new MatchError('no player is left to come on');
    fromNext = early !== undefined;
    const pair = replaced.find(([, r]) => r === player); // the player was a replacement already
    if (pair) pair[1] = replacement;
    else replaced = replaced.concat([[player, replacement]]);
  }
  const plannedLater = state.grid.slice(state.block).some((row) => row.includes(player));
  if (!plannedLater) return { ...state, grid: copyGrid(state.grid), out, replaced, previous: snapshot(state) };
  // The replacement came from the next wissel, so that wissel stays as planned, without the uit player: a player due
  // off stays on in their place when one is needed (fewest minutes first). Only the blocks after it are recalculated.
  let fixedNext = null;
  if (fromNext) {
    fixedNext = nextRow.filter((p) => p !== player);
    if (fixedNext.length < ON_COURT) {
      const now = actualRow(state.grid[state.block - 1], replaced);
      const stay = now.filter((p) => !out.includes(p) && !fixedNext.includes(p)).sort(fewest)[0]
        ?? state.players.filter((p) => !out.includes(p) && !fixedNext.includes(p)).sort(fewest)[0];
      fixedNext = fixedNext.concat(stay);
    }
  }
  const grid = respread(state, out, replaced, fixedNext);
  return { ...state, grid, out, replaced, previous: snapshot(state) };
}

// "terug": `player` is available again from the next block on.
export function terug(state, player) {
  if (state.ended) throw new MatchError('the match has ended');
  if (!state.out.includes(player)) throw new MatchError(`player ${player} is not out`);
  if (state.block >= state.blocks) throw new MatchError('no block left: this is the last block');
  const out = state.out.filter((p) => p !== player);
  return { ...state, grid: respread(state, out, state.replaced), out, previous: snapshot(state) };
}

// "undo": back to the state before the last action, one step only. With nothing to undo it changes nothing.
export function undo(state) {
  if (!state.previous) return state;
  const { block, ended, grid, out, replaced, extra } = state.previous;
  return {
    ...state, block, ended, grid: copyGrid(grid), out: out.slice(), replaced: copyPairs(replaced),
    extra: (extra ?? []).slice(), previous: null,
  };
}

export function canUndo(state) {
  return state.previous != null;
}

// Actions as the runner writes them: { type: 'wissel', keep?, bench? }, { type: 'undo' }, { type: 'uit', player },
// { type: 'terug', player }; the strings 'wissel' and 'undo' also work.
export function applyAction(state, action) {
  const a = typeof action === 'string' ? { type: action } : action;
  if (a.type === 'wissel') return wissel(state, { keep: a.keep ?? null, bench: a.bench ?? null, extra: a.extra === true });
  if (a.type === 'undo') return undo(state);
  if (a.type === 'uit') return uit(state, a.player);
  if (a.type === 'terug') return terug(state, a.player);
  throw new MatchError(`unknown action "${a.type}": use wissel, undo, uit or terug`);
}

// The players on court in the current block, sorted, with replacements for players who went uit in it.
export function onCourt(state) {
  return actualRow(state.grid[state.block - 1], state.replaced);
}

// The live plan with the current block as it is on court (what the sub rule is checked on).
export function livePlan(state) {
  return actualGrid(state.grid, state.block, state.replaced);
}

// The [starter, replacement] pairs of the current block.
export function replacements(state) {
  return copyPairs(state.replaced);
}

// Who goes off and who comes on at the next wissel; null at the last block or after the end.
export function nextChange(state) {
  if (state.ended || state.block >= state.blocks) return null;
  const now = onCourt(state);
  const next = state.grid[state.block];
  return { off: sorted(now.filter((p) => !next.includes(p))), on: sorted(next.filter((p) => !now.includes(p))) };
}

// When the current block ends on the official clock, which counts down from 10:00 each quarter:
// { kind: 'sub', clockSeconds } for a wissel inside the quarter (6:40 and 3:20 in the equal schedule, 5:00 in the
// 5-minute one), { kind: 'endQuarter' } at the last block of a quarter, { kind: 'endMatch' } at the last block.
export function subTime(state) {
  if (state.block >= state.blocks) return { kind: 'endMatch' };
  const inQuarter = (state.block - 1) % state.blocksPerQuarter; // 0-based place of the block in its quarter
  if (inQuarter === state.blocksPerQuarter - 1) return { kind: 'endQuarter' };
  const quarterSeconds = state.blocksPerQuarter * state.blockSeconds;
  return { kind: 'sub', clockSeconds: quarterSeconds - (inQuarter + 1) * state.blockSeconds };
}

export function quarterOf(state) {
  return Math.floor((state.block - 1) / state.blocksPerQuarter) + 1;
}

// Seconds per player so far: blocks started (the current one included) × block length.
export function minutesSoFar(state) {
  const minutes = Object.fromEntries(state.players.map((p) => [p, 0]));
  for (const court of state.grid.slice(0, state.block)) {
    for (const p of court) minutes[p] += state.blockSeconds;
  }
  return minutes;
}

// The minutes at a glance (decision #27): one entry per player in player order, with the seconds so far (as
// minutesSoFar), whether the player is on court in the current block (as onCourt) and whether the player is out.
export function minutesOverview(state) {
  const minutes = minutesSoFar(state);
  const court = onCourt(state);
  return state.players.map((p) => ({ player: p, seconds: minutes[p], onCourt: court.includes(p), out: state.out.includes(p) }));
}

function validGrid(grid, fresh) {
  return Array.isArray(grid) && grid.length === fresh.blocks && grid.every((court) => Array.isArray(court)
    && court.length === ON_COURT && new Set(court).size === ON_COURT && court.every((p) => fresh.players.includes(p)));
}

function validOut(out, fresh) {
  return Array.isArray(out) && new Set(out).size === out.length && out.every((p) => fresh.players.includes(p))
    && fresh.players.length - out.length >= ON_COURT;
}

// [starter, replacement] pairs for the current block (after the end, the last block): each starter is in the block's
// credited line-up, each replacement is available and not in it, all distinct.
function validReplaced(p, fresh) {
  const { replaced } = p;
  if (!Array.isArray(replaced)) return false;
  const row = Array.isArray(p.grid) ? p.grid[p.block - 1] : null;
  if (!Array.isArray(row)) return false;
  const seen = new Set();
  for (const pair of replaced) {
    if (!Array.isArray(pair) || pair.length !== 2) return false;
    const [starter, replacement] = pair;
    if (!row.includes(starter) || row.includes(replacement) || !fresh.players.includes(replacement)) return false;
    if (Array.isArray(p.out) && p.out.includes(replacement)) return false;
    if (seen.has(starter) || seen.has(replacement)) return false;
    seen.add(starter);
    seen.add(replacement);
  }
  return true;
}

// The Extra minuten list: absent (a state saved before #25), or one player of this match per extra block, at most
// one per change.
function validExtra(extra, fresh) {
  if (extra === undefined) return true;
  return Array.isArray(extra) && extra.length < fresh.blocks && extra.every((p) => fresh.players.includes(p));
}

const samePrefix = (a, b, blocks) => JSON.stringify(a.slice(0, blocks)) === JSON.stringify(b.slice(0, blocks));

// Version 1 states (before in the zone, uit and terug) followed the plan's grid and had no one out.
function fromVersion1(raw, fresh) {
  const previous = raw.previous && typeof raw.previous === 'object'
    ? { block: raw.previous.block, ended: raw.previous.ended, grid: copyGrid(fresh.grid), out: [], replaced: [] }
    : raw.previous;
  return { ...raw, version: MATCH_VERSION, base: copyGrid(fresh.grid), grid: raw.grid, out: [], replaced: [], previous };
}

// A match state read from the store, checked against the plan it must belong to. Returns the state, or null when it
// is missing, damaged, from an unknown version or from another match setup (then the screen starts a new match).
export function normaliseMatchState(stored, plan, setupSavedAt = null) {
  if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return null;
  const fresh = startMatch(plan, setupSavedAt);
  let raw = stored;
  if (raw.version === 1) {
    if (JSON.stringify(raw.grid) !== JSON.stringify(fresh.grid)) return null;
    raw = fromVersion1(raw, fresh);
  }
  if (raw.version !== MATCH_VERSION || raw.setupSavedAt !== fresh.setupSavedAt) return null;
  for (const key of ['schedule', 'blocks', 'blockSeconds', 'blocksPerQuarter']) {
    if (raw[key] !== fresh[key]) return null;
  }
  if (JSON.stringify(raw.players) !== JSON.stringify(fresh.players)) return null;
  if (JSON.stringify(raw.base) !== JSON.stringify(fresh.base)) return null;
  const point = (p) => p && typeof p === 'object' && Number.isInteger(p.block) && p.block >= 1 && p.block <= fresh.blocks
    && typeof p.ended === 'boolean' && (!p.ended || p.block === fresh.blocks)
    && validGrid(p.grid, fresh) && validOut(p.out, fresh) && validReplaced(p, fresh) && validExtra(p.extra, fresh);
  if (!point(raw)) return null;
  // The first block is the coach's starting five and never changes.
  if (JSON.stringify(sorted(raw.grid[0])) !== JSON.stringify(sorted(fresh.grid[0]))) return null;
  // From the current block on: nobody who is out plays, and every change keeps the sub rule.
  // From the current block on (as it is on court; after the end, nothing): nobody out plays, and every change keeps
  // the sub rule.
  const planHolds = (p) => {
    const actual = actualGrid(p.grid, p.block, p.replaced);
    return !actual.slice(p.ended ? p.block : p.block - 1).some((court) => court.some((q) => p.out.includes(q)))
      && capHolds(actual, p.block - 1, p.out);
  };
  if (!planHolds(raw)) return null;
  if (raw.previous != null) {
    // The only history an action leaves: a wissel from the active block just before this one (or, after the end,
    // from the active last block), or an uit or terug on this same active block. Blocks that were already played
    // are the same in both. Anything else would make undo jump, so it is refused.
    const prev = raw.previous;
    if (!point(prev) || prev.ended !== false || !planHolds(prev)) return null;
    const allowed = raw.ended ? [fresh.blocks] : [raw.block - 1, raw.block];
    if (!allowed.includes(prev.block)) return null;
    if (!samePrefix(prev.grid, raw.grid, prev.block)) return null;
    // Extra minuten only grow by one entry at a wissel; other actions leave the list as it was.
    const now = raw.extra ?? [];
    const before = prev.extra ?? [];
    const grew = now.length === before.length + 1 && prev.block === raw.block - 1;
    if (JSON.stringify(now.slice(0, before.length)) !== JSON.stringify(before) || (now.length !== before.length && !grew)) {
      return null;
    }
  }
  const previous = raw.previous == null ? null : snapshot(raw.previous);
  return {
    ...fresh, grid: copyGrid(raw.grid), out: raw.out.slice(), replaced: copyPairs(raw.replaced),
    extra: (raw.extra ?? []).slice(), block: raw.block, ended: raw.ended, previous,
  };
}
