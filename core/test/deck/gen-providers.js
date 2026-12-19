'use strict';
// Generate core/test/fixtures/deck/providers.json from the REAL lib/providers.js (required as it is).
//   node core/test/deck/gen-providers.js
// The provider registry and the one view over every provider's accounts: the registry itself, byId / byKind, the strip
// lists, an account's environment (as ordered pairs: a JS object's key order is the C++ list's order), the squares
// (allAccounts), Settings > Accounts (accountRows) and the table's way back (splitRows). The C++ test
// (providers_test.cpp) compares core/deck/providers.cpp to every row.
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..', '..', '..');
const P = require(path.join(root, 'lib', 'providers.js'));
const J = o => JSON.parse(JSON.stringify(o === undefined ? null : o));
const pairs = env => Object.keys(env).map(k => [k, env[k]]);
const envOf = list => Object.fromEntries(list);

const registry = J(P.list());
const ids = ['claude', 'gemini', 'codex', 'grok', 'openai', ''];
const kinds = ['claude', 'agy', 'cloud', 'shell', '', 'gemini', 'codex', 'grok'];

// ---- strip lists
const stripIn = [' A_B, c9  A_B 9x a-b ,', ['X', 'X', 7, ''], undefined, '', 'ONE TWO', [], ['_ok', 'a b', ' pad '], null, 5, 'A,B,,C', '\tT1\n T2 '];
const fallbacks = [[], ['D'], ['D', 'E', 'D']];
const cleanStrip = [];
for (const v of stripIn) for (const fb of fallbacks) cleanStrip.push({ v: v === undefined ? null : v, undef: v === undefined, fallback: fb, out: P.cleanStrip(v, fb) });
const settingsIn = [{}, { agy: { stripEnv: 'ONE TWO' } }, { claude: { stripEnv: ['K', 'K2'] } }, { agy: { stripEnv: [] }, claude: { stripEnv: '' } }, { agy: 'x', claude: 3 }, { agy: {}, claude: {} }, null];
const stripList = [];
for (const s of settingsIn) for (const id of ids) stripList.push({ settings: s, id, out: P.stripList(s, id) });

// ---- an account's environment
const envs = [
  [['PATH', 'p'], ['CLAUDE_CONFIG_DIR', 'old'], ['USERPROFILE', 'C:\\Users\\me'], ['HOMEDRIVE', 'C:'], ['HOMEPATH', '\\Users\\me'], ['X', '1']],
  [['claude_config_dir', 'lower'], ['Home', 'h'], ['userprofile', 'u']],
  [['HOME', '/Users/u'], ['X', '1']],
  [],
  [['PATH', 'p'], ['codex_home', 'C:\\Users\\me\\.codex-old'], ['GROK_HOME', 'D:\\grok\\old'], ['X', '1']],
];
const accts = [{ dir: 'C:\\Users\\me\\.claude-vv', standard: false }, { dir: 'C:\\Users\\me\\.claude', standard: true }, { dir: '', standard: false }, { standard: true },
  { id: 'work', home: 'D:\\agy\\work', exe: '' }, { id: 'default', home: '', exe: '' }, { home: '/Users/u/agy2' }, { home: 'relative' }, null, {},
  { dir: 'D:\\accounts\\codex-work' }, { dir: '/Users/u/.grok-lab', standard: true }];
const accountEnv = [];
for (const id of ids) for (const env of envs) for (const acct of accts) for (const isWin of [true, false]) {
  accountEnv.push({ id, env, acct, isWin, out: pairs(P.accountEnv(id, envOf(env), acct, isWin)) });
}
const stripEnv = [];
for (const env of envs) for (const names of [['CLAUDE_CONFIG_DIR'], ['home', 'X'], [], ['USERPROFILE', 'Home']]) for (const isWin of [true, false]) stripEnv.push({ env, names, isWin, out: pairs(P.stripEnv(envOf(env), names, isWin)) });

// ---- the views
const offered = [undefined, {}, { gemini: false }, { claude: false, gemini: true }, { gemini: null }, { gemini: 0 }, { codex: false, grok: true }, { grok: false }];
const view = offered.map(o => ({ offered: o === undefined ? null : o, out: J(P.view(o)) }));

const claudeLists = [[], [{ id: 'claudev', label: 'vv', email: 'a@example.com' }, { id: 'claudets', label: 'ts', email: null }], [{ id: 'claude', label: '', email: '' }], [{ id: 'c1' }]];
const gemLists = [[], [{ id: 'default', label: 'gm' }], [{ id: 'default', label: 'gm' }, { id: 'work', label: 'gw' }, { id: 'lab', label: '' }]];
const allAccounts = [];
// the user's order (settings.accountOrder): none, one that puts a Gemini row first, one that names rows that are not there
const orders = [null, ['gemini:work', 'claude:claudets', 'gemini:nobody', 'claude:claudev'], ['claude:c1', 'x', 7]];
for (const claude of claudeLists) for (const accounts of gemLists) for (const off of [true, false]) for (const order of orders)
  allAccounts.push({ claude, offered: off, accounts, order, agents: null, out: J(P.allAccounts({ claude, gemini: { offered: off, accounts }, order })) });
// Codex and Grok accounts (2026-12-17): beside the others, in the user's order
const agentSets = [{ codex: { offered: true, accounts: [{ id: 'codex', label: 'cx' }, { id: 'work', label: '' }] }, grok: { offered: false, accounts: [{ id: 'grok', label: 'gk' }] } },
  { codex: { offered: 1, accounts: [] }, grok: { offered: true, accounts: [{ id: 'grok', label: 'gk' }, { id: 'lab', label: 'gl' }] } }, { codex: 'x', grok: null }];
for (const agents of agentSets) for (const order of [null, ['grok:lab', 'codex:work', 'claude:claudets', 'gemini:work']])
  allAccounts.push({ claude: claudeLists[1], offered: true, accounts: gemLists[2], order, agents, out: J(P.allAccounts({ claude: claudeLists[1], gemini: { offered: true, accounts: gemLists[2] }, order, ...agents })) });

const claudeRowSets = [[], [{ id: 'claudev', keywords: ['claudev', 'cv'], dir: 'C:\\U\\.claude-vv', email: 'a@example.com', standard: false }, { id: 'claudets', keywords: ['claudets'], dir: 'C:\\U\\.claude-ts', email: null, standard: false }],
  [{ id: 'claude', keywords: [], dir: 'C:\\U\\.claude', email: null, standard: true }], [{ id: null, keywords: ['x'], dir: '', email: 'none@example.com' }]];
const aliasSets = [{}, { 'a@example.com': 'vv', claudets: 'ts', claudev: 'WRONG' }, { claude: 'cl' }, { 'a@example.com': 'vv', 'id:claudev': 'own', 'id:claude': 'main', 'id:null': 'no' }];   // ("id:<id>": a row's own label, 2026-12-08)
const geminiSets = [null, { found: false, label: 'gm', accounts: [{ id: 'work', label: 'gw', exe: '', home: 'D:\\agy\\work' }] }, { found: true, label: 'gm', accounts: [] }, { found: true, label: '', accounts: [{ id: 'work', label: 'gw', exe: '', home: 'D:\\agy\\work' }, { id: 'lab', label: '', exe: 'D:\\agy2\\agy.exe', home: '' }] }];
const accountRows = [];
for (const claudeRows of claudeRowSets) for (const aliases of aliasSets) for (const gemini of geminiSets) for (const order of [null, ['gemini:lab', 'claude:claudets']])
  accountRows.push({ claudeRows, aliases, gemini, order, agents: null, out: J(P.accountRows({ claudeRows, aliases, gemini, order })) });
const agentRowSets = [{ codex: { found: true, accounts: [{ id: 'codex', label: 'cx', home: '' }, { id: 'work', label: '', home: 'D:\\cx\\work' }] }, grok: { found: false, accounts: [{ id: 'grok', label: 'gk', home: '' }] } },
  { codex: null, grok: { found: true, accounts: [{ id: 'grok', label: 'gk', home: '' }, { id: 'lab', label: 'gl', home: '/Users/u/.grok-lab' }] } }];
for (const agents of agentRowSets) for (const order of [null, ['grok:lab', 'codex:work', 'gemini:lab', 'claude:claudets']])
  accountRows.push({ claudeRows: claudeRowSets[1], aliases: aliasSets[1], gemini: geminiSets[3], order, agents, out: J(P.accountRows({ claudeRows: claudeRowSets[1], aliases: aliasSets[1], gemini: geminiSets[3], order, ...agents })) });

const rowSets = [null, [], [null, 3, 'x'],
  ...accountRows.map(c => c.out),
  [{ command: 'k', dir: 'd', label: 'l' }, { provider: 'openai', command: 'k', dir: 'd' }],
  [{ provider: 'gemini', id: 'default', command: '', dir: '', label: '  gx  ' }, { provider: 'gemini', id: null, command: '', dir: 'D:\\agy\\Home 3', label: 'My G3!' }, { provider: 'gemini', id: null, command: '', dir: '', label: 'same' },
    { provider: 'gemini', id: null, command: '', dir: 'D:\\x', label: '' }, { provider: 'gemini', id: null, command: ' D:\\a\\agy.exe ', dir: '', label: '--A  b__c--' },
    { provider: 'gemini', id: 'Kept-ID', command: '', dir: 'D:\\k', label: '' }, { provider: 'gemini', id: null, command: 'e', dir: 'h', label: 'a-very-long-label-that-goes-past-twenty-four' },
    { provider: 'gemini', id: null, command: 'e', dir: 'h', label: '!!!' }, { provider: 'claude', id: 'c', command: ' kw1, kw2 ', dir: ' ~/.claude-x ', label: ' lb ' }],
  [{ provider: 'gemini', id: 'default', label: '' }], [{ provider: 'gemini', id: 'default' }, { provider: 'gemini', id: 7, command: 3, dir: 4, label: 5 }],
  // Codex and Grok rows (2026-12-17): the first row keeps its id, a new one gets its label's, a taken one -2
  [{ provider: 'codex', id: 'codex', command: 'ignored', dir: '', label: ' cx ' }, { provider: 'codex', id: null, command: '', dir: ' D:\\cx\\Work ', label: 'Work!' },
    { provider: 'codex', id: null, command: '', dir: 'D:\\cx\\w2', label: 'work' }, { provider: 'codex', id: null, command: '', dir: 'D:\\x', label: '' },
    { provider: 'grok', id: 'grok', command: '', dir: '', label: 'gk' }, { provider: 'grok', id: null, command: '', dir: '/Users/u/.grok-lab', label: 'lab' },
    { provider: 'claude', id: 'c', command: 'kw', dir: '~/.claude-c', label: 'c' }, { provider: 'gemini', id: 'default', command: '', dir: '', label: 'gm' }],
  [{ provider: 'grok', id: 'grok', label: '' }],
];
const splitRows = [];
for (const rows of rowSets) for (const hasGemini of [false, true]) splitRows.push({ rows, hasGemini, hasCodex: false, hasGrok: false, out: J(P.splitRows(rows, hasGemini)) });
for (const rows of rowSets.slice(-3)) for (const [hasCodex, hasGrok] of [[true, false], [false, true], [true, true]]) splitRows.push({ rows, hasGemini: true, hasCodex, hasGrok, out: J(P.splitRows(rows, true, hasCodex, hasGrok)) });
// a Codex or Grok account list as stored, and the first start of a deck with them (2026-12-17)
const accountLists = [null, 'x', [], [null, 3, { id: '' }, { id: 'Bad Id' }, { id: '-x' }], [{ id: 'codex', label: ' cx ', home: '' }, { id: 'CODEX', label: 'dup id' }, { id: 'work', label: 'a-long-label', home: ' D:\\cx\\work ' }, { id: 'w2', label: '', home: 'd:\\CX\\WORK' }, { id: 'w3', home: 7 }],
  [{ id: 'a'.repeat(24), label: 'x' }, { id: 'b'.repeat(25), label: 'y' }]];
const cleanAccounts = accountLists.map(list => ({ list, out: J(P.cleanAccounts(list)) }));
const agentSettings = [null, {}, { codex: { label: 'mine' }, grok: { label: '  ' } }, { codex: { label: 'a-very-long' }, codexAccounts: [], grokAccounts: 'x' }, { codexAccounts: [{ id: 'cx', label: '', home: '' }], grokAccounts: [{ id: 'grok' }, { id: 'lab', home: 'D:\\g' }] }, { codex: 'x', grok: { label: 5 } }];
const agentAccounts = [];
for (const s of agentSettings) for (const id of ids) agentAccounts.push({ settings: s, id, out: J(P.agentAccounts(s, id)) });
// the table's places -> settings.accountOrder (a Claude row by a keyword of its account; one that names no account is left out)
const idOf = k => ({ claudev: 'claudev', cv: 'claudev', claudets: 'claudets' }[k] || '');
const orderFrom = [null, [], [null, 3], [{ provider: 'gemini', key: 'gm' }, { provider: 'claude', key: 'cv' }, { provider: 'claude', key: 'claudev' }, { key: 'claudets' }, { provider: 'claude', key: 'nobody' }, { provider: 'gemini', key: '' }, { provider: 'gemini', key: 7 }],
  [{ provider: 'grok', key: 'lab' }, { provider: 'codex', key: 'codex' }, { provider: 'codex', key: 'codex' }, { provider: 'openai', key: 'cv' }, { provider: 'grok', key: '' }]]
  .map(list => ({ list, out: J(P.orderFrom(list, idOf)) }));
const ordered = [{ rows: null, order: null }, { rows: [{ provider: 'claude', id: 'a' }, { id: 'b' }, { provider: 'gemini', id: 'a' }, { provider: 'gemini', id: null }], order: ['gemini:a', 'claude:b'] },
  { rows: [{ provider: 'claude', id: 'a' }, { provider: 'claude', id: 'b' }], order: 'x' }, { rows: [{ provider: 'claude', id: 'a' }, { provider: 'claude', id: 'b' }], order: ['claude:b', 'claude:b', 'claude:a'] }]
  .map(c => ({ ...c, out: J(P.ordered(c.rows, c.order)) }));

const out = { registry, byId: ids.map(id => ({ id, out: J(P.byId(id)) })), byKind: kinds.map(kind => ({ kind, out: J(P.byKind(kind)) })),
  cleanStrip, stripList, accountEnv, stripEnv, view, allAccounts, accountRows, splitRows, orderFrom, ordered, cleanAccounts, agentAccounts, orderIds: { claudev: 'claudev', cv: 'claudev', claudets: 'claudets' } };
const file = path.join(root, 'core', 'test', 'fixtures', 'deck', 'providers.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log(`wrote providers -> ${path.relative(root, file)} (${fs.statSync(file).size} bytes): ${cleanStrip.length} strip lists, ${stripList.length} per-provider lists, ${accountEnv.length} environments, ${view.length} views, ${allAccounts.length} square lists, ${accountRows.length} tables, ${splitRows.length} tables back, ${cleanAccounts.length + agentAccounts.length} Codex / Grok account lists`);
