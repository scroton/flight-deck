#!/usr/bin/env node
'use strict';
// deck-page - puts a page of rows in the Flight Deck's asks tile, for the person at the deck to press (0.9.21):
//
//   start   SESSIONS TO OPEN: one row for each new session, with what it is to do. The person presses Start; the deck
//           opens the tile and types the row's text as its first prompt. No command opens a tile: this page is the way.
//   send    TEXT FOR SESSIONS THAT ALREADY RUN: one row each. The person presses Send; the text goes in as their words.
//
//   node deck-page.js <folder>            reads <folder>/page.json (or sessions.json), writes each row's text to
//                                         <folder>/<dir>/ASK.md, and tells the deck of the page
//   node deck-page.js <folder> --check    says what is wrong with it, writes nothing
//   node deck-page.js <folder> --forget   takes the page off the deck's list; the folder stays
//   node deck-page.js --help
//
// <folder>/page.json, a start page:
//   { "title": "Two more for the import", "note": "optional: what the person should know",
//     "sessions": [ { "tile": "IMPORT 4 Checks", "account": "work", "does": "one line: what it does, why now",
//                     "text": "The whole first prompt." } ] }
//   optional in a row: "ai" ("gemini", "codex", "grok"; none = Claude), "model", "cwd" (the folder it starts in),
//   "dir" (its folder's name here; none = its number)
// a send page: the same with "kind": "send"; "tile" is the running tile's title as `deck-board who` shows it, or
//   "session" its id (8 characters are enough). "when": "idle" types only at an idle prompt.
//
// Name every row's account as Settings > Accounts calls it. One folder = one page: run it again after a change and the
// page is replaced. The deck reads ASK.md at the moment the button is pressed. Exit: 0 done / 2 usage / 4 the page is
// wrong (nothing written).
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');

const USAGE = 'usage: node deck-page.js <folder> [--check | --forget]   (--help: what goes into <folder>/page.json)';
const AIS = ['gemini', 'codex', 'grok'];
const TEXT_MAX = 100000;
const str = v => (typeof v === 'string' || typeof v === 'number' ? String(v) : '').trim();

const stateDir = env => { const d = str(env.LAUNCH_PAGE_STATE_DIR); return d ? path.resolve(d.replace(/^~(?=[\\/]|$)/, os.homedir())) : path.join(os.homedir(), '.local', 'state', 'launch-pages'); };
// the page's id comes from its folder, so the same folder replaces its own page
const runOf = folder => path.resolve(folder).replace(/\\/g, '/').replace(/\/+$/, '');
const idOf = run => 'lp-' + crypto.createHash('sha1').update(run.toLowerCase(), 'utf8').digest('hex').slice(0, 12);

function read(folder) {
  for (const name of ['page.json', 'sessions.json']) {
    const f = path.join(folder, name);
    if (!fs.existsSync(f)) continue;
    try { return { j: JSON.parse(fs.readFileSync(f, 'utf8').replace(/^\uFEFF/, '')) }; } catch (e) { return { wrong: [`${name} is not JSON: ${e.message}`] }; }
  }
  return { wrong: [`${folder} has no page.json`] };
}
// -> { rec, texts: [[dir, text]], wrong: [lines] }
function plan(folder, env, now) {
  const { j, wrong: bad } = read(folder);
  if (bad) return { wrong: bad };
  const wrong = [], texts = [], sessions = [], dirs = new Set();
  const kind = str(j.kind).toLowerCase() || 'start', send = kind === 'send';
  if (kind !== 'start' && !send) wrong.push(`"kind" is "${kind}"; it is "start" (none = start) or "send"`);
  if (!str(j.title)) wrong.push('no "title"');
  const rows = Array.isArray(j.sessions) ? j.sessions : [];
  if (!rows.length) wrong.push('no rows in "sessions"');
  rows.forEach((r, i) => {
    const at = `row ${i + 1}`, dir = str(r && r.dir) || String(i + 1), tile = str(r && r.tile), ai = str(r && r.ai).toLowerCase();
    if (!r || typeof r !== 'object') { wrong.push(`${at}: not an object`); return; }
    if (!/^[^\\/:*?"<>|]+$/.test(dir) || /^\.+$/.test(dir)) wrong.push(`${at}: "dir" is one folder name, no path`);
    if (dirs.has(dir.toLowerCase())) wrong.push(`${at}: "dir" ${dir} is used twice`);
    dirs.add(dir.toLowerCase());
    if (!tile && !(send && str(r.session))) wrong.push(`${at}: no "tile" (${send ? 'the running session\'s title' : 'the new session\'s name'})`);
    if (!send && ai && ai !== 'claude' && !AIS.includes(ai)) wrong.push(`${at}: "ai" is "${ai}"; it is ${AIS.join(', ')}, or none for Claude`);
    if (!send && (!ai || ai === 'claude') && !str(r.account)) wrong.push(`${at}: no "account"`);
    if (send && str(r.session) && str(r.session).length < 8) wrong.push(`${at}: "session" needs 8 characters or more`);
    let text = typeof r.text === 'string' ? r.text.replace(/\r\n?/g, '\n').replace(/\s+$/, '') : '';
    if (text) texts.push([dir, text + '\n']);
    else { try { text = fs.readFileSync(path.join(folder, dir, 'ASK.md'), 'utf8').trim(); } catch { /* said below */ } }
    if (!text) wrong.push(`${at}: no "text", and no ${dir}/ASK.md`);
    if (text.length > TEXT_MAX) wrong.push(`${at}: its text is over ${TEXT_MAX} characters`);
    const s = { order: Number.isFinite(r.order) ? r.order : i + 1, dir };
    for (const k of send ? ['tile', 'session', 'does'] : ['tile', 'account', 'model', 'does', 'cwd']) if (str(r[k])) s[k] = str(r[k]);
    if (!send && AIS.includes(ai)) s.ai = ai;
    sessions.push(s);
  });
  const run = runOf(folder), id = idOf(run);
  const rec = { v: 1, id, run, title: str(j.title), page: `${run}/page.json`, built: now, sessions };
  if (str(j.note)) rec.note = str(j.note).replace(/\r/g, '');
  if (send) {
    rec.kind = 'send';
    if (str(j.when).toLowerCase() === 'idle') rec.when = 'idle';
    const by = str(env.CLAUDE_DECK_TILE).toLowerCase();                  // the tile that made it: it may send its own page, marked as its own
    if (/^[0-9a-z-]{8,64}$/.test(by)) rec.by = by;
  }
  return { rec, texts, wrong };
}

function main(argv, env) {
  if (argv.includes('--help') || argv.includes('-h')) { console.log(fs.readFileSync(__filename, 'utf8').split('\n').filter(l => l.startsWith('//')).map(l => l.replace(/^\/\/ ?/, '').trimEnd()).join('\n')); return 0; }
  const flags = argv.filter(a => a.startsWith('--')), args = argv.filter(a => !a.startsWith('--'));
  if (args.length !== 1 || flags.length > 1 || flags.some(f => f !== '--check' && f !== '--forget')) { console.error(USAGE); return 2; }
  const folder = path.resolve(args[0]), dir = stateDir(env);
  if (flags[0] === '--forget') {
    const f = path.join(dir, idOf(runOf(folder)) + '.json');
    if (fs.existsSync(f)) { fs.unlinkSync(f); console.log('the page is off the deck\'s list'); } else console.log('there was no page of that folder');
    return 0;
  }
  const p = plan(folder, env, Date.now());
  if (p.wrong.length) { console.error('not made:\n' + p.wrong.map(w => `  - ${w}`).join('\n')); return 4; }
  const n = p.rec.sessions.length, what = p.rec.kind === 'send' ? `Send to sessions: ${p.rec.title} (${n})` : `Start sessions: ${p.rec.title} (${n})`;
  if (flags[0] === '--check') { console.log(`fine: ${what}`); return 0; }
  for (const [d, text] of p.texts) { fs.mkdirSync(path.join(folder, d), { recursive: true }); fs.writeFileSync(path.join(folder, d, 'ASK.md'), text); }
  fs.mkdirSync(dir, { recursive: true });
  const tmp = path.join(dir, `.${p.rec.id}.tmp`);
  fs.writeFileSync(tmp, JSON.stringify(p.rec, null, 1)); fs.renameSync(tmp, path.join(dir, p.rec.id + '.json'));
  console.log(`${p.rec.id}: the asks tile lists it as "${what}". Tell the person in one line that it waits for them; nothing happens before they press.`);
  return 0;
}

if (require.main === module) { try { process.exitCode = main(process.argv.slice(2), process.env); } catch (e) { console.error(`deck-page: ${e.message}`); process.exitCode = 4; } }
module.exports = { main, plan, idOf, runOf, stateDir };
