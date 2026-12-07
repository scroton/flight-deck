'use strict';
// Generate core/test/fixtures/deck/agy.json from the REAL lib/agy.js and lib/agyusage.js (required as they are).
//   node core/test/deck/gen-agy.js
// Gemini (agy) tiles: settings, the launch, the environment, the conversation claims (timing and status file), the
// transcript view, the status file, its usage view, agy's permission prompt, `agy usage --json`. Every function that
// reads files is run over an in-memory store (`files`: path -> { text, mtimeMs, birthMs }, `dirs`) that the C++ test
// (agy_test.cpp) puts into its MemFiles as they are. Windows-shaped paths: the section runs in the Windows mode only.
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..', '..', '..');
const Agy = require(path.join(root, 'lib', 'agy.js'));
const { parseUsage } = require(path.join(root, 'lib', 'agyusage.js'));
const W = path.win32;

// ---- the store, as Node's fs answers for it (the parts lib/agy.js calls)
function io(store) {
  const files = store.files || {}, dirs = new Set(store.dirs || []);
  const enoent = () => { const e = new Error('ENOENT'); e.code = 'ENOENT'; return e; };
  const isDir = p => dirs.has(p) || Object.keys(files).some(f => f.startsWith(p + '\\'));
  const fds = new Map(); let nextFd = 10;
  return {
    statSync(p) {
      if (files[p]) { const f = files[p]; return { isDirectory: () => false, isFile: () => true, size: Buffer.byteLength(f.text, 'utf8'), mtimeMs: f.mtimeMs || 0, birthtimeMs: f.birthMs || 0, ctimeMs: 0 }; }
      if (isDir(p)) return { isDirectory: () => true, isFile: () => false, size: 0, mtimeMs: 0, birthtimeMs: 0, ctimeMs: 0 };
      throw enoent();
    },
    readdirSync(d) {
      if (!isDir(d)) throw enoent();
      const names = new Set();
      for (const f of Object.keys(files)) if (f.startsWith(d + '\\')) names.add(f.slice(d.length + 1).split('\\')[0]);
      for (const x of dirs) if (x.startsWith(d + '\\') && !x.slice(d.length + 1).includes('\\')) names.add(x.slice(d.length + 1));
      return [...names].sort();             // MemFiles lists names in order
    },
    readFileSync(p) { if (!files[p]) throw enoent(); return files[p].text; },
    openSync(p) { if (!files[p]) throw enoent(); const fd = nextFd++; fds.set(fd, Buffer.from(files[p].text, 'utf8')); return fd; },
    readSync(fd, buf, off, len, pos) { const b = fds.get(fd); const n = Math.max(0, Math.min(len, b.length - pos)); b.copy(buf, off, pos, pos + n); return n; },
    closeSync(fd) { fds.delete(fd); },
  };
}
const J = o => JSON.parse(JSON.stringify(o === undefined ? null : o));
const statusJson = s => s ? J({ tile: s.tile, conversationId: s.conversationId, state: s.state, agentState: s.agentState, model: s.model, effort: s.effort, contextPct: s.contextPct, quota: s.quota, at: s.at, mtimeMs: s.mtimeMs === undefined ? null : s.mtimeMs, file: s.file === undefined ? null : s.file }) : null;

const out = { secretEnv: Agy.SECRET_ENV, defaults: Agy.DEFAULTS, claimMs: { before: Agy.CLAIM_BEFORE_MS, after: Agy.CLAIM_AFTER_MS, rc: Agy.CLAIM_RC_MS } };

// ---- settings
out.settingsOf = [undefined, null, {}, 'text', [1, 2],
  { label: '  gemini-long-label ', stripEnv: ['OK_1', 'bad name', '', 'OK_1'], enabled: 0, remoteControl: 0 },
  { remoteControl: false }, { enabled: false }, { enabled: null, remoteControl: 'no' }, { stripEnv: 'KEEP PATH' }, { stripEnv: ' A,B ,, C ' },
  { stripEnv: ',A' }, { stripEnv: '' }, { stripEnv: 42 }, { stripEnv: ['A', 1, null, true, 'a_b9', '9x', ' B '] }, { label: '' }, { label: 'x'.repeat(20) },
  { label: 'gé🙂mini' }, { label: 0 }, { label: '   ' }, { cwd: '  C:\\w  ' }, { cwd: 5 }, { cwd: null }, { extra: 1, label: 'g' },
].map(s => ({ in: J(s), out: Agy.settingsOf(s) }));

// ---- the start folder
out.startFolder = [
  { s: {}, home: 'C:\\U', dirs: [] },
  { s: {}, home: 'C:\\U', dirs: ['C:\\U\\gemini'] },
  { s: { cwd: 'C:\\work' }, home: 'C:\\U', dirs: ['C:\\U\\gemini', 'C:\\work'] },
  { s: { cwd: 'C:\\gone' }, home: 'C:\\U', dirs: ['C:\\U\\gemini'] },
  { s: { cwd: 'C:\\gone' }, home: 'C:\\U', dirs: [] },
  { s: { cwd: 'C:\\U\\f.txt' }, home: 'C:\\U', dirs: [], files: { 'C:\\U\\f.txt': { text: 'x' } } },
].map(c => ({ ...c, out: Agy.startFolder(c.s, { home: c.home, statSync: io({ dirs: c.dirs, files: c.files }).statSync }) }));
out.dirs = [{ env: {}, home: 'C:\\H' }, { env: { CLAUDE_DECK_AGY_CONVERSATIONS: 'D:\\c', CLAUDE_DECK_AGY_STATUS: 'D:\\s' }, home: 'C:\\H' }]
  .map(c => ({ ...c, conversations: Agy.conversationsDir({ env: c.env, home: c.home }), status: Agy.statusDir({ env: c.env, home: c.home }) }));

// ---- the environment and the launch
const envs = [
  { PATH: 'p', SLACK_MCP_TOKEN: 'x', floor_db_url: 'y', SSOT_DB_URL: 'z', KEEP: 'k', GV_SHARED_SECRET: 's', PLAN_PROD_WEBAPP_TOKEN: 't', PLAN_PROD_WEBAPP_URL: 'u' },
  { Path: 'p', DECK_TILE_ID: 'old', A: '1' },
  {},
];
const entries = o => Object.entries(o);
out.stripEnv = [];
for (const env of envs) for (const names of [Agy.SECRET_ENV, ['KEEP', 'path'], [], ['a']]) for (const isWin of [true, false])
  out.stripEnv.push({ env: entries(env), names, isWin, out: entries(Agy.stripEnv(env, names, isWin)) });
const ID = '16979623-5684-41e8-9711-9f2d9ea8cc36';
out.launch = [];
for (const env of envs) for (const conversationId of [null, ID, ID.toUpperCase(), '--evil', '']) for (const settings of [{}, { remoteControl: false }, { stripEnv: 'KEEP PATH' }]) for (const tileId of ['', 'tile-123']) for (const isWin of [true, false]) {
  const l = Agy.launch({ exe: 'C:\\L\\agy\\bin\\agy.exe', conversationId, env, settings, isWin, tileId });
  out.launch.push({ conversationId, env: entries(env), settings, tileId, isWin, out: { file: l.file, args: l.args, env: entries(l.env) } });
}
out.isConversationId = [ID, ID.toUpperCase(), ID + ' ', ' ' + ID, ID.replace(/-/g, ''), ID.slice(0, -1) + 'g', '', 'x', ID.slice(0, 35)]
  .map(id => ({ id, out: Agy.isConversationId(id) }));

// ---- the conversation claim (timing)
const T = 1790700000000;
const A = 'aaaaaaaa-0000-4000-8000-000000000001', B = 'bbbbbbbb-0000-4000-8000-000000000002', OLD = '0e0e0e0e-0000-4000-8000-00000000000e', C = 'cccccccc-0000-4000-8000-000000000003';
const fileList = m => Object.entries(m).map(([id, born]) => [`${id}.db`, born]);
const seen = [`${OLD}.db`];
const tA = { id: 'tA', conversationId: null, startedAt: T, seen, submitAt: T + 10e3, rc: false };
const tB = { id: 'tB', conversationId: null, startedAt: T, seen, submitAt: T + 20e3, rc: false };
const claimCases = [
  [[tA, tB], { [B]: T + 20.5e3, [OLD]: T - 3600e3, [A]: T + 10.4e3 }],
  [[{ ...tA, seen: [] }], { [OLD]: T - 60e3 }],
  [[{ ...tA, seen: null }], { [OLD]: T - 60e3, [A]: T + 10.4e3 }],
  [[{ ...tA, submitAt: 0 }], { [A]: T + 10.4e3 }],
  [[tA, { id: 'tH', conversationId: A, startedAt: T - 1, seen: null, submitAt: 0 }], { [A]: T + 10.4e3 }],
  [[tA, { id: 'tH', conversationId: A.toUpperCase(), startedAt: T - 1, seen: null, submitAt: 0 }], { [A]: T + 10.4e3 }],
  [[tA], { [C]: T + 10e3 + Agy.CLAIM_AFTER_MS + 1 }],
  [[tA], { [C]: T + 10e3 + Agy.CLAIM_AFTER_MS }],
  [[tA], { [C]: T + 10e3 - Agy.CLAIM_BEFORE_MS }],
  [[tA], { [C]: T + 10e3 - Agy.CLAIM_BEFORE_MS - 1 }],
  [[tA, tB], { [B]: T + 20.3e3 }],
  [[{ ...tA, conversationId: C }], { [A]: T + 10.4e3 }],
  [[{ ...tA, seen: [`${A.toUpperCase()}.db`.toLowerCase()] }], { [A]: T + 10.4e3 }],
  [[tA], { [A.toUpperCase()]: T + 10.4e3 }],
  [[{ id: 'r', conversationId: null, startedAt: T, seen: [], submitAt: 0, rc: true }], { [A]: T + 3000 }],
  [[{ id: 'r', conversationId: null, startedAt: T, seen: [], submitAt: 0, rc: true }], { [B]: T + 40e3 }],
  [[{ id: 'r', conversationId: null, startedAt: 0, seen: [], submitAt: 0, rc: true }], { [B]: T }],
  [[{ id: 'n', conversationId: null, startedAt: T, seen: [], submitAt: 0, rc: false }], { [A]: T + 3000 }],
  [[{ id: 'r', conversationId: null, startedAt: T, seen: [], submitAt: 0, rc: true }, { ...tA, startedAt: T + 1 }], { [A]: T + 3000, [B]: T + 10.5e3, [C]: T + 9e3 }],
  [[tA, tB, { ...tA, id: 'tC', submitAt: T + 15e3 }], { [A]: T + 11e3, [B]: T + 16e3, [C]: T + 21e3 }],
];
out.claimConversations = claimCases.map(([tiles, files]) => ({
  tiles: J(tiles), files: fileList(files),
  out: Agy.claimConversations(tiles.map(t => ({ ...t, seen: t.seen ? new Set(t.seen) : null })), new Map(fileList(files))),
}));
out.seenNames = [{ files: [[`${A.toUpperCase()}.db`, 1], [`${B}.db`, 2]] }].map(c => ({ ...c, out: [...Agy.seenNames(new Map(c.files))] }));

// ---- the conversations folder
const CONV = 'C:\\H\\.gemini\\antigravity-cli\\conversations';
const convStore = { files: {
  [`${CONV}\\${A}.db`]: { text: '', mtimeMs: T + 5, birthMs: T + 1 },
  [`${CONV}\\${B.toUpperCase()}.DB`]: { text: 'x', mtimeMs: T + 9, birthMs: 0 },
  [`${CONV}\\${A}.db-wal`]: { text: '', mtimeMs: T },
  [`${CONV}\\notes.txt`]: { text: '', mtimeMs: T },
  [`${CONV}\\sub\\${C}.db`]: { text: '', mtimeMs: T },
}, dirs: [CONV + '\\empty'] };
out.listConversations = [
  { dir: CONV, known: [] },
  { dir: CONV, known: [[`${A}.db`, 42]] },
  { dir: CONV + '\\none', known: [] },
  { dir: CONV + '\\empty', known: [] },
].map(c => ({ ...c, store: convStore, out: [...Agy.listConversations(c.dir, new Map(c.known), io(convStore))] }));

// ---- the transcript
const TR = Agy.transcriptPath(CONV, ID);
const line = o => JSON.stringify(o) + '\n';
const tr1 = line({ step_index: 0, source: 'USER_EXPLICIT', type: 'USER_INPUT', status: 'DONE', content: '<USER_REQUEST>\n\n  Fix the label printer\nsecond line\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: now.\n</ADDITIONAL_METADATA>' })
  + line({ step_index: 1, source: 'MODEL', type: 'PLANNER_RESPONSE', status: 'DONE', tool_calls: [{ name: 'read_file', args: {} }] })
  + line({ step_index: 2, source: 'MODEL', type: 'GENERIC', status: 'DONE', content: 'file text' });
const tr2 = tr1 + line({ step_index: 3, source: 'MODEL', type: 'PLANNER_RESPONSE', status: 'DONE', content: '  The printer is fixed.  ' });
const tr3 = tr2 + '{"step_index": 4, "source": "MOD';
const big = line({ type: 'USER_INPUT', content: 'first prompt' }) + line({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 'early' }) + 'x'.repeat(140 * 1024) + '\n' + line({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 'late é🙂' });
const longReply = line({ type: 'USER_INPUT', content: '' }) + line({ type: 'USER_INPUT', content: { text: 'obj' } }) + line({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 'é'.repeat(4100) });
const views = [
  { text: null, prev: null },
  { text: tr1, prev: null },
  { text: tr2, prev: 'last' },
  { text: tr2, prev: 'last' },
  { text: tr3, prev: 'last' },
  { text: line({ type: 'USER_INPUT', content: '<USER_REQUEST>' + 'x'.repeat(200) + '</USER_REQUEST>' }), prev: null },
  // (a cut is placed between two characters: a JS slice through a surrogate pair leaves half a character, which JSON
  // cannot carry and the C++ never makes)
  { text: line({ type: 'USER_INPUT', content: '<USER_REQUEST>a' + '🙂'.repeat(100) + '</USER_REQUEST>' }), prev: null },
  { text: line({ type: 'USER_INPUT', content: '   \n\r\n  just text  \r\nmore' }), prev: null },
  { text: big, prev: null },
  { text: longReply, prev: null },
  { text: line({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: '   ' }) + line({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 7 }), prev: null },
  { text: '', prev: null },
  { text: 'null\n[1]\n"s"\n' + line({ type: 'USER_INPUT', content: 'after junk' }), prev: null },
  { text: null, prev: 'last' },
];
out.transcriptPath = { conv: CONV, id: ID, out: TR };
out.transcriptView = [];
let lastView = null;
for (const v of views) {
  const store = { files: v.text === null ? {} : { [TR]: { text: v.text, mtimeMs: T } } };
  const prev = v.prev === 'last' ? lastView : null;
  const got = Agy.transcriptView(TR, prev, io(store));
  out.transcriptView.push({ file: TR, store, prev: J(prev), out: J(got) });
  lastView = got;
}
out.promptText = ['just text', '', null, 42, '<USER_REQUEST>  a  </USER_REQUEST> b', 'x <USER_REQUEST>\n one \n two \n</USER_REQUEST><USER_REQUEST>2</USER_REQUEST>', '<USER_REQUEST>unclosed', '  spaced  ']
  .map(c => ({ in: c, out: Agy.promptText(c) }));

// ---- the status file
const SD = 'C:\\H\\.gemini\\antigravity-cli\\deck-status';
const C1 = 'c1c1c1c1-0000-4000-8000-000000000001', C2 = 'c2c2c2c2-0000-4000-8000-000000000002';
out.statusFileFor = [{ id: 't1', conversationId: null }, { id: 't1', conversationId: C1 }, { id: 't1', conversationId: 'bad' }, { id: 't1', conversationId: C1.toUpperCase() }]
  .map(t => ({ dir: SD, tile: t, out: Agy.statusFileFor(SD, t) }));
const body = (o = {}) => ({ v: 1, conversationId: C1, tile: 'tA', state: 'busy', agentState: 'working', model: 'Gemini 4 Neon (High)', effort: 'High', contextPct: 12.4, quota: { 'gemini-5h': { remaining: 0.25, resetInSec: 3600 }, 'gemini-weekly': { remaining: 0.9, resetInSec: 86400 } }, at: T, ...o });
const statusObjs = [body(), body({ state: 'dancing' }), body({ state: 'idle', effort: 'x-high', contextPct: 140 }), body({ effort: 'abcdefghijk', contextPct: -3, model: 'm'.repeat(80), agentState: 'a'.repeat(30) }),
  body({ at: new Date(T).toISOString() }), body({ at: 'not a date' }), body({ at: -5 }), body({ at: 1e17 }), body({ at: null, quota: null, tile: 5, conversationId: 'nope' }),
  body({ quota: [], state: 'waiting' }), body({ quota: {}, state: 'starting' }), body({ quota: 'q', contextPct: '50' }), body({ effort: 'LOW', model: 'é🙂'.repeat(40) }), {}];
// statusOf is not exported: each object is read as the file C:\s.json (mtime 7) through readStatus, which the C++ does too
out.statusOf = statusObjs.map(o => { const f = 'C:\\s.json'; return { in: o, file: f, out: statusJson(Agy.readStatus(f, null, io({ files: { [f]: { text: JSON.stringify(o), mtimeMs: 7 } } }))) }; });
out.statusUsage = [body(), body({ quota: { 'gemini-5h': { remaining: 1.2 } } }), body({ quota: { 'gemini-weekly': { remaining: 0.333, resetInSec: 1e12 } } }), body({ quota: { 'gemini-5h': { remaining: '0.5' } } }),
  body({ quota: {} }), body({ quota: null }), body({ at: 0 }), body({ quota: { 'gemini-5h': { remaining: -1, resetInSec: -5 }, 'gemini-weekly': null } }), body({ quota: { 'gemini-5h': { remaining: 0.12345, resetInSec: 59.5 } } })]
  .map(o => { const f = 'C:\\s.json'; const s = Agy.readStatus(f, null, io({ files: { [f]: { text: JSON.stringify(o), mtimeMs: 1 } } })); return { in: o, out: J(Agy.statusUsage(s)) }; });
// readStatus: a sequence over one file (the status kept while the file is unchanged or being replaced)
const SF = SD + `\\${C1}.json`;
const seq = [
  { text: null, mtimeMs: 0, prev: null },
  { text: JSON.stringify(body()), mtimeMs: 100, prev: null },
  { text: JSON.stringify(body({ state: 'idle' })), mtimeMs: 100, prev: 'last' },
  { text: '{"v":1,"state":"bu', mtimeMs: 200, prev: 'last' },
  { text: JSON.stringify(body({ v: 2 })), mtimeMs: 300, prev: 'last' },
  { text: JSON.stringify(body({ v: 2 })), mtimeMs: 300, prev: null },
  { text: JSON.stringify(body({ state: 'idle' })), mtimeMs: 400, prev: 'last' },
  { text: 'null', mtimeMs: 500, prev: 'last' },
  { text: '[1]', mtimeMs: 600, prev: null },
  { text: JSON.stringify(body({ v: '1' })), mtimeMs: 700, prev: null },
  { text: null, mtimeMs: 0, prev: 'last' },
];
out.readStatus = [];
let lastStatus = null;
for (const s of seq) {
  const store = { files: s.text === null ? {} : { [SF]: { text: s.text, mtimeMs: s.mtimeMs } } };
  const prev = s.prev === 'last' ? lastStatus : null;
  const got = Agy.readStatus(SF, prev, io(store));
  out.readStatus.push({ file: SF, store, prev: statusJson(prev), out: statusJson(got) });
  if (got) lastStatus = got;
}
// the claim by status file
const NOW = T + 100000;
const claimStore = { files: {
  [`${SD}\\${C1}.json`]: { text: JSON.stringify(body({ conversationId: C1, tile: 'tA', at: NOW })), mtimeMs: NOW },
  [`${SD}\\${C2}.json`]: { text: JSON.stringify(body({ conversationId: C2, tile: 'tB', at: NOW })), mtimeMs: NOW },
  [`${SD}\\tile-tC.json`]: { text: JSON.stringify(body({ conversationId: '', tile: 'tC', at: NOW })), mtimeMs: NOW },
  [`${SD}\\${A}.json`]: { text: JSON.stringify(body({ conversationId: A, tile: 'tD', at: NOW - 60e3 })), mtimeMs: NOW - 60e3 },
  [`${SD}\\${B}.json`]: { text: '{"v":1,', mtimeMs: NOW },
  [`${SD}\\${C}.json`]: { text: JSON.stringify(body({ conversationId: C, tile: 'tA', at: NOW })), mtimeMs: NOW },
} };
out.claimByStatus = [
  [{ id: 'tA', conversationId: null, startedAt: NOW - 5000 }, { id: 'tB', conversationId: C2, startedAt: NOW - 5000 }, { id: 'tC', conversationId: null, startedAt: NOW - 5000 }],
  [{ id: 'tA', conversationId: null, startedAt: NOW + 60e3 }],
  [{ id: 'tB', conversationId: C2, startedAt: NOW }],
  [{ id: 'tD', conversationId: null, startedAt: NOW - 120e3 }, { id: 'tE', conversationId: null, startedAt: NOW - 10e3 }],
  [{ id: 'tD', conversationId: null, startedAt: NOW - 59e3 }],
  [{ id: 'tD', conversationId: null, startedAt: NOW - 57e3 }],
  [{ id: 'tB', conversationId: null, startedAt: NOW - 5000 }, { id: 'tX', conversationId: C2, startedAt: 0 }],
  [{ id: 'tA', conversationId: null, startedAt: 0 }],
].map(tiles => ({ dir: SD, store: claimStore, tiles, out: Agy.claimByStatus(SD, tiles, io(claimStore)) }));
out.claimByStatus.push({ dir: SD + '\\none', store: claimStore, tiles: [{ id: 'tA', conversationId: null, startedAt: 1 }], out: Agy.claimByStatus(SD + '\\none', [{ id: 'tA', conversationId: null, startedAt: 1 }], io(claimStore)) });

// ---- agy's permission prompt: chunk sequences, the tail carried
const E = '\x1b';
const chunkSeqs = [
  [`${E}[1mRequesting permission for:${E}[0m\r\n  git push\r\n`],
  [`Run${E}[1Cthis com`, `mand?\r\n 1. Yes, run command`],
  ['The answer is ready. Run the tests when you like.\r\n> '],
  ['x'.repeat(1000), 'y'],
  [`${E}]0;title${E}\\Run this command?`],
  [`${E}]0;title\x07Requesting\t\t permission for:`],
  [`${E}(BRun this ${E})0command?`],
  ['Run this command', '?'],
  ['é🙂x'.repeat(300), 'Run this command?'],
  ['🙂'.repeat(250)],
  [`${E}[38;5;214mRun${E}[0m this command?`],
  ['Requesting permission for', ':'],
  [''],
  // every other permission question of agy 1.5.23 (the Gemini side's answers, K4), and words that are not one
  ['Allow creation of this file?\r\n> Yes, allow creation'], ['Accept this file edit?'], ['Allow access to this file?'], ['Allow access to this URL?'], ['Allow calling this tool?'],
  ['Allow sandbox bypass for command execution?'], ['Requesting permission for a one-time admin escalation.'], ['Allow administrator elevation?'], ['Allow remote debugging?'],
  ['Requesting permission to elevate'], ['Allow access to ', 'this file?'], ['I will allow access to this file later. Accept this file edit when ready.'], ['Allow access to this folder?'],
];
out.watchPermission = chunkSeqs.map(chunks => {
  let tail = ''; const steps = [];
  for (const c of chunks) { const r = Agy.watchPermission(tail, c); steps.push({ chunk: c, waiting: r.waiting, tail: r.tail }); tail = r.tail; }
  return steps;
});

// ---- `agy usage --json`
const real = JSON.stringify({ conversation_id: '', status: 'SUCCESS', command: { name: 'usage', data: { groups: [
  { name: 'Gemini Models', buckets: [{ id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.9968, reset_time: '2026-12-10T06:13:08Z' }, { id: 'gemini-5h', window: '5h', remaining_fraction: 0.9874, reset_time: '2026-12-03T11:13:08Z' }] },
  { name: 'Claude and GPT models', buckets: [{ id: '3p-weekly', window: 'weekly', remaining_fraction: 1, reset_time: '1970-01-01T00:00:00Z' }, { id: '3p-5h', window: '5h', remaining_fraction: 1, reset_time: '1970-01-01T00:00:00Z' }] }] } } });
const usageTexts = [real, '  ' + real + '\n', '', 'not json', '{"status":"ERROR"}', 'null', '{"command":{"data":{"groups":[]}}}',
  '{"command":{"data":{"groups":[{"name":"Other","buckets":[{"window":"5h","remaining_fraction":0.5}]}]}}}',
  '{"command":{"data":{"groups":[{"name":"x","buckets":[]},{"name":"Gemini 2","buckets":[{"window":"weekly","remaining_fraction":0.2,"reset_time":"bad"}]}]}}}',
  '{"command":{"data":{"groups":[{"buckets":"no"}]}}}',
  '{"command":{"data":{"groups":[null,{"name":5,"buckets":[null,{"window":"5h","remaining_fraction":"0.5"},{"window":"5h","remaining_fraction":1.5,"reset_time":"2026-01-01T00:00:00.123+02:00"}]}]}}}'];
out.parseUsage = usageTexts.map(text => ({ text, out: J(parseUsage(text)) }));

// ---- Gemini accounts (other agy installs; lib/agy.js "Gemini accounts"): the cleaning, the account, the view, the
// folders, the environment. The copy itself (real file moves) is checked in agy_test.cpp over MemFiles.
const ACCTS = [
  undefined, 'x', [], [null, 5, 'a'],
  [{ id: 'Work', label: 'gm-work-long', home: 'D:\\agy-work' }, { id: 'bad id!', home: 'x' }, { id: 'default', home: 'x' }, { id: 'work', home: 'dup' }, { id: 'same' }, { id: 'exe-only', exe: 'E:\\agy2\\agy.exe' }],
  [{ id: ' -lead', home: 'x' }, { id: 'a'.repeat(24), home: 'x' }, { id: 'a'.repeat(25), home: 'y' }, { id: 7, label: 0, home: ' H ' }, { id: 'b', label: '  ', exe: ' e ' }, { id: 'c-', label: 'gé🙂mini-long', home: 'h' }, { id: 'UP', label: 'Up', home: 'u' }],
];
out.accounts = ACCTS.map(a => {
  const s = { label: 'gm', accounts: a };
  return { in: J(a), settings: Agy.settingsOf(s).accounts, view: Agy.accountsView(s),
    of: ['work', 'exe-only', 'up', 'default', 'gone', '', null].map(id => ({ id, out: Agy.accountOf(s, id) })) };
});
out.accountDirs = [
  { acct: { id: 'w', home: 'D:\\w' }, env: {}, home: 'C:\\H' },
  { acct: { id: 'w', home: 'D:\\w' }, env: { CLAUDE_DECK_AGY_CONVERSATIONS: 'T:\\c', CLAUDE_DECK_AGY_STATUS: 'T:\\s' }, home: 'C:\\H' },
  { acct: { id: 'default', home: '' }, env: { CLAUDE_DECK_AGY_CONVERSATIONS: 'T:\\c', CLAUDE_DECK_AGY_STATUS: 'T:\\s' }, home: 'C:\\H' },
  { acct: { id: 'default', home: '' }, env: {}, home: 'C:\\H' },
].map(c => ({ ...c, out: Agy.accountDirs(c.acct, { env: c.env, home: c.home }) }));
out.accountEnv = [];
for (const env of [{ UserProfile: 'C:\\Users\\u', HOMEDRIVE: 'C:', homepath: '\\Users\\u', Path: 'P' }, { HOME: '/u', PATH: 'p', Z: '1' }, {}])
  for (const acct of [{ id: 'w', home: 'D:\\agy-work' }, { id: 'r', home: 'E:' }, { id: 'u', home: '\\\\srv\\share\\agy' }, { id: 'p', home: '/agy-w' }, { id: 'default', home: '' }])
    for (const isWin of [true, false]) out.accountEnv.push({ env: entries(env), acct, isWin, out: entries(Agy.accountEnv(env, acct, isWin)) });

// ---- special prompts and auditors on a Gemini tile: agy's prompt on the screen, its turn, an auditor's --add-dir, its wording
out.promptVisible = ['', '>', '> ', '>\r\n', '>\n', '>x', 'x>', ' \t>\t', '────\n>\r\n────\n', `──\n>${E}[5;3H`, `──>${E}[5;3H`, '? for shortcuts      Gemini 4 Neon',
  'Generating...   esc to cancel', 'quote:\n>quoted text\nmore', '\n>\u00a0', '\n>\r', '\n>\rx', `${E}]0;t\x07>`, `a${E}[1m>${E}[0m`, `${E}[2J${E}[H text > here`, '❯ ', 'x\n  >']
  .map(recent => ({ recent, out: Agy.promptVisible(recent) }));
out.turnOf = [];
for (const running of [true, false]) for (const waiting of [true, false]) for (const state of [undefined, 'idle', 'busy', 'starting', null, 'odd'])
  out.turnOf.push({ running, waiting, live: state === undefined ? null : { state }, out: Agy.turnOf({ running, waiting, live: state === undefined ? null : { state } }) });
out.launchDirs = [[], ['C:\\ud\\auditors\\t1'], ['', 'C:\\a b\\x', 'D:\\y']].map(addDirs => ({ addDirs, args: Agy.launch({ exe: 'agy', conversationId: ID, env: {}, settings: {}, isWin: true, tileId: 't', addDirs }).args }));
// ---- a Gemini tile's own model (2026-12-06): the list, cleanModel (undefined written as the word), planModel, the launch
out.models = Agy.MODELS;
out.cleanModel = [null, '', '  ', 'default', 'Account', 'none', 'clear', 'account-default', 'gemini-4-neon-high', ' Gemini-4-Neon-HIGH ', 'gemini-3.1-pro', 'ab', 'abc', '-abc', '.abc', 'a b c', 'a;b', 'x'.repeat(64), 'x'.repeat(65), 'claude-opus-5-5-low', 'gemini_4', '--model evil']
  .map(v => { const m = Agy.cleanModel(v); return { v, out: m === undefined ? 'undefined' : m, stored: Agy.storedModel(v), name: Agy.modelName(Agy.storedModel(v)) }; });
out.planModel = [
  ['', { model: 'gemini-4-neon-high' }], ['gemini-4-neon-high', { model: 'gemini-4-neon-high' }], ['gemini-4-neon-high', { model: null }], ['gemini-4-neon-high', { model: 'default' }],
  ['gemini-4-neon-high', { default: true }], ['gemini-4-neon-high', { default: true, model: 'gemini-4-carbon-low' }], ['', { effort: 'high' }], ['', { effort: null, model: 'abc' }],
  ['', { model: 'two words' }], ['', { model: '' }], ['', {}], ['bad id!', { model: 'Gemini-4-Hydrogen-Low' }], ['', { default: false }], ['x-y-z', 'not an object'],
].map(([cur, change]) => ({ cur, change, out: Agy.planModel({ model: cur || null }, change) }));
out.launchModel = ['', 'gemini-4-neon-high', 'Gemini-4-Carbon-LOW', 'a b', '--evil'].map(model => ({ model, args: Agy.launch({ exe: 'agy', conversationId: ID, env: {}, settings: {}, isWin: true, tileId: 't', addDirs: ['C:\\ud\\auditors\\t1'], model }).args }));
out.auditorPromptAgy = require(path.join(root, 'lib', 'auditors.js')).auditorPrompt('', 'auditor 1', 'C:\\ud\\auditors\\t1', '\\', 'agy');

fs.writeFileSync(path.join(__dirname, '..', 'fixtures', 'deck', 'agy.json'), JSON.stringify(out, null, 1));
const n = Object.entries(out).map(([k, v]) => `${k} ${Array.isArray(v) ? v.length : 1}`).join(', ');
console.log(`agy.json: ${n}`);
