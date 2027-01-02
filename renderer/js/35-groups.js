'use strict';
/* global deck */
// Groups: single-line divider bars in the tile list. "pinned" comes first (open by default), then each
// named group in order, then "ungrouped". Several groups can be open at once; collapse state is
// remembered per viewer. Grouped view is a toggle (bottom-row button, left click); right click on that
// button creates a group. Tiles join a group from their right-click menu.
const groupEls = new Map();      // divider name -> element
let groupedView = localStorage.getItem('deck.grouped') === '1';
let collapsedGroups = new Set();
try { collapsedGroups = new Set(JSON.parse(localStorage.getItem('deck.groups.collapsed') || '[]')); } catch { /* fresh */ }
function saveCollapsed() { localStorage.setItem('deck.groups.collapsed', JSON.stringify([...collapsedGroups])); }

function dividerEl(name, count) {
  let el = groupEls.get(name);
  if (!el) {
    el = document.createElement('div'); el.className = 'group-bar'; el.dataset.group = name;
    el.innerHTML = '<span class="g-chev"></span><span class="g-name"></span><span class="g-count"></span>';
    el.addEventListener('click', ev => {
      ev.stopPropagation();
      if (collapsedGroups.has(name)) collapsedGroups.delete(name); else collapsedGroups.add(name);
      saveCollapsed(); layoutGroups();
    });
    el.addEventListener('contextmenu', ev => { ev.preventDefault(); ev.stopPropagation(); if (name !== 'pinned' && name !== 'ungrouped') openGroupMenu(ev, name); });
    groupEls.set(name, el);
  }
  el.querySelector('.g-name').textContent = name;
  el.querySelector('.g-count').textContent = String(count);
  el.classList.toggle('collapsed', collapsedGroups.has(name));
  return el;
}

// Called at the end of renderTiles. In grouped view, reorders the tile elements under divider bars and
// hides the tiles of collapsed groups (on top of the search filter).
function layoutGroups() {
  const btn = document.getElementById('groups-btn'); if (btn) btn.classList.toggle('on', groupedView);
  if (!groupedView) { for (const el of groupEls.values()) el.remove(); for (const t of state.tiles) { const el = tileEls.get(t.id); if (el) el.classList.remove('in-collapsed'); } return; }
  const pinned = state.tiles.filter(t => t.pinned);
  const byGroup = new Map((state.groups || []).map(g => [g, []]));
  const ungrouped = [];
  for (const t of state.tiles) {
    if (t.pinned) continue;
    if (t.group && byGroup.has(t.group)) byGroup.get(t.group).push(t); else ungrouped.push(t);
  }
  const sections = [['pinned', pinned], ...[...byGroup.entries()], ['ungrouped', ungrouped]];
  const order = [];
  for (const [name, list] of sections) {
    if (!list.length && name !== 'ungrouped' && name !== 'pinned') { const stale = groupEls.get(name); if (stale) stale.remove(); continue; }
    if (!list.length) { const stale = groupEls.get(name); if (stale) stale.remove(); continue; }
    order.push(dividerEl(name, list.length));
    const hide = collapsedGroups.has(name);
    for (const t of list) { const el = tileEls.get(t.id); if (!el) continue; el.classList.toggle('in-collapsed', hide); order.push(el); }
  }
  for (const [name, el] of groupEls) if (!sections.some(([n, l]) => n === name && l.length)) el.remove();
  order.forEach((el, i) => { if (tilesEl.children[i] !== el) tilesEl.insertBefore(el, tilesEl.children[i] || null); });
}

// ---- small context menus (tile right-click, group bar right-click)
// An item: { label, run, checked, dim } or '-'; an item with `sub` (a list of items, or a function making one) opens a
// submenu as a second panel BESIDE its row, and the menu it came from STAYS (2026-12-07): hover a row with a
// submenu for CTX_HOVER_MS, or click it (at once), Right/Enter on the keyboard. Submenus nest; every open level stays
// until an option is chosen (all close and it runs), Esc, or a click outside. Moving to another row closes the open
// submenu after the same short wait; a pointer inside a submenu keeps it. The keyboard (2026-11-23): Up / Down
// move in the deepest level, Enter picks, Esc closes all, Right opens a submenu, Left closes the deepest level;
// opts.keyboard (Shift+F10, the Menu key) lights the first item at once.
const CTX_HOVER_MS = 280;
let ctxMenu = null, ctxLevel = null;   // ctxMenu: the root panel; ctxLevel: the DEEPEST level { el, items, rows, active, open, at }
let ctxStack = [], ctxTimer = 0, ctxTimerKey = '';
function ctxClearTimer() { if (ctxTimer) clearTimeout(ctxTimer); ctxTimer = 0; ctxTimerKey = ''; }
function closeCtxMenu() { ctxClearTimer(); for (const L of ctxStack) L.el.remove(); if (ctxMenu) ctxMenu.remove(); ctxStack = []; ctxMenu = null; ctxLevel = null; }
// close every level deeper than depth d; the level d has no open row any more
function ctxCloseBelow(d) {
  while (ctxStack.length > d + 1) ctxStack.pop().el.remove();
  const L = ctxStack[d]; if (L) { L.open = -1; L.rows.forEach(r => r && r.classList.remove('open')); }
  ctxLevel = ctxStack[ctxStack.length - 1] || null;
}
// build one panel at (x, y) as level `depth`; `fromRow` (a submenu) positions it beside that row
function ctxBuild(items, depth, at, fromRow) {
  const m = document.createElement('div'); m.className = 'ctx-menu' + (depth ? ' ctx-subpanel' : '');
  const level = { el: m, items, rows: [], active: -1, open: -1, at };
  items.forEach((it, i) => {
    if (it === '-') { const hr = document.createElement('div'); hr.className = 'ctx-sep'; m.appendChild(hr); return; }
    const row = document.createElement('div'); row.className = 'ctx-item' + (it.checked ? ' checked' : '') + (it.dim ? ' dim' : '') + (it.sub ? ' sub' : '');
    row.textContent = it.label; if (it.title) row.title = it.title;
    row.addEventListener('click', e => { e.stopPropagation(); ctxClearTimer(); ctxPick(i, false, depth); });
    row.addEventListener('mousemove', () => ctxHover(depth, i));
    m.appendChild(row); level.rows[i] = row;
  });
  m.addEventListener('mouseenter', () => ctxClearTimer());   // the pointer reached this panel: no pending open / close
  document.body.appendChild(m);
  const W = window.innerWidth, H = window.innerHeight;
  let x, y;
  if (fromRow) {
    const r = fromRow.getBoundingClientRect(), pr = fromRow.parentNode.getBoundingClientRect();
    x = r.right - 4; if (x + m.offsetWidth > W - 6) x = pr.left - m.offsetWidth + 4;   // to the right, to the left when there is no room
    x = Math.max(6, x); y = Math.min(r.top - 4, H - m.offsetHeight - 6);
  } else { x = Math.min(at.clientX, W - m.offsetWidth - 6); y = Math.min(at.clientY, H - m.offsetHeight - 6); }
  m.style.left = `${x}px`; m.style.top = `${Math.max(0, y)}px`;
  return level;
}
function showCtxMenu(ev, items, opts = {}) {
  if (typeof connectPickEnd === 'function') connectPickEnd();   // another menu cancels connect-picking (30-tiles.js)
  closeCtxMenu();
  const level = ctxBuild(items, 0, { clientX: ev.clientX, clientY: ev.clientY, screenX: ev.screenX, screenY: ev.screenY }, null);
  ctxStack = [level]; ctxMenu = level.el; ctxLevel = level;
  if (opts.keyboard || opts.active != null) ctxLight(opts.active != null ? opts.active : ctxStep(-1, 1));
}
// the next item from i in direction d (separators skipped, wrapping); -1 when there is none
function ctxStep(i, d) {
  const L = ctxLevel; if (!L) return -1;
  const n = L.items.length;
  if (i < 0 || i >= n) i = d > 0 ? -1 : n;
  for (let k = 1; k <= n; k++) { const j = ((i + d * k) % n + n) % n; if (L.items[j] !== '-' && L.rows[j]) return j; }
  return -1;
}
// light item i of the deepest level (or of level `depth`)
function ctxLight(i, depth) {
  const L = depth == null ? ctxLevel : ctxStack[depth]; if (!L) return;
  L.rows.forEach((r, j) => { if (r) r.classList.toggle('active', j === i); });
  L.active = i;
}
// the pointer is over row i of level d: light it; a submenu row opens after the short wait, any other row closes what is
// open to its right after the same wait (a pointer already inside that panel cancels it: mouseenter)
function ctxHover(d, i) {
  const L = ctxStack[d]; if (!L) return;
  ctxLight(i, d);
  const it = L.items[i], want = it && it !== '-' && it.sub ? i : -1;
  if (L.open === want && ctxStack.length === d + (want >= 0 ? 2 : 1)) { ctxClearTimer(); return; }
  const key = d + ':' + i; if (ctxTimerKey === key) return;
  ctxClearTimer(); ctxTimerKey = key;
  ctxTimer = setTimeout(() => { ctxTimer = 0; ctxTimerKey = ''; if (want >= 0) ctxPick(i, false, d); else ctxCloseBelow(d); }, CTX_HOVER_MS);
}
// open the submenu of row i at level d as a panel beside it; the levels to its right are replaced, the parent stays
function ctxOpenSub(d, i, keyboard) {
  const L = ctxStack[d], it = L && L.items[i]; if (!it || !it.sub) return;
  ctxCloseBelow(d);
  const sub = typeof it.sub === 'function' ? it.sub() : it.sub;
  if (!sub || !sub.length) return;
  L.open = i; L.rows[i].classList.add('open');
  const level = ctxBuild(sub, d + 1, L.at, L.rows[i]);
  ctxStack.push(level); ctxLevel = level;
  if (keyboard) ctxLight(ctxStep(-1, 1), d + 1);
}
// pick item i (of level d, default the deepest): a submenu opens beside its row; anything else closes every level and runs
function ctxPick(i, keyboard, d) {
  if (d == null) d = ctxStack.length - 1;
  const L = ctxStack[d]; const it = L && L.items[i]; if (!it || it === '-') return;
  if (it.sub) { ctxOpenSub(d, i, keyboard); return; }
  closeCtxMenu(); it.run();
}
// Left: close the deepest level (the one it opened from stays, its row lit)
function ctxBack() {
  if (ctxStack.length < 2) return false;
  ctxCloseBelow(ctxStack.length - 2);
  return true;
}
document.addEventListener('click', () => closeCtxMenu());
// While a menu is open the keys are the menu's - before the terminal (or anything else) sees them. A menu that is
// one text box (promptInline) keeps its own keys.
window.addEventListener('keydown', ev => {
  if (!ctxMenu || !ctxLevel || ctxMenu.querySelector('input')) return;
  if (ev.ctrlKey || ev.altKey || ev.metaKey) return;
  const L = ctxLevel;
  const take = () => { ev.preventDefault(); ev.stopPropagation(); };
  if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') { take(); ctxLight(ctxStep(L.active, ev.key === 'ArrowDown' ? 1 : -1)); return; }
  if (ev.key === 'Home' || ev.key === 'End') { take(); ctxLight(ev.key === 'Home' ? ctxStep(-1, 1) : ctxStep(-1, -1)); return; }
  if (ev.key === 'Enter' || ev.key === ' ') { take(); if (L.active >= 0) ctxPick(L.active, true); return; }
  if (ev.key === 'ArrowRight') { take(); const it = L.items[L.active]; if (it && it !== '-' && it.sub) ctxPick(L.active, true); return; }
  if (ev.key === 'ArrowLeft') { take(); ctxBack(); return; }
  if (ev.key === 'Escape') { take(); closeCtxMenu(); return; }
  if (ev.key === 'Tab') { take(); return; }
}, true);
document.addEventListener('keydown', ev => { if (ev.key === 'Escape') closeCtxMenu(); });
// The tile menu from the keyboard, as Windows does: Shift+F10 or the Menu key opens the selected tile's menu under its
// sidebar tile (or in the middle of the window when the sidebar is closed). Not from a text box outside a terminal
// (a rename box, the hold form, a panel's field: their own menus are the browser's).
let ctxByKeyAt = 0;
window.addEventListener('keydown', ev => {
  const menuKey = ev.key === 'ContextMenu' || (ev.key === 'F10' && ev.shiftKey && !ev.ctrlKey && !ev.altKey && !ev.metaKey);
  if (!menuKey) return;
  const tgt = ev.target, tag = ((tgt && tgt.tagName) || '').toLowerCase();
  const inField = (['input', 'textarea', 'select'].includes(tag) || (tgt && tgt.isContentEditable)) && !(tgt.closest && tgt.closest('.xterm'));
  if (inField || !state.active || (typeof panelOpen === 'function' && panelOpen())) return;
  ev.preventDefault(); ev.stopPropagation();
  ctxByKeyAt = Date.now();
  if (ev.repeat) return;
  openTileMenuByKey(state.active);
}, true);
// the browser's own contextmenu event that follows the key (Chromium makes one) is not a second menu
window.addEventListener('contextmenu', ev => { if (Date.now() - ctxByKeyAt < 600) { ev.preventDefault(); ev.stopPropagation(); } }, true);
function openTileMenuByKey(id) {
  const el = tileEls.get(id);
  const r = el && el.offsetParent !== null ? el.getBoundingClientRect() : null;
  const x = r ? r.left + 24 : Math.round(window.innerWidth / 2) - 100, y = r ? Math.min(r.top + 22, window.innerHeight - 40) : Math.round(window.innerHeight / 3);
  openTileMenu({ clientX: x, clientY: y, screenX: window.screenX + x, screenY: window.screenY + y }, id, { keyboard: true });
}

function promptInline(ev, placeholder, onDone, initial, opts = {}) {
  if (typeof connectPickEnd === 'function') connectPickEnd();
  closeCtxMenu();
  const m = document.createElement('div'); m.className = 'ctx-menu';
  const input = document.createElement('input'); input.type = 'text'; input.placeholder = placeholder; input.spellcheck = false; input.className = 'ctx-input';
  if (initial) input.value = initial;
  m.appendChild(input); document.body.appendChild(m); ctxMenu = m;
  m.style.left = `${Math.min(ev.clientX, window.innerWidth - 200)}px`; m.style.top = `${Math.min(ev.clientY, window.innerHeight - 40)}px`;
  input.addEventListener('click', e => e.stopPropagation());
  input.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Enter') { const v = input.value.trim(); closeCtxMenu(); if (v || opts.allowEmpty) onDone(v); } else if (e.key === 'Escape') closeCtxMenu(); });
  input.focus();
  if (initial) input.select();
}

// THE TEXT OF A PROMPT (2026-12-16: "the prompts are read from a file rather than hardcoded, in case people want
// to use different prompts"). An id is <provider>.<name>[.<variant>] (claude | gemini: prep.<variant>,
// prep-busy.<variant>, compact, carry-on, end, end-busy; the pause and resume texts are composed by the deck itself).
// Its text is the user's own file when the deck has one in force - meta `prompts`, an object { id: text } holding only
// those (lib/prompts.js; 70-meta.js keeps it in state.prompts) - else the built-in compiled into this file, which is
// what the deck sent before there were files. A deck of an earlier build sends no `prompts`: every text is then the
// built-in. '' = this provider has no such prompt: nothing is sent and the row that would send it is not shown.
// The phone page holds the same helper and the same built-ins (renderer/phone/app.js; test/phone/parity-unit.js).
function promptText(id, builtin) {
  const own = state.prompts ? state.prompts[id] : null;
  return typeof own === 'string' && own ? own : (typeof builtin === 'string' ? builtin : '');
}

// Prepare for compaction (2026-12-02): two Next-turn special prompts. First the prep-compact skill with a
// variant (the session lands its state and ends with a CHECKPOINT block), then the /compact line that makes the
// summary lead with that block. The held-prompt queue sends one at a time per session, each only when it is idle
// at its prompt, so /compact goes in after the checkpoint turn ends (and waits if that turn asks a question).
// Skill: scroton/session-lifecycle-skills skills/prep-compact; why: D:/scratchdir/26-12-01 COMPACT COMMAND.
const PREP_COMPACT_LINE = "/compact Lead the summary with the CHECKPOINT block from your last reply, verbatim, and open its Read first file before acting; keep the user's rulings, numbers, holds, open IDs, and exact next step in full, and summarise finished work to one line each.";
const PREP_COMPACT_VARIANTS = [
  ['Continue', 'continue', 'Save its state to file, then compact and carry on'],
  ['Park', 'park', 'Also stop what it runs (shells, watches, crons), noting how to restart each: before an account move, a restart or the night'],
  ['Desk', 'desk', 'For long-running desks (on-call, planner, auditors): also its standing rules and every pending hold'],
  ['Quick', 'quick', 'Its files are already current: check them, write nothing, then compact'],
];
// After the compaction the session must pick its work up by itself (2026-12-07): a third Next-turn prompt for every
// variant but park (a parked session stays stopped). One shared place: the tile menu and the Send-to-several panel
// (61-sendmany.js) both queue exactly prepCompactTexts(variant), in order, each awaited before the next.
const PREP_COMPACT_CARRY_ON = 'Carry on: open the "Read first" file named in the CHECKPOINT block at the top of your summary, then continue with its Next step. If you are a long-running desk, take up your standing duties again.';
// (the BUILT-INS of claude.prep.<variant>, claude.compact and claude.carry-on, in the order they are sent)
function prepCompactTexts(variant) {
  return variant === 'park' ? [`/prep-compact ${variant}`, PREP_COMPACT_LINE] : [`/prep-compact ${variant}`, PREP_COMPACT_LINE, PREP_COMPACT_CARRY_ON];
}
// The ONE decision (2026-12-07): a session BUSY at the click gets its first prompt as kind `typed` (entered at once, seen at its
// next step) and as plain words, because a slash command typed mid-turn is not expanded until the turn ends; the rest stay `next`.
// Not busy (idle, shell, waiting): the slash command and all `next`, as before. busy = the tile's meta status.
// (the BUILT-IN of claude.prep-busy.<variant>)
function prepCompactBusyText(variant) {
  return `Asked while you are working: run the prep-compact skill now with the argument "${variant}" (the same as /prep-compact ${variant}). Do what it says, then end your turn.`;
}
// What a Claude tile is sent: each of those texts by its id, the user's own file first (promptText)
function prepCompactSpecs(variant, busy) {
  const [prep, line, carryOn] = prepCompactTexts(variant);   // the built-ins; park has no carry-on
  const first = busy ? { kind: 'typed', text: promptText(`claude.prep-busy.${variant}`, prepCompactBusyText(variant)) } : { kind: 'next', text: promptText(`claude.prep.${variant}`, prep) };
  const rest = carryOn ? [promptText('claude.compact', line), promptText('claude.carry-on', carryOn)] : [promptText('claude.compact', line)];
  return [first, ...rest.map(text => ({ kind: 'next', text }))];
}
// A GEMINI (agy) tile has none of Claude Code's skills: it gets plain prompts of its own (34-geminiprompts.js; the user
// 2026-12-09). Every one is held for its NEXT TURN, busy or not: the queue sends one at a time, each only when the
// session is idle at its prompt, so the /compact line can never go in before the save turn has ended (typed into a
// running turn, the save could start after it). What follows the first is the same as for Claude.
// Its texts by id (2026-12-16): gemini.prep.<variant> and gemini.end = the user's file, else Gemini's own compiled
// text ('' in the public edition and where 34-geminiprompts.js is not loaded: no such prompt); gemini.compact and
// gemini.carry-on = the user's file, else Claude's two lines; gemini.prep-busy.<variant> and gemini.end-busy have no
// built-in (so everything is held for its next turn), and only a user's file for one makes a busy tile get it `typed`.
const geminiPrepText = variant => promptText(`gemini.prep.${variant}`, typeof GeminiPrompts !== 'undefined' ? GeminiPrompts.PREP[variant] : '');
const geminiEndText = () => promptText('gemini.end', typeof GeminiPrompts !== 'undefined' ? GeminiPrompts.END : '');
function geminiPrepCompactSpecs(variant, busy) {
  const first = geminiPrepText(variant);
  if (!first) return [];
  const typed = busy ? promptText(`gemini.prep-busy.${variant}`, '') : '';
  const rest = variant === 'park' ? [promptText('gemini.compact', PREP_COMPACT_LINE)] : [promptText('gemini.compact', PREP_COMPACT_LINE), promptText('gemini.carry-on', PREP_COMPACT_CARRY_ON)];
  return [typed ? { kind: 'typed', text: typed } : { kind: 'next', text: first }, ...rest.map(text => ({ kind: 'next', text }))];
}
function geminiEndSessionSpecs(busy) {
  const text = geminiEndText();
  if (!text) return [];
  const typed = busy ? promptText('gemini.end-busy', '') : '';
  return [typed ? { kind: 'typed', text: typed } : { kind: 'next', text }];
}
// A CODEX or a GROK tile (a native deck's; 2026-12-17, release 41 "any AI": windows/src/app.cpp promptText,
// prepCompactSpecs, endSessionSpecs): its own texts, the deck's lib/codexprompts.js and lib/grokprompts.js
// (window.CodexPrompts, window.GrokPrompts; index.html loads them from ../lib/, the phone as /codexprompts.js and
// /grokprompts.js: one copy). Their tables hold TEMPLATES: the built-in text of an id is its template with its
// provider's three lists filled in (lib/prompts.js fillLists, the same steps: test/phone/parity-unit.js runs both); a
// user's file for an id, or for a list, comes finished in meta `prompts`. A deck that sends no `prompts` is of a build
// before Codex had these rows (it refuses a Codex tile's Pause): such a tile then has none of them, as in the shell.
const AGENT_LIST_RE = /\{(stop|note|restore)List\}/g;
const agentStr = v => (typeof v === 'string' ? v : '');
function agentFillLists(template, lists) {
  const s = agentStr(template), of = k => agentStr(lists && typeof lists === 'object' && Object.prototype.hasOwnProperty.call(lists, k) ? lists[k] : '');
  if (s.search(AGENT_LIST_RE) < 0) return s;
  return s.split('\n').filter(line => ![...line.matchAll(AGENT_LIST_RE)].some(m => !of(m[1])))
    .map(line => line.replace(AGENT_LIST_RE, (m, name) => of(name))).join('\n');
}
const agentTable = provider => {
  const T = provider === 'codex' ? (typeof CodexPrompts !== 'undefined' ? CodexPrompts : null) : provider === 'grok' ? (typeof GrokPrompts !== 'undefined' ? GrokPrompts : null) : null;
  return T && typeof T === 'object' ? T : null;
};
// the BUILT-IN text of a codex.* or grok.* id ('' = no such prompt); prep-busy and end-busy have none
function agentBuiltin(id) {
  const m = /^(codex|grok)\.(pause|resume|prep|compact|carry-on|end)(?:\.([a-z]+))?$/.exec(String(id));
  const T = m ? agentTable(m[1]) : null;
  if (!T) return '';
  const own = (tab, k) => (tab && typeof tab === 'object' && Object.prototype.hasOwnProperty.call(tab, k) ? tab[k] : '');
  const src = m[2] === 'pause' ? own(T.PAUSE, m[3]) : m[2] === 'resume' ? own(T.RESUME, m[3]) : m[2] === 'prep' ? own(T.PREP, m[3])
    : m[3] ? '' : m[2] === 'compact' ? T.COMPACT : m[2] === 'carry-on' ? T.CARRY_ON : T.END;
  return agentFillLists(src, T.LISTS);
}
const agentText = id => (state.prompts ? promptText(id, agentBuiltin(id)) : '');
const isAgentKind = k => k === 'codex' || k === 'grok';
// its series (windows/src/app.cpp prepCompactSpecs): the prep text, the bare /compact, the carry-on (not for park), each
// held for its NEXT turn (a user's prep-busy file alone makes a busy tile get the first `typed`), and the series waits
// for the checkpoint: the first carries checkpoint "ask", the ones behind it "need" (core/deck/held.hpp), so the deck
// sends them only after an answer that ends with CHECKPOINT READY
function agentPrepCompactSpecs(provider, variant, busy) {
  const first = agentText(`${provider}.prep.${variant}`);
  if (!first) return [];
  const typed = busy ? promptText(`${provider}.prep-busy.${variant}`, '') : '';
  const out = [typed ? { kind: 'typed', text: typed } : { kind: 'next', text: first }];
  const line = agentText(`${provider}.compact`);
  if (line) out.push({ kind: 'next', text: line });
  const carryOn = variant === 'park' ? '' : agentText(`${provider}.carry-on`);
  if (carryOn) out.push({ kind: 'next', text: carryOn });
  return out.map((s, i) => Object.assign(s, { checkpoint: i ? 'need' : 'ask' }));
}
function agentEndSessionSpecs(provider, busy) {
  const text = agentText(`${provider}.end`);
  if (!text) return [];
  const typed = busy ? promptText(`${provider}.end-busy`, '') : '';
  return [typed ? { kind: 'typed', text: typed } : { kind: 'next', text }];
}
// Pause / Resume (the deck types those itself; a row only asks): a Claude or Gemini tile always has its texts; a Codex or
// Grok tile where its text for that reason is not blank (windows/src/app.cpp hasPausePrompt; why '' = any reason)
const tileHasPause = (t, name, why) => !!t && (t.kind === 'claude' || t.kind === 'agy'
  || (isAgentKind(t.kind) && ['deck', 'pc', 'account', 'wifi'].some(k => (!why || why === k) && !!agentText(`${t.kind}.${name}.${k}`))));
// "Has this prompt", per ROW (2026-12-16; it was all or nothing for a Gemini tile): a tile gets a variant of Prepare
// for compaction, or End session - on its menu and in the Send-to-several panel (61-sendmany.js) - only where the text
// that row sends at an idle prompt is not blank. A Claude tile: always. A Gemini tile: with Gemini's own text for that
// row, or the user's file for it (gemini.end.txt alone makes End session show where the built-in table is blank).
const tileHasPrep = (t, variant) => !!t && (t.kind === 'claude' || (t.kind === 'agy' && !!geminiPrepText(variant)) || (isAgentKind(t.kind) && !!agentText(`${t.kind}.prep.${variant}`)));
const tileHasEnd = t => !!t && (t.kind === 'claude' || (t.kind === 'agy' && !!geminiEndText()) || (isAgentKind(t.kind) && !!agentText(`${t.kind}.end`)));
const tileIsGemini = id => { const t = state.tiles.find(x => x.id === id); return !!t && t.kind === 'agy'; };
// the kind of a tile by id, for the queues below: a Codex or Grok tile's own series, a Gemini tile's, else Claude's
const agentKindOf = id => { const t = state.tiles.find(x => x.id === id); return t && isAgentKind(t.kind) ? t.kind : ''; };
// (no text at all - the row's file was deleted between the menu and the click - is said, never a silent "sent")
const NO_SUCH_PROMPT = 'no such prompt for this session';
function prepCompactQueue(id, variant, busy) {
  const ak = agentKindOf(id);
  const specs = ak ? agentPrepCompactSpecs(ak, variant, !!busy) : tileIsGemini(id) ? geminiPrepCompactSpecs(variant, !!busy) : prepCompactSpecs(variant, !!busy);
  if (!specs.length) return Promise.reject(new Error(NO_SUCH_PROMPT));
  return specs.reduce((p, spec) => p.then(() => deck.holdAdd(id, spec)), Promise.resolve());
}
function prepCompactItems(t) {
  return PREP_COMPACT_VARIANTS.filter(([, variant]) => tileHasPrep(t, variant)).map(([label, variant, title]) => ({ label, title, run: () => {
    const cur = state.tiles.find(x => x.id === t.id) || t;   // its status at the click, not when the menu was built
    prepCompactQueue(t.id, variant, cur.status === 'busy').catch(e => console.error('[prep-compact]', e));
  } }));
}

// End session (2026-12-08): the end-session skill (scroton/session-lifecycle-skills skills/end-session), sent the
// way Prepare for compaction sends /prep-compact: ONE prompt, the slash command at the next turn when the session is
// idle, the plain-words form entered at once (`typed`) when it is busy. Nothing follows it: the session closes itself
// out and stops. One shared place: the tile menu and the Send-to-several panel (61-sendmany.js) both use endSessionQueue.
const END_SESSION_TITLE = 'The fast close (the end-session skill): one pass to land what would otherwise be lost, then a short reply so you can close the tile';
// a tile that is not Claude's is sent its own words, not the end-session skill: its title says the same in neutral words
// (as the native deck's menu, windows/src/app.cpp)
const END_SESSION_TITLE_ANY = 'The fast close: one pass to land what would otherwise be lost, then a short reply so you can close the tile';
const endSessionTitle = t => (t && t.kind === 'claude' ? END_SESSION_TITLE : END_SESSION_TITLE_ANY);
// (the BUILT-IN of claude.end-busy; claude.end's is '/end-session')
function endSessionBusyText() {
  return 'Asked while you are working: run the end-session skill now (the same as /end-session). Do what it says, then end your turn.';
}
function endSessionSpecs(busy) {
  return [busy ? { kind: 'typed', text: promptText('claude.end-busy', endSessionBusyText()) } : { kind: 'next', text: promptText('claude.end', '/end-session') }];
}
function endSessionQueue(id, busy) {
  const ak = agentKindOf(id);
  const specs = ak ? agentEndSessionSpecs(ak, !!busy) : tileIsGemini(id) ? geminiEndSessionSpecs(!!busy) : endSessionSpecs(!!busy);
  if (!specs.length) return Promise.reject(new Error(NO_SUCH_PROMPT));
  return specs.reduce((p, spec) => p.then(() => deck.holdAdd(id, spec)), Promise.resolve());
}

function openTileMenu(ev, id, how = {}) {
  const t = state.tiles.find(x => x.id === id); if (!t) return;
  const items = [
    { label: 'Rename', run: () => startRename(id) },
    { label: t.pinned ? 'Unpin' : 'Pin', run: () => deck.pin(id, !t.pinned) },
  ];
  // the Special prompt (no longer a button on the strip, 2026-11-23)
  if ((t.kind === 'claude' || t.kind === 'agy' || isAgentKind(t.kind)) && !t.exited) items.push({ label: 'Special prompt…', run: () => { activate(id); state.confirm[id] = { kind: 'hold' }; renderTiles(); } });   // a Codex or Grok tile too (2026-12-17)
  // a Gemini tile too, with its own texts; each row only where its text is not blank (tileHasPrep / tileHasEnd)
  const prepRows = t.exited ? [] : prepCompactItems(t);
  if (prepRows.length) items.push({ label: 'Prepare for compaction', sub: prepRows });
  if (!t.exited && tileHasEnd(t)) items.push({ label: 'End session', title: endSessionTitle(t), run: () => {
    const cur = state.tiles.find(x => x.id === t.id) || t;   // its status at the click, not when the menu was built
    endSessionQueue(t.id, cur.status === 'busy').catch(e => console.error('[end-session]', e));
  } });
  // Prompts: Pause / Resume / Pause until restart (30-tiles.js pauseItems)
  const prompts = [...pauseItems(t).map(p => ({ label: p.label, sub: p.sub.map(s => ({ label: s.label, run: s.run, checked: !!s.checked })) }))];
  if (prompts.length) items.push({ label: 'Prompts', sub: prompts });
  // Make… beside it, a line of its own (2027-01-01: "separate from prompts"): the three roles, and all else about them
  // (30-tiles.js auditorItems: rename, un-make, "Set as child of…")
  const roles = auditorItems(t, ev).flatMap(a => (a.label === 'Make…' ? a.sub : [{ label: a.label, run: a.run, sub: a.sub }]));
  if (roles.length) items.push({ label: 'Make…', sub: roles });
  // Connect with… another session, and its connections (30-tiles.js linkItems; lib/links.js)
  items.push(...linkItems(t, ev).map(l => ({ label: l.label, run: l.run, sub: l.sub, title: l.title })));
  // its questions on an ask page, or its last answers read-only (49-asks.js): the same as F7 with it selected
  { const ask = typeof askMenuItem === 'function' ? askMenuItem(t) : null; if (ask) items.unshift(ask, '-'); }
  // Model and Effort (2026-11-24; lib/tilemodel.js): this tile's own, passed as --model / --effort on every start, never the
  // account's settings. Right-click only. The tick = what the tile runs now (t.model / t.effort from its transcript); "(this tile)" = pinned.
  if (t.kind === 'claude' && state.modelOption && typeof modelMenuItems === 'function') items.push(...modelMenuItems(t));
  if (t.kind === 'agy' && !t.exited && state.modelOption && typeof agyModelMenuItems === 'function') items.push(...agyModelMenuItems(t, ev));
  // a Gemini tile's own Effort; a Codex or Grok tile's own Model and Effort (release 41; windows/src/app.cpp agentModelMenuItems)
  if ((t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok') && !t.exited && state.modelOption) items.push(...agentModelMenuItems(t, ev));
  if (t.kind === 'agy' && !t.exited && typeof agyRemoteMenuItems === 'function') items.push(agyRemoteMenuItems(t));
  // F1–F3 without the keyboard or a drag. Fill works on any grid; the named halves are a 2×2 idea, so
  // they only appear on a 2×2 (on bigger grids you place with the key chord or a drag).
  const g = GRID();
  items.push('-');
  const opts = [['Fill the window', Layout.fullSet(g)]];
  if (g.rows === 2 && g.cols === 2) opts.push(['Top half', [1, 2]], ['Bottom half', [3, 4]], ['Left half', [1, 3]], ['Right half', [2, 4]]);
  for (const [label, set] of opts) {
    items.push({ label, checked: Layout.same(Layout.occupancy(state.layout, id, g) || [], set, g), run: () => placeTile(id, set) });
  }
  if (isPlaced(id)) items.push({ label: 'Remove from layout', run: () => unplaceTile(id) });
  items.push({ label: 'Open in a new window', run: () => openInNewWindow(id, ev.screenX, ev.screenY) });
  if (t.kind === 'cloud' && t.cloudUrl) items.push({ label: 'Open on claude.ai in the browser', run: () => openCloudOutside(t) });
  if (t.kind === 'claude' || t.kind === 'cloud' || t.kind === 'agy' || isAgentKind(t.kind)) {   // a Gemini tile too (2026-12-09); a Codex or Grok tile (2026-12-17)
    items.push('-');
    for (const g of state.groups || []) items.push({ label: g, checked: t.group === g, run: () => deck.setGroup(id, t.group === g ? null : g) });
    if ((state.groups || []).length) items.push({ label: 'No group', checked: !t.group, dim: true, run: () => deck.setGroup(id, null) });
    items.push({ label: 'New group…', run: () => promptInline(ev, 'group name', name => deck.setGroup(id, name)) });
  }
  showCtxMenu(ev, items, { keyboard: !!how.keyboard });
}
function openGroupMenu(ev, name) {
  showCtxMenu(ev, [
    { label: `Rename "${name}"`, run: () => promptInline(ev, 'new name', n => { const names = (state.groups || []).map(g => g === name ? n : g); const moved = state.tiles.filter(t => t.group === name); deck.setGroups(names).then(() => moved.forEach(t => deck.setGroup(t.id, n))); }) },
    { label: `Remove "${name}"`, dim: true, run: () => deck.setGroups((state.groups || []).filter(g => g !== name)) },
  ]);
}

// Bottom-row button: left click toggles grouped view; right click opens the groups menu — the phone's
// groups screen in the desk's own shape: the grouped toggle, each group with its count (click it for
// rename / remove), and a new group. While the menu is open, either click on the button closes it.
const groupsBtn = document.getElementById('groups-btn');
let groupsMenuOpen = false;
function openGroupsMenu(ev) {
  const items = [
    { label: groupedView ? 'List is grouped' : 'Group the list', checked: groupedView, run: () => { groupedView = !groupedView; localStorage.setItem('deck.grouped', groupedView ? '1' : '0'); layoutGroups(); } },
    '-',
  ];
  const groups = state.groups || [];
  if (!groups.length) items.push({ label: 'No groups yet', dim: true, run: () => {} });
  for (const g of groups) {
    const n = state.tiles.filter(t => t.group === g).length;
    items.push({ label: `${g}  (${n})`, run: () => openGroupMenu(ev, g) });
  }
  items.push('-');
  items.push({ label: 'New group…', run: () => promptInline(ev, 'new group name', n => deck.setGroups([...(state.groups || []), n]).then(() => { groupedView = true; localStorage.setItem('deck.grouped', '1'); layoutGroups(); })) });
  showCtxMenu(ev, items);
  groupsMenuOpen = true;
}
groupsBtn.addEventListener('click', ev => {
  ev.stopPropagation();
  if (groupsMenuOpen && ctxMenu) { closeCtxMenu(); groupsMenuOpen = false; return; }   // the button closes its own menu
  groupsMenuOpen = false;
  groupedView = !groupedView; localStorage.setItem('deck.grouped', groupedView ? '1' : '0'); layoutGroups();
});
groupsBtn.addEventListener('contextmenu', ev => {
  ev.preventDefault(); ev.stopPropagation();
  if (groupsMenuOpen && ctxMenu) { closeCtxMenu(); groupsMenuOpen = false; return; }
  openGroupsMenu(ev);
});
document.addEventListener('click', () => { groupsMenuOpen = false; });

// The Model and Effort submenus of a Claude tile's right-click menu (the ids are the full ones, never aliases: a later alias change
// must not move a tile silently; lib/tilemodel.js MODELS / EFFORTS are the same lists).
const TILE_MODELS = [['claude-opus-5-6', 'Opus 5.6'], ['claude-opus-5-5', 'Opus 5.5'], ['claude-sonnet-5-6', 'Sonnet 5.6'], ['claude-sonnet-5-5', 'Sonnet 5.5'], ['claude-haiku-5-5', 'Haiku 5.5'], ['claude-fable-5-2', 'Fable 5.2']];
const TILE_EFFORTS = ['low', 'medium', 'high', 'xhigh', 'max'];
const MODEL_NOTE = 'takes effect after a restart of this tile; the first answer re-reads its context (at its next idle, never mid-turn)';
// A Gemini tile's models: what `agy models` listed on 2026-12-06 (lib/agy.js MODELS is the same list). agy's ids carry the
// effort, so there is no Effort submenu; "Other..." takes any id `agy models` prints (agy's list changes with its versions).
const AGY_TILE_MODELS = [
  ['gemini-4-neon-low', 'Gemini 4 Neon (Low)'], ['gemini-4-neon-medium', 'Gemini 4 Neon (Medium)'], ['gemini-4-neon-high', 'Gemini 4 Neon (High)'], ['gemini-4-neon-xhigh', 'Gemini 4 Neon (XHigh)'],
  ['gemini-4-carbon-low', 'Gemini 4 Carbon (Low)'], ['gemini-4-carbon-medium', 'Gemini 4 Carbon (Medium)'], ['gemini-4-carbon-high', 'Gemini 4 Carbon (High)'],
  ['gemini-4-hydrogen-low', 'Gemini 4 Hydrogen (Low)'], ['gemini-4-hydrogen-medium', 'Gemini 4 Hydrogen (Medium)'], ['gemini-4-hydrogen-high', 'Gemini 4 Hydrogen (High)'], ['gemini-4-hydrogen-xhigh', 'Gemini 4 Hydrogen (XHigh)'],
  ['gemini-pro-orchestrator-neon', 'Orchestrator (Neon)'], ['gemini-pro-orchestrator', 'Orchestrator (Carbon)'], ['gemini-pro-orchestrator-argon', 'Orchestrator (Argon)'],
  ['claude-opus-5-5-low', 'Claude Opus 5.5 (Low)'], ['claude-opus-5-5-medium', 'Claude Opus 5.5 (Medium)'], ['claude-opus-5-5-high', 'Claude Opus 5.5 (High)'],
  ['claude-sonnet-5-5-low', 'Claude Sonnet 5.5 (Low)'], ['claude-sonnet-5-5-medium', 'Claude Sonnet 5.5 (Medium)'], ['claude-sonnet-5-5-high', 'Claude Sonnet 5.5 (High)'],
];
const AGY_MODEL_NOTE = 'takes effect after a restart of this tile, its conversation resumed (at its next idle, never mid-turn)';
function agyModelMenuItems(t, ev) {
  const note = t.modelPending ? `${AGY_MODEL_NOTE}. A change is waiting for this tile to go idle.` : AGY_MODEL_NOTE;
  const pick = v => deck.setTileModel(t.id, { model: v }).catch(e => console.error('[agy model]', e));
  const rows = [{ label: "agy's default", checked: !t.modelPin, title: note, run: () => pick(null) }];
  for (const [id, name] of AGY_TILE_MODELS) rows.push({ label: t.modelPin === id ? `${name} (this tile)` : name, checked: t.modelPin === id, title: note, run: () => pick(id) });
  const other = t.modelPin && !AGY_TILE_MODELS.some(m => m[0] === t.modelPin);
  rows.push({ label: other ? `Other: ${t.modelPin} (this tile)\u2026` : 'Other\u2026', checked: !!other, title: 'An id as `agy models` prints it, for a model this list does not have yet',
    run: () => promptInline(ev, 'model id (agy models)', v => { const id = String(v || '').trim(); if (id) pick(id); }, other ? t.modelPin : '') });
  return ['-', { label: t.modelPin ? `Model: ${(AGY_TILE_MODELS.find(m => m[0] === t.modelPin) || [0, t.modelPin])[1]}` : 'Model', sub: rows, title: note }];
}
// A Gemini, Codex or Grok tile's own EFFORT, and a Codex or Grok tile's own MODEL (release 41, row 3.2; lib/agentmodel.js):
// the program's own levels (agy --effort: none..max; grok --reasoning-effort: none, minimal..max) and a model typed as the
// program takes it with -m (no list: `grok models` needs its leader and a sign-in, and Codex has none). Codex has no
// Effort (only through -c, which it calls deprecated). "<program>'s default" clears the tile's own; the deck restarts the
// tile at its next idle, its session resumed (windows/src/app.cpp agentModelMenuItems: the same rows).
const AGENT_EFFORTS = { agy: ['none', 'low', 'medium', 'high', 'xhigh', 'max'], grok: ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'] };
// every row's title, and the two rows' that open them (the native deck's menu, windows/src/app.cpp agentModelMenuItems: as
// AGY_MODEL_NOTE says it, for any program's tile "its session")
const AGENT_MODEL_NOTE = 'takes effect after a restart of this tile, its session resumed (at its next idle, never mid-turn)';
function agentModelMenuItems(t, ev) {
  const prog = t.kind === 'agy' ? 'agy' : t.kind === 'codex' ? 'Codex' : 'Grok';
  const note = t.modelPending ? `${AGENT_MODEL_NOTE}. A change is waiting for this tile to go idle.` : AGENT_MODEL_NOTE;
  const set = v => deck.setTileModel(t.id, v).catch(e => console.error(`[${t.kind} model]`, e));
  const out = [];
  if (t.kind === 'codex' || t.kind === 'grok') {
    const rows = [{ label: `${prog}'s default`, checked: !t.modelPin, title: note, run: () => set({ model: null }) }];
    if (t.modelPin) rows.push({ label: `${t.modelPin} (this tile)`, checked: true, title: note, run: () => {} });
    const ask = t.kind === 'grok' ? 'model id (as grok -m takes it)' : 'model (as codex -m takes it)';
    rows.push({ label: 'Other\u2026', title: note, run: () => promptInline(ev, ask, v => { const s = String(v || '').trim(); if (s) set({ model: s }); }, t.modelPin || '') });
    out.push('-', { label: t.modelPin ? `Model: ${t.modelPin}` : 'Model', sub: rows, title: note });
  }
  const efforts = AGENT_EFFORTS[t.kind] || [];
  if (efforts.length) {
    const rows = [{ label: `${prog}'s default`, checked: !t.effortPin, title: note, run: () => set({ effort: null }) }];
    for (const e of efforts) rows.push({ label: t.effortPin === e ? `${e} (this tile)` : e, checked: t.effortPin === e, title: t.kind === 'grok' ? `a model takes only the levels its own menu lists; ${note}` : note, run: () => set({ effort: e }) });
    if (t.kind === 'agy') out.push('-');
    out.push({ label: t.effortPin ? `Effort: ${t.effortPin}` : 'Effort', sub: rows, title: note });
  }
  return out;
}
// 2026-12-11 (the user, ask r34: "off by default, and a per-tile switch"): one item, this tile's remote control (lib/agy.js planRemote). Same life cycle as the model: a restart at the next idle.
const AGY_REMOTE_NOTE = 'takes effect after a restart of this tile, its conversation resumed (at its next idle, never mid-turn). Google allows about ten remote-control links on an account.';
function agyRemoteMenuItems(t) {
  const note = t.modelPending ? `${AGY_REMOTE_NOTE} A change is waiting for this tile to go idle.` : AGY_REMOTE_NOTE;
  const own = t.agyRemoteOwn === true || t.agyRemoteOwn === false ? t.agyRemoteOwn : null;
  // Settings' own value comes from the deck's meta (state.agyRemoteControl, 70-meta.js), whatever this tile's own value is
  const bySettings = !!state.agyRemoteControl;
  const pick = v => deck.setTileModel(t.id, { remoteControl: v }).catch(e => console.error('[agy remote]', e));
  const rows = [
    { label: `As in Settings (${bySettings ? 'on' : 'off'})`, checked: own === null, title: note, run: () => pick(null) },
    { label: 'On for this tile', checked: own === true, title: note, run: () => pick(true) },
    { label: 'Off for this tile', checked: own === false, title: note, run: () => pick(false) },
  ];
  return { label: `Remote control: ${t.agyRemote ? 'on' : 'off'}${own === null ? '' : ' (this tile)'}`, sub: rows, title: note };
}
// The deck's own list when it sends one (meta.models: its built-in rows, the published ones, the ones its sessions taught it, the
// person's own; lib/tilemodel.js buildModels). A hidden row shows only where the tile has it. None sent: the rows above.
const tileModels = t => {
  const sent = (Array.isArray(state.models) ? state.models : []).filter(m => m && m.id && (!m.hidden || (t && (t.modelPin === m.id || String(t.model || '').toLowerCase() === m.id)))).map(m => [m.id, m.name || m.id]);
  return sent.length ? sent : TILE_MODELS;
};
function modelMenuItems(t) {
  const note = t.modelPending ? `${MODEL_NOTE}. A change is waiting for this tile to go idle.` : MODEL_NOTE;
  const runs = String(t.model || '').toLowerCase(), runsEffort = String(t.effort || '').toLowerCase();
  const pickModel = v => deck.setTileModel(t.id, v === null ? { model: null } : { model: v });
  const pickEffort = v => deck.setTileModel(t.id, v === null ? { effort: null } : { effort: v });
  const mrows = [{ label: 'Account default', checked: !t.modelPin && !runs, title: note, run: () => pickModel(null) }];
  for (const [id, name] of tileModels(t)) {
    const pinned = t.modelPin === id;
    mrows.push({ label: pinned ? `${name} (this tile)` : name, checked: pinned || (!t.modelPin && runs === id), title: note, run: () => pickModel(id) });
  }
  const erows = [{ label: 'Account default', checked: !t.effortPin && !runsEffort, title: note, run: () => pickEffort(null) }];
  for (const e of TILE_EFFORTS) {
    const pinned = t.effortPin === e;
    erows.push({ label: pinned ? `${e} (this tile)` : e, checked: pinned || (!t.effortPin && runsEffort === e), title: note, run: () => pickEffort(e) });
  }
  return ['-', { label: t.modelPin ? `Model: ${(tileModels(t).find(m => m[0] === t.modelPin) || [0, t.modelPin])[1]}` : 'Model', sub: mrows, title: note },
    { label: t.effortPin ? `Effort: ${t.effortPin}` : 'Effort', sub: erows, title: note }];
}
