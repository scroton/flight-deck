'use strict';
// Generate core/test/fixtures/deck/accountrules.json from the REAL lib/accountrules.js (required as it is).
//   node core/test/deck/gen-accountrules.js
// What each account sees is rules, not rank (2026-12-08): the cleaning (labels, selectors, rules), who a rule hides
// its thing from, the variables / folders / features hidden from an account, the "why" view, and the two lists of an
// earlier release as rows and back. The C++ test (accountrules_test.cpp) replays every case on
// core/deck/accountrules.cpp and compares.
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..', '..', '..');
const R = require(path.join(root, 'lib', 'accountrules.js'));
const J = v => (v === undefined ? null : JSON.parse(JSON.stringify(v)));

const accounts = [{ provider: 'claude', id: 'claudev' }, { provider: 'claude', id: 'claudeTS' }, { provider: 'gemini', id: 'gm' }, { provider: 'gemini', id: 'same' }, { provider: 'claude', id: 'same' }, { provider: 'codex', id: 'codex' }, { provider: 'grok', id: 'lab' }];
const out = { features: R.FEATURES, kinds: R.KINDS, accounts };

out.cleanWord = ['company', ' My Label! ', 'TEST', '', '---', 'é🙂', 'x'.repeat(30), 'a'.repeat(23) + '!b', 7, null, true, 'a  b__c'].map(v => ({ in: J(v), out: R.cleanWord(v) }));
out.cleanLabels = [undefined, null, 7, '', 'Company, test  company', ['Work', 'work', 5, null, 'a b'], 'a,b,c,d,e,f,g,h,i,j,k,l,m,n', { x: 1 }, 'gemini\tTEST\npersonal'].map(v => ({ in: J(v), out: R.cleanLabels(v) }));
out.cleanLabelMap = [undefined, [], 'x', { 'claude:claudev': 'Company test', 'gemini:gm': [], ' claude:x ': ['A'], 'nocolon': ['a'], 'Claude:x': ['a'], 'claude:': ['a'], 'gemini:two\nlines': ['a'], 'x:y': 7 }].map(v => ({ in: J(v), out: R.cleanLabelMap(v) }));
out.cleanSelector = ['all', 'Everyone', '*', '', '   ', 'provider gemini', 'PROVIDER:Claude', 'provider', 'provider ', 'provider !!', 'label test', 'label:My Label', 'label', 'test', 'Two Words', 'account gm', 'account claudev', 'account ClaudeTS',
  'account claude:claudeTS', 'account gemini gm', 'account same', 'account nobody', 'account claude:bad id', 'account a b:c', 'account:Gemini:gm', 'account ', 'accounting', 'provider\tgemini', 'label  spaced   out', 7, null, 'account claude:' + 'x'.repeat(65)]
  .map(v => ({ in: J(v), out: R.cleanSelector(v, accounts) }));
out.cleanWho = [undefined, '', 'provider gemini, label test; account gm\nall', ['provider:gemini', 'provider:gemini', 'label:Test', 3], 'a,b,,c', { a: 1 }, 'provider gemini,,; ;label x'].map(v => ({ in: J(v), out: R.cleanWho(v, accounts) }));

const rulesIn = [
  null, 5, {}, { kind: 'x', name: 'A', who: 'all' },
  { kind: 'variable', name: ' FLOOR_DB_URL ', way: 'hide', who: 'provider gemini', note: ' work secrets\tstay\nout  ' },
  { kind: 'variable', name: '*_DB_URL', way: 'keep', who: ['label company'] },
  { kind: 'variable', name: '*', who: 'all' }, { kind: 'variable', name: '**', who: 'all' }, { kind: 'variable', name: '9BAD', who: 'all' }, { kind: 'variable', name: 'A-B', who: 'all' }, { kind: 'variable', name: 'OK', who: '' },
  { kind: 'variable', name: 'A' + 'B'.repeat(79), who: 'all' }, { kind: 'variable', name: 'A' + 'B'.repeat(80), who: 'all' },
  { kind: 'feature', name: 'Links', way: 'hide', who: 'label test' }, { kind: 'feature', name: 'nope', who: 'all' }, { kind: 'feature', name: ' USAGE ', way: 'keep', who: 'account claudev', note: 7 },
  { kind: 'folder', name: ' D:\\private\\ ', way: 'keep', who: 'account claudev' }, { kind: 'folder', name: '', who: 'all' }, { kind: 'folder', name: 'x'.repeat(450), who: 'all', way: 'other' },
  { kind: 'variable', name: 'SECRET_*_KEY', way: 'hide', who: 'all', note: 'n'.repeat(300) },
  // patterns that would take a launch fact (the account's folder, the home, what the deck sets): they take the rest only
  { kind: 'variable', name: 'CLAUDE_*', way: 'hide', who: 'all' }, { kind: 'variable', name: 'HOME*', way: 'hide', who: 'provider gemini' }, { kind: 'variable', name: '*PROFILE', way: 'keep', who: 'label company' },
  { kind: 'variable', name: 'TERM_PROGRAM', way: 'hide', who: 'all' },
  // Codex and Grok accounts (2026-12-17): a pattern that would take CODEX_HOME / GROK_HOME takes the rest only; a feature per account
  { kind: 'variable', name: '*_HOME*', way: 'hide', who: 'provider codex' }, { kind: 'feature', name: 'past', way: 'hide', who: 'account lab' }, { kind: 'variable', name: 'SSOT_DB_URL', way: 'hide', who: 'account grok:lab' },
];
out.cleanRule = rulesIn.map(r => ({ in: J(r), out: J(R.cleanRule(r, accounts)) }));
const rules = R.cleanRules([...R.fromLists({ gemini: ['SLACK_MCP_TOKEN', 'FLOOR_DB_URL'], claude: ['ONLY_GEMINI_KEY'] }), ...rulesIn], accounts);
out.rules = rules;
out.cleanRules = [undefined, 'x', [], rulesIn].map(v => ({ in: J(v), out: R.cleanRules(v, accounts) }));
out.ruleWords = rules.map(r => R.ruleWords(r));
out.whoWords = [[], ['all'], ['provider:gemini', 'label:test', 'account:claude:claudev', 'account:gemini:gm'], ['odd']].map(w => ({ who: w, out: R.whoWords(w) }));

const labelMap = R.cleanLabelMap({ 'claude:claudev': ['company'], 'claude:claudeTS': 'test personal', 'gemini:gm': 'test', 'grok:lab': 'test' });
out.labelMap = labelMap;
// (Codex and Grok accounts, 2026-12-17: the same rules reach them)
const accts = [['claude', 'claudev'], ['claude', 'claudeTS'], ['gemini', 'gm'], ['gemini', 'other'], ['claude', 'main'], ['openai', 'x'], ['codex', 'codex'], ['grok', 'lab']].map(([p, id]) => R.accountOf(p, id, labelMap));
out.accountOf = accts.map(a => ({ provider: a.provider, id: a.id, labels: a.labels, key: R.accountKey(a) }));
out.matches = [];
for (const sel of ['all', 'provider:claude', 'provider:gemini', 'label:test', 'label:company', 'label:gemini', 'account:claude:claudev', 'account:gemini:gm', 'account:claude:gm', 'odd', '', 'provider:codex', 'account:grok:lab', 'label:grok']) for (const a of accts) out.matches.push({ sel, acct: R.accountKey(a), out: R.matches(sel, a) });
out.hides = [];
rules.forEach((r, i) => accts.forEach(a => out.hides.push({ rule: i, acct: R.accountKey(a), out: R.hides(r, a) })));

out.nameMatches = [];
for (const [p, n] of [['A', 'A'], ['A', 'a'], ['*', ''], ['*', 'x'], ['A*', 'A'], ['A*', 'AB'], ['*A', 'BA'], ['*A', 'AB'], ['A*A', 'A'], ['A*A', 'AA'], ['A*B*C', 'AxxBxxC'], ['A*B*C', 'AxxC'], ['A**C', 'AC'], ['*_db_URL', 'Floor_Db_Url'], ['FLOOR_DB_URL', 'floor_db_url'],
  ['SECRET_*_KEY', 'SECRET_KEY'], ['SECRET_*_KEY', 'SECRET_X_KEY'], ['Ä*', 'ä1'], ['A*', 'É']]) for (const ci of [true, false]) out.nameMatches.push({ p, n, ci, out: R.nameMatches(p, n, ci) });

const names = ['PATH', 'SLACK_MCP_TOKEN', 'Floor_Db_Url', 'SSOT_DB_URL', 'ONLY_GEMINI_KEY', 'SECRET_A_KEY', 'secret_b_key', 'HOME', 'CLAUDE_CONFIG_DIR', 'Claude_Config_Dir', 'CLAUDE_OTHER', 'UserProfile', 'USERPROFILE', 'MYPROFILE',
  'HOMEDRIVE', 'HOMEPATH', 'HOMEPAGE', 'TERM_PROGRAM', 'COLORTERM', 'CLAUDE_CODE_FORCE_SESSION_PERSISTENCE', 'CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG', 'CODEX_HOME', 'codex_home', 'GROK_HOME', 'CODEX_HOMES'];
out.launchFacts = names.concat(['home', 'x']).flatMap(n => [true, false].map(isWin => ({ n, isWin, out: R.isLaunchFact(n, isWin) })));
out.names = names;
out.hiddenVariables = [];
for (const a of accts) for (const isWin of [true, false]) out.hiddenVariables.push({ acct: R.accountKey(a), isWin, out: R.hiddenVariables(rules, a, names, isWin) });
out.envFor = [];
{ const env = {}; for (const n of names) env[n] = 'v-' + n;
  for (const a of accts.slice(0, 3)) for (const isWin of [true, false]) out.envFor.push({ acct: R.accountKey(a), isWin, env: Object.entries(env), out: Object.entries(R.envFor(rules, a, env, isWin)) }); }
out.folderRule = [];
for (const f of ['D:\\private', 'd:/PRIVATE/x/y', 'D:\\privateer', 'D:\\priv', '', 'D:\\private\\\\', '/home/x']) for (const a of accts.slice(0, 3)) for (const isWin of [true, false]) out.folderRule.push({ folder: f, acct: R.accountKey(a), isWin, out: R.folderRule(rules, a, f, isWin) });
out.featureRule = [];
for (const f of R.featureIds().concat(['nope'])) for (const a of accts) out.featureRule.push({ feature: f, acct: R.accountKey(a), out: R.featureRule(rules, a, f) });
out.why = [];
for (const a of accts) for (const isWin of [true, false]) out.why.push({ acct: R.accountKey(a), isWin, out: J(R.why(rules, a, names, isWin)) });
out.whyNone = J(R.why([], accts[0], names, true));

// the two lists of an earlier release as rows, and back
out.fromLists = [undefined, {}, { gemini: ['A', 'A', 'B', '9x', 'a-b', 7], claude: ['K'] }, { gemini: 'x', claude: null }, { claude: ['A'], gemini: ['A'] }].map(l => ({ in: J(l), out: R.fromLists(l) }));
out.toLists = [[], rules, R.fromLists({ gemini: ['A', 'B'], claude: ['C'] })].map(rs => ({ rules: rs, out: R.toLists(rs) }));
out.withList = [];
for (const [provider, list] of [['gemini', ['FLOOR_DB_URL', 'NEW_ONE']], ['gemini', []], ['claude', ['K', 'ONLY_GEMINI_KEY', 'K', 'bad name']], ['gemini', 'x'], ['claude', ['Z']]]) {
  out.withList.push({ rules, provider, names: J(list), out: R.withList(rules, provider, list) });
  out.withList.push({ rules: [], provider, names: J(list), out: R.withList([], provider, list) });
}

const file = path.join(root, 'core', 'test', 'fixtures', 'deck', 'accountrules.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log(`wrote accountrules -> ${path.relative(root, file)} (${fs.statSync(file).size} bytes): ${rules.length} rules, ${out.cleanSelector.length} selectors, ${out.hides.length} hides, ${out.nameMatches.length} name matches, ${out.why.length} why views, ${out.withList.length} list saves`);
