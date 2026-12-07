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
const ids = ['claude', 'gemini', 'openai', ''];
const kinds = ['claude', 'agy', 'cloud', 'shell', '', 'gemini'];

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
];
const accts = [{ dir: 'C:\\Users\\me\\.claude-vv', isDefault: false }, { dir: 'C:\\Users\\me\\.claude', isDefault: true }, { dir: '', isDefault: false }, { isDefault: true },
  { id: 'work', home: 'D:\\agy\\work', exe: '' }, { id: 'default', home: '', exe: '' }, { home: '/Users/u/agy2' }, { home: 'relative' }, null, {}];
const accountEnv = [];
for (const id of ids) for (const env of envs) for (const acct of accts) for (const isWin of [true, false]) {
  accountEnv.push({ id, env, acct, isWin, out: pairs(P.accountEnv(id, envOf(env), acct, isWin)) });
}
const stripEnv = [];
for (const env of envs) for (const names of [['CLAUDE_CONFIG_DIR'], ['home', 'X'], [], ['USERPROFILE', 'Home']]) for (const isWin of [true, false]) stripEnv.push({ env, names, isWin, out: pairs(P.stripEnv(envOf(env), names, isWin)) });

// ---- the views
const offered = [undefined, {}, { gemini: false }, { claude: false, gemini: true }, { gemini: null }, { gemini: 0 }];
const view = offered.map(o => ({ offered: o === undefined ? null : o, out: J(P.view(o)) }));

const claudeLists = [[], [{ id: 'claudev', label: 'vv', email: 'a@example.com' }, { id: 'claudets', label: 'ts', email: null }], [{ id: 'claude', label: '', email: '' }], [{ id: 'c1' }]];
const gemLists = [[], [{ id: 'default', label: 'gm' }], [{ id: 'default', label: 'gm' }, { id: 'work', label: 'gw' }, { id: 'lab', label: '' }]];
const allAccounts = [];
for (const claude of claudeLists) for (const accounts of gemLists) for (const off of [true, false]) allAccounts.push({ claude, offered: off, accounts, out: J(P.allAccounts({ claude, gemini: { offered: off, accounts } })) });

const claudeRowSets = [[], [{ id: 'claudev', keywords: ['claudev', 'cv'], dir: 'C:\\U\\.claude-vv', email: 'a@example.com', isDefault: false }, { id: 'claudets', keywords: ['claudets'], dir: 'C:\\U\\.claude-ts', email: null, isDefault: false }],
  [{ id: 'claude', keywords: [], dir: 'C:\\U\\.claude', email: null, isDefault: true }], [{ id: null, keywords: ['x'], dir: '', email: 'none@example.com' }]];
const aliasSets = [{}, { 'a@example.com': 'vv', claudets: 'ts', claudev: 'WRONG' }, { claude: 'cl' }];
const geminiSets = [null, { found: false, label: 'gm', accounts: [{ id: 'work', label: 'gw', exe: '', home: 'D:\\agy\\work' }] }, { found: true, label: 'gm', accounts: [] }, { found: true, label: '', accounts: [{ id: 'work', label: 'gw', exe: '', home: 'D:\\agy\\work' }, { id: 'lab', label: '', exe: 'D:\\agy2\\agy.exe', home: '' }] }];
const accountRows = [];
for (const claudeRows of claudeRowSets) for (const aliases of aliasSets) for (const gemini of geminiSets) accountRows.push({ claudeRows, aliases, gemini, out: J(P.accountRows({ claudeRows, aliases, gemini })) });

const rowSets = [null, [], [null, 3, 'x'],
  ...accountRows.map(c => c.out),
  [{ command: 'k', dir: 'd', label: 'l' }, { provider: 'openai', command: 'k', dir: 'd' }],
  [{ provider: 'gemini', id: 'default', command: '', dir: '', label: '  gx  ' }, { provider: 'gemini', id: null, command: '', dir: 'D:\\agy\\Home 3', label: 'My G3!' }, { provider: 'gemini', id: null, command: '', dir: '', label: 'same' },
    { provider: 'gemini', id: null, command: '', dir: 'D:\\x', label: '' }, { provider: 'gemini', id: null, command: ' D:\\a\\agy.exe ', dir: '', label: '--A  b__c--' },
    { provider: 'gemini', id: 'Kept-ID', command: '', dir: 'D:\\k', label: '' }, { provider: 'gemini', id: null, command: 'e', dir: 'h', label: 'a-very-long-label-that-goes-past-twenty-four' },
    { provider: 'gemini', id: null, command: 'e', dir: 'h', label: '!!!' }, { provider: 'claude', id: 'c', command: ' kw1, kw2 ', dir: ' ~/.claude-x ', label: ' lb ' }],
  [{ provider: 'gemini', id: 'default', label: '' }], [{ provider: 'gemini', id: 'default' }, { provider: 'gemini', id: 7, command: 3, dir: 4, label: 5 }],
];
const splitRows = rowSets.map(rows => ({ rows, out: J(P.splitRows(rows)) }));

const out = { defaultAccount: P.DEFAULT_ACCOUNT, registry, byId: ids.map(id => ({ id, out: J(P.byId(id)) })), byKind: kinds.map(kind => ({ kind, out: J(P.byKind(kind)) })),
  cleanStrip, stripList, accountEnv, stripEnv, view, allAccounts, accountRows, splitRows };
const file = path.join(root, 'core', 'test', 'fixtures', 'deck', 'providers.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log(`wrote providers -> ${path.relative(root, file)} (${fs.statSync(file).size} bytes): ${cleanStrip.length} strip lists, ${stripList.length} per-provider lists, ${accountEnv.length} environments, ${view.length} views, ${allAccounts.length} square lists, ${accountRows.length} tables, ${splitRows.length} tables back`);
