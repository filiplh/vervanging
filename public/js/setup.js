// Roster and match setup screens (docs/PLAN.md decisions #7, #14, #19, #20).
// Roster entries carry a stable numeric id; the planner works with those ids, the screen shows names and numbers.

import { makePlan, swapPlayers, planStats, PlanError, ON_COURT, SCHEDULES } from './planner.js';
import { normaliseHistory, clearHistory, catchUp, seasonSummary } from './history.js';
// live.js imports this module too. The cycle is safe: neither module uses the other's bindings while it loads, only
// inside functions that run later.
import { restoreMatch } from './live.js';

export const MAX_PLAYERS = 15;
const MAX_NAME = 20;

// ---------- pure helpers (no DOM) ----------

// A roster read from the store, cleaned so a damaged value never breaks the screen.
export function normaliseRoster(raw) {
  const players = [];
  const seen = new Set();
  for (const p of Array.isArray(raw?.players) ? raw.players : []) {
    if (!Number.isInteger(p?.id) || seen.has(p.id)) continue;
    if (typeof p.name !== 'string' || !p.name.trim() || typeof p.number !== 'string' || !/^\d{1,2}$/.test(p.number)) continue;
    seen.add(p.id);
    players.push({ id: p.id, name: p.name, number: p.number });
  }
  const maxId = players.reduce((m, p) => Math.max(m, p.id), 0);
  const nextId = Number.isInteger(raw?.nextId) && raw.nextId > maxId ? raw.nextId : maxId + 1;
  return { nextId, players: players.slice(0, MAX_PLAYERS) };
}

export function byNumber(a, b) {
  return Number(a.number) - Number(b.number) || a.number.length - b.number.length || a.name.localeCompare(b.name, 'nl');
}

// Two shirt numbers are the same when they are equal as typed, or when one is the other with a leading zero
// (7 = 07). 0 and 00 stay two numbers (FIBA allows both; owner's decision of 2026-12-01, #213).
export function sameNumber(a, b) {
  return a === b || (Number(a) === Number(b) && Number(a) !== 0);
}

// A Dutch error message for the entry, or null when it can be saved. `editingId` is the player being edited.
export function checkPlayer(roster, { name, number }, editingId = null) {
  if (editingId == null && roster.players.length >= MAX_PLAYERS) return `Maximaal ${MAX_PLAYERS} spelers.`;
  if (!name) return 'Vul een voornaam in.';
  if (name.length > MAX_NAME) return `Een voornaam heeft hoogstens ${MAX_NAME} tekens.`;
  if (!/^\d{1,2}$/.test(number)) return 'Vul een rugnummer van 0 tot 99 in.';
  // A roster stored before #213 may hold both 7 and 07: editing one of them without changing its number stays allowed.
  const unchanged = editingId != null && roster.players.some((p) => p.id === editingId && p.number === number);
  const clashes = unchanged ? (a, b) => a === b : sameNumber;
  const taken = roster.players.find((p) => clashes(p.number, number) && p.id !== editingId);
  if (taken) return `Rugnummer ${number} is al van ${taken.name}.`;
  return null;
}

export function addPlayer(roster, { name, number }) {
  return { nextId: roster.nextId + 1, players: [...roster.players, { id: roster.nextId, name, number }] };
}

export function editPlayer(roster, id, { name, number }) {
  return { ...roster, players: roster.players.map((p) => (p.id === id ? { id, name, number } : p)) };
}

export function removePlayer(roster, id) {
  return { ...roster, players: roster.players.filter((p) => p.id !== id) };
}

// The last attendance read from the store: a list of player ids, or null when there is none or it is damaged.
export function normaliseAttendance(raw) {
  return Array.isArray(raw) ? raw.filter((id) => Number.isInteger(id)) : null;
}

// Who is ticked present when setup opens: the last match's selection, or everyone when there is none yet.
export function initialAttendance(roster, raw) {
  const ids = roster.players.map((p) => p.id);
  const last = normaliseAttendance(raw);
  if (!last) return ids;
  return ids.filter((id) => last.includes(id));
}

// Who is in the basisvijf when setup opens (#56, P3-4 in docs/spikes/2026-ui-review.md): the last started match's
// basisvijf, read from the saved match setup, keeping only the players ticked present now (`presentIds`, already
// limited to the roster, so a deleted player drops out). Fewer than five left: those, and the coach picks the rest.
// No saved setup yet (the first match) or a damaged one: nobody.
export function initialStartingFive(presentIds, rawSetup) {
  const last = normaliseMatchSetup(rawSetup)?.startingFive ?? [];
  const present = new Set(presentIds);
  return last.filter((id) => present.has(id));
}

// A match setup read from the store, or null when it is missing or its shape is damaged, so no screen
// (the live screen, live.js) ever renders from broken data.
export function normaliseMatchSetup(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const { players: rawPlayers, startingFive, plan, schedule, opponent = '', seed, savedAt } = raw;
  if (!Array.isArray(rawPlayers) || !Array.isArray(startingFive) || !Object.hasOwn(SCHEDULES, String(schedule))) return null;
  if (typeof opponent !== 'string') return null;
  const roster = normaliseRoster({ players: rawPlayers });
  if (roster.players.length !== rawPlayers.length || roster.players.length < ON_COURT) return null;
  const ids = new Set(roster.players.map((p) => p.id));
  const isFive = (court) => Array.isArray(court) && court.length === ON_COURT && new Set(court).size === ON_COURT
    && court.every((id) => ids.has(id));
  if (!isFive(startingFive)) return null;
  const { blocks } = SCHEDULES[schedule];
  if (!plan || typeof plan !== 'object' || !Array.isArray(plan.grid) || plan.grid.length !== blocks
    || !plan.grid.every(isFive) || !Array.isArray(plan.start) || !isFive(plan.start)) return null;
  return {
    savedAt: typeof savedAt === 'string' ? savedAt : null,
    opponent,
    schedule,
    seed: Number.isInteger(seed) ? seed : null,
    players: roster.players,
    startingFive: startingFive.slice(),
    plan,
  };
}

export function formatSeconds(seconds) {
  const s = Math.max(0, Math.round(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

// A season total: m:ss, or h:mm:ss from an hour on.
export function formatDuration(seconds) {
  const s = Math.max(0, Math.round(Number.isFinite(seconds) ? seconds : 0));
  if (s < 3600) return formatSeconds(s);
  const m = Math.floor(s / 60) % 60;
  return `${Math.floor(s / 3600)}:${String(m).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
}

// The line above the roster that says what the totals behind each name are (decision #26).
export function seasonNote(matches) {
  if (matches === 0) return 'Speeltijd dit seizoen: nog geen matchen bewaard.';
  return `Speeltijd dit seizoen, over ${matches} bewaarde ${matches === 1 ? 'match' : 'matchen'}.`;
}

export function playerLabel(p) {
  return `#${p.number} ${p.name}`;
}

// True when the live screen (#start) would resume a match that has not ended: a valid saved setup with a saved match
// that has not ended, or with no usable saved match, which restoreMatch starts at block 1. A new Start would replace
// it, so it asks first (P1-2 in docs/spikes/2026-ui-review.md). No setup yet, a damaged one or an ended match: false.
export function hasRunningMatch(store) {
  const setup = normaliseMatchSetup(store.load('matchSetup'));
  return setup != null && !restoreMatch(store, setup).ended;
}

function newSeed() {
  return Math.floor(Math.random() * 0xffffffff) + 1;
}

// ---------- DOM helpers ----------

export function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value == null || value === false) continue;
    if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else if (key === 'className') node.className = value;
    else if (key in node && typeof value !== 'string') node[key] = value;
    else node.setAttribute(key, value === true ? '' : value);
  }
  node.append(...children.flat().filter((c) => c != null && c !== false));
  return node;
}

// Every screen redraws itself whole after each action, which removes the control that had keyboard focus and drops
// focus to the page (#203, WCAG 2.4.3). So each control a keyboard can reach carries a `data-focus` key, the same on
// its redrawn copy, and `redraw` puts focus back on that copy. When the copy is gone or disabled, focus goes to
// `fallback[key]`, else to the keyed control now at the old one's place in the page order (the next one, or the
// last one before it), so it lands on a neighbour, never on the page itself. `screen` names the screen drawing (one
// object per screen opened): a new screen in the same root (Start opens the live screen) carries no focus over.
//
// A node in `nodes` that is already in `root` (the status line, made once per screen) stays in the page instead of
// being taken out and put back, so a screen reader sees its text change and reads it out (⚠ not tried with VoiceOver).
const screens = new WeakMap();

export function redraw(root, nodes, { screen = null, fallback = {} } = {}) {
  const sameScreen = screens.has(root) && screens.get(root) === screen;
  screens.set(root, screen);
  const active = globalThis.document?.activeElement;
  const index = sameScreen ? focusables(root).indexOf(active) : -1;
  const key = index >= 0 ? active.getAttribute('data-focus') : null;

  const keep = new Set(nodes);
  for (const child of [...root.childNodes]) if (!keep.has(child)) root.removeChild(child);
  nodes.forEach((node, i) => { if (root.childNodes[i] !== node) root.insertBefore(node, root.childNodes[i] ?? null); });

  if (key == null) return;
  const after = focusables(root);
  const usable = (node) => node != null && !node.disabled;
  const target = [key, fallback[key]].map((k) => after.find((node) => node.getAttribute('data-focus') === k)).find(usable)
    ?? after.slice(index).find(usable) ?? after.slice(0, index).reverse().find(usable);
  target?.focus();
}

function focusables(root) {
  return [...root.querySelectorAll('[data-focus]')];
}

// Focuses the control with this `data-focus` key, when it is there.
export function focusOn(root, key) {
  focusables(root).find((node) => node.getAttribute('data-focus') === key)?.focus();
}

// ---------- roster screen ----------

export function rosterScreen(root, { store }) {
  let roster = normaliseRoster(store.load('roster'));
  // Season totals from the team history (decision #26); "Wis geschiedenis" on the Match screen resets them.
  const season = seasonSummary(normaliseHistory(store.load('history')));
  let editingId = null;
  let message = '';
  const screen = {};
  // One status line for the screen, kept in the page so a screen reader reads out each new message (#203).
  const messageLine = el('p', { className: 'message', role: 'alert' });

  function persist(next) {
    roster = next;
    if (!store.save('roster', roster)) message = 'Opslaan lukte niet: de browser weigert opslag.';
  }

  function submit(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const entry = { name: form.elements.name.value.trim(), number: form.elements.number.value.trim() };
    const error = checkPlayer(roster, entry, editingId);
    if (error) {
      message = error;
      render(form.elements.name.value, form.elements.number.value);
      return;
    }
    message = '';
    persist(editingId == null ? addPlayer(roster, entry) : editPlayer(roster, editingId, entry));
    editingId = null;
    render();
    focusOn(root, 'name'); // ready for the next player (#203)
  }

  function remove(p) {
    if (!window.confirm(`${playerLabel(p)} verwijderen?`)) return;
    if (editingId === p.id) editingId = null;
    message = '';
    persist(removePlayer(roster, p.id));
    render();
  }

  function cancelEdit() {
    const id = editingId;
    editingId = null;
    message = '';
    render(undefined, undefined, { cancel: `edit-${id}` }); // back to the player's Wijzig
  }

  function render(nameDraft, numberDraft, fallback = {}) {
    const editing = roster.players.find((p) => p.id === editingId) ?? null;
    const full = !editing && roster.players.length >= MAX_PLAYERS;
    const form = full
      ? el('p', { className: 'note' }, `Maximaal ${MAX_PLAYERS} spelers. Verwijder eerst een speler om er een toe te voegen.`)
      : el('form', { className: 'player-form', onsubmit: submit, novalidate: true },
        el('label', { className: 'field field-name' }, 'Voornaam',
          // autocorrect and spellcheck off so a phone keeps names such as Fien or Lien as typed (⚠ iOS not tried on a device).
          el('input', { name: 'name', type: 'text', autocomplete: 'off', autocapitalize: 'words', autocorrect: 'off',
            spellcheck: 'false', maxlength: String(MAX_NAME), 'data-focus': 'name',
            value: nameDraft ?? editing?.name ?? '' })),
        el('label', { className: 'field field-number' }, 'Rugnummer',
          el('input', { name: 'number', type: 'text', inputmode: 'numeric', pattern: '[0-9]*', maxlength: '2', autocomplete: 'off',
            'data-focus': 'number', value: numberDraft ?? editing?.number ?? '' })),
        el('div', { className: 'form-actions' },
          el('button', { type: 'submit', className: 'primary', 'data-focus': 'submit' }, editing ? 'Bewaren' : 'Toevoegen'),
          editing && el('button', { type: 'button', 'data-focus': 'cancel', onclick: cancelEdit }, 'Annuleren')));

    const list = roster.players.length === 0
      ? el('p', { className: 'note' }, 'Nog geen spelers. Voeg je spelers toe met voornaam en rugnummer.')
      : el('ul', { className: 'roster' }, roster.players.slice().sort(byNumber).map((p) =>
        el('li', { className: p.id === editingId ? 'editing' : null },
          // The season total sits under the name, so a long name keeps the width beside the buttons (#60). ⚠ The owner chose
          // the "min" suffix; putting it under the name rather than beside it is to be confirmed.
          el('span', { className: 'player-cell' },
            el('span', { className: 'player' }, el('span', { className: 'number' }, `#${p.number}`), ' ', p.name),
            el('span', { className: 'season-total' },
              el('span', { className: 'visually-hidden' }, 'speeltijd '), `${formatDuration(season.totals[String(p.id)] ?? 0)} min`)),
          // Each per-player button names its player for screen readers, so a list of buttons can be told apart (#205);
          // the visible word stays as it is.
          el('button', { type: 'button', 'aria-label': `Wijzig ${playerLabel(p)}`, 'data-focus': `edit-${p.id}`, onclick: () => { editingId = p.id; message = ''; render(); } }, 'Wijzig'),
          el('button', { type: 'button', className: 'danger', 'aria-label': `Verwijder ${playerLabel(p)}`, 'data-focus': `remove-${p.id}`, onclick: () => remove(p) }, 'Verwijder'))));

    messageLine.replaceChildren(message);
    redraw(root, [
      el('h1', {}, 'Spelers ', el('span', { className: 'count' }, `${roster.players.length} van ${MAX_PLAYERS}`)),
      form,
      messageLine,
      ...(roster.players.length > 0 ? [el('p', { className: 'note season-note' }, seasonNote(season.matches))] : []),
      list,
    ], { screen, fallback });
    if (editing || nameDraft != null) focusOn(root, 'name');
  }

  render();
}

// ---------- match setup screen ----------

// ---------- home-screen hint ----------

// True when the app runs from the home screen (installed): iOS sets navigator.standalone, other browsers match the
// display-mode media query of the manifest's "standalone".
export function isInstalled(env = globalThis) {
  if (env.navigator?.standalone === true) return true;
  try {
    return env.matchMedia?.('(display-mode: standalone)')?.matches === true;
  } catch {
    return false;
  }
}

// Shown on the match setup screen in a browser tab: on the home screen the app opens without internet and the browser
// keeps its saved data (⚠ iOS Safari may clear the data of a site that is not on the home screen; see docs/PLAN.md ›
// Risks). "Begrepen" calls `onDismiss`; `failed` adds a line when saving that choice did not work (#57).
export function installHint({ onDismiss, failed = false } = {}) {
  return el('p', { className: 'note install-hint' },
    'Tip: zet Vervanging op je beginscherm (in Safari: Deel › Zet op beginscherm). ',
    'Dan werkt de app ook zonder internet en blijven je spelers en geschiedenis bewaard.',
    failed && el('span', { className: 'message', role: 'alert' }, 'Opslaan lukte niet: de browser weigert opslag.'),
    onDismiss && el('button', { type: 'button', 'data-focus': 'tip', onclick: onDismiss }, 'Begrepen'));
}

export function setupScreen(root, { store, onStart, installed = isInstalled() }) {
  const screen = {};
  const roster = normaliseRoster(store.load('roster'));
  const players = roster.players.slice().sort(byNumber);
  const byId = new Map(players.map((p) => [p.id, p]));
  const present = new Set(initialAttendance(roster, store.load('attendance')));
  let start = initialStartingFive([...present], store.load('matchSetup'));
  let schedule = 'equal';
  let opponent = '';
  let seed = newSeed();
  let history = normaliseHistory(store.load('history'));
  let plan = null;
  let selected = null;
  let message = '';
  const SAVE_FAILED = 'Opslaan lukte niet: de browser weigert opslag.';
  // The tip stays hidden once dismissed on this device; a save that fails keeps it shown, so nothing is lost (#57).
  let showTip = !installed && store.load('installTip') !== true;
  let tipFailed = false;

  function dismissTip() {
    if (store.save('installTip', true)) showTip = false;
    else tipFailed = true;
    render();
  }

  function replan() {
    selected = null;
    plan = null;
    if (start.length !== ON_COURT || present.size < ON_COURT) return;
    try {
      const ids = players.filter((p) => present.has(p.id)).map((p) => p.id);
      const { priority, moves } = history.useHistory
        ? catchUp(history, ids, SCHEDULES[schedule], seed) : { priority: [], moves: [] };
      plan = makePlan({ players: ids, start, schedule, seed, extraPriority: priority, moves });
    } catch (error) {
      if (!(error instanceof PlanError)) throw error;
      message = 'Er kon geen plan gemaakt worden. Probeer „Ander plan”.';
    }
  }

  function togglePresent(id) {
    if (present.has(id)) {
      present.delete(id);
      start = start.filter((s) => s !== id);
    } else {
      present.add(id);
    }
    message = '';
    replan();
    render();
  }

  function toggleStart(id) {
    if (start.includes(id)) start = start.filter((s) => s !== id);
    else if (start.length < ON_COURT && present.has(id)) start = [...start, id];
    message = '';
    replan();
    render();
  }

  // A player as the plan grid writes them: "#4 Lotte".
  const label = (id) => `#${byId.get(id).number} ${byId.get(id).name}`;

  // Why the planner refuses a swap, in Dutch, to follow "kan niet: " (#58). From the grid only the first case can
  // happen; the second covers the planner's other refusals (a player not in the plan, the same player twice).
  function swapRefusal(a, b) {
    if (plan.start.includes(a) !== plan.start.includes(b)) return 'de ene staat in de basisvijf en de andere niet';
    return 'die ruil past niet in het plan';
  }

  // A failed save stays on screen over the swap prompts (#58), so the coach still sees that nothing was stored.
  function swapMessage(text) {
    if (message !== SAVE_FAILED) message = text;
  }

  function tapRow(id) {
    if (selected == null) {
      selected = id;
      swapMessage(`${label(id)} gekozen. Tik de speler aan om mee te ruilen.`);
    } else if (selected === id) {
      selected = null;
      swapMessage('');
    } else {
      try {
        plan = swapPlayers(plan, selected, id);
        message = `${byId.get(selected).name} en ${byId.get(id).name} geruild.`;
      } catch (error) {
        if (!(error instanceof PlanError)) throw error;
        swapMessage(`Wissel ${label(selected)} en ${label(id)} kan niet: ${swapRefusal(selected, id)}.`);
      }
      selected = null;
    }
    render();
  }

  // The switch and "Wis geschiedenis" (decision #10). The switch is remembered with the history. True when saved.
  function saveHistory(next) {
    history = next;
    const ok = store.save('history', history);
    if (!ok) message = SAVE_FAILED;
    return ok;
  }

  function toggleHistory() {
    message = '';
    saveHistory({ ...history, useHistory: !history.useHistory });
    replan();
    render();
  }

  function wipeHistory() {
    if (!window.confirm('De geschiedenis van alle vorige matchen wissen?')) return;
    message = '';
    if (saveHistory(clearHistory(history, new Date().toISOString()))) message = 'Geschiedenis gewist.';
    replan();
    render();
  }

  function startMatch() {
    // Asked before anything is saved, so a "no" keeps the running match and its setup untouched.
    if (hasRunningMatch(store)
      && !window.confirm('De lopende match stoppen en een nieuwe beginnen?')) return;
    const setup = {
      savedAt: new Date().toISOString(),
      opponent: opponent.trim(),
      schedule,
      seed,
      players: players.filter((p) => present.has(p.id)),
      startingFive: plan.start.slice(),
      plan,
    };
    const ok = store.save('matchSetup', setup) && store.save('attendance', [...present]);
    if (!ok) {
      message = SAVE_FAILED;
      render();
      return;
    }
    onStart(setup);
  }

  function attendanceSection() {
    return el('section', { 'aria-labelledby': 'h-attendance' },
      el('h2', { id: 'h-attendance' }, 'Aanwezig en basisvijf'),
      el('p', { className: 'note' },
        `Aanwezig: ${present.size} · Basisvijf: ${start.length} van ${ON_COURT}`),
      el('ul', { className: 'attendance' }, players.map((p) => {
        const isPresent = present.has(p.id);
        const inStart = start.includes(p.id);
        return el('li', {},
          el('label', { className: 'check' },
            el('input', { type: 'checkbox', checked: isPresent, 'data-focus': `present-${p.id}`, onchange: () => togglePresent(p.id) }),
            el('span', { className: 'player' }, el('span', { className: 'number' }, `#${p.number}`), ' ', p.name)),
          el('button', {
            type: 'button',
            className: inStart ? 'toggle on' : 'toggle',
            'aria-pressed': inStart ? 'true' : 'false',
            'aria-label': `Basis ${playerLabel(p)}`, // names the player for screen readers (#205)
            disabled: !isPresent || (!inStart && start.length >= ON_COURT),
            'data-focus': `start-${p.id}`,
            onclick: () => toggleStart(p.id),
          }, 'Basis'));
      })));
  }

  function scheduleSection() {
    const option = (value, text) => el('label', { className: 'choice' },
      el('input', { type: 'radio', name: 'schedule', value, checked: schedule === value, 'data-focus': `schedule-${value}`,
        onchange: () => { schedule = value; message = ''; replan(); render(); } }),
      el('span', {}, text));
    return el('section', { 'aria-labelledby': 'h-schedule' },
      el('h2', { id: 'h-schedule' }, 'Schema'),
      el('div', { className: 'choices' },
        option('equal', 'Gelijke minuten'),
        option('five', 'Blokken van 5 minuten')));
  }

  function historySection() {
    const count = history.matches.length;
    return el('section', { 'aria-labelledby': 'h-history' },
      el('h2', { id: 'h-history' }, 'Vorige matchen'),
      el('label', { className: 'check' },
        el('input', { type: 'checkbox', name: 'useHistory', checked: history.useHistory, 'data-focus': 'useHistory', onchange: toggleHistory }),
        el('span', {}, 'Houd rekening met vorige matchen')),
      el('p', { className: 'note' }, count === 0
        ? 'Nog geen matchen bewaard.'
        : `${count} ${count === 1 ? 'match' : 'matchen'} bewaard. Aan: de extra blokken gaan naar wie in vorige matchen het minst speelde.`),
      el('div', { className: 'form-actions' },
        el('button', { type: 'button', className: 'danger', disabled: count === 0, 'data-focus': 'wipe', onclick: wipeHistory }, 'Wis geschiedenis')));
  }

  function opponentSection() {
    return el('section', {},
      el('label', { className: 'field' }, 'Tegenstander (niet verplicht)',
        el('input', { type: 'text', autocomplete: 'off', maxlength: '40', value: opponent, 'data-focus': 'opponent',
          oninput: (event) => { opponent = event.target.value; } })));
  }

  function planGrid() {
    const stats = planStats(plan);
    const rows = [...plan.start, ...plan.players.filter((id) => !plan.start.includes(id))]
      .map((id) => byId.get(id));
    const sorted = [...rows.slice(0, ON_COURT).sort(byNumber), ...rows.slice(ON_COURT).sort(byNumber)];
    const quarterStart = (b) => b > 0 && b % plan.blocksPerQuarter === 0;
    return el('table', { className: 'plan' },
      el('caption', { className: 'visually-hidden' }, 'Plan: spelers per blok, met de geplande minuten'),
      el('thead', {}, el('tr', {},
        el('th', { scope: 'col', className: 'name' }, 'Speler'),
        Array.from({ length: plan.blocks }, (_, b) =>
          el('th', { scope: 'col', className: quarterStart(b) ? 'block q' : 'block' }, String(b + 1))),
        el('th', { scope: 'col', className: 'min' }, 'Min'))),
      el('tbody', {}, sorted.map((p, i) => el('tr', {
        className: [i === ON_COURT - 1 ? 'last-start' : '', p.id === selected ? 'selected' : ''].join(' ').trim() || null,
      },
      el('th', { scope: 'row', className: 'name' },
        el('button', { type: 'button', 'aria-pressed': p.id === selected ? 'true' : 'false', 'data-focus': `row-${p.id}`,
          onclick: () => tapRow(p.id) },
          el('span', { className: 'number' }, `#${p.number}`), ' ', p.name)),
      plan.grid.map((court, b) => {
        const on = court.includes(p.id);
        return el('td', { className: ['block', on ? 'on' : '', quarterStart(b) ? 'q' : ''].join(' ').trim() },
          el('span', { className: 'visually-hidden' }, on ? 'speelt' : 'bank'));
      }),
      el('td', { className: 'min' }, formatSeconds(stats.minutes[p.id]))))));
  }

  // The plan section and its status line are made once and stay in the page, so a screen reader reads out each new
  // line (#203); only what is around the status line is redrawn.
  const planBox = el('section', { 'aria-labelledby': 'h-plan' });
  const status = el('p', { className: 'message', role: 'status' });

  function planSection() {
    status.replaceChildren(message);
    const heading = el('h2', { id: 'h-plan' }, 'Plan');
    if (present.size < ON_COURT) {
      redraw(planBox, [heading, el('p', { className: 'note' }, `Vink minstens ${ON_COURT} aanwezige spelers aan.`), status]);
    } else if (!plan) {
      redraw(planBox, [heading,
        el('p', { className: 'note' }, `Kies precies ${ON_COURT} spelers voor de basisvijf om het plan te zien.`), status]);
    } else {
      redraw(planBox, [
        heading,
        el('p', { className: 'note' },
          'Tik twee spelers aan om hun rijen te ruilen: twee van de basisvijf, of twee die er niet in staan.'),
        status,
        planGrid(),
        el('div', { className: 'form-actions' },
          el('button', { type: 'button', 'data-focus': 'replan', onclick: () => { seed = newSeed(); message = ''; replan(); render(); } }, 'Ander plan'),
          el('button', { type: 'button', className: 'primary', 'data-focus': 'start', onclick: startMatch }, 'Start'))]);
    }
    return planBox;
  }

  // While a match is running, the Match tab still opens setup (to restart on purpose), and this leads back to it
  // (P1-2 in docs/spikes/2026-ui-review.md).
  const backToMatch = hasRunningMatch(store)
    && el('a', { className: 'button primary back-to-match', href: '#start', 'data-focus': 'back' }, 'Terug naar de match');

  function render() {
    if (players.length < ON_COURT) {
      redraw(root, [
        el('h1', {}, 'Match'),
        backToMatch,
        el('p', { className: 'note' }, `Voeg eerst minstens ${ON_COURT} spelers toe bij Spelers.`),
        el('a', { className: 'button primary', href: '#spelers', 'data-focus': 'roster' }, 'Naar Spelers'),
        showTip && installHint({ onDismiss: dismissTip, failed: tipFailed })].filter(Boolean), { screen });
      return;
    }
    redraw(root, [
      el('h1', {}, 'Match'),
      backToMatch,
      showTip && installHint({ onDismiss: dismissTip, failed: tipFailed }),
      attendanceSection(),
      scheduleSection(),
      historySection(),
      opponentSection(),
      planSection(),
    ].filter(Boolean), { screen });
  }

  replan(); // a remembered basisvijf of five shows its plan at once; Start still needs a plan, as before
  render();
}
