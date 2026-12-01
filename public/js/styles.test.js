import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// Colour contrast read straight from styles.css, so a token change that drops a pair under WCAG 2.2 1.4.3 (4.5:1 for
// text under 18.66 px bold or 24 px) fails here instead of in a bug hunt.
const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');

function tokens(block) {
  return Object.fromEntries([...block.matchAll(/(--[a-z-]+):\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]));
}
const light = tokens(css.match(/(?:^|\n):root\s*\{([^}]*)\}/)[1]);
const dark = { ...light, ...tokens(css.match(/@media \(prefers-color-scheme: dark\)\s*\{\s*:root\s*\{([^}]*)\}/)[1]) };

// The value of a colour in one mode: var() is followed through that mode's tokens to a #rrggbb.
function resolve(value, mode) {
  for (let i = 0; i < 10; i += 1) {
    const ref = value.match(/^var\((--[a-z-]+)\)$/);
    if (!ref) break;
    assert.ok(ref[1] in mode, `${ref[1]} is defined`);
    value = mode[ref[1]];
  }
  assert.match(value, /^#[0-9a-f]{6}$/, `a #rrggbb colour, not ${value}`);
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

// Top-level rules (outside @media) as [selectors, declarations].
const rules = [...css.replace(/@media[^{]*\{(?:[^{}]*\{[^}]*\})*\s*\}/g, '').matchAll(/([^{}]+)\{([^}]*)\}/g)]
  .map((m) => [m[1].split(',').map((s) => s.trim().replace(/\s+/g, ' ')), m[2]]);
function colourOf(selector) {
  const rule = rules.find(([sels, body]) => sels.includes(selector) && /(?:^|;)\s*color:/.test(body));
  return rule && rule[1].match(/(?:^|;)\s*color:\s*([^;]+);/)[1].trim();
}

test('contrast: the WCAG formula gives the known ratios', () => {
  assert.equal(contrast('#000000', '#ffffff').toFixed(2), '21.00');
  assert.equal(contrast('#a0a8b3', '#4a4220').toFixed(2), '4.18', 'the pair #204 measured in the page');
});

test('styles: a shirt number on every --selected background reaches 4.5:1 in light and dark mode (#204)', () => {
  const selected = rules.filter(([, body]) => /background:\s*var\(--selected\)/.test(body)).flatMap(([sels]) => sels);
  assert.ok(['.roster li.editing', '.zone-note', 'button.chip[aria-pressed="true"]'].every((s) => selected.includes(s)),
    `the scan finds the --selected backgrounds: ${selected.join(', ')}`);
  const plain = colourOf('.number');
  assert.ok(plain, '.number has a colour');
  for (const sel of selected) {
    // `.plan tr.selected th, .plan tr.selected td` colour the cells; the number sits in the row.
    const host = sel.replace(/ (th|td)$/, '');
    const colour = colourOf(`${host} .number`) ?? plain;
    for (const [name, mode] of [['light', light], ['dark', dark]]) {
      const ratio = contrast(resolve(colour, mode), resolve('var(--selected)', mode));
      assert.ok(ratio >= 4.5, `${name}: ${host} .number is ${ratio.toFixed(2)}:1 on --selected, needs 4.5:1`);
    }
  }
});

test('styles: the light-mode colours stay as they were (#204)', () => {
  assert.equal(resolve('var(--muted)', light), '#5b6470');
  assert.equal(resolve('var(--selected)', light), '#fff3c4');
  assert.equal(resolve('var(--number-on-selected)', light), resolve('var(--muted)', light),
    'light mode keeps --muted for numbers on --selected');
  assert.equal(colourOf('.number'), 'var(--muted)');
});
