'use strict';
// Generate core/test/fixtures/deck/pause.json from the REAL lib/pause.js (required as it is).
//   node core/test/deck/gen-pause.js
// The four reasons' PAUSE and RESUME texts (2026-12-01), and scripted runs of the Pauses state machine - the reasons
// kept and changed, Resume on a tile that is not paused, a queued Resume dropped by another prompt or a /clear, marks
// read back - each op followed by every tile's view / saved / kind. The C++ test (pause_test.cpp) replays the ops on
// core/deck/pause.hpp and compares every row; it reads "the Claude Deck" in a text as its own DECK_EDITION_THE.
const fs = require('fs');
const path = require('path');
const P = require(path.join(__dirname, '..', '..', '..', 'lib', 'pause.js'));

const T0 = Date.parse('2026-12-01T14:00:00.000Z');
const S = 1000;
const out = { kinds: P.KINDS, prompts: {}, gemini: {}, clean: [], runs: [] };
for (const k of P.KINDS) out.prompts[k] = { pause: P.PAUSE_PROMPTS[k], resume: P.RESUME_PROMPTS[k] };
// a Gemini tile's wording of each (2026-12-08; forGemini)
for (const k of P.KINDS) out.gemini[k] = { pause: P.forGemini(P.PAUSE_PROMPTS[k]), resume: P.forGemini(P.RESUME_PROMPTS[k]) };
// ...and Gemini's OWN texts (2026-12-09; renderer/js/34-geminiprompts.js through geminiPause / geminiResume), with the
// two menus' texts: what core/deck/gemini_prompts.hpp must hold byte for byte (not in the public edition: empty there)
const GP = require(path.join(__dirname, '..', '..', '..', 'renderer', 'js', '34-geminiprompts.js'));
out.geminiOwn = { has: GP.has(), pause: {}, resume: {}, prep: GP.PREP, end: GP.END };
for (const k of P.KINDS) { out.geminiOwn.pause[k] = P.geminiPause(k); out.geminiOwn.resume[k] = P.geminiResume(k); }
for (const k of ['deck', 'pc', 'account', 'wifi', '', 'PC', 'nonsense']) out.clean.push({ k, out: P.cleanKind(k) });

// a view as main.js builds it (lib/pause.js step)
const V = (id, o = {}) => ({ id, running: true, ready: true, status: 'idle', statusAt: T0 - S, lastText: 'All done.', lastAssistantAt: T0 - 2 * S, prompt: null, sid: 's-' + id, ...o });

function run(name, ids, ops) {
  const ps = new P.Pauses();
  const rows = [];
  for (const op of ops) {
    let res = null;
    if (op.op === 'pause') ps.pause(op.id, op.now, { untilRestart: !!op.untilRestart, textBefore: op.textBefore == null ? null : op.textBefore, file: op.file, sid: op.sid, kind: op.kind });
    else if (op.op === 'resume') res = ps.resume(op.id, { kind: op.kind || null, now: op.now, file: op.file, sid: op.sid });
    else if (op.op === 'load') ps.load(op.id, op.saved, { resumeAll: !!op.resumeAll });
    else if (op.op === 'step') { const r = ps.step(op.views, op.now, () => op.settled !== false); res = { resume: r.resume, changed: r.changed, seen: r.seen, cleared: r.cleared }; }
    const tiles = {};
    for (const id of ids) tiles[id] = { view: ps.view(id), saved: ps.saved(id), kind: ps.kindOf(id), canResume: ps.canResume(id), talking: ps.talking(id) };
    rows.push({ op, res, tiles });
  }
  out.runs.push({ name, ids, rows });
}

// the reasons kept, and changed by Resume
run('kinds', ['a', 'b', 'c'], [
  { op: 'pause', id: 'a', now: T0, kind: 'wifi', file: '/s/pause/s-a.md', sid: 's-a', textBefore: 'All done.' },
  { op: 'pause', id: 'b', now: T0, kind: 'deck', file: '/s/pause/s-b.md', sid: 's-b', textBefore: 'All done.' },
  { op: 'pause', id: 'c', now: T0, kind: 'pc', untilRestart: true, file: '/s/pause/s-c.md', sid: 's-c', textBefore: null },
  { op: 'step', now: T0 + 10 * S, views: ['a', 'b', 'c'].map(id => V(id, { statusAt: T0 + 9 * S, lastText: `Wrote it.\nPAUSED ${id} - f`, lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } })) },
  { op: 'resume', id: 'a', now: T0 + 20 * S },
  { op: 'resume', id: 'b', kind: 'pc', now: T0 + 20 * S },
  { op: 'step', now: T0 + 21 * S, views: ['a', 'b', 'c'].map(id => V(id, { statusAt: T0 + 9 * S, lastText: `Wrote it.\nPAUSED ${id} - f`, lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } })) },
  { op: 'resume', id: 'a', kind: 'deck', now: T0 + 22 * S },
  { op: 'step', now: T0 + 60 * S, views: ['a', 'b', 'c'].map(id => V(id, { statusAt: T0 + 59 * S, lastText: `RESUMED ${id}`, lastAssistantAt: T0 + 58 * S, prompt: { kind: 'resume', at: T0 + 22 * S } })) },
]);
// while the RESUME turn runs, a prompt of the person's own after it ends the "resuming" (2026-12-07: a message queued
// behind the RESUME; the session went from one turn into the next and was never seen idle)
run('resuming, then the person\'s own prompt', ['a', 'b'], [
  { op: 'pause', id: 'a', now: T0, file: '/s/pause/s-a.md', sid: 's-a', textBefore: 'x' },
  { op: 'pause', id: 'b', now: T0, file: '/s/pause/s-b.md', sid: 's-b', textBefore: 'x' },
  { op: 'resume', id: 'a', now: T0 + S }, { op: 'resume', id: 'b', now: T0 + S },
  { op: 'step', now: T0 + 10 * S, views: ['a', 'b'].map(id => V(id, { statusAt: T0 + 9 * S, lastText: `PAUSED ${id} - f`, lastAssistantAt: T0 + 8 * S })) },
  { op: 'step', now: T0 + 12 * S, views: ['a', 'b'].map(id => V(id, { status: 'busy', ready: false, statusAt: T0 + 11 * S, prompt: { kind: 'resume', at: T0 + 11 * S } })) },
  { op: 'step', now: T0 + 13 * S, views: [V('a', { status: 'busy', ready: false, statusAt: T0 + 11 * S, prompt: { kind: 'other', at: T0 + 9 * S } }), V('b', { status: 'busy', ready: false, statusAt: T0 + 11 * S, prompt: { kind: 'pause', at: T0 + 12.5 * S } })] },
  { op: 'step', now: T0 + 41 * S, views: [V('a', { status: 'busy', ready: false, statusAt: T0 + 40 * S, prompt: { kind: 'other', at: T0 + 40 * S } }), V('b', { status: 'busy', ready: false, statusAt: T0 + 40 * S, prompt: { kind: 'other', at: T0 + 40 * S } })] },
]);
// Resume on a tile that is not paused: queued, never into a running turn, typed once, then plain
run('not paused', ['x', 'y', 'z'], [
  { op: 'resume', id: 'x', kind: 'account', now: T0, file: '/s/pause/s-x.md', sid: 's-x' },
  { op: 'resume', id: 'y', now: T0, file: '/s/pause/s-y.md', sid: 's-y' },
  { op: 'resume', id: 'z', kind: 'bogus', now: T0, file: '/s/pause/s-z.md', sid: 's-z' },
  { op: 'step', now: T0 + 2 * S, views: [V('x', { status: 'busy', ready: false, statusAt: T0 + S, prompt: { kind: 'other', at: T0 - 60 * S } }), V('y', { ready: false, status: 'starting' }), V('z', { prompt: { kind: 'other', at: T0 + S } })] },
  { op: 'step', now: T0 + 10 * S, views: [V('x', { statusAt: T0 + 9 * S, lastText: 'Done.', lastAssistantAt: T0 + 8 * S, prompt: { kind: 'other', at: T0 - 60 * S } }), V('y', { sid: 's-y2' })], settled: true },
  { op: 'resume', id: 'x', kind: 'wifi', now: T0 + 11 * S },
  { op: 'step', now: T0 + 30 * S, views: [V('x', { statusAt: T0 + 29 * S, lastText: 'RESUMED x (not paused)', lastAssistantAt: T0 + 28 * S, prompt: { kind: 'resume', at: T0 + 10 * S } })] },
  { op: 'resume', id: 'x', now: T0 + 31 * S, file: '/s/pause/s-x.md', sid: 's-x' },
  { op: 'step', now: T0 + 32 * S, views: [V('x', { prompt: { kind: 'resume', at: T0 + 10 * S } })], settled: false },
]);
// marks read back at a start: the reason and a Resume picked on a tile not paused come back; old or unknown = deck
run('load', ['a', 'b', 'c', 'd'], [
  { op: 'load', id: 'a', saved: { state: 'paused', at: T0, untilRestart: false, want: false, file: '/s/pause/s-a.md', sid: 's-a', kind: 'wifi' }, resumeAll: false },
  { op: 'load', id: 'b', saved: { state: 'paused', at: T0, untilRestart: false, want: true, file: '/s/pause/s-b.md', by: 'resume', sid: 's-b', kind: 'account' }, resumeAll: false },
  { op: 'load', id: 'c', saved: { state: 'pausing', at: T0, untilRestart: true, want: false, kind: 'pc' }, resumeAll: false },
  { op: 'load', id: 'd', saved: { state: 'paused', at: T0, untilRestart: false, want: false, by: 'prompt', sid: 's-d', kind: 'nope' }, resumeAll: true },
  { op: 'step', now: T0 + 60 * S, views: ['a', 'b', 'c', 'd'].map(id => V(id, { statusAt: T0 + 59 * S, lastAssistantAt: T0 - 2 * S })), settled: true },
]);
// a Gemini tile (2026-12-08): its PAUSED line counts only once it is quiet - `hold` while its turn runs or a background
// task it started is still open; a Resume asked meanwhile goes when it is ready, as for any tile
run('hold (a Gemini tile mid-turn or with a background task)', ['g', 'h'], [
  { op: 'pause', id: 'g', now: T0, untilRestart: true, file: '/s/pause/s-g.md', sid: 's-g', textBefore: 'All done.' },
  { op: 'pause', id: 'h', now: T0, file: '/s/pause/s-h.md', sid: 's-h', textBefore: 'All done.' },
  { op: 'step', now: T0 + 10 * S, views: ['g', 'h'].map(id => V(id, { hold: true, status: 'busy', ready: false, statusAt: T0 + 9 * S, lastText: `PAUSED ${id} - f`, lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } })) },
  { op: 'step', now: T0 + 20 * S, views: [V('g', { hold: true, statusAt: T0 + 19 * S, lastText: 'PAUSED g - f', lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } }),
    V('h', { hold: false, statusAt: T0 + 19 * S, lastText: 'PAUSED h - f', lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } })] },
  { op: 'step', now: T0 + 30 * S, views: ['g', 'h'].map(id => V(id, { statusAt: T0 + 29 * S, lastText: `PAUSED ${id} - f`, lastAssistantAt: T0 + 8 * S, prompt: { kind: 'pause', at: T0 + S } })) },
]);

const file = path.join(__dirname, '..', 'fixtures', 'deck', 'pause.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log('pause.json:', P.KINDS.length, 'reasons,', out.runs.reduce((n, r) => n + r.rows.length, 0), 'ops in', out.runs.length, 'runs');
