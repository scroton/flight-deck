#!/usr/bin/env node
'use strict';
// deck-page - puts a page of rows in the Flight Deck's asks tile, for the person at the deck to press (0.9.21):
//
//   start   SESSIONS TO OPEN: one row for each new session, with what it is to do. The person presses Start; the deck
//           opens the tile and types the row's text as its first prompt. No command opens a tile: this page is the way.
//   send    TEXT FOR SESSIONS THAT ALREADY RUN: one row each. The person presses Send; the text goes in as their words.
//   run     COMMANDS A RULE KEEPS YOU FROM: one row each. The person reads every one, ticks it, and presses Run; the deck
//           opens a terminal tile and runs exactly what stood there. Read BE CERTAIN below before you make one.
//
//   node deck-page.js <folder>            reads <folder>/page.json (or sessions.json), writes each row's text to
//                                         <folder>/<dir>/ASK.md, and tells the deck of the page
//   node deck-page.js <folder> --check    says what is wrong with it, writes nothing
//   node deck-page.js <folder> --certain  a run page only: made with this word, and not without it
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
// a run page (at most 10 rows, run in this order; the first that fails stops the rest):
//   { "kind": "run", "title": "Remove the old build folder", "why": "the rule or refusal that stops you, in plain words",
//     "close": true, "cwd": "C:/work/app",
//     "sessions": [ { "tile": "what this row does, in a few words", "does": "why it is needed",
//                     "changes": "every file, folder or setting it changes or deletes, by name",
//                     "undo": "no  /  yes: how", "checked": "what you looked at just now, and what you saw",
//                     "command": "Remove-Item -LiteralPath 'C:\\work\\app\\build-old' -Recurse" } ] }
//   "close": the deck first closes your own tile, once you are idle (say so, and leave nothing unsaved). "cwd": the folder
//   every row starts in (none = the home folder). Windows PowerShell 5.1 runs them on Windows, zsh on a Mac.
//
// BE CERTAIN. The person runs these with all their rights, on your word; nothing else checks them. Before --certain, for
// every row, each of these is true, and you looked now, not earlier:
//   1. It is the very thing you were stopped from, and no more. Nothing added "while we are at it".
//   2. Every path is written in full and you have just listed what is there. No * in anything that deletes, moves or
//      overwrites; no variable that this same row does not set. Each row is a new shell in "cwd": nothing carries over.
//      The row stops at the first thing that fails, also a program that ends with a number other than 0. One that does so when
//      all is well (robocopy) goes in one block that puts it right: & { robocopy ...; if ($LASTEXITCODE -lt 8) { $global:LASTEXITCODE = 0 } }
//      No exit, break or return: a row that leaves before its last line counts as failed.
//   3. You tried what can be tried without changing anything (-WhatIf, --dry-run, a list of what it would touch).
//   4. Nobody else needs what it changes: no other session, tile, program, link or scheduled task. You looked.
//   5. "undo" is honest. If it cannot be undone and the thing has worth, the row before it makes a copy.
//   6. It is still right if it is pressed tomorrow. Where that depends on something, the row itself looks first and stops:
//      if (Get-ChildItem -LiteralPath '...') { throw 'not empty any more' }
//   7. The person can read it: short, plain, no encoded text, no download that is run, no password, key or token.
//   8. They have not said no to it, and no rule of theirs forbids it outright. A page is how you ASK; it is no way round a no.
// One of them not certain: make no page. Say what you do not know, or ask.
//
// Name every row's account as Settings > Accounts calls it. One folder = one page: run it again after a change and the
// page is replaced. The deck reads ASK.md (a run page: COMMAND.txt) at the moment the button is pressed.
// Exit: 0 done / 2 usage / 4 the page is wrong (nothing written).
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');

const USAGE = 'usage: node deck-page.js <folder> [--check | --certain | --forget]   (--help: what goes into <folder>/page.json)';
const AIS = ['gemini', 'codex', 'grok'];
const TEXT_MAX = 100000;
// a run page, as the deck takes it (core/deck/runpage.cpp; what is refused here is refused there too)
const RUN_ROWS = 10, COMMAND_MAX = 4000, COMMANDS_MAX = 10000, WORDS_MAX = 600, NOTE_MAX = 2000;
const unseen = c => (c < 0x20 ? c !== 10 && c !== 9 : c === 0x7F || (c >= 0x80 && c < 0xA1) || [0xAD, 0x034F, 0x061C, 0x115F, 0x1160, 0x1680, 0x17B4, 0x17B5, 0x2800, 0x3000, 0x3164, 0xFEFF, 0xFFA0].includes(c)
  || (c >= 0x180B && c <= 0x180F) || (c >= 0x2000 && c <= 0x200F) || (c >= 0x2028 && c <= 0x202F) || (c >= 0x205F && c <= 0x206F) || (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFFF0 && c <= 0xFFFD)
  || (c >= 0xD800 && c <= 0xF8FF) || c === 0x110BD || c === 0x110CD || (c >= 0x13430 && c <= 0x1345F) || (c >= 0x1BCA0 && c <= 0x1BCA3) || (c >= 0x1D173 && c <= 0x1D17A) || c >= 0xE0000);
const turnsRound = c => (c >= 0x0590 && c <= 0x08FF) || (c >= 0xFB1D && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFE) || (c >= 0x10800 && c <= 0x10FFF) || (c >= 0x1E800 && c <= 0x1EFFF);
// why a command cannot be on a page ('' = it can): what the person could not see, or could not read
function commandProblem(t) {
  if (!t.trim()) return 'it is empty';
  if ([...t].length > COMMAND_MAX) return `it is over ${COMMAND_MAX} characters, too long to read before it runs`;
  for (const ch of t) { const c = ch.codePointAt(0); if (unseen(c)) return `it holds a character that cannot be seen (U+${c.toString(16).toUpperCase().padStart(4, '0')})`; if (turnsRound(c)) return 'it holds letters written from right to left, which are not drawn in the order the shell reads them in'; }
  if (/\n[ \t]*\n[ \t]*\n[ \t]*\n/.test(t)) return 'it has more than two empty lines in a row, which could hide the lines below';
  if (/[ \t]{41}/.test(t)) return 'it has a long run of blanks, which could hide what follows';
  if (/\b(powershell|pwsh)\b[^\n]*\s-e(c|nc?|ncodedcommand)?\s|frombase64string|base64\s+(-d|-D|--decode)/i.test(t)) return 'it holds encoded text: nobody can read what it runs';
  if (/\b(iex|invoke-expression)\b|(curl|wget)\b[^\n]*\|\s*(sudo\s+)?(ba|z)?sh\b/i.test(t)) return 'it runs text it gets from elsewhere: nobody can read here what that is';
  return '';
}
const str = v => (typeof v === 'string' || typeof v === 'number' ? String(v) : '').trim();

const stateDir = env => { const d = str(env.LAUNCH_PAGE_STATE_DIR); return d ? path.resolve(d.replace(/^~(?=[\\/]|$)/, os.homedir())) : path.join(os.homedir(), '.local', 'state', 'launch-pages'); };
// where a Codex or Grok tile's sandbox lets it write, when the folder above is refused: <its start folder>/.flight-deck/launch-pages
// (the deck sets CLAUDE_DECK_ASKS to .../.flight-deck/asks in those tiles, and reads this folder beside the other)
const ownDir = env => { const a = str(env.CLAUDE_DECK_ASKS); return a && path.basename(path.dirname(path.resolve(a))) === '.flight-deck' ? path.join(path.dirname(path.resolve(a)), 'launch-pages') : ''; };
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
// a run page's row: its command as it will be shown; what is missing or wrong goes into `wrong`
function runRow(r, at, dir, folder, wrong) {
  const say = { changes: 'what it changes or deletes, by name', undo: 'whether it can be undone, and how', checked: 'what you looked at just now and what you saw' };
  for (const k of Object.keys(say)) if (!str(r[k])) wrong.push(`${at}: no "${k}" (${say[k]})`);
  for (const k of ['tile', 'does', ...Object.keys(say)]) if (str(r[k]).length > (k === 'tile' ? 200 : WORDS_MAX)) wrong.push(`${at}: "${k}" is over ${k === 'tile' ? 200 : WORDS_MAX} characters`);
  const t = (typeof r.command === 'string' ? r.command : '').replace(/\r\n?/g, '\n').replace(/\s+$/, ''), bad = commandProblem(t);
  if (bad) wrong.push(typeof r.command === 'string' ? `${at}: its command is refused: ${bad}` : `${at}: no "command"`);
  return t;
}
// -> { rec, texts: [[dir, text]], wrong: [lines] }
function plan(folder, env, now) {
  const { j, wrong: bad } = read(folder);
  if (bad) return { wrong: bad };
  const wrong = [], texts = [], sessions = [], dirs = new Set();
  const kind = str(j.kind).toLowerCase() || 'start', send = kind === 'send', runs = kind === 'run';
  if (kind !== 'start' && !send && !runs) wrong.push(`"kind" is "${kind}"; it is "start" (none = start), "send" or "run"`);
  if (!str(j.title)) wrong.push('no "title"');
  const rows = Array.isArray(j.sessions) ? j.sessions : [];
  if (!rows.length) wrong.push('no rows in "sessions"');
  if (runs) {
    if (rows.length > RUN_ROWS) wrong.push(`${rows.length} rows: a run page has ${RUN_ROWS} at most, more than that nobody reads`);
    if (!str(j.why)) wrong.push('no "why": the rule or refusal that keeps you from running these yourself');
    if (str(j.why).length > WORDS_MAX) wrong.push(`"why" is over ${WORDS_MAX} characters`);
    if (str(j.title).length > 200) wrong.push('"title" is over 200 characters');
    if (Buffer.byteLength(str(j.note)) > NOTE_MAX) wrong.push(`"note" is over ${NOTE_MAX} bytes`);
    if (str(j.cwd) && !/^([A-Za-z]:[\\/]|\/(?!\/))/.test(str(j.cwd))) wrong.push('"cwd" is a full path on a drive of this computer (no \\\\server path)');
    else if (str(j.cwd) && !fs.existsSync(str(j.cwd))) wrong.push(`"cwd" is not there: ${str(j.cwd)}`);
    if ('close' in j && typeof j.close !== 'boolean') wrong.push('"close" is true or false');
  }
  let all = 0;
  rows.forEach((r, i) => {
    const at = `row ${i + 1}`, dir = str(r && r.dir) || String(i + 1), tile = str(r && r.tile), ai = str(r && r.ai).toLowerCase();
    if (!r || typeof r !== 'object') { wrong.push(`${at}: not an object`); return; }
    if (!/^[^\\/:*?"<>|]+$/.test(dir) || /^\.+$/.test(dir)) wrong.push(`${at}: "dir" is one folder name, no path`);
    if (Buffer.byteLength(dir) > 80) wrong.push(`${at}: "dir" is over 80 bytes`);
    if (dirs.has(dir.toLowerCase())) wrong.push(`${at}: "dir" ${dir} is used twice`);
    dirs.add(dir.toLowerCase());
    if (!tile && !(send && str(r.session))) wrong.push(`${at}: no "tile" (${send ? 'the running session\'s title' : runs ? 'what the row does, in a few words' : 'the new session\'s name'})`);
    if (runs) { const t = runRow(r, at, dir, folder, wrong); texts.push([dir, t + '\n']); all += [...t].length; sessions.push({ order: i + 1, dir, tile, ...Object.fromEntries(['does', 'changes', 'undo', 'checked'].filter(k => str(r[k])).map(k => [k, str(r[k])])) }); return; }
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
  if (all > COMMANDS_MAX) wrong.push(`the commands are over ${COMMANDS_MAX} characters together, too much to read before they run`);
  const run = runOf(folder), id = idOf(run);
  const rec = { v: 1, id, run, title: str(j.title), page: `${run}/page.json`, built: now, sessions };
  if (str(j.note)) rec.note = str(j.note).replace(/\r/g, '');
  if (send || runs) {
    rec.kind = kind;
    if (send && str(j.when).toLowerCase() === 'idle') rec.when = 'idle';
    if (runs) { rec.why = str(j.why); rec.close = j.close === true; if (str(j.cwd)) rec.cwd = str(j.cwd); if (/^[0-9a-zA-Z-]{8,64}$/.test(str(env.CLAUDE_CODE_SESSION_ID))) rec.session = str(env.CLAUDE_CODE_SESSION_ID); }
    const by = str(env.CLAUDE_DECK_TILE).toLowerCase();                  // the tile that made it: it may send its own page, marked as its own
    if (/^[0-9a-z-]{8,64}$/.test(by)) rec.by = by;
    if (rec.close && !rec.by) wrong.push('"close": this is not a deck tile, so there is none to close');
  }
  return { rec, texts, wrong };
}

const head = () => fs.readFileSync(__filename, 'utf8').split("\nconst fs = ")[0].split('\n').filter(l => l.startsWith('//')).map(l => l.replace(/^\/\/ ?/, '').trimEnd());
const certain = () => { const h = head(), a = h.findIndex(l => l.startsWith('BE CERTAIN')); return h.slice(a, h.indexOf('', a)).join('\n'); };

function main(argv, env) {
  if (argv.includes('--help') || argv.includes('-h')) { console.log(head().join('\n')); return 0; }
  const flags = argv.filter(a => a.startsWith('--')), args = argv.filter(a => !a.startsWith('--'));
  if (args.length !== 1 || flags.length > 1 || flags.some(f => !['--check', '--certain', '--forget'].includes(f))) { console.error(USAGE); return 2; }
  const folder = path.resolve(args[0]), dir = stateDir(env);
  if (flags[0] === '--forget') {
    let gone = false;
    for (const d of [dir, ownDir(env)]) { const f = d && path.join(d, idOf(runOf(folder)) + '.json'); if (f && fs.existsSync(f)) { fs.unlinkSync(f); gone = true; } }
    console.log(gone ? 'the page is off the deck\'s list' : 'there was no page of that folder');
    return 0;
  }
  const p = plan(folder, env, Date.now());
  if (p.wrong.length) { console.error('not made:\n' + p.wrong.map(w => `  - ${w}`).join('\n')); return 4; }
  const n = p.rec.sessions.length, runs = p.rec.kind === 'run', what = runs ? `Run commands: ${p.rec.title} (${n})` : p.rec.kind === 'send' ? `Send to sessions: ${p.rec.title} (${n})` : `Start sessions: ${p.rec.title} (${n})`;
  if (flags[0] === '--certain' && !runs) { console.error('--certain is for a run page'); return 2; }
  if (runs && flags[0] !== '--certain') {
    console.log(`The form is right: ${what}\nThey start in: ${p.rec.cwd || os.homedir()}\nThese commands would stand on it:`);
    p.rec.sessions.forEach((s, i) => console.log(`\n${i + 1}. ${s.tile}\n   changes: ${s.changes}\n   undo: ${s.undo}\n   checked: ${s.checked}\n${p.texts[i][1].trimEnd().split('\n').map(l => '   > ' + l).join('\n')}`));
    console.log('\n' + certain() + `\nNOTHING IS MADE YET. Every point true for every row: node deck-page.js "${folder}" --certain`);
    return 0;
  }
  if (flags[0] === '--check') { console.log(`fine: ${what}`); return 0; }
  for (const [d, text] of p.texts) { fs.mkdirSync(path.join(folder, d), { recursive: true }); fs.writeFileSync(path.join(folder, d, runs ? 'COMMAND.txt' : 'ASK.md'), text); }
  const put = to => { fs.mkdirSync(to, { recursive: true }); const tmp = path.join(to, `.${p.rec.id}.tmp`); fs.writeFileSync(tmp, JSON.stringify(p.rec, null, 1)); fs.renameSync(tmp, path.join(to, p.rec.id + '.json')); };
  try { put(dir); } catch (e) {
    const own = ownDir(env), root = own && path.dirname(path.dirname(own)), rel = own && path.relative(root, folder);
    if (!own) throw e;
    if (runs) { console.error(`not made: this session may not write to ${dir} (${e.code || e.message}), and the deck takes a run page from nowhere else. Say to the person, in words, what should be run and why.`); return 4; }
    if (!rel || rel.startsWith('..') || path.isAbsolute(rel)) { console.error(`not made: this session may not write to ${dir} (${e.code || e.message}). The deck also takes the page from this tile's own folder, but only when the page's folder is inside ${root}: make it there.`); return 4; }
    put(own);
    const ignore = path.join(path.dirname(own), '.gitignore');
    if (!fs.existsSync(ignore)) fs.writeFileSync(ignore, '*\n');
  }
  console.log(`${p.rec.id}: the asks tile lists it as "${what}". Tell the person in one line that it waits for them; nothing happens before they press.`
    + (runs ? ' Name what it runs and what cannot be undone.' + (p.rec.close ? ' When they press Run the deck closes this tile first, once you are idle: save everything now and end your turn.' : '') + ' Never run these yourself another way.' : ''));
  return 0;
}

if (require.main === module) { try { process.exitCode = main(process.argv.slice(2), process.env); } catch (e) { console.error(`deck-page: ${e.message}`); process.exitCode = 4; } }
module.exports = { main, plan, idOf, runOf, stateDir, commandProblem };
