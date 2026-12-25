'use strict';
// Generate core/test/fixtures/deck/tilemodel.json from the REAL lib/tilemodel.js (required as it is).
//   node core/test/deck/gen-tilemodel.js
// The pure rules (cleanModel / cleanEffort, plan, step, checkRequest, ID_RE, launchArgs) on synthetic values; the
// C++ test (tilemodel_test.cpp) compares core/deck/tilemodel.cpp to every row. `now` is pinned.
const fs = require('fs');
const path = require('path');
const T = require(path.join(__dirname, '..', '..', '..', 'lib', 'tilemodel.js'));

const NOW = Date.parse('2026-11-24T17:00:00.000Z');
const TILE = '0f3c9a52-1111-4222-8333-444455556666';
const values = ['opus', 'Sonnet', ' haiku ', 'FABLE', 'claude-opus-5-6', 'claude-opus-5-5', 'claude-sonnet-5-6', 'claude-sonnet-5-5', 'claude-haiku-5-5', 'claude-fable-5-2', 'default', 'account', 'none', 'clear', 'account-default', '', 'gpt-4', 'claude-opus-4-8', null,
  'low', 'MEDIUM', 'high', 'xhigh', 'max', 'ultra', 'x'];
const out = { now: NOW, models: T.MODELS, efforts: T.EFFORTS, model: [], effort: [], plan: [], step: [], requests: [], ids: [] };
for (const v of values) { out.model.push({ v, out: T.cleanModel(v) === undefined ? 'unknown' : T.cleanModel(v) }); out.effort.push({ v, out: T.cleanEffort(v) === undefined ? 'unknown' : T.cleanEffort(v) }); }
const curs = [{}, { model: 'claude-opus-5-5', effort: 'high' }, { model: 'claude-sonnet-5-5' }, { model: 'claude-sonnet-5-6' }, { effort: 'low' }];
const changes = [{ model: 'sonnet', effort: 'medium' }, { effort: 'low' }, { model: null }, { effort: null }, { default: true }, { model: 'nope' }, { effort: 'nope' }, { model: 'sonnet' }, {}, { default: true, model: 'haiku' }, { model: 'default', effort: 'default' }];
for (const cur of curs) for (const change of changes) out.plan.push({ cur, change, out: T.plan(cur, change) });
const v = o => ({ id: 'a', kind: 'claude', asleep: false, running: true, ready: true, background: 0, talking: false, lastKeyAt: 0, ...o });
const views = [
  [['a'], [v({ ready: false })]], [['a'], [v({})]], [['a'], [v({ background: 2 })]], [['a'], [v({ talking: true })]], [['a'], [v({ lastKeyAt: NOW - 5000 })]], [['a'], [v({ lastKeyAt: NOW - 31000 })]],
  [['a', 'g', 's', 'x'], [v({ asleep: true }), v({ id: 's', kind: 'shell' }), v({ id: 'x', running: false, ready: false })]], [[], [v({})]], [['a', 'b'], [v({}), v({ id: 'b', ready: false })]],
  // a Gemini tile waits like a Claude one (its `ready` is agy idle at its prompt): 2026-12-06
  [['g'], [v({ id: 'g', kind: 'agy' })]], [['g'], [v({ id: 'g', kind: 'agy', ready: false })]], [['g'], [v({ id: 'g', kind: 'agy', running: false, ready: false })]], [['g', 'c'], [v({ id: 'g', kind: 'agy', asleep: true }), v({ id: 'c', kind: 'cloud' })]],
  // a Codex or Grok tile too (release 41: its own model and effort; its `ready` is its turn idle)
  [['x', 'k'], [v({ id: 'x', kind: 'codex' }), v({ id: 'k', kind: 'grok' })]], [['x', 'k'], [v({ id: 'x', kind: 'codex', ready: false }), v({ id: 'k', kind: 'grok', running: false, ready: false })]], [['k'], [v({ id: 'k', kind: 'grok', asleep: true })]],
];
for (const [pending, vs] of views) out.step.push({ pending, views: vs, now: NOW, out: T.step(pending, vs, NOW) });
const rid = n => `tm-20261124T1200${String(n).padStart(2, '0')}Z-abcd`;
const raw = o => ({ v: 1, kind: 'tile-model', id: rid(1), tile: TILE, model: 'sonnet', effort: 'medium', ...o });
const reqs = [
  [raw({}), rid(1)], [raw({ model: undefined, effort: undefined, default: true }), rid(1)], [raw({}), rid(2)], [raw({ kind: 'x' }), rid(1)], [raw({ tile: '' }), rid(1)], [raw({ tile: 'zz' }), rid(1)],
  [raw({ model: undefined, effort: undefined }), rid(1)], [raw({ model: 'gpt' }), rid(1)], [raw({ effort: 'ultra' }), rid(1)], [raw({ expiresAt: '2000-01-01T00:00:00.000Z' }), rid(1)], [raw({ expiresAt: '2099-01-01T00:00:00.000Z' }), rid(1)],
  [raw({ model: 'default', effort: undefined, by: '  session:x   y ' }), rid(1)], [raw({ model: null, effort: 'low' }), rid(1)], [raw({ tile: TILE.toUpperCase() }), rid(1)], [null, rid(1)], [[], rid(1)], [raw({ id: 'tm-bad' }), 'tm-bad'],
];
for (const [r, id] of reqs) out.requests.push({ raw: r === undefined ? null : JSON.parse(JSON.stringify(r)), id, now: NOW, out: T.checkRequest(r, id, NOW) });
for (const id of [rid(1), 'tm-20261124T120000Z-ABCD', 'tm-20261124t120000z-abcd', 'tm-20261124T120000Z-abcg', 'tm-2026112T120000Z-abcd', 'x', '']) out.ids.push({ id, ok: T.ID_RE.test(id) });
// ---- the list grows (buildModels and what it is made of): ids' own names, the person's rows as typed, and whole lists with
// what the same values, plans and requests answer against each
const U = v => v === undefined ? 'unknown' : v;
out.names = ['claude-opus-5-7', 'claude-mythos-12-0', 'claude-haiku-06-01', 'claude-opus-5-6[1m]', 'claude-opus-5', 'claude-op-5-6', 'claude-opus-5-6-7', 'claude-opus-123-1', 'claude-averyveryverylongfamily-1-1', 'Claude-Opus-5-7', 'gpt-4', 'claude-opus-5-x', 'claude--5-6', '']
  .map(id => ({ id, name: T.derivedName(id), parts: T.parseModelId(id) }));
const texts = ['', 'Big Opus = claude-opus-5-6[1m]\r\n-claude-opus-5-5; opus = claude-opus-5-6\n  Fast   one = CLAUDE-HAIKU-5-5 \nclaude-opus-5-9\n what is this\n- \n= \nx = y = claude-fable-5-2',
  'fast = claude-haiku-5-5;;;big = claude-opus-5-6', '-claude-opus-5-5\n-claude-opus-5-5\n- CLAUDE-OPUS-5-6 ', 'A\tB\u0007C = claude-opus-5-6', `${'x'.repeat(41)} = claude-opus-5-6`, `${'x'.repeat(40)} = claude-opus-5-6`,
  'ab = claude-opus-5-6\nabc = claude-opus-5-6\nAbc = claude-opus-5-6\nabcdefghijklmnopq = claude-opus-5-6', 'opus', 'claude-opus-5-9 ; claude-opus-5-9', 'Name = a', 'Name = ' + 'a'.repeat(80), 'Name = ' + 'a'.repeat(81), 'N = claude_opus.5:6', 'N = -x', 42];
out.userRows = texts.map(text => ({ text, out: T.parseUserRows(text) }));
const srcs = [
  {}, { published: ['claude-opus-5-7', 'evil <b>row</b>', 'claude-mythos-5-2', ' CLAUDE-HAIKU-6-0 ', 'claude-opus-5-6', 7, null] },
  { learned: ['claude-sonnet-5-7', 'claude-opus-5-6[1m]', 'claude-sonnet-5-6'], published: ['claude-sonnet-5-7'] },
  { learned: Array.from({ length: 60 }, (_, i) => `claude-test-1-${i}`) },
  { published: ['claude-opus-5-7'], user: 'Big Opus = claude-opus-5-6[1m]\n-claude-opus-5-5; opus = claude-opus-5-6\nFast = claude-haiku-5-5\nclaude-opus-5-9\n-claude-nobody-1-1\nword = claude-nobody-1-1' },
  { published: ['claude-opus-5-7', 'claude-haiku-6-0', 'claude-fable-9-9'], learned: ['claude-opus-5-7'], user: 'claude-haiku-6-0\n-claude-fable-5-2' }, { published: ['claude-fable-9-9'], user: '-claude-fable-5-2' },
  { user: '-claude-opus-5-6\n-claude-fable-5-2' }, { user: 'fast = claude-haiku-5-5\nbig = claude-opus-5-6\nopus = claude-sonnet-5-6\nfast = claude-fable-5-2' },
  { published: ['claude-zeta-1-0', 'claude-alpha-2-0', 'claude-alpha-10-1', 'claude-alpha-2-10'], learned: ['claude-opus-10-0', 'claude-opus-9-12'], user: 'Z = zz-model\nA = aa-model\n-zz-model' },
  { published: 'claude-opus-5-7', learned: { a: 1 }, user: ['x'] }, { user: Array.from({ length: 45 }, (_, i) => `Mine ${i} = my-model-${i}`).join('\n') },
];
const values2 = [...values, 'claude-opus-5-7', 'mythos', 'fast', 'big', 'word', 'claude-opus-5-6[1m]', 'zz-model', 'claude-test-1-39', 'claude-test-1-40', 'my-model-39', 'my-model-40', 'alpha', 'zeta'];
out.build = srcs.map(src => {
  const list = T.buildModels(src);
  return { src, out: list, model: values2.map(v => ({ v, out: U(T.cleanModel(v, list)), stored: T.storedModel(v, list), name: T.nameOf(v, list) })),
    plan: [{ model: 'nope' }, { model: 'opus', effort: 'low' }, { model: 'fast' }, { model: 'claude-opus-5-7' }].map(change => ({ change, out: T.plan({ model: 'claude-opus-5-5' }, change, list) })),
    requests: [raw({ model: 'mythos' }), raw({ model: 'opus', effort: undefined }), raw({ model: 'gpt' })].map(r => ({ raw: JSON.parse(JSON.stringify(r)), id: rid(1), now: NOW, out: T.checkRequest(r, rid(1), NOW, list) })) };
});
fs.writeFileSync(path.join(__dirname, '..', 'fixtures', 'deck', 'tilemodel.json'), JSON.stringify(out, null, 1));
console.log('tilemodel.json:', out.model.length + out.effort.length, 'values,', out.plan.length, 'plans,', out.step.length, 'steps,', out.requests.length, 'requests,', out.names.length, 'names,', out.userRows.length, 'row texts,', out.build.length, 'lists');
