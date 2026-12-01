import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));

function sim(...args) {
  return spawnSync(process.execPath, ['scripts/sim.mjs', ...args], { cwd: ROOT, encoding: 'utf8' });
}

// The sim's contract for invalid input: exit status 2, one "sim: " line on stderr, nothing on stdout.
function assertInvalid(run, message) {
  assert.equal(run.status, 2, run.stderr);
  assert.equal(run.stdout, '');
  assert.match(run.stderr, /^sim: [^\n]*\n$/);
  assert.match(run.stderr, message);
}

const PLAN = ['--start', '1,2,3,4,5', '--schedule', 'equal'];

// #206: from about 300 players the planner overflowed the stack and the sim printed a stack trace with exit 1.
test('more players than the limit is invalid input, not a crash', () => {
  for (const players of ['21', '400', '100000']) {
    assertInvalid(sim('plan', '--players', players, ...PLAN), /^sim: --players must be 20 or fewer\n$/);
    assertInvalid(sim('match', '--players', players, ...PLAN), /^sim: --players must be 20 or fewer\n$/);
  }
});

test('the limit itself is allowed', () => {
  const run = sim('plan', '--players', '20', ...PLAN);
  assert.equal(run.status, 0, run.stderr);
  assert.equal(JSON.parse(run.stdout).grid[0].length, 5);
});

// #206: a typo such as --sede for --seed was ignored, and the plan used the default seed without a word.
test('an unknown option is invalid input for every command', () => {
  assertInvalid(sim('plan', '--players', '10', ...PLAN, '--sede', '7'), /^sim: unknown option --sede for plan: /);
  assertInvalid(sim('match', '--players', '10', ...PLAN, '--action', 'wissel'), /^sim: unknown option --action for match: /);
  assertInvalid(sim('history', '--history', 'scripts/fixtures/history-sample.json', '--players', '10'),
    /^sim: unknown option --players for history: /);
  // An unknown option without a value says it is unknown, not that it needs a value.
  assertInvalid(sim('plan', '--players', '10', ...PLAN, '--sede'), /^sim: unknown option --sede for plan: /);
  // A name every object inherits is no option either (#122 was the same trap for --schedule).
  for (const name of ['constructor', 'toString', '__proto__']) {
    assertInvalid(sim('plan', '--players', '10', ...PLAN, `--${name}`, '1'), new RegExp(`^sim: unknown option --${name} for plan: `));
  }
});

test('the options each command documents are still taken', () => {
  const history = ['--history', 'scripts/fixtures/history-catchup.json'];
  const plan = sim('plan', '--players', '12', ...PLAN, '--seed', '2', '--swap', '6,7', ...history, '--use-history', '--json');
  assert.equal(plan.status, 0, plan.stderr);
  const match = sim('match', '--players', '12', ...PLAN, '--seed', '2', '--swap', '6,7', ...history, '--use-history',
    '--actions', 'wissel', '--json');
  assert.equal(match.status, 0, match.stderr);
  const summary = sim('history', ...history, '--json');
  assert.equal(summary.status, 0, summary.stderr);
});
