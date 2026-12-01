import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// Colour contrast read straight from styles.css, so a change that drops a shirt number on a highlighted background
// under WCAG 2.2 1.4.3 (4.5:1 for text under 18.66 px bold or 24 px) fails here instead of in a bug hunt (#204).
//
// There is no CSS parser in the project (and no npm dependencies), so the check reads a strict subset of CSS and
// refuses, with a message, anything outside it rather than skipping it:
// - comments; plain rules `selectors { declarations }` at the top level, with no nested blocks;
// - `:root { … }` blocks with the light tokens, and one `@media (prefers-color-scheme: dark) { :root { … } }` block
//   that holds only `:root` and only custom properties (the dark tokens);
// - no other at-rule, no `!important`, and no custom property set anywhere but `:root`.
// Later declarations win over earlier ones, as in the cascade. A rule that sets `color` on a `.number` is accounted
// for only when it is the plain `.number`, a `<--selected background> .number`, or one on the overview (`.overview …`),
// whose cells never sit on a --selected background; any other one is refused, because the check cannot tell which
// numbers it reaches.
const SOURCE = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const DARK = '@media (prefers-color-scheme: dark)';

class Refused extends Error {}
const refuse = (message) => { throw new Refused(`styles.css is outside the subset styles.test.js reads: ${message}`); };

// Splits `text` at `sep` outside strings and parentheses.
function splitTop(text, sep) {
  const parts = [];
  let depth = 0; let quote = null; let start = 0;
  for (let i = 0; i < text.length; i += 1) {
    const c = text[i];
    if (quote) { if (c === '\\') i += 1; else if (c === quote) quote = null; }
    else if (c === '"' || c === "'") quote = c;
    else if (c === '(') depth += 1;
    else if (c === ')') depth -= 1;
    else if (c === sep && depth === 0) { parts.push(text.slice(start, i)); start = i + 1; }
  }
  if (quote || depth !== 0) refuse('an unclosed string or parenthesis');
  parts.push(text.slice(start));
  return parts;
}

// Blocks at one level: [{ prelude, body }], where body is the raw text between the braces.
function blocks(text) {
  const out = [];
  let i = 0;
  while (i < text.length) {
    const open = text.indexOf('{', i);
    const rest = (open === -1 ? text.slice(i) : text.slice(i, open)).trim();
    if (open === -1) { if (rest) refuse(`text outside a block: "${rest.slice(0, 40)}"`); break; }
    if (rest.includes(';') || rest.includes('}')) refuse(`a statement outside a block near "${rest.slice(0, 40)}"`);
    let depth = 1; let quote = null; let j = open + 1;
    for (; j < text.length && depth > 0; j += 1) {
      const c = text[j];
      if (quote) { if (c === '\\') j += 1; else if (c === quote) quote = null; }
      else if (c === '"' || c === "'") quote = c;
      else if (c === '{') depth += 1;
      else if (c === '}') depth -= 1;
    }
    if (depth !== 0) refuse(`an unclosed block after "${rest.slice(0, 40)}"`);
    out.push({ prelude: rest.replace(/\s+/g, ' '), body: text.slice(open + 1, j - 1) });
    i = j;
  }
  return out;
}

function declarations(body, where) {
  if (body.includes('{')) refuse(`a nested block inside "${where}"`);
  return splitTop(body, ';').map((d) => d.trim()).filter(Boolean).map((d) => {
    const colon = d.indexOf(':');
    if (colon < 1) refuse(`"${d}" in "${where}" is not a declaration`);
    const value = d.slice(colon + 1).trim();
    if (/!\s*important/i.test(value)) refuse(`!important in "${where}"`);
    // CSS property names are case-insensitive (COLOR is color); custom properties (--name) are case-sensitive.
    const name = d.slice(0, colon).trim();
    return [name.startsWith('--') ? name : name.toLowerCase(), value];
  });
}

// { light, dark, rules }: the tokens of each mode, later ones winning, and the plain rules in source order as
// { selectors, decls }.
function readStyles(source) {
  const css = source.replace(/\/\*[\s\S]*?\*\//g, '');
  if (css.includes('/*')) refuse('an unclosed comment');
  const light = {}; const darkOwn = {}; const rules = [];
  let darkBlocks = 0;
  for (const { prelude, body } of blocks(css)) {
    if (prelude.startsWith('@')) {
      if (prelude !== DARK) refuse(`the at-rule "${prelude}"`);
      darkBlocks += 1;
      for (const inner of blocks(body)) {
        if (inner.prelude !== ':root') {
          refuse(`"${inner.prelude}" inside ${DARK}; only :root with the dark tokens is read there`);
        }
        for (const [prop, value] of declarations(inner.body, `${DARK} :root`)) {
          if (!prop.startsWith('--')) refuse(`"${prop}" inside ${DARK} :root; only custom properties are read there`);
          darkOwn[prop] = value;
        }
      }
    } else if (prelude === ':root') {
      for (const [prop, value] of declarations(body, ':root')) if (prop.startsWith('--')) light[prop] = value;
    } else {
      const selectors = splitTop(prelude, ',').map((s) => s.trim());
      if (selectors.some((s) => !s)) refuse(`an empty selector in "${prelude}"`);
      const decls = declarations(body, prelude);
      const custom = decls.find(([prop]) => prop.startsWith('--'));
      if (custom) refuse(`the custom property ${custom[0]} set on "${prelude}"; tokens live only in :root`);
      rules.push({ selectors, decls });
    }
  }
  if (darkBlocks > 1) refuse(`${DARK} appears ${darkBlocks} times; keep the dark tokens in one block`);
  return { light, dark: { ...light, ...darkOwn }, rules };
}

// The value of a colour in one mode: var() is followed through that mode's tokens to a #rrggbb.
function resolve(value, mode) {
  for (let i = 0; i < 10; i += 1) {
    const ref = value.match(/^var\((--[a-z-]+)\)$/);
    if (!ref) break;
    if (!(ref[1] in mode)) refuse(`${ref[1]} is not defined`);
    value = mode[ref[1]];
  }
  if (!/^#[0-9a-f]{6}$/.test(value)) refuse(`the colour "${value}" is not a #rrggbb or a var() leading to one`);
  return value;
}

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
function contrast(a, b) {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

// The last value of `prop` among rules whose selector list holds one of `selectors`.
function lastValue(rules, selectors, prop) {
  let found;
  for (const rule of rules) {
    if (!rule.selectors.some((s) => selectors.includes(s))) continue;
    for (const [p, v] of rule.decls) if (p === prop) found = v;
  }
  return found;
}

// Every shirt number on a --selected background, with its ratio in each mode: [{ host, mode, ratio }].
function numbersOnSelected(styles) {
  const { rules } = styles;
  const hosts = rules.flatMap(({ selectors, decls }) =>
    decls.some(([p, v]) => /^background(-color)?$/.test(p) && /var\(--selected\)/.test(v)) ? selectors : []);
  if (!hosts.length) refuse('no rule has a --selected background');
  // `.plan tr.selected th, .plan tr.selected td` colour the cells; a number sits in a cell of that row.
  const numberSelectors = (host) => [...new Set([`${host} .number`, `${host.replace(/ (th|td)$/, '')} .number`])];
  const accounted = new Set(['.number', ...hosts.flatMap(numberSelectors)]);
  for (const { selectors, decls } of rules) {
    if (!decls.some(([p]) => p === 'color')) continue;
    for (const s of selectors) {
      const key = s.split(/[\s>+~]+/).pop();
      if (!/\.number(?![\w-])/.test(key) || accounted.has(s) || s.startsWith('.overview ')) continue;
      refuse(`"${s}" colours a .number in a way the check cannot place; add it to the check or use a --selected host`);
    }
  }
  const plain = lastValue(rules, ['.number'], 'color');
  if (!plain) refuse('.number has no colour');
  const out = [];
  for (const host of hosts) {
    const colour = lastValue(rules, numberSelectors(host), 'color') ?? plain;
    for (const [mode, tokens] of [['light', styles.light], ['dark', styles.dark]]) {
      out.push({ host, mode, ratio: contrast(resolve(colour, tokens), resolve('var(--selected)', tokens)) });
    }
  }
  return out;
}

function assertNumbersReadable(source) {
  for (const { host, mode, ratio } of numbersOnSelected(readStyles(source))) {
    assert.ok(ratio >= 4.5, `${mode}: a .number in ${host} is ${ratio.toFixed(2)}:1 on --selected, needs 4.5:1`);
  }
}

test('contrast: the WCAG formula gives the known ratios', () => {
  assert.equal(contrast('#000000', '#ffffff').toFixed(2), '21.00');
  assert.equal(contrast('#a0a8b3', '#4a4220').toFixed(2), '4.18', 'the pair #204 measured in the page');
});

test('styles: a shirt number on every --selected background reaches 4.5:1 in light and dark mode (#204)', () => {
  const found = numbersOnSelected(readStyles(SOURCE));
  for (const host of ['.roster li.editing', '.plan tr.selected th', '.zone-note', 'button.chip[aria-pressed="true"]']) {
    assert.ok(found.some((f) => f.host === host), `the check finds ${host}`);
  }
  assertNumbersReadable(SOURCE);
});

test('styles: the light-mode colours stay as they were (#204)', () => {
  const { light, rules } = readStyles(SOURCE);
  assert.equal(resolve('var(--muted)', light), '#5b6470');
  assert.equal(resolve('var(--selected)', light), '#fff3c4');
  assert.equal(resolve('var(--number-on-selected)', light), '#5b6470', 'light mode keeps --muted for these numbers');
  assert.equal(lastValue(rules, ['.number'], 'color'), 'var(--muted)');
});

const BASE = `
:root { --muted: #5b6470; --selected: #fff3c4; color-scheme: light dark; }
${DARK} { :root { --muted: #a0a8b3; --selected: #4a4220; --n: #b4bbc5; } }
.number { color: var(--muted); }
.zone-note { background: var(--selected); }
`;

test('styles check: reads the supported subset, later rules and tokens winning', () => {
  // Dark --muted on --selected is 4.18:1, so the base alone fails in dark mode and passes in light mode.
  assert.throws(() => assertNumbersReadable(BASE), /dark: a \.number in \.zone-note is 4\.18:1/);
  assert.throws(() => assertNumbersReadable(`${BASE}.zone-note .number { color: var(--n); }`), /--n is not defined/,
    'a token set only in dark mode has no light value');
});

test('styles check: a later rule overrides an earlier one, both ways', () => {
  const fixed = BASE.replace('--selected: #fff3c4;', '--selected: #fff3c4; --n: #5b6470;');
  assertNumbersReadable(`${fixed}.zone-note .number { color: var(--n); }`);
  assert.throws(() => assertNumbersReadable(`${fixed}.zone-note .number { color: var(--n); }\n.zone-note .number { color: var(--muted); }`),
    /dark: a \.number in \.zone-note is 4\.18:1/, 'a later rule for the same number wins');
  assert.throws(() => assertNumbersReadable(`${fixed}.zone-note .number { color: var(--n); }\n${DARK} { :root { --n: #a0a8b3; } }`),
    Refused, 'a second dark block is refused');
  assert.throws(() => assertNumbersReadable(`${fixed}.zone-note .number { color: var(--n); }\n:root { --n: #777777; }`),
    /light: a \.number in \.zone-note is/, 'a later :root token wins');
  assert.throws(() => assertNumbersReadable(`${fixed}.zone-note .number { color: var(--n); }\n.zone-note .number { COLOR: var(--muted); }`),
    /dark: a \.number in \.zone-note is 4\.18:1/, 'a property name in capitals is the same property (re-review P3 on #212)');
});

test('styles check: refuses what it cannot account for, with a message', () => {
  const fixed = BASE.replace('--selected: #fff3c4;', '--selected: #fff3c4; --n: #5b6470;') + '.zone-note .number { color: var(--n); }\n';
  const refused = {
    // The review's repro on #212: a dark-mode override of a number on a --selected background.
    'a rule inside the dark block': `${DARK} { .zone-note .number { color: var(--muted); } }`,
    'a non-token inside dark :root': `${DARK} { :root { color: #ffffff; } }`,
    'another at-rule': '@media (min-width: 600px) { .zone-note .number { color: var(--muted); } }',
    '@supports': '@supports (color: red) { .number { color: red; } }',
    '!important': '.number { color: var(--muted) !important; }',
    'a token set outside :root': '.zone-note { --n: #a0a8b3; }',
    'an unplaced .number colour': '.zone-note p .number { color: var(--muted); }',
    'a nested block': '.zone-note { .number { color: var(--muted); } }',
    'a colour that is not a token or #rrggbb': '.zone-note .number { color: rgb(1, 2, 3); }',
    'an undefined token': '.zone-note .number { color: var(--nope); }',
    'an unclosed block': '.zone-note .number { color: var(--n);',
    'a stray statement': '@import "other.css";',
  };
  for (const [what, tail] of Object.entries(refused)) {
    assert.throws(() => assertNumbersReadable(fixed + tail), Refused, what);
  }
  assert.throws(() => assertNumbersReadable(`${SOURCE}\n${DARK} { .zone-note .number { color: var(--muted); } }\n`),
    /inside @media \(prefers-color-scheme: dark\); only :root/, 'the real stylesheet with the review\'s repro appended');
});
