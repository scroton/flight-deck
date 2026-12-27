#!/usr/bin/env node
'use strict';
// deck-trigger — set (or clear) a Claude Deck trigger from a session, for a triggered special prompt.
//
//   node deck-trigger.js <name>            set <name> true   (the usual case: a criterion was met)
//   node deck-trigger.js <name> off        set <name> false
//   node deck-trigger.js --list            print the triggers the deck currently knows
//   node deck-trigger.js <name> [off] --dry-run   print the inbox path and JSON, write nothing
//   node deck-trigger.js --help            this usage block
//   node deck-trigger.js --self-test       run against a temp userData folder; exit 0 on pass
//
// A trigger is a named boolean the deck keeps on this box. Setting one true delivers, to whichever
// session has a *triggered* special prompt gated on that name, the prompt its owner wrote. That is the
// point: one session detects something (its own prompt tells it what) and raises the trigger; another
// session, perhaps not yet started, receives its gated prompt.
//
// How it reaches the deck: this writes a small JSON file into the deck's trigger inbox
// (<userData>/trigger-inbox); the deck watches that directory, applies the change, and deletes the file.
// No server, no port — just the deck's own data folder. If the deck is not running, the drop waits there
// and is applied the next time it starts.
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

// The deck pins its userData to <appData>/claude-deck on every platform (main.js). Resolve that here.
// Outside a deck tile (no CLAUDE_DECK_USERDATA) on Windows: the ACTIVE deck's folder from the marker both decks keep,
// %APPDATA%/claude-deck-shared/active.json (the native deck's stateDir is claude-deck-native/local; the public edition keeps
// its marker in scrodeck-shared: the newer of the two counts), else the Electron one.
function userDataDir() {
  if (process.env.CLAUDE_DECK_USERDATA) return process.env.CLAUDE_DECK_USERDATA;
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    let best = null;
    for (const d of ['claude-deck-shared', 'scrodeck-shared']) {
      try {
        const f = path.join(appData, d, 'active.json'), m = JSON.parse(fs.readFileSync(f, 'utf8')), at = fs.statSync(f).mtimeMs;
        if (m && typeof m.stateDir === 'string' && m.stateDir && (!best || at > best.at)) best = { dir: m.stateDir, at };
      } catch { /* no marker of that edition */ }
    }
    if (best) return best.dir;             // no marker: the Electron deck's folder
    return path.join(appData, 'claude-deck');
  }
  if (process.platform === 'darwin') return path.join(os.homedir(), 'Library', 'Application Support', 'claude-deck');
  return path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'claude-deck');
}

const NAME_RE = /^[A-Za-z0-9_.-]{1,64}$/;
const rawArgs = process.argv.slice(2);
const dryRun = rawArgs.includes('--dry-run');
const args = rawArgs.filter((a) => a !== '--dry-run');

const USAGE = [
  'usage: node deck-trigger.js <name>            set <name> true   (the usual case: a criterion was met)',
  '       node deck-trigger.js <name> off        set <name> false  (off|false|0|clear)',
  '       node deck-trigger.js --list            print the triggers the deck currently knows',
  '       node deck-trigger.js <name> [off] --dry-run   print the inbox path and JSON, write nothing',
  '       node deck-trigger.js --self-test       run against a temp userData folder',
  '  name: letters, digits, . _ - ; 64 max.  CLAUDE_DECK_USERDATA overrides the deck data folder;',
  '  CLAUDE_DECK_TRIGGER_BY overrides the "by" field (default session:<cwd basename>).',
].join('\n');

if (args[0] === '--help' || args[0] === '-h') { console.log(USAGE); process.exit(0); }

if (args[0] === '--self-test') process.exit(selfTest());

// Runs this script as a child against a temp userData seeded with two triggers; the real deck folder is never touched.
function selfTest() {
  const { spawnSync } = require('child_process');
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'deck-trigger-selftest-'));
  const run = (a) => spawnSync(process.execPath, [__filename, ...a], {
    encoding: 'utf8', env: { ...process.env, CLAUDE_DECK_USERDATA: tmp, CLAUDE_DECK_TRIGGER_BY: 'self-test' },
  });
  const inbox = path.join(tmp, 'trigger-inbox');
  const drops = () => (fs.existsSync(inbox) ? fs.readdirSync(inbox) : []);
  const fails = [];
  const check = (ok, what) => { console.log(`${ok ? 'ok  ' : 'FAIL'}  ${what}`); if (!ok) fails.push(what); };
  try {
    fs.writeFileSync(path.join(tmp, 'triggers.json'), JSON.stringify({ triggers: { ci_green: { value: true, by: 'session:build' }, migration_ok: { value: false } } }));
    let r = run(['--list']);
    check(r.status === 0 && /● true {3}ci_green {2}\(last set by session:build\)/.test(r.stdout) && /○ false {2}migration_ok/.test(r.stdout), '--list prints the triggers');
    r = run(['ci_green', '--dry-run']);
    check(r.status === 0 && drops().length === 0 && r.stdout.includes('"name":"ci_green"'), '--dry-run writes nothing');
    r = run(['bad name']);
    check(r.status === 2 && drops().length === 0, 'invalid name exits 2 and writes nothing');
    r = run(['ci_green']);
    let d = drops();
    let j = d.length === 1 ? JSON.parse(fs.readFileSync(path.join(inbox, d[0]), 'utf8')) : {};
    check(r.status === 0 && d.length === 1 && JSON.stringify(j) === JSON.stringify({ name: 'ci_green', value: true, by: 'self-test' }), 'set writes one drop {name, value:true, by}');
    fs.unlinkSync(path.join(inbox, d[0]));
    r = run(['ci_green', 'off']);
    d = drops();
    j = d.length === 1 ? JSON.parse(fs.readFileSync(path.join(inbox, d[0]), 'utf8')) : {};
    check(r.status === 0 && j.value === false, 'off writes value:false');
    r = run(['--help']);
    check(r.status === 0 && r.stdout.startsWith('usage:') && drops().length === 1, '--help prints usage and writes nothing');
  } catch (e) {
    check(false, `self-test threw: ${e.message}`);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  console.log(fails.length ? `self-test FAILED (${fails.length})` : 'self-test passed');
  return fails.length ? 1 : 0;
}

if (args[0] === '--list' || args[0] === '-l') {
  try {
    const j = JSON.parse(fs.readFileSync(path.join(userDataDir(), 'triggers.json'), 'utf8'));
    const t = (j && j.triggers) || {};
    const names = Object.keys(t).sort();
    if (!names.length) { console.log('(no triggers yet)'); process.exit(0); }
    for (const n of names) console.log(`${t[n].value ? '● true ' : '○ false'}  ${n}${t[n].by ? '  (last set by ' + t[n].by + ')' : ''}`);
  } catch { console.log('(no triggers file yet — the deck has not created one)'); }
  process.exit(0);
}

const name = args[0];
if (!name || !NAME_RE.test(name)) {
  console.error('usage: node deck-trigger.js <name> [off]   (name: letters, digits, . _ - ; 64 max)');
  process.exit(2);
}
// Only on|true|1 or off|false|0|clear may follow the name: `<name> --off` used to set it TRUE (2026-12-07).
if (args.length > 2 || (args[1] !== undefined && !/^(on|true|1|off|false|0|clear)$/i.test(args[1]))) {
  console.error(`deck-trigger: unknown argument "${args.slice(1).join(' ')}"; the second word is on|true|1 or off|false|0|clear`);
  process.exit(2);
}
const value = !/^(off|false|0|clear)$/i.test(args[1] || '');
const by = process.env.CLAUDE_DECK_TRIGGER_BY || `session:${path.basename(process.cwd())}`;

const inbox = path.join(userDataDir(), 'trigger-inbox');
if (!dryRun) { try { fs.mkdirSync(inbox, { recursive: true }); } catch { /* ignore */ } }
const file = path.join(inbox, `${Date.now()}-${crypto.randomBytes(4).toString('hex')}.json`);
if (dryRun) {
  console.log(`dry run: would write ${JSON.stringify({ name, value, by })} to ${inbox}`);
  process.exit(0);
}
fs.writeFileSync(file, JSON.stringify({ name, value, by }));
console.log(`trigger "${name}" set ${value ? 'true' : 'false'} (queued for the deck at ${inbox})`);
