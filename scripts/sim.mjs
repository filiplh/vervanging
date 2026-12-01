#!/usr/bin/env node
// Command-line runner over the planner and the match engine, so their behaviour can be checked from outside without a
// browser. Players are numbered 1..n.
//   node scripts/sim.mjs plan --players <n> --start <a,b,c,d,e> --schedule <equal|five> [--seed <n>] [--swap <a,b>]
//                             [--history <file> [--use-history]] [--json]
//     --history reads a team history file in the shape the app stores (public/js/history.js; player ids are the
//     player numbers); --use-history gives the uneven extra places to the players with the fewest seconds in it and
//     lets players behind catch up by one block (decision #28); seconds earned through Extra minuten are not counted.
//   node scripts/sim.mjs match --players <n> --start <a,b,c,d,e> --schedule <equal|five> [--seed <n>] [--swap <a,b>]
//                              [--history <file> [--use-history]] [--actions <action,...>] [--json]
//     Actions are comma-separated: wissel, undo ("wissel*11" repeats one 11 times), wissel:keep=P (in the zone:
//     P stays on, the proposed incoming player stays off), wissel:keep=P:bench=Q (Q stays off), wissel:keep=P:extra
//     and wissel:keep=P:extra:bench=Q (Extra minuten: P keeps the block, nothing is given back), uit=P (P leaves at
//     once; on court, a replacement comes on, the block still counts for P) and terug=P (from the next block on).
//     Prints the final match state; onCourt shows the current block as it is on court, and overview lists every
//     player in number order with seconds (as minutes), onCourt and out (the live screen's minutes at a glance).
//   node scripts/sim.mjs history --history <file> [--json]
//     Prints the season totals of a team history file (decision #26, the Spelers screen): matches (the number of
//     saved matches) and totals (seconds per player id over all of them; a player in no match is left out).
// --players is at most 20 (MAX_PLAYERS below). The app stops at 15; the shared examples go up to 17 to probe the
// planner's limits, and 20 still runs in seconds. From about 300 the planner overflows the stack (#206).
// An option a command does not list above is invalid input, so a typo such as --sede is not ignored.
// Prints one JSON object on stdout. Invalid input: exit status 2, one line on stderr, nothing on stdout.
import { makePlan, swapPlayers, planStats, PlanError, SCHEDULES } from '../public/js/planner.js';
import { startMatch, applyAction, onCourt, minutesSoFar, extraSeconds, minutesOverview, MatchError } from '../public/js/match.js';
import { normaliseHistory, catchUp, seasonSummary } from '../public/js/history.js';
import { readFileSync } from 'node:fs';

class UsageError extends Error {}

const MAX_PLAYERS = 20;

// The options each command takes, as in the header. An unknown command is reported after parsing, as before.
const PLAN_OPTIONS = ['players', 'start', 'schedule', 'seed', 'swap', 'history', 'use-history', 'json'];
const OPTIONS = {
  plan: PLAN_OPTIONS,
  match: [...PLAN_OPTIONS.slice(0, -1), 'actions', 'json'],
  history: ['history', 'json'],
};

function parse(argv) {
  const [command, ...rest] = argv;
  // Own properties only, like SCHEDULES below: "constructor" is on every object but is no command.
  const allowed = Object.hasOwn(OPTIONS, command ?? '') ? OPTIONS[command] : null;
  const opts = {};
  for (let i = 0; i < rest.length; i++) {
    const arg = rest[i];
    if (!arg.startsWith('--')) throw new UsageError(`unexpected argument "${arg}"`);
    const key = arg.slice(2);
    if (allowed && !allowed.includes(key)) {
      throw new UsageError(`unknown option --${key} for ${command}: use ${allowed.map((o) => `--${o}`).join(', ')}`);
    }
    if (key === 'json' || key === 'use-history') { opts[key] = true; continue; }
    const value = rest[i + 1];
    if (value === undefined || value.startsWith('--')) throw new UsageError(`--${key} needs a value`);
    opts[key] = value;
    i++;
  }
  return { command, opts };
}

function numberList(text, name) {
  const list = String(text).split(',').filter((s) => s !== '').map(Number);
  if (list.some((n) => !Number.isInteger(n))) throw new UsageError(`--${name} must be comma-separated player numbers`);
  return list;
}

function positiveInt(text, name) {
  const n = Number(text);
  if (!Number.isInteger(n) || n < 1) throw new UsageError(`--${name} must be a whole number of 1 or more`);
  return n;
}

function readHistory(file) {
  let text;
  try {
    text = readFileSync(file, 'utf8');
  } catch (error) {
    throw new UsageError(`cannot read the history file "${file}" (${error.code ?? 'error'})`);
  }
  try {
    return normaliseHistory(JSON.parse(text));
  } catch {
    throw new UsageError(`the history file "${file}" is not valid JSON`);
  }
}

function planFrom(opts) {
  if (opts.players === undefined) throw new UsageError('--players is required');
  if (opts.start === undefined) throw new UsageError('--start is required');
  const count = positiveInt(opts.players, 'players');
  if (count > MAX_PLAYERS) throw new UsageError(`--players must be ${MAX_PLAYERS} or fewer`);
  const players = Array.from({ length: count }, (_, i) => i + 1);
  const start = numberList(opts.start, 'start');
  const seed = opts.seed === undefined ? 1 : positiveInt(opts.seed, 'seed');
  const history = opts.history === undefined ? null : readHistory(opts.history);
  if (opts['use-history'] && !history) throw new UsageError('--use-history needs --history <file>');
  const schedule = opts.schedule ?? 'equal';
  // Own properties only: "constructor", "toString" and "__proto__" are on every object but are no schedule.
  if (!Object.hasOwn(SCHEDULES, schedule)) throw new UsageError(`unknown schedule "${schedule}": use equal or five`);
  const { priority, moves } = opts['use-history']
    ? catchUp(history, players, SCHEDULES[schedule], seed) : { priority: [], moves: [] };
  let plan = makePlan({ players, start, schedule, seed, extraPriority: priority, moves });
  if (opts.swap !== undefined) {
    const pair = numberList(opts.swap, 'swap');
    if (pair.length !== 2) throw new UsageError('--swap takes two player numbers');
    plan = swapPlayers(plan, pair[0], pair[1]);
  }
  return plan;
}

// "wissel,wissel*3,wissel:keep=4,wissel:keep=4:bench=9,uit=1,terug=1,undo" -> a list of engine actions
function parseActions(text = '') {
  const actions = [];
  for (const item of String(text).split(',').filter((s) => s !== '')) {
    let m = /^(wissel|undo)(?:\*(\d+))?$/.exec(item);
    if (m) {
      const count = m[2] === undefined ? 1 : Number(m[2]);
      if (count < 1 || count > 1000) throw new UsageError(`action "${item}": the count must be 1 to 1000`);
      for (let i = 0; i < count; i++) actions.push({ type: m[1] });
      continue;
    }
    m = /^wissel:keep=(\d+)(:extra)?(?::bench=(\d+))?$/.exec(item);
    if (m) {
      actions.push({ type: 'wissel', keep: Number(m[1]), extra: m[2] !== undefined, bench: m[3] === undefined ? null : Number(m[3]) });
      continue;
    }
    m = /^(uit|terug)=(\d+)$/.exec(item);
    if (m) {
      actions.push({ type: m[1], player: Number(m[2]) });
      continue;
    }
    throw new UsageError(`unknown action "${item}": use wissel, undo (optionally with *<count>), wissel:keep=P[:extra][:bench=Q], uit=P or terug=P`);
  }
  return actions;
}

function runMatch(opts) {
  const actions = parseActions(opts.actions);
  let state = startMatch(planFrom(opts));
  for (const action of actions) {
    try {
      state = applyAction(state, action);
    } catch (error) {
      if (error instanceof MatchError) throw new UsageError(error.message);
      throw error;
    }
  }
  return {
    block: state.block,
    blocks: state.blocks,
    ended: state.ended,
    onCourt: onCourt(state),
    minutes: minutesSoFar(state),
    extraSeconds: extraSeconds(state),
    overview: minutesOverview(state),
  };
}

function runHistory(opts) {
  if (opts.history === undefined) throw new UsageError('--history <file> is required');
  return seasonSummary(readHistory(opts.history));
}

function main(argv) {
  const { command, opts } = parse(argv);
  if (command === 'match') return runMatch(opts);
  if (command === 'history') return runHistory(opts);
  if (command !== 'plan') throw new UsageError(`unknown command "${command ?? ''}": use plan, match or history`);
  const plan = planFrom(opts);
  const stats = planStats(plan);
  return {
    blocks: plan.blocks,
    blockSeconds: plan.blockSeconds,
    grid: plan.grid,
    minutes: stats.minutes,
    subsPerChange: stats.subsPerChange,
    longestBenchSeconds: stats.longestBenchSeconds,
    sitLimitRelaxed: plan.sitLimitRelaxed,
  };
}

try {
  process.stdout.write(`${JSON.stringify(main(process.argv.slice(2)))}\n`);
} catch (error) {
  if (error instanceof UsageError || error instanceof PlanError) {
    process.stderr.write(`sim: ${error.message}\n`);
    process.exit(2);
  }
  throw error;
}
