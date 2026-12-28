#!/usr/bin/env node
'use strict';
// deck-item - ONE ITEM, ONE HOLDER, for sessions that share a list of work (2026-12-28).
//
//   node deck-item.js add <item> "what it is" [--for "<tile>"]             the driver puts an item on the list
//   node deck-item.js take <item> [--account <name>]                       yours ONLY when it answers YOURS, with a turn number
//   node deck-item.js check <item> --turn <n>                              still yours? before every commit, push or outward act
//   node deck-item.js pass <item> --turn <n> --to "<tile>" --state <file>  the holder hands it on, its state on disk
//   node deck-item.js move <item> --to "<tile>" --why "..."                the driver takes it from a holder that cannot answer
//   node deck-item.js done|free <item> --turn <n>                          finished / back on the list
//   node deck-item.js list [--json]                                        every item, its holder, and the holder's account usage
//   node deck-item.js usage                                                the Claude accounts as the deck last read them
//   node deck-item.js --self-test
//
// On every call: --dir <the run's folder> (or DECK_ITEMS_DIR) and --as "<your tile's title>" (or DECK_ITEMS_AS).
//
// Why: a message can cross another one, a claim cannot. In the run of 2026-12-26 two sessions did the same work three times,
// each time because one began before it had read who owned it. Here the claim is a file made under a lock, so of two that
// ask at the same moment one gets YOURS and the other the holder's name. The turn number goes up each time an item changes
// hands: a session that was stopped by its usage limit and wakes later still knows its old number, and `check` refuses it.
//
// Plain files in <dir>/items (one .json per item): any AI that can run Node can use it, inside a deck or not. It sends
// nothing, starts no program and opens no port. Exit: 0 yes / 1 self-test failed / 2 usage / 6 no: not yours, or not now.
const fs = require('fs');
const os = require('os');
const path = require('path');

const PASS_AT = 80;                      // % of a 5-hour window from which the holder should hand on (15 minutes of a busy tile is 5 to 10 %)
const LOCK_WAIT_MS = 8000, LOCK_STALE_MS = 30000;
const USAGE = 'usage: node deck-item.js add|take|check|pass|move|done|free|list|usage [<item>] ... --dir <run folder> --as "<your tile>"  (--help in the file\'s head)';
const ID = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/;

class No extends Error { constructor(code, msg) { super(msg); this.code = code; } }
const same = (a, b) => String(a || '').trim().replace(/\s+/g, ' ').toLowerCase() === String(b || '').trim().replace(/\s+/g, ' ').toLowerCase();
const nap = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const clock = at => { const d = new Date(at), p = n => String(n).padStart(2, '0'); return `${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`; };

function parse(argv) {
  const o = { _: [] }, flags = ['dir', 'as', 'for', 'to', 'turn', 'state', 'why', 'account', 'note'];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--json') { o.json = true; continue; }
    if (a.startsWith('--')) {
      const k = a.slice(2);
      if (!flags.includes(k)) throw new No(2, `unknown option ${a}. ${USAGE}`);
      if (argv[i + 1] === undefined || String(argv[i + 1]).startsWith('--')) throw new No(2, `${a} needs a value`);
      o[k] = argv[++i];
    } else o._.push(a);
  }
  return o;
}

// one change at a time per item: a folder is made by exactly one of two that try at the same moment
function locked(file, fn) {
  const lock = `${file}.lock`, until = Date.now() + LOCK_WAIT_MS;
  for (;;) {
    try { fs.mkdirSync(lock); break; } catch (e) {
      if (e.code !== 'EEXIST' && e.code !== 'EPERM' && e.code !== 'EACCES') throw e;     // (Windows says EPERM while the last one's folder goes)
      try {
        if (Date.now() - fs.statSync(lock).mtimeMs > LOCK_STALE_MS) { const old = `${lock}.${process.pid}.old`; fs.renameSync(lock, old); fs.rmdirSync(old); continue; }
      } catch { /* somebody was faster */ }
      if (Date.now() > until) throw new No(6, 'another session is changing this item right now: try again in a few seconds');
      nap(20 + Math.floor(Math.random() * 40));
    }
  }
  try { return fn(); } finally { try { fs.rmdirSync(lock); } catch { /* gone */ } }
}
const read = file => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { if (e.code === 'ENOENT') return null; throw new No(6, `${file} cannot be read (${e.message}): nothing was changed`); } };
function write(file, it) {
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(it, null, 2) + '\n');
  for (let n = 0; ; n++) try { fs.renameSync(tmp, file); return; } catch (e) { if (n > 40) throw e; nap(25); }   // (a reader has it open: Windows)
}

// ---------------------------------------------------------------- usage: what the deck itself read last, no token touched
function usageOf(env) {
  if (!env.CLAUDE_DECK_STATE) return null;
  try { return JSON.parse(fs.readFileSync(path.join(path.dirname(env.CLAUDE_DECK_STATE), 'usage-cache.json'), 'utf8')); } catch { return null; }
}
function usageLine(u, account, now = Date.now()) {
  const a = u && account && u[account];
  if (!a) return null;
  const s = a.session || {}, w = a.week || {}, ended = s.resetsAt && Date.parse(s.resetsAt) <= now;
  const five = typeof s.used === 'number' ? (ended ? 0 : s.used) : null, age = Math.round((now - (a.savedAt || 0)) / 60000);
  const text = `${account}: 5-hour ${five === null ? 'no limit shown' : `${five}%${s.resetsAt && !ended ? `, resets ${clock(s.resetsAt)}` : ''}`}; week ${typeof w.used === 'number' ? `${w.used}%${w.resetsAt ? `, resets ${clock(w.resetsAt)}` : ''}` : 'unknown'}${age > 15 ? ` (read ${age} min ago: OLD, read it yourself)` : ''}`;
  return { text, five, pass: (five !== null && five >= PASS_AT) };
}

function run(argv, env = process.env) {
  if (!argv.length || argv[0] === '--help' || argv[0] === '-h') return { code: argv.length ? 0 : 2, out: USAGE };
  const o = parse(argv), op = o._[0], id = o._[1], now = Date.now(), at = new Date(now).toISOString(), u = usageOf(env);
  if (op === 'usage') {
    if (!u) throw new No(6, 'the deck\'s own reading is not here (not in a Claude tile of a deck): read each account\'s usage your own way');
    return { code: 0, out: Object.keys(u).sort().map(k => usageLine(u, k, now).text).join('\n') };
  }
  const base = o.dir || env.DECK_ITEMS_DIR;
  if (!base) throw new No(2, '--dir <the run\'s folder> is needed (or DECK_ITEMS_DIR): every session of the run names the same one');
  if (!fs.existsSync(base)) throw new No(2, `there is no folder ${base}`);
  const dir = path.join(base, 'items');
  if (op === 'list') {
    let names = []; try { names = fs.readdirSync(dir).filter(n => n.endsWith('.json')).sort(); } catch { /* none yet */ }
    const all = names.map(n => read(path.join(dir, n))).filter(Boolean);
    if (o.json) return { code: 0, out: JSON.stringify(all, null, 2) };
    return { code: 0, out: all.map(i => {
      const l = i.state === 'held' ? usageLine(u, i.account, now) : null;
      return `${i.id}  ${i.state === 'held' ? `HELD by "${i.holder}" since ${clock(i.since)}, turn ${i.turn}` : i.state === 'done' ? `DONE by "${i.holder}" ${clock(i.since)}` : `OPEN${i.for ? `, meant for "${i.for}"` : ''}`}  ${i.what}${i.file ? `\n      state: ${i.file}` : ''}${l ? `\n      ${l.text}${l.pass ? '  <- PASS IT ON at the next clean point' : ''}` : ''}`;
    }).join('\n') || 'no items' };
  }
  if (!['add', 'take', 'check', 'pass', 'move', 'done', 'free'].includes(op)) throw new No(2, USAGE);
  if (!id || !ID.test(id)) throw new No(2, 'the item\'s id: letters, digits, . _ - (64 at most), e.g. S28');
  const me = o.as || env.DECK_ITEMS_AS;
  if (!me || !me.trim()) throw new No(2, '--as "<your tile\'s title>" is needed (or DECK_ITEMS_AS): the claim carries your name');
  const file = path.join(dir, `${id.toLowerCase()}.json`);
  fs.mkdirSync(dir, { recursive: true });

  return locked(file, () => {
    const it = read(file);
    const log = (what, extra = {}) => { it.log = (it.log || []).concat({ at, by: me, what, ...extra }); };
    if (op === 'add') {
      if (it) throw new No(6, `${it.id} is on the list already (${it.state}${it.holder ? `, "${it.holder}"` : ''}): nothing was changed`);
      const what = o._.slice(2).join(' ').trim();
      if (!what) throw new No(2, 'say what the item is: add <item> "what it is"');
      write(file, { id, what, driver: me, for: o.for || null, state: 'open', holder: null, account: null, turn: 0, since: at, file: o.state || null, log: [{ at, by: me, what: 'added' }] });
      return { code: 0, out: `${id} is on the list${o.for ? `, for "${o.for}" only` : ''}.` };
    }
    if (!it) throw new No(6, `there is no item ${id} on this list (${dir}). Only the driver adds one.`);
    const mine = it.state === 'held' && same(it.holder, me);
    const whose = it.state === 'done' ? `it is DONE, by "${it.holder}" at ${clock(it.since)}` : it.state === 'open' ? 'nobody holds it: take it first' : `"${it.holder}" holds it since ${clock(it.since)}, turn ${it.turn}`;

    if (op === 'take') {
      if (!mine) {
        if (it.state !== 'open') throw new No(6, `NOT YOURS: ${whose}. Do not start it.`);
        if (it.for && !same(it.for, me)) throw new No(6, `NOT YOURS: it is meant for "${it.for}". Do not start it.`);
        Object.assign(it, { state: 'held', holder: me, turn: it.turn + 1, since: at, for: null, account: null }); log('took', { turn: it.turn });
      }
      if (o.account) it.account = o.account;
      write(file, it);
      return { code: 0, out: `YOURS: ${it.id}, turn ${it.turn}. ${it.what}${it.file ? `\nRead first: ${it.file}` : ''}\nBefore every commit, push or outward act: check ${it.id} --turn ${it.turn}` };
    }
    if (op === 'move') {
      if (!same(it.driver, me)) throw new No(6, `only the driver ("${it.driver}") moves an item; the holder uses pass`);
      if (!o.to || !o.why) throw new No(2, 'move <item> --to "<tile>" --why "<the reason>"');
      if (it.state === 'done') throw new No(6, whose);
      const from = it.holder;
      Object.assign(it, { state: 'held', holder: o.to, turn: it.turn + 1, since: at, for: null, account: o.account || null, file: o.state || it.file }); log('moved', { from, to: o.to, why: o.why, turn: it.turn }); write(file, it);
      return { code: 0, out: told(it, from) };
    }
    // check, pass, done, free: the holder's, and only with the turn it was given
    if (!mine) throw new No(6, `STOP, NOT YOURS: ${whose}. Commit, push and send nothing for ${it.id}.`);
    if (o.turn === undefined) throw new No(2, `--turn <n> is needed: the number take gave you`);
    if (Number(o.turn) !== it.turn) throw new No(6, `STOP: ${it.id} changed hands since your turn ${o.turn}; it is at turn ${it.turn} now. Read ${it.file || 'its state file'} and take it again before you go on.`);
    if (op === 'check') {
      const l = usageLine(u, it.account, now);
      return { code: 0, out: `yours, turn ${it.turn}${l ? `. ${l.text}${l.pass ? `\nPASS IT ON: ${PASS_AT}% or more of the 5-hour window is used. Finish this step, push, write the state file, then pass.` : ''}` : ''}` };
    }
    if (op === 'pass') {
      if (!o.to || !o.state) throw new No(2, 'pass <item> --turn <n> --to "<tile>" --state <file with the branch, the full head, what is done and the next command>');
      if (same(o.to, me)) throw new No(2, 'that is you: nothing to pass');
      let st = null; try { st = fs.statSync(o.state); } catch { /* not there */ }
      if (!st || !st.isFile() || !st.size) throw new No(6, `${o.state} is not there or empty: write the state first, then pass. The item is still yours.`);
      const full = path.resolve(o.state);
      Object.assign(it, { holder: o.to, turn: it.turn + 1, since: at, account: o.account || null, file: full }); log('passed', { to: o.to, turn: it.turn }); write(file, it);
      return { code: 0, out: told(it, me) };
    }
    if (op === 'done') { Object.assign(it, { state: 'done', since: at }); log('done', o.note ? { note: o.note } : {}); write(file, it); return { code: 0, out: `${it.id} is done.` }; }
    Object.assign(it, { state: 'open', holder: null, account: null, since: at, file: o.state ? path.resolve(o.state) : it.file }); log('freed', o.note ? { note: o.note } : {}); write(file, it);
    return { code: 0, out: `${it.id} is back on the list.` };
  });
}
const told = (it, from) => `${it.id} is "${it.holder}"'s now, turn ${it.turn}${from ? ` (was "${from}"'s: its check says STOP from now on)` : ''}. Tell them:\n  deck-board post --to "${it.holder}" "TAKE ${it.id}, turn ${it.turn}: read ${it.file || 'its state'}, then take it"`;

function main(argv, env = process.env) {
  try { const r = run(argv, env); console.log(r.out); return r.code; } catch (e) { if (!(e instanceof No)) throw e; console.error(`deck-item: ${e.message}`); return e.code; }
}

function selfTest() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'deck-item-self-')), st = path.join(dir, 'state.md'); fs.writeFileSync(st, 'branch, head, next\n');
  const t = (as, ...a) => { try { return run([...a, '--dir', dir, '--as', as], {}).code; } catch (e) { if (e instanceof No) return e.code; throw e; } };
  const steps = [t('D', 'add', 'S1', 'one') === 0, t('A', 'take', 'S1') === 0, t('B', 'take', 'S1') === 6, t('A', 'check', 'S1', '--turn', '1') === 0,
    t('A', 'pass', 'S1', '--turn', '1', '--to', 'B', '--state', st) === 0, t('A', 'check', 'S1', '--turn', '1') === 6, t('B', 'take', 'S1') === 0, t('B', 'done', 'S1', '--turn', '2') === 0];
  fs.rmSync(dir, { recursive: true, force: true });
  const ok = steps.every(Boolean); console.log(ok ? 'self-test passed' : `self-test FAILED: ${steps}`); return ok ? 0 : 1;
}

if (require.main === module) process.exitCode = process.argv[2] === '--self-test' ? selfTest() : main(process.argv.slice(2));
module.exports = { main, run, usageLine, PASS_AT, USAGE };
