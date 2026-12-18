#!/usr/bin/env node
// Exports the shared examples: runs scripts/sim.mjs over a fixed list of argument sets and writes each run, with its
// exact stdout, stderr and exit status, as one JSON file in shared/examples/ (plan decision #35, ADR-003). The Swift
// rules must give the same output for every file. The files are generated, never edited by hand.
//   node scripts/export-examples.mjs [--dir <path>]          writes the files (and removes stray ones)
//   node scripts/export-examples.mjs --check [--dir <path>]  compares the files with what the JS gives now
// --check exits 0 with "<n> examples match" as its last line, or exits 1 naming every example that differs, is
// missing or is not in the list; the last line counts the examples that do not match and the stray files apart. A
// stray file is any entry of the folder that is not <name>.json of a listed example, whatever its extension, except
// README.md.
// Paths in the examples' arguments are relative to the repo root; sim runs from there.
import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync, readdirSync, mkdirSync, rmSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, resolve } from 'node:path';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const SIM = 'scripts/sim.mjs';
const DEFAULT_DIR = join(ROOT, 'shared', 'examples');
// The one file in the examples folder that is not an example (it explains them); every other entry must be one.
const README = 'README.md';
const FIXTURE = (name) => `scripts/fixtures/${name}`;

const P = (n, start, schedule, ...more) => ['--players', String(n), '--start', start, '--schedule', schedule, ...more];

// [name, sim arguments]. The name is the file name without .json; the kind is the sim command (plan, match, history).
export const EXAMPLES = [
  // The planner: both schedules, 8 to 12 players, several starting fives and seeds, swaps.
  ['plan-equal-8', ['plan', ...P(8, '1,2,3,4,5', 'equal')]],
  ['plan-equal-9', ['plan', ...P(9, '1,2,3,4,5', 'equal')]],
  ['plan-equal-10', ['plan', ...P(10, '1,2,3,4,5', 'equal')]],
  ['plan-equal-11', ['plan', ...P(11, '1,2,3,4,5', 'equal')]],
  ['plan-equal-12', ['plan', ...P(12, '1,2,3,4,5', 'equal')]],
  ['plan-five-8', ['plan', ...P(8, '1,2,3,4,5', 'five')]],
  ['plan-five-9', ['plan', ...P(9, '1,2,3,4,5', 'five')]],
  ['plan-five-10', ['plan', ...P(10, '1,2,3,4,5', 'five')]],
  ['plan-five-11', ['plan', ...P(11, '1,2,3,4,5', 'five')]],
  ['plan-five-12', ['plan', ...P(12, '1,2,3,4,5', 'five')]],
  ['plan-equal-10-start-6-10', ['plan', ...P(10, '6,7,8,9,10', 'equal')]],
  ['plan-equal-11-start-mixed', ['plan', ...P(11, '2,4,6,8,10', 'equal')]],
  ['plan-five-9-start-mixed', ['plan', ...P(9, '9,7,5,3,1', 'five')]],
  ['plan-equal-9-seed-2', ['plan', ...P(9, '1,2,3,4,5', 'equal', '--seed', '2')]],
  ['plan-equal-11-seed-7', ['plan', ...P(11, '1,2,3,4,5', 'equal', '--seed', '7')]],
  ['plan-five-11-seed-3', ['plan', ...P(11, '1,2,3,4,5', 'five', '--seed', '3')]],
  ['plan-equal-12-seed-42', ['plan', ...P(12, '3,5,7,9,11', 'equal', '--seed', '42')]],
  ['plan-equal-10-swap', ['plan', ...P(10, '1,2,3,4,5', 'equal', '--swap', '1,2')]],
  ['plan-five-12-swap', ['plan', ...P(12, '1,2,3,4,5', 'five', '--swap', '6,11')]],
  ['plan-equal-9-json-flag', ['plan', ...P(9, '1,2,3,4,5', 'equal', '--json')]],
  // The planner with a team history (decision #28): catch-up, uneven extra places, the sit limit relaxed.
  ['plan-equal-12-history-unused', ['plan', ...P(12, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-sample.json'))]],
  ['plan-equal-12-use-history-sample', ['plan', ...P(12, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-sample.json'), '--use-history')]],
  ['plan-equal-12-use-history-catchup', ['plan', ...P(12, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-catchup.json'), '--use-history')]],
  ['plan-five-12-use-history-catchup', ['plan', ...P(12, '1,2,3,4,5', 'five', '--history', FIXTURE('history-catchup.json'), '--use-history')]],
  ['plan-equal-12-use-history-reward', ['plan', ...P(12, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-reward.json'), '--use-history')]],
  ['plan-equal-11-use-history-empty', ['plan', ...P(11, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-empty.json'), '--use-history')]],
  // #169: 13 players in the 5-minute schedule keep the 15:00 sit limit (the exhaustive search finds the plan).
  ['plan-five-13', ['plan', ...P(13, '1,2,3,4,5', 'five')]],
  // #281: 14 and 15 players in the 5-minute schedule cannot keep 15:00 sits; the sit limit is relaxed one block at a
  // time, so the longest sit is 20:00 (it was 30:00). After an uit at the 3rd quarter the replan needs 25:00.
  ['plan-five-14', ['plan', ...P(14, '1,2,3,4,5', 'five')]],
  ['plan-five-15-seed-2', ['plan', ...P(15, '1,2,3,4,5', 'five', '--seed', '2')]],
  ['match-five-15-uit-sit-relaxed', ['match', ...P(15, '1,2,3,4,5', 'five', '--seed', '2', '--actions', 'wissel*4,uit=4,wissel*4')]],
  ['plan-five-16-sit-relaxed', ['plan', ...P(16, '15,8,16,7,13', 'five', '--seed', '3')]],
  ['plan-five-16-use-history-sit-relaxed', ['plan', ...P(16, '15,8,16,7,13', 'five', '--seed', '3', '--history', FIXTURE('history-sit-relaxed.json'), '--use-history')]],
  // Was invalid-plan-equal-16-no-plan: since #169 the exhaustive search finds a plan within every limit here.
  ['plan-equal-16-use-history', ['plan', ...P(16, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-sit-relaxed.json'), '--use-history')]],
  // Was invalid-plan-equal-17-no-plan: since #187 the complete search proves or finds plans with bounds on the changes
  // to come, and finds one with 3 subs at every change here.
  ['plan-equal-17', ['plan', ...P(17, '1,2,3,4,5', 'equal')]],
  // Was invalid-plan-equal-18-no-plan: since #281 the sit limit is relaxed one block at a time with the complete
  // search, which finds a plan with 16:40 sits where the quick search without a sit limit found none. ⚠ No input we
  // tried (16 to 20 players, both schedules, start 1-5) gives the no-plan error any more, so no plan example shows it;
  // that is a measurement, not a proof. A live change that cannot be planned falls back to the repair.
  ['plan-equal-18', ['plan', ...P(18, '1,2,3,4,5', 'equal')]],
  // The match engine: wissel, undo, in the zone, Extra minuten, uit and terug, the last block.
  ['match-equal-10-start', ['match', ...P(10, '1,2,3,4,5', 'equal')]],
  ['match-equal-10-wissel', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel')]],
  ['match-equal-10-wissel-undo', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel,wissel,undo')]],
  ['match-equal-9-last-block', ['match', ...P(9, '1,2,3,4,5', 'equal', '--actions', 'wissel*11')]],
  ['match-equal-9-uit-last-block', ['match', ...P(9, '1,2,3,4,5', 'equal', '--actions', 'wissel*11,uit=3')]],
  ['match-equal-9-ended', ['match', ...P(9, '1,2,3,4,5', 'equal', '--actions', 'wissel*12')]],
  ['match-five-8-ended', ['match', ...P(8, '1,2,3,4,5', 'five', '--actions', 'wissel*8')]],
  ['match-five-12-ended-undo', ['match', ...P(12, '1,2,3,4,5', 'five', '--actions', 'wissel*8,undo')]],
  ['match-equal-10-zone', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=4')]],
  ['match-equal-10-zone-bench', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=4:bench=8')]],
  ['match-equal-10-zone-undo', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=4,undo,wissel*2')]],
  // #279: no direct swap-back holds the sub cap here, so in the zone takes the replan to the original totals.
  ['match-equal-8-zone-replan', ['match', ...P(8, '1,2,3,4,5', 'equal', '--seed', '3', '--actions', 'wissel*7,wissel:keep=8,wissel*5')]],
  ['match-equal-10-extra', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=4:extra')]],
  ['match-equal-10-extra-bench', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=4:extra:bench=8')]],
  ['match-five-10-extra-full', ['match', ...P(10, '1,2,3,4,5', 'five', '--actions', 'wissel:keep=3:extra,wissel*7')]],
  // #280: a later uit or terug keeps the Extra minuten block on top; in the last one only the repair fits, and the
  // rewarded player is moved back up to the share plus the reward.
  ['match-equal-8-extra-uit', ['match', ...P(8, '1,2,3,4,5', 'equal', '--actions', 'wissel,wissel:keep=2:extra,uit=3,wissel*10')]],
  ['match-equal-8-extra-terug', ['match', ...P(8, '1,2,3,4,5', 'equal', '--actions', 'uit=6,wissel,wissel:keep=1:extra,wissel,terug=6,wissel*14')]],
  ['match-five-12-extra-uit-repair', ['match', ...P(12, '1,2,3,4,5', 'five', '--seed', '2', '--actions', 'wissel:keep=2:extra,wissel*3,uit=10,wissel*8')]],
  // #280, owner decisions of 18 Dec 2026: with two rewards, the move-back never takes the block from the other rewarded
  // player; and a rewarded player who already plays every block left ends level with the others.
  ['match-five-11-extra-twice-uit-repair', ['match', ...P(11, '1,2,3,4,5', 'five', '--seed', '3', '--actions', 'wissel,wissel:keep=3:extra,wissel:keep=7:extra,wissel*2,uit=6,wissel*8')]],
  ['match-equal-9-extra-uit-every-block-left', ['match', ...P(9, '1,2,3,4,5', 'equal', '--seed', '2', '--actions', 'wissel:keep=3:extra,wissel*6,uit=2,wissel*5')]],
  // #289, owner decision of 18 Dec 2026: the rewarded player who is later taken uit keeps the reward as earned (the
  // reward block was played), also when they come back with terug.
  ['match-equal-8-extra-uit-rewarded', ['match', ...P(8, '1,2,3,4,5', 'equal', '--actions', 'wissel,wissel:keep=2:extra,uit=2,wissel*10')]],
  ['match-equal-8-extra-uit-terug-rewarded', ['match', ...P(8, '1,2,3,4,5', 'equal', '--actions', 'wissel,wissel:keep=2:extra,uit=2,wissel,terug=2,wissel*10')]],
  ['match-equal-10-uit-bench', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'uit=10,wissel*3')]],
  ['match-equal-10-uit-court', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel,uit=1,wissel')]],
  ['match-equal-10-uit-terug', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'uit=1,wissel*2,terug=1,wissel*2')]],
  ['match-equal-10-uit-undo', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'uit=1,undo')]],
  ['match-five-11-uit-terug-ended', ['match', ...P(11, '1,2,3,4,5', 'five', '--actions', 'uit=3,uit=7,wissel*3,terug=3,wissel*5')]],
  ['match-equal-12-mixed', ['match', ...P(12, '1,2,3,4,5', 'equal', '--actions', 'wissel,wissel:keep=3,uit=9,wissel*2,undo,wissel*3')]],
  ['match-equal-12-use-history', ['match', ...P(12, '1,2,3,4,5', 'equal', '--history', FIXTURE('history-catchup.json'), '--use-history', '--actions', 'wissel*4')]],
  // The team history: season totals (decision #26).
  ['history-sample', ['history', '--history', FIXTURE('history-sample.json')]],
  ['history-empty', ['history', '--history', FIXTURE('history-empty.json')]],
  ['history-catchup', ['history', '--history', FIXTURE('history-catchup.json')]],
  ['history-reward', ['history', '--history', FIXTURE('history-reward.json')]],
  ['history-sit-relaxed', ['history', '--history', FIXTURE('history-sit-relaxed.json')]],
  // Invalid input: exit status 2, one line on stderr, nothing on stdout.
  ['invalid-plan-no-players', ['plan', '--start', '1,2,3,4,5', '--schedule', 'equal']],
  ['invalid-plan-unknown-schedule', ['plan', ...P(10, '1,2,3,4,5', 'six')]],
  ['invalid-plan-schedule-constructor', ['plan', ...P(10, '1,2,3,4,5', 'constructor')]],
  ['invalid-plan-schedule-tostring', ['plan', ...P(10, '1,2,3,4,5', 'toString')]],
  ['invalid-plan-schedule-proto', ['plan', ...P(10, '1,2,3,4,5', '__proto__')]],
  ['invalid-plan-start-four', ['plan', ...P(10, '1,2,3,4', 'equal')]],
  ['invalid-plan-four-players', ['plan', ...P(4, '1,2,3,4', 'equal')]],
  ['invalid-plan-swap-one', ['plan', ...P(10, '1,2,3,4,5', 'equal', '--swap', '1')]],
  ['invalid-plan-swap-starter-bench', ['plan', ...P(10, '1,2,3,4,5', 'equal', '--swap', '1,6')]],
  ['invalid-plan-use-history-alone', ['plan', ...P(10, '1,2,3,4,5', 'equal', '--use-history')]],
  ['invalid-history-missing-file', ['history', '--history', FIXTURE('does-not-exist.json')]],
  ['invalid-history-not-json', ['history', '--history', SIM]],
  ['invalid-match-unknown-action', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'jump')]],
  ['match-equal-9-wissel-after-end', ['match', ...P(9, '1,2,3,4,5', 'equal', '--actions', 'wissel*13')]],
  ['match-equal-10-undo-at-start', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'undo')]],
  ['invalid-match-keep-not-due-off', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'wissel:keep=10')]],
  ['invalid-match-terug-not-out', ['match', ...P(10, '1,2,3,4,5', 'equal', '--actions', 'terug=1')]],
  ['invalid-match-uit-too-many', ['match', ...P(8, '1,2,3,4,5', 'five', '--actions', 'uit=6,uit=7,uit=8,uit=1')]],
];

// The match actions an argument list uses, by name: wissel, undo, keep (in the zone), extra (Extra minuten),
// bench (keep with a bench player), uit, terug. Sorted, each once.
export function actionsOf(args) {
  const i = args.indexOf('--actions');
  if (i < 0 || args[i + 1] === undefined) return [];
  const used = new Set();
  for (const item of args[i + 1].split(',').filter((s) => s !== '')) {
    const [head, ...parts] = item.split(':');
    const type = head.replace(/[*=].*$/, '');
    used.add(type);
    for (const part of parts) used.add(part.replace(/=.*$/, ''));
  }
  return [...used].sort();
}

function run(name, args) {
  const result = spawnSync(process.execPath, [SIM, ...args], { cwd: ROOT, encoding: 'utf8' });
  if (result.error) throw result.error;
  const example = {
    name,
    kind: args[0],
    actions: actionsOf(args),
    args,
    exitStatus: result.status,
    stdout: result.stdout,
    stderr: result.stderr,
  };
  return `${JSON.stringify(example, null, 2)}\n`;
}

function main(argv) {
  let check = false;
  let dir = DEFAULT_DIR;
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--check') check = true;
    else if (argv[i] === '--dir' && argv[i + 1] !== undefined) dir = resolve(argv[++i]);
    else {
      process.stderr.write(`export-examples: unexpected argument "${argv[i]}"\n`);
      return 2;
    }
  }
  const names = new Set(EXAMPLES.map(([name]) => name));
  if (names.size !== EXAMPLES.length) throw new Error('two examples share a name');
  const present = existsSync(dir) ? readdirSync(dir, { withFileTypes: true }) : [];
  const isExample = (f) => f.endsWith('.json') && names.has(f.slice(0, -'.json'.length));
  const strays = present.filter((e) => e.name !== README && !isExample(e.name));
  const stale = strays.map((e) => e.name);

  if (!check) {
    mkdirSync(dir, { recursive: true });
    for (const [name, args] of EXAMPLES) {
      const file = join(dir, `${name}.json`);
      const text = run(name, args);
      if (!existsSync(file) || readFileSync(file, 'utf8') !== text) writeFileSync(file, text);
    }
    // Only files go; a stray folder is for a person to look at.
    for (const e of strays) {
      if (e.isDirectory()) process.stderr.write(`export-examples: not removed, it is a folder: ${e.name}\n`);
      else rmSync(join(dir, e.name));
    }
    if (strays.some((e) => e.isDirectory())) return 1;
    process.stdout.write(`${EXAMPLES.length} examples written\n`);
    return 0;
  }

  const problems = [];
  for (const [name, args] of EXAMPLES) {
    const file = join(dir, `${name}.json`);
    if (!existsSync(file)) {
      problems.push(`missing: ${name}.json`);
      continue;
    }
    if (readFileSync(file, 'utf8') !== run(name, args)) problems.push(`out of date: ${name}.json`);
  }
  // A stray file is not one of the examples: it is named, but the summary counts it apart (issue #113).
  for (const f of stale) problems.push(`not in the list: ${f}`);
  if (problems.length > 0) {
    for (const p of problems) process.stdout.write(`${p}\n`);
    const off = problems.length - stale.length;
    const parts = [];
    if (off > 0) parts.push(`${off} of ${EXAMPLES.length} examples do not match`);
    if (stale.length > 0) parts.push(`${stale.length} ${stale.length === 1 ? 'file is' : 'files are'} not in the list`);
    process.stdout.write(`${parts.join(', ')}; run node scripts/export-examples.mjs\n`);
    return 1;
  }
  process.stdout.write(`${EXAMPLES.length} examples match\n`);
  return 0;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exitCode = main(process.argv.slice(2));
}
