'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- settings panel
// Settings > Accounts: ONE table for every provider's accounts (lib/providers.js accountRows; 2026-12-07).
// One editable row: provider | command | folder | label | who or "log in" | remove
//   command: a Claude account's keyword(s); a Gemini account's own agy (blank = the one the deck found)
//   folder:  a Claude account's config folder; a Gemini account's home folder (blank = yours)
// r = { provider, id, command, dir, label, who, fixed }; providers = the registry as the deck sent it (settings:get).
// what the deck sent with Settings (2026-12-17): whether it keeps Codex's and Grok's accounts as rows, and each account's
// remote control (settings.accountRemote) - a deck of an earlier build sends neither, and is sent neither back
let acctSent = { codexRows: false, grokRows: false, remote: null };
// a row's remote-control choices: Claude and Gemini all three, Grok "off" only (no start option switches it on), Codex none
// (its remote control is a service for the whole computer: codex remote-control start)
const REMOTE_CHOICES = { claude: ['', 'on', 'off'], gemini: ['', 'on', 'off'], grok: ['', 'off'], codex: [] };
function acctRow(r, providers) {
  const row = document.createElement('div'); row.className = 'acct-row';
  const known = (providers || []).filter(p => p.id === 'claude' || p.id === r.provider || (p.id === 'gemini' && providers.agyFound)
    || (p.id === 'codex' && providers.codexRows && p.offered !== false) || (p.id === 'grok' && providers.grokRows && p.offered !== false));
  const pv = id => (providers || []).find(p => p.id === id) || { id, name: id === 'gemini' ? 'Gemini' : 'Claude', commandHint: id === 'gemini' ? 'its agy (blank = the one found)' : 'keyword(s)', folderHint: id === 'gemini' ? 'its home folder (blank = yours)' : '~/.claude-name' };
  // a saved row keeps its provider; a new row picks one (only when the deck has more than one to offer)
  let prov;
  if (r.id || known.length < 2) { prov = document.createElement('span'); prov.textContent = pv(r.provider).name; }
  else { prov = document.createElement('select'); for (const p of known) { const o = document.createElement('option'); o.value = p.id; o.textContent = p.name; prov.appendChild(o); } prov.value = r.provider; }
  prov.classList.add('a-prov'); row.dataset.provider = r.provider; row.dataset.id = r.id || '';
  const kw = document.createElement('input'); kw.type = 'text'; kw.className = 'a-kw'; kw.spellcheck = false; kw.value = r.command || '';
  const dir = document.createElement('input'); dir.type = 'text'; dir.className = 'a-dir'; dir.spellcheck = false; dir.value = r.dir || '';
  const label = document.createElement('input'); label.type = 'text'; label.className = 'a-label'; label.maxLength = 8; label.placeholder = 'label';
  label.value = r.label || '';
  label.dataset.key = r.who || r.id || '';
  const who = document.createElement('div'); who.className = 'a-who';
  // remote control at every start of this account (settings.accountRemote; 2026-12-17)
  const rc = document.createElement('select'); rc.className = 'a-rc';
  const paintRc = () => {
    const was = rc.value || (acctSent.remote && r.id ? acctSent.remote[`${row.dataset.provider}:${r.id}`] || '' : '');
    rc.innerHTML = '';
    const choices = REMOTE_CHOICES[row.dataset.provider] || [];
    for (const v of choices) { const o = document.createElement('option'); o.value = v; o.textContent = v === 'on' ? 'rc on' : v === 'off' ? 'rc off' : 'rc auto'; rc.appendChild(o); }
    if (!choices.length) { const o = document.createElement('option'); o.value = ''; o.textContent = 'rc: computer'; rc.appendChild(o); }
    rc.disabled = !choices.length || !r.id; rc.value = choices.includes(was) ? was : '';
    rc.title = !choices.length ? 'Codex\'s remote control is a service for the whole computer (codex remote-control start), not a choice per session'
      : 'Remote control at every start of this account: auto = as the program decides; a tile\'s own choice (its refresh menu) goes over it';
  };
  rc.hidden = !acctSent.remote;
  const hints = () => {
    const p = pv(row.dataset.provider), claude = row.dataset.provider === 'claude', agent = row.dataset.provider === 'codex' || row.dataset.provider === 'grok';
    kw.disabled = agent; if (agent) kw.value = '';   // (one program for every Codex or Grok account: no command)
    paintRc();
    kw.placeholder = agent ? 'the one found' : p.commandHint || ''; kw.title = claude ? 'The word(s) you type in a terminal to run this account' : agent ? 'One program for every account' : 'This account\'s own copy of the program; blank = the one the deck found';
    dir.placeholder = claude ? (state.platform.isMac ? '~/.claude-name' : '~\\.claude-name') : (p.folderHint || '');
    dir.title = claude ? 'This account\'s config folder' : agent ? `This account's own folder (${row.dataset.provider === 'codex' ? 'CODEX_HOME' : 'GROK_HOME'}): its sign-in, settings and sessions stay there; blank = the program's own` : 'The folder this account\'s program treats as your home: its sign-in and conversations stay there';
    who.textContent = '';
    if (r.who) who.textContent = r.who;
    else if (r.id) {
      // sign in: a new session on that account - the program's own sign-in runs in the tile
      // (a Gemini, Codex or Grok row: who is signed in - r.signed, an email or "signed in" - then "open"; 2026-12-22)
      if (!claude && r.signed) { const s = document.createElement('span'); s.className = 'acct-signed'; s.textContent = r.signed + ' '; who.appendChild(s); }
      const b = document.createElement('button'); b.className = 'small-btn'; b.textContent = claude ? 'log in' : r.signed ? 'open' : 'sign in';
      b.title = claude ? 'Opens a Claude session under this account so you can sign in' : `Opens a ${p.name} session on this account: it asks you to sign in when it is not`;
      b.addEventListener('click', async () => { closeSettings(); if (claude) { const id = await deck.newTile({ kind: 'claude', account: r.id }); createTerm(id); placeNew(id); } else if (agent) newAgentTile(row.dataset.provider, r.id); else newAgyTile(r.id); });
      who.appendChild(b);
    } else who.textContent = claude ? 'save, then log in' : 'save, then sign in';
  };
  if (prov.tagName === 'SELECT') prov.addEventListener('change', () => { row.dataset.provider = prov.value; hints(); });
  hints();
  // every row can be removed and moved: no provider has an account of its own that stays (2026-12-08). The
  // squares follow this table's order.
  const rm = document.createElement('button'); rm.className = 'small-btn danger'; rm.textContent = '×';
  rm.title = 'Remove this account from the list (its folder is left alone)';
  rm.addEventListener('click', () => row.remove());
  const move = (text, title, by) => { const b = document.createElement('button'); b.className = 'small-btn a-move'; b.textContent = text; b.title = title;
    b.addEventListener('click', () => { const box = row.parentNode, other = by < 0 ? row.previousElementSibling : row.nextElementSibling; if (!box || !other) return; if (by < 0) box.insertBefore(row, other); else box.insertBefore(other, row); }); return b; };
  const ops = document.createElement('span'); ops.className = 'a-ops'; ops.style.cssText = 'display:inline-flex;gap:3px;';
  ops.append(rm, move('▲', 'Move this account up: its square moves with it', -1), move('▼', 'Move this account down: its square moves with it', 1));
  row.append(prov, kw, dir, label, rc, who, ops);
  return row;
}
// the table's rows: what the deck sent (allAccountRows), else the Claude rows of an earlier build's deck
function accountTableRows(s) {
  if (Array.isArray(s.allAccountRows)) return s.allAccountRows;
  return (s.accountRows || []).map(r => ({ provider: 'claude', id: r.id || null, command: (r.keywords || []).join(', '), dir: r.dir || '', label: (r.email ? s.aliases[r.email] : s.aliases[r.id]) || '', who: r.email || null, fixed: false }));
}
// The table back to what each provider stores (lib/providers.js splitRows says the same): the Claude rows for
// saveAccounts and settings.aliases; the Gemini rows as settings.agy's accounts, every one a row like the others
// (`listed`: the list is whole; a new one's id is its label's letters and digits, -2 when taken). gemini null = the deck
// has no agy. order: the rows' places, a Claude row by its first keyword (the deck keeps settings.accountOrder).
// Codex and Grok rows (2026-12-17): codex / grok [{ id, label, home }] (null = no such row and the deck keeps no list).
function splitAccountRows(rows, hasGemini, hasCodex, hasGrok) {
  const claude = [], accounts = [], order = [], agents = { codex: [], grok: [] }, seenAgent = { codex: false, grok: false };
  let seen = false;
  for (const r of rows) {
    if (r.provider === 'codex' || r.provider === 'grok') {
      seenAgent[r.provider] = true;
      const lab = r.label.trim(), base = String(r.id || lab).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 24).replace(/-+$/, '');
      if (!base) continue;
      const list = agents[r.provider]; let id = base;
      for (let n = 2; list.some(a => a.id === id); n++) id = `${base.slice(0, 21)}-${n}`;
      list.push({ id, label: lab || id.slice(0, 8), home: r.dir.trim() });
      order.push({ provider: r.provider, key: id });
      continue;
    }
    if (r.provider !== 'gemini') { claude.push(r); const kw = r.keywords.split(/[\s,]+/).filter(Boolean)[0]; if (kw) order.push({ provider: 'claude', key: kw }); continue; }
    seen = true;
    const lab = r.label.trim(), base = String(r.id || lab).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 24).replace(/-+$/, '');
    if (!base) continue;
    let id = base;
    for (let n = 2; accounts.some(a => a.id === id); n++) id = `${base.slice(0, 21)}-${n}`;
    accounts.push({ id, label: lab || id.slice(0, 8), exe: r.keywords.trim(), home: r.dir.trim() });
    order.push({ provider: 'gemini', key: id });
  }
  return { claude, gemini: seen || hasGemini ? { accounts, listed: true } : null, codex: seenAgent.codex || hasCodex ? agents.codex : null, grok: seenAgent.grok || hasGrok ? agents.grok : null, order };
}

// Settings > Accounts > What each account sees (lib/accountrules.js; 2026-12-08: rules, not rank). The deck sends
// the table (accountRules), each account's labels (accountLabels), the features a rule can hide (ruleFeatures), the "why"
// view of every account as SAVED (accountWhy) and what it removes for every session (ruleOwn). A deck of an earlier
// build sends none of it: the section stays hidden and nothing is saved from it.
const RULE_KINDS = [['variable', 'variable'], ['folder', 'folder'], ['feature', 'feature']];
const RULE_WAYS = [['hide', 'hidden from'], ['keep', 'kept to']];
// a selector as the table shows it: "provider:gemini" -> "provider gemini", "account:claude:vv" -> "account claude:vv"
const ruleWhoText = who => (Array.isArray(who) ? who : []).map(w => { const i = w.indexOf(':'); return i < 0 ? w : `${w.slice(0, i)} ${w.slice(i + 1)}`; }).join(', ');
function ruleRow(r, features) {
  const row = document.createElement('div'); row.className = 'rule-row';
  const sel = (cls, opts, val) => { const e = document.createElement('select'); e.className = cls; for (const [v, t] of opts) { const o = document.createElement('option'); o.value = v; o.textContent = t; e.appendChild(o); } e.value = val; return e; };
  const inp = (cls, val, ph, title) => { const e = document.createElement('input'); e.type = 'text'; e.className = cls; e.spellcheck = false; e.value = val || ''; e.placeholder = ph; e.title = title; return e; };
  const kind = sel('r-kind', RULE_KINDS, r.kind || 'variable');
  const name = inp('r-name', r.kind === 'feature' ? '' : r.name, '', '');
  const feat = sel('r-feat', (features || []).map(f => [f.id, f.name]), r.kind === 'feature' ? r.name : ((features || [])[0] || {}).id);
  const way = sel('r-way', RULE_WAYS, r.way === 'keep' ? 'keep' : 'hide');
  const who = inp('r-who', ruleWhoText(r.who), 'provider gemini', 'Who: provider <name>, label <word>, account <its label or id>, or all; several with commas');
  const note = inp('r-note', r.note, 'note', 'Your own note on why; shown in the "why" view');
  const cell = document.createElement('span'); cell.style.cssText = 'display:flex;min-width:0;'; cell.append(name, feat);
  const paint = () => {
    const k = kind.value;
    name.hidden = k === 'feature'; feat.hidden = k !== 'feature';
    name.placeholder = k === 'folder' ? 'a folder' : 'NAME or *_PATTERN';
    name.title = k === 'folder' ? 'A folder the deck would hand to a session (and everything under it)' : 'A variable\'s name, or a pattern with * (FLOOR_DB_URL, *_DB_URL). Never its value.';
  };
  kind.addEventListener('change', paint); paint();
  const rm = document.createElement('button'); rm.className = 'small-btn danger'; rm.textContent = '\u00d7'; rm.title = 'Remove this rule';
  rm.addEventListener('click', () => row.remove());
  row.append(kind, cell, way, who, note, rm);
  return row;
}
function whyBox(w, own) {
  const box = document.createElement('div'); box.className = 'ra-why';
  const line = (text, dim) => { const d = document.createElement('div'); if (dim) d.className = 'dim'; d.textContent = text; box.appendChild(d); };
  const hidden = (w && w.hidden) || [];
  if (!hidden.length) line('Nothing is hidden from it.');
  for (const h of hidden) {
    const what = h.kind === 'variable' ? `${h.name}${Array.isArray(h.matches) ? (h.matches.length ? (h.matches.length === 1 && h.matches[0] === h.name ? '' : ` (here: ${h.matches.join(', ')})`) : ' (not set on this PC now)') : ''}` : h.name;
    line(`Hidden: ${h.kind} ${what} \u2014 rule ${h.rule}, ${String(h.words || '').replace(/^[^:]*: /, '')}${h.note ? ` \u2014 ${h.note}` : ''}`);
  }
  if (own && own.length) line(`The deck's own (never passed to any session): ${own.join(', ')}`, true);
  if (w && typeof w.shared === 'number') line(`Everything else is shared: ${w.shared} variable${w.shared === 1 ? '' : 's'} of this deck's environment reach it.`, true);
  return box;
}
function paintRules(s) {
  const sec = $('#rules-section'); if (!sec) return;
  const on = Array.isArray(s.accountRules);
  sec.hidden = !on; sec.dataset.on = on ? '1' : '';
  if (!on) return;
  const accts = $('#rule-accts'); accts.innerHTML = '';
  const pname = id => ((s.providers || []).find(p => p.id === id) || { name: id }).name;
  for (const r of accountTableRows(s)) {
    if (!r.id) continue;
    const key = `${r.provider}:${r.id}`;
    const name = document.createElement('span'); name.className = 'ra-name'; name.textContent = `${pname(r.provider)} ${r.label || r.id}`; name.title = key;
    const lab = document.createElement('input'); lab.type = 'text'; lab.className = 'ra-labels'; lab.spellcheck = false; lab.dataset.key = key;
    lab.placeholder = 'labels: company, test'; lab.title = `Your own labels for this account, for the rules ("label test"). It always carries its provider: ${r.provider}.`;
    lab.value = ((s.accountLabels || {})[key] || []).join(', ');
    const why = document.createElement('button'); why.className = 'small-btn ra-why-btn'; why.textContent = 'why'; why.title = 'What is hidden from this account, and by which rule (the rules as saved)';
    let box = null;
    why.addEventListener('click', () => { if (box) { box.remove(); box = null; return; } box = whyBox((s.accountWhy || {})[key], s.ruleOwn); why.after(box); });
    accts.append(name, lab, why);
  }
  const rows = $('#rule-rows'); rows.innerHTML = '';
  for (const h of ['thing', 'name', '', 'who', 'note', '']) { const e = document.createElement('span'); e.className = 'rule-head'; e.textContent = h; rows.appendChild(e); }
  for (const r of s.accountRules) rows.appendChild(ruleRow(r, s.ruleFeatures));
  $('#rule-add').onclick = () => rows.appendChild(ruleRow({ kind: 'variable', name: '', way: 'hide', who: [], note: '' }, s.ruleFeatures));
}
// what Save sends of it ({} from a deck that sent no table): the rows as typed (the deck cleans them and drops a row
// with no name or nobody named), and the labels by account
function rulesToSave() {
  const sec = $('#rules-section');
  if (!sec || !sec.dataset.on) return {};
  const accountRules = [...document.querySelectorAll('#rule-rows .rule-row')].map(row => {
    const kind = row.querySelector('.r-kind').value;
    return { kind, name: kind === 'feature' ? row.querySelector('.r-feat').value : row.querySelector('.r-name').value, way: row.querySelector('.r-way').value, who: row.querySelector('.r-who').value, note: row.querySelector('.r-note').value };
  });
  const accountLabels = {};
  for (const e of document.querySelectorAll('#rule-accts .ra-labels')) accountLabels[e.dataset.key] = e.value;
  return { accountRules, accountLabels };
}

const SETTINGS_MIN_WIDTH = 600;
let widthBeforeSettings = null;
function widenForSettings() {
  if (widthBeforeSettings !== null) return;
  widthBeforeSettings = sidebar.getBoundingClientRect().width | 0;
  // the tool row keeps the width it had, so its buttons stay where they were; the sidebar's own
  // colour fills the rest of the row
  // pinned at the row's OWN width, border box, so its padding is not added on top and nothing shifts
  const tools = document.getElementById('sb-tools');
  if (tools) { const w = tools.getBoundingClientRect().width; tools.style.boxSizing = 'border-box'; tools.style.flex = 'none'; tools.style.width = w + 'px'; }
  const want = Math.max(SETTINGS_MIN_WIDTH, widthBeforeSettings, 220);
  document.documentElement.style.setProperty('--sb-width', `${Math.min(want, window.innerWidth * 0.7)}px`);
  requestAnimationFrame(fitActive);
}
function restoreAfterSettings() {
  if (widthBeforeSettings === null) return;
  document.documentElement.style.setProperty('--sb-width', `${widthBeforeSettings}px`);
  const tools = document.getElementById('sb-tools'); if (tools) { tools.style.width = ''; tools.style.boxSizing = ''; tools.style.flex = ''; }
  widthBeforeSettings = null;
  requestAnimationFrame(fitActive);
}
function closeSettings() { settingsPanel.hidden = true; restoreAfterSettings(); }

// "Use ask pages" off: the three settings that shape a page do nothing, so they grey out
function paintAskDeps() {
  const on = $('#set-ask-pages').checked;
  document.querySelectorAll('#settings .ask-dep').forEach(el => { el.classList.toggle('off', !on); el.querySelectorAll('input, select').forEach(i => { i.disabled = !on; }); });
}
$('#set-ask-pages').addEventListener('change', paintAskDeps);
// Settings -> Tiles -> Tile buttons (2026-12-03). lib/tilebuttons.js holds the ids and which are on by default;
// here: the deck's name for each, and what the button shows unless the user gives it words of their own.
const TILE_BUTTONS = [
  { id: 'move', name: 'Move to another account', shows: '↪ vv (the account)' },
  { id: 'refresh', name: 'Refresh (restart the process, resume)', shows: 'refresh' },
  { id: 'close', name: 'Close (Remove once it ended)', shows: 'icon:close' },
  { id: 'sleep', name: 'Sleep', shows: 'icon:sleep' },
  { id: 'special', name: 'Special prompt (next turn, at a time, recurring, on a trigger)', shows: 'special' },
  { id: 'wake', name: 'Wake (a sleeping session)', shows: 'wake' },
  { id: 'resume', name: 'Resume (a session that ended)', shows: 'resume' },
  { id: 'bringHere', name: 'Bring it here (a session open in another window)', shows: 'bring it here' },
  { id: 'restart', name: 'Restart (a terminal that ended)', shows: 'restart' },
  { id: 'reload', name: "Reload (a cloud session's page)", shows: 'reload' },
  { id: 'browser', name: 'Open in the browser (a cloud session)', shows: 'browser' },
  { id: 'retry', name: 'Retry (a cloud session that did not start)', shows: 'retry' },
];
const TB_OFF_BY_DEFAULT = ['sleep', 'special'];
// Settings -> Tiles -> the order the narrow sidebar's icons leave in (settings.toolHideOrder; 81-toolfold.js, native ui.hpp
// toolHideNames): one row per icon, up / down; saved as the list of words
function paintToolHide(order) {
  const box = document.getElementById('toolhide-rows'); if (!box) return;
  box.textContent = '';
  const words = typeof toolHideOrder === 'function' ? toolHideOrder(order) : [];
  words.forEach((w, i) => {
    const row = document.createElement('div'); row.className = 'tb-row'; row.dataset.word = w;
    const name = document.createElement('span'); name.textContent = `${i + 1}. ${(TOOL_HIDE.find(x => x[1] === w) || [0, w, w])[2]}`;
    const up = document.createElement('button'); up.textContent = '\u2191'; up.title = 'Leaves earlier'; up.disabled = i === 0;
    const dn = document.createElement('button'); dn.textContent = '\u2193'; dn.title = 'Leaves later'; dn.disabled = i === words.length - 1;
    const move = d => { const l = toolHideFromForm(); const j = i + d; [l[i], l[j]] = [l[j], l[i]]; paintToolHide(l); };
    up.addEventListener('click', () => move(-1)); dn.addEventListener('click', () => move(1));
    row.append(name, up, dn); box.appendChild(row);
  });
}
const toolHideFromForm = () => [...document.querySelectorAll('#toolhide-rows .tb-row')].map(r => r.dataset.word);
function paintTileButtons(tb) {
  const box = $('#tb-rows'); if (!box) return;
  box.innerHTML = '';
  for (const h of ['', 'button', 'shows', 'your words']) { const e = document.createElement('span'); e.className = 'tb-head'; e.textContent = h; box.appendChild(e); }
  for (const b of TILE_BUTTONS) {
    const cur = (tb && tb[b.id]) || { on: !TB_OFF_BY_DEFAULT.includes(b.id), label: '' };
    const on = document.createElement('input'); on.type = 'checkbox'; on.className = 'tb-on'; on.dataset.tb = b.id; on.checked = !!cur.on;
    const name = document.createElement('span'); name.className = 'tb-name'; name.textContent = b.name; name.addEventListener('click', () => on.click());
    const dflt = document.createElement('span'); dflt.className = 'tb-default';
    if (b.shows.startsWith('icon:')) { dflt.innerHTML = TILE_ICONS[b.shows.slice(5)]; dflt.title = 'an icon'; } else dflt.textContent = b.shows;
    const own = document.createElement('input'); own.type = 'text'; own.className = 'tb-label'; own.dataset.tb = b.id; own.maxLength = 24; own.spellcheck = false;
    own.value = cur.label || '';   // blank = the button's own (no placeholder: a blank box reads as blank)
    box.append(on, name, dflt, own);
  }
}
// Settings -> Tiles -> Each effort level (2026-12-17: "can we move more granular display of effort levels to user
// settings?"): one row per level of settings.effortLook (30-tiles.js effortLookOf reads it): how it shows ('' = as
// "Effort level shown as"), a colour of its own (the box ticked; unticked = the built-in), and for max and ultracode
// whether it moves. Saved whole, every level, through the same saveSettings; an older deck that keeps no such key
// shows the look before.
const EFFORT_LOOK_ROWS = [['low', 'low'], ['medium', 'medium'], ['high', 'high (and any other word)'], ['xhigh', 'xhigh'], ['max', 'max'], ['ultracode', 'ultracode']];
const EFFORT_LOOK_DEFAULT_COLOUR = { low: '#7a7a7a', medium: '#a8a8a8', high: '#d8d4cc', xhigh: '#ffffff', max: '#ff5f6d', ultracode: '#a855f7' };   // the colour box's start
function paintEffortLook(look) {
  const box = $('#effort-look-rows'); if (!box) return;
  box.innerHTML = '';
  for (const h of ['level', 'shown as', 'own colour', 'moves']) { const e = document.createElement('span'); e.className = 'el-head'; e.textContent = h; box.appendChild(e); }
  for (const [lv, name] of EFFORT_LOOK_ROWS) {
    const cur = (look && typeof look === 'object' && look[lv] && typeof look[lv] === 'object') ? look[lv] : {};
    const n = document.createElement('span'); n.className = 'el-name'; n.textContent = name;
    const show = document.createElement('select'); show.className = 'el-show'; show.dataset.level = lv;
    for (const [v, t] of [['', 'as above'], ['tag', 'tag'], ['color', 'colour'], ['both', 'tag and colour'], ['none', 'nothing']]) { const o = document.createElement('option'); o.value = v; o.textContent = t; show.appendChild(o); }
    show.value = ['tag', 'color', 'both', 'none'].includes(cur.show) ? cur.show : '';
    const own = /^#[0-9a-f]{6}$/i.test(cur.color || '');
    const wrap = document.createElement('span'); wrap.className = 'el-colour';
    const tick = document.createElement('input'); tick.type = 'checkbox'; tick.className = 'el-own'; tick.dataset.level = lv; tick.checked = own; tick.title = 'a colour of its own (unticked: the built-in one)';
    const col = document.createElement('input'); col.type = 'color'; col.className = 'el-color'; col.dataset.level = lv; col.value = own ? cur.color.toLowerCase() : EFFORT_LOOK_DEFAULT_COLOUR[lv];
    col.disabled = !own; tick.addEventListener('change', () => { col.disabled = !tick.checked; });
    wrap.append(tick, col);
    const moves = document.createElement('span'); moves.className = 'el-moves';
    if (lv === 'max' || lv === 'ultracode') { const m = document.createElement('input'); m.type = 'checkbox'; m.className = 'el-motion'; m.dataset.level = lv; m.checked = cur.motion !== false; m.title = lv === 'max' ? 'the rainbow drift' : 'the purple pulse'; moves.appendChild(m); }
    box.append(n, show, wrap, moves);
  }
}
function effortLookFromForm() {
  const out = {};
  for (const [lv] of EFFORT_LOOK_ROWS) {
    const q = cls => document.querySelector(`#effort-look-rows .${cls}[data-level="${lv}"]`);
    const show = q('el-show'), tick = q('el-own'), col = q('el-color'), m = q('el-motion');
    if (!show) continue;
    out[lv] = { show: show.value, color: tick && tick.checked && col ? col.value.toLowerCase() : '', motion: m ? m.checked : true };
  }
  return out;
}
function tileButtonsFromForm() {
  const out = {};
  for (const b of TILE_BUTTONS) {
    const on = document.querySelector(`#tb-rows .tb-on[data-tb="${b.id}"]`), own = document.querySelector(`#tb-rows .tb-label[data-tb="${b.id}"]`);
    if (on && own) out[b.id] = { on: on.checked, label: own.value };
  }
  return out;
}

// Where the user's own prompt files go (2026-12-16: "the prompts are read from a file rather than hardcoded"):
// one line, only from a deck that reads them (meta promptsDir, kept by 70-meta.js; lib/prompts.js writes the README
// and the defaults the line names). A deck of an earlier build sends no folder: no line.
function promptsHintText(dir) {
  return dir ? `Your own prompts: each text the deck sends for Pause, Resume, Prepare for compaction and End session can be replaced by a file of yours in ${dir} (on the deck's PC). Copy one from its defaults folder up one level and edit it; delete it to go back. README.txt there lists them.` : '';
}
function paintPromptsHint() {
  const el = $('#prompts-hint'); if (!el) return;
  const text = promptsHintText(state.promptsDir);
  el.textContent = text; el.hidden = !text;
}

async function openSettings() {
  placeSettingsPanel();
  widenForSettings();
  const s = await deck.getSettings();
  const rows = $('#alias-rows'); rows.innerHTML = '';
  acctSent = { codexRows: Array.isArray(s.codexAccounts) && !!s.codexFound, grokRows: Array.isArray(s.grokAccounts) && !!s.grokFound, remote: s.accountRemote && typeof s.accountRemote === 'object' ? s.accountRemote : null };
  rows.style.gridTemplateColumns = `62px minmax(80px, 1.1fr) minmax(110px, 1.5fr) 44px${acctSent.remote ? ' auto' : ''} minmax(60px, auto) auto`;   // (rc: remote control; the last cell holds remove, up, down)
  const provs = Array.isArray(s.providers) ? s.providers.slice() : [];
  provs.agyFound = !!s.agyFound;     // a deck without agy offers no Gemini row
  provs.codexRows = acctSent.codexRows; provs.grokRows = acctSent.grokRows;   // (Codex and Grok rows: only to a deck that keeps them)
  for (const r of accountTableRows(s)) rows.appendChild(acctRow(r, provs));
  $('#acct-add').onclick = () => rows.appendChild(acctRow({ provider: 'claude', id: null, command: '', dir: '', label: '', who: null, fixed: false }, provs));
  paintRules(s);   // what each account sees: the labels, the "why" views, the rules table
  $('#set-font').value = s.fontSize;
  $('#set-zoomfont').value = s.zoomFontSize || 0;
  setupFontControls(s.fontFamily);
  // tiles + graphs
  $('#set-effort').value = s.effortStyle || 'tag';
  paintEffortLook(s.effortLook);   // each level's own look (settings.effortLook)
  paintToolHide(s.toolHideOrder);  // the order the bottom row's icons leave in (81-toolfold.js)
  $('#set-side').value = s.sidebarSide || 'left';
  $('#set-pinside').value = s.pinSide || 'edge';
  $('#set-newpane').value = ['fill', 'none'].includes(s.newSessionPane) ? s.newSessionPane : 'one';   // 25-layout.js placeNew (0.9.18); nothing saved = one
  $('#set-driver').value = driverMode(s.driver);   // 80-sidebar.js: 'desk' from an older main reads as 'office'
  if ($('#set-away')) $('#set-away').value = s.awayMinutes ?? 30;   // lib/presence.js: the state file's 'away'
  $('#set-msg-normal').value = (s.msgLines || {}).normal ?? 3;
  $('#set-msg-wide').value = (s.msgLines || {}).wide ?? 10;
  $('#set-state-line').checked = s.stateLine === true;
  paintTileButtons(s.tileButtons);
  const gr = s.grid || { rows: 2, cols: 2 };
  $('#set-grid-rows').value = gr.rows || 2;
  $('#set-grid-cols').value = gr.cols || 2;
  $('#set-one-window').checked = s.oneWindow !== false;
  // on a remote desk the box is the office deck's setting: it changes nothing here (25-layout.js oneWindow)
  if (typeof IS_REMOTE_DESK !== 'undefined' && IS_REMOTE_DESK) { const f = $('#set-one-window').closest('label'); if (f) f.title = "The office deck's own windows. It changes nothing on this remote desk, which shows any session whatever a window there holds."; }
  $('#set-step-esc').checked = s.stepEscape !== false;
  $('#set-shift-zoom').checked = s.shiftTapZoom === true;
  const ak = s.asks || {};
  $('#set-ask-pages').checked = ak.usePages !== false;
  $('#set-ask-threshold').value = Number.isInteger(ak.deckThreshold) ? ak.deckThreshold : '';
  $('#set-ask-background').checked = ak.background !== false;
  $('#set-ask-picker').value = ak.picker === 'pane' ? 'pane' : 'alongside';
  $('#set-ask-tile').checked = ak.showTile !== false;
  $('#set-ask-marks').checked = ak.showMarks !== false;
  $('#set-ask-close').checked = ak.closeOnDone !== false;
  paintAskDeps();
  const hb = s.hibernate || {};
  $('#set-hib-enabled').checked = hb.enabled !== false;
  $('#set-hib-idle').value = hb.idleMinutes ?? 30;
  $('#set-hib-pinned').checked = hb.keepPinned !== false;
  const nf = s.notify || {};
  $('#set-notify-waiting').checked = nf.waiting !== false;
  $('#set-notify-done').checked = nf.done !== false;
  $('#set-notify-asks').checked = nf.asks !== false;
  $('#set-notify-min').value = nf.minTurnSec ?? 20;
  $('#set-notify-sound').checked = nf.sound !== false;
  $('#set-lbl-mode').value = s.barLabelMode || 'reset';
  $('#set-lbl-time').checked = !(s.barLabels && s.barLabels.time === false);
  $('#set-lbl-day').checked = !(s.barLabels && s.barLabels.day === false);
  const barRows = $('#bar-rows'); barRows.innerHTML = '';
  for (const k of ['session', 'week', 'fable', 'context']) {
    const cfg = { ...DEFAULT_BARS[k], ...((s.bars || {})[k] || {}) };
    const show = document.createElement('input'); show.type = 'checkbox'; show.checked = cfg.show !== false; show.dataset.bar = k; show.className = 'b-show';
    const name = document.createElement('input'); name.type = 'text'; name.value = cfg.name; name.maxLength = 40; name.dataset.bar = k; name.className = 'b-name';
    const from = document.createElement('input'); from.type = 'color'; from.value = cfg.from; from.dataset.bar = k; from.className = 'b-from'; from.title = 'color at 0 %';
    const to = document.createElement('input'); to.type = 'color'; to.value = cfg.to; to.dataset.bar = k; to.className = 'b-to'; to.title = 'color at 100 %';
    barRows.append(show, name, from, to);
  }
  $('#set-cwd').value = s.cwd;
  $('#set-autotrust').checked = s.autoTrust !== false;
  $('#set-resume').value = s.resumeChoice || 'ask';
  $('#set-anim').checked = s.animations !== false;
  $('#set-auditor-autosend').checked = s.auditorAutoSend !== false;
  $('#set-sessions-connect').checked = s.sessionsMayConnect !== false;   // lib/links.js: off = only the deck's Connect with… opens a connection
  $('#set-resume-after-restart').checked = s.resumeAfterRestart !== false;   // lib/pause.js: off = only "Pause until restart" resumes by itself   // auditors (lib/auditors.js): off = Send on the child's tile
  paintAgySettings(s);   // Gemini (agy): its section exists only while agy is installed (main.js agyRecheck)
  paintPromptsHint();
  paintDeckSkills();
  const ph = s.phoneStatus || {};
  $('#set-phone-on').checked = !!ph.enabled;
  $('#set-phone-port').value = ph.port || 8788;
  $('#set-phone-bind').value = ph.bind || 'tailscale';
  $('#set-phone-pages').value = (s.pages || []).map(p => `${p.label} = ${p.file}`).join('\n');
  paintPhone(ph);
  // the last line: the deck's number and build ("Flight Deck 0.9.0, build 20261217-abcdef0"; the repo's VERSION, release 41)
  if ($('#set-about')) $('#set-about').textContent = s.deckVersion ? `${(state.edition && state.edition.name) || 'Flight Deck'} ${s.deckVersion}${s.deckBuild ? `, build ${s.deckBuild}` : ''}` : '';
  $('#settings-status').textContent = '';
  settingsPanel.hidden = false;
  requestAnimationFrame(sizePhoneUrl);   // the link box measures itself only once it is visible
}

// Settings > Providers: what each provider's sessions get (2026-12-07: every provider handled the same way). The
// accounts of every provider are in the Accounts table; here are a provider's own options. Claude: the variables kept
// out of its sessions. Gemini (agy; main.js, lib/agy.js): the same, and whether it is offered, its remote control, its
// session folder - only while the main process found agy, so a deck without agy has no trace of it. Saved as
// settings.claude and settings.agy.
// The new-line keys of one kind of AI (2026-12-17; core/input/newline.hpp; settings.newlineKeys, a missing key = on),
// under its heading: Shift+Enter, and "\ then Enter" where the deck makes it (Codex) or can stop it (Grok); where it can
// do neither (Claude Code, agy), one sentence instead of the box.
const NEWLINE_BS = { codex: 'Codex does not do this itself: the deck takes the \\ away and makes the new line', grok: "Grok's own; off: the deck puts a blank between them, so Enter sends the prompt" };
function newlineRows(kind, name) {
  return `<label class="field check"><span>Shift+Enter makes a new line (off: Shift+Enter sends the prompt, as Enter does)</span><input class="nl-shift" data-kind="${kind}" type="checkbox"></label>`
    + (NEWLINE_BS[kind] ? `<label class="field check"><span>\\ then Enter makes a new line (${NEWLINE_BS[kind]})</span><input class="nl-bs" data-kind="${kind}" type="checkbox"></label>`
      : `<p class="hint">\\ then Enter makes a new line in ${name} itself; the deck cannot turn that off.</p>`);
}
function fillNewlineRows(nk) {
  for (const b of document.querySelectorAll('#provider-settings .nl-shift, #provider-settings .nl-bs')) {
    const e = nk && nk[b.dataset.kind];
    b.checked = !(e && e[b.classList.contains('nl-shift') ? 'shiftEnter' : 'backslashEnter'] === false);
  }
}
// settings.newlineKeys as saved: each kind whose rows are shown, whole (the deck keeps another kind's as it was)
function newlineKeysToSave() {
  const out = {};
  for (const b of document.querySelectorAll('#provider-settings .nl-shift, #provider-settings .nl-bs')) (out[b.dataset.kind] = out[b.dataset.kind] || {})[b.classList.contains('nl-shift') ? 'shiftEnter' : 'backslashEnter'] = b.checked;
  return Object.keys(out).length ? { newlineKeys: out } : {};
}
function paintAgySettings(s) {
  let sec = document.getElementById('provider-settings');
  if (!Array.isArray(s.providers) && !s.agyFound && !s.codexFound && !s.grokFound && !s.programs) { if (sec) sec.remove(); return; }   // a deck of an earlier build without agy: nothing to show
  if (!sec) {
    sec = document.createElement('div'); sec.id = 'provider-settings';
    const at = $('#settings .panel-body');
    at.insertBefore(sec, at.querySelector('h3 ~ h3') || null);   // right under Accounts
  }
  // a deck with the rules table (accountRules): what is kept out of a provider's sessions is rows of that table now
  // (Accounts > What each account sees); the boxes stay for a deck of an earlier build
  const ruled = Array.isArray(s.accountRules);
  const claude = ruled ? `<h4>Claude</h4>
      <p class="hint">What is kept out of Claude sessions is in Accounts, under "What each account sees": a rule "hidden from provider claude". None by default: Claude's own tools often need your variables.</p>`
    : Array.isArray(s.providers) ? `<h4>Claude</h4>
      <label class="field"><span>Kept out of Claude sessions (removed from their environment)</span><input id="set-claude-strip" type="text" spellcheck="false" placeholder="none"></label>
      <p class="hint">Variable names, separated by blanks. The deck starts every Claude session without them. None by default: Claude's own tools often need your variables.</p>` : '';
  const gemini = s.agyFound ? `<div id="agy-settings"><h4>Gemini (agy)</h4>
      <label class="field check"><span>Offer Gemini sessions (their squares beside the accounts, and the palette)</span><input id="set-agy-on" type="checkbox"></label>
      ${newlineRows('agy', 'agy')}
      <label class="field check"><span>Remote control: each Gemini session can also be reached from antigravity.google.com, a backup when the deck cannot be (agy --remote-control; off unless ticked: Google allows about ten such links on an account)</span><input id="set-agy-rc" type="checkbox"></label>
      <label class="field check"><span>Full screen: the entry stays at the bottom of the pane and Gemini scrolls its own conversation, as a Claude pane does (agy's rendering mode, for the deck's tiles only; from the next start or refresh)</span><input id="set-agy-full" type="checkbox"></label>
      <label class="field"><span>Gemini session folder</span><input id="set-agy-cwd" type="text" spellcheck="false" placeholder="blank = ~/gemini if it exists, else your home folder"></label>
      ${ruled ? `<p class="hint">What is kept out of Gemini sessions is in Accounts, under "What each account sees": the rules "hidden from provider gemini". The deck starts agy without those variables, so a Gemini session never sees their values.</p>` : `<label class="field"><span>Kept out of Gemini sessions (removed from their environment)</span><input id="set-agy-strip" type="text" spellcheck="false"></label>
      <p class="hint">Variable names, separated by blanks. The deck starts agy without them, so a Gemini session never sees those values.</p>`}
      <p class="hint">Gemini accounts are rows of the Accounts table, one per Google account's own agy install (its home folder, and its own agy if it has one; both blank = the agy the deck found, in your own home). A Gemini tile shows a move button for each other account; a move copies its conversation to that install and resumes it there. Built, not yet run against a second install.</p>
      <p class="hint">A Gemini tile runs Google's terminal agent, agy, and keeps its conversation from its first prompt on: a refresh or a deck restart resumes it (agy --conversation). It never sleeps and takes no Claude account moves.</p></div>` : '';
  // release 41, "any AI": each of the four programs - where the deck found it, or where it looked - and a path of your
  // own (getSettings `programs`; a deck of an earlier build sends none: no such lines). The words are the native deck's
  // (windows/src/settings.hpp program()).
  const esc = v => String(v == null ? '' : v).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const program = (kind, name) => {
    if (!s.programs || !s.programs[kind]) return '';
    const pr = s.programs[kind];
    const where = (pr.looked || []).filter(l => typeof l === 'string').join('; ');
    return (pr.found ? `<p class="hint">${esc(name)} found: ${esc(pr.path)}</p>` : `<p class="hint dim">${esc(name)} not found on this computer. Looked in: ${esc(where || 'nowhere')}.</p>`)
      + (pr.typedMissing ? '<p class="hint warn">The path below is not a program: the deck looked in its usual places instead.</p>' : '')
      + `<label class="field"><span>Program</span><input id="set-prog-${kind}" type="text" spellcheck="false" placeholder="blank = found by the deck (its install place, then the PATH)"></label>`;
  };
  const claudeBase = s.programs ? (claude || '<h4>Claude</h4>') + program('claude', 'Claude Code') : claude;
  // ...and each kind's new-line keys inside its own block, where its program is found (a deck that says nothing of Claude: found)
  const claudeAll = s.claudeFound === false ? claudeBase : (claudeBase || '<h4>Claude</h4>') + newlineRows('claude', 'Claude Code');
  const geminiAll = s.agyFound ? gemini.replace('<h4>Gemini (agy)</h4>', `<h4>Gemini (agy)</h4>${program('agy', 'Gemini (agy)')}`) : s.programs ? `<h4>Gemini (agy)</h4>${program('agy', 'Gemini (agy)')}` : '';
  // Codex (OpenAI's Codex CLI) and Grok (xAI's Grok Build CLI): only while the deck found them; one install, no accounts table
  const codex = s.codexFound ? `<div id="codex-settings"><h4>Codex</h4>${program('codex', 'Codex')}
      <label class="field check"><span>Offer Codex sessions (its square beside the accounts, and the palette)</span><input id="set-codex-on" type="checkbox"></label>
      ${newlineRows('codex', 'Codex')}
      <label class="field"><span>Codex session folder</span><input id="set-codex-cwd" type="text" spellcheck="false" placeholder="blank = ~/codex if it exists, else your home folder"></label>
      <label class="field"><span>Codex profile</span><input id="set-codex-profile" type="text" spellcheck="false" placeholder="blank = none; a name starts Codex with ~/.codex/<name>.config.toml (codex -p <name>)"></label>
      <label class="field"><span>Kept out of Codex sessions (removed from their environment)</span><input id="set-codex-strip" type="text" spellcheck="false"></label>
      <p class="hint">Variable names, separated by blanks or commas. The deck starts Codex without them, so a Codex session never sees those values.</p>
      <p class="hint dim">Remote control of its own (OpenAI's app or website steering Codex sessions on this computer; the deck does not need it): run codex remote-control start, then codex remote-control pair for the pairing code (marked experimental by Codex). The deck never turns it on.</p>
      <p class="hint">A Codex tile runs OpenAI's Codex CLI in its session folder, with the profile named here: the profile's file says what Codex may write and whether its commands reach the network. The deck keeps its session once Codex has made it: a refresh or a deck restart resumes it (codex resume). It never sleeps. Its bars show Codex's own limits (5 hours and the week), as its session file last said them.</p></div>`
    : s.programs ? `<h4>Codex</h4>${program('codex', 'Codex')}` : '';
  const grok = s.grokFound ? `<div id="grok-settings"><h4>Grok</h4>${program('grok', 'Grok')}
      <label class="field check"><span>Offer Grok sessions (its square beside the accounts, and the palette)</span><input id="set-grok-on" type="checkbox"></label>
      ${newlineRows('grok', 'Grok')}
      <label class="field"><span>Grok session folder</span><input id="set-grok-cwd" type="text" spellcheck="false" placeholder="blank = ~/grok (made when missing); never your home folder"></label>
      <label class="field"><span>Grok model</span><input id="set-grok-model" type="text" spellcheck="false" placeholder="blank = Grok's own; else the name it takes with -m"></label>
      <label class="field"><span>Kept out of Grok sessions (removed from their environment)</span><input id="set-grok-strip" type="text" spellcheck="false"></label>
      <p class="hint">Variable names, separated by blanks or commas. The deck starts Grok without them, so a Grok session never sees those values.</p>
      <p class="hint dim">Remote control of its own (xAI's app or website steering a Grok session on this computer; the deck does not need it): type /remote in a session. The deck never turns it on.</p>
      <p class="hint">A Grok tile runs xAI's Grok Build CLI in its session folder in ask mode (it asks before each command or edit; the deck types nothing while it asks). On Windows Grok's sandbox does nothing: ask mode and the folder are the only fence. While ~/.claude/settings.json exists, the deck starts no Grok tile until ~/.grok/config.toml says imported = true under [claude_compat] (Grok would otherwise apply Claude's permission rules and environment); the deck never writes Grok's configuration.</p></div>`
    : s.programs ? `<h4>Grok</h4>${program('grok', 'Grok')}` : '';
  const html = `<h3>Providers</h3>${claudeAll}${geminiAll}${codex}${grok}`;
  if (sec.dataset.html !== html) { sec.innerHTML = html; sec.dataset.html = html; }
  fillNewlineRows(s.newlineKeys);
  if (s.programs) for (const k of ['claude', 'agy', 'codex', 'grok']) { const el = document.getElementById(`set-prog-${k}`); if (el) el.value = (s.programs[k] && s.programs[k].typed) || ''; }
  if (s.codexFound) { const c = s.codex || {}; $('#set-codex-on').checked = c.enabled !== false; $('#set-codex-cwd').value = c.cwd || ''; $('#set-codex-profile').value = c.profile || ''; $('#set-codex-strip').value = (Array.isArray(c.stripEnv) ? c.stripEnv : []).join(' '); }
  if (s.grokFound) { const g = s.grok || {}; $('#set-grok-on').checked = g.enabled !== false; $('#set-grok-cwd').value = g.cwd || ''; $('#set-grok-model').value = g.model || ''; $('#set-grok-strip').value = (Array.isArray(g.stripEnv) ? g.stripEnv : []).join(' '); }
  if ($('#set-claude-strip')) $('#set-claude-strip').value = ((s.claude && Array.isArray(s.claude.stripEnv)) ? s.claude.stripEnv : []).join(' ');
  if (!s.agyFound) return;
  const a = s.agy || {};
  $('#set-agy-on').checked = a.enabled !== false;
  $('#set-agy-rc').checked = a.remoteControl === true;
  $('#set-agy-full').checked = a.fullScreen !== false;
  $('#set-agy-cwd').value = a.cwd || '';
  if ($('#set-agy-strip')) $('#set-agy-strip').value = (Array.isArray(a.stripEnv) ? a.stripEnv : []).join(' ');
}
// settings.agy as saved: the section's own fields, and from the Accounts table the Gemini accounts, every one a row
// (splitAccountRows; null = the deck has no agy: left as they are)
const agySettingsToSave = gem => document.getElementById('agy-settings')
  ? { agy: { enabled: $('#set-agy-on').checked, remoteControl: $('#set-agy-rc').checked, fullScreen: $('#set-agy-full').checked, cwd: $('#set-agy-cwd').value, ...($('#set-agy-strip') ? { stripEnv: $('#set-agy-strip').value } : {}), ...(gem ? { accounts: gem.accounts, listed: true } : {}) } } : {};
const claudeSettingsToSave = () => $('#set-claude-strip') ? { claude: { stripEnv: $('#set-claude-strip').value } } : {};
// release 41: the program paths typed in Settings > Providers, and Codex's and Grok's own blocks (only what is shown is saved)
const agentSettingsToSave = () => ({
  ...(document.getElementById('set-prog-claude') ? { programs: Object.fromEntries(['claude', 'agy', 'codex', 'grok'].map(k => [k, (document.getElementById(`set-prog-${k}`) || {}).value || ''])) } : {}),
  ...(document.getElementById('codex-settings') ? { codex: { enabled: $('#set-codex-on').checked, cwd: $('#set-codex-cwd').value, profile: $('#set-codex-profile').value, stripEnv: $('#set-codex-strip').value } } : {}),
  ...(document.getElementById('grok-settings') ? { grok: { enabled: $('#set-grok-on').checked, cwd: $('#set-grok-cwd').value, model: $('#set-grok-model').value, stripEnv: $('#set-grok-strip').value } } : {}),
});

// Settings > Providers > "Deck skills" (2026-12-16): the skills the deck's menus and prompts use (prep-compact,
// end-session, ask-page ...), shipped with it for each kind of session; main says how many are installed (lib/skills.js
// view: the words are its own) and the button installs the missing ones. A deck of an earlier build knows no such call,
// and one that ships none says so: then nothing is shown.
async function paintDeckSkills(done) {
  let r = done || null;
  if (!r) { try { r = await deck.deckSkills(); } catch { r = null; } }
  let box = document.getElementById('deck-skills');
  const after = document.getElementById('provider-settings');
  if (!r || !r.available || !after) { if (box) box.remove(); return; }
  if (!box) {
    box = document.createElement('div'); box.id = 'deck-skills';
    box.innerHTML = `<h4>Deck skills</h4><div id="deck-skills-lines"></div>
      <button type="button" id="deck-skills-install" class="small-btn">Install the missing ones</button><p class="hint" id="deck-skills-said" hidden></p>
      <p class="hint">What the deck's menus and prompts ask a session to run, shipped with the deck for each kind of session. A skill of your own, or one you changed, is never touched; nothing is deleted.</p>`;
    box.querySelector('#deck-skills-install').addEventListener('click', installSkillsNow);
  }
  if (after.nextElementSibling !== box) after.after(box);
  const lines = box.querySelector('#deck-skills-lines'); lines.innerHTML = '';
  for (const l of r.lines || []) { const p = document.createElement('p'); p.className = 'hint'; p.textContent = l; lines.appendChild(p); }
  const said = box.querySelector('#deck-skills-said');
  said.textContent = r.said || ''; said.hidden = !r.said;
}
async function installSkillsNow() {
  const btn = document.getElementById('deck-skills-install'), said = document.getElementById('deck-skills-said');
  btn.disabled = true; said.hidden = false; said.textContent = 'Installing\u2026';
  try { await paintDeckSkills(await deck.installDeckSkills()); }
  catch (e) { said.hidden = false; said.textContent = `Not installed: ${e.message || e}`; }
  btn.disabled = false;
}

// "Pages on the phone": one `Label = path` a line (a line with no '=' is a bare path, labelled by its file name)
function pagesFromText(text) {
  return String(text || '').split(/\r?\n/).map(l => l.trim()).filter(Boolean).map(l => {
    const i = l.indexOf('=');
    return i > 0 ? { label: l.slice(0, i).trim(), file: l.slice(i + 1).trim() } : { label: '', file: l };
  });
}

// The phone view's line in Settings: the link to type once on the phone, and what the server is doing.
function paintPhone(ph) {
  const url = ph.url || (ph.address ? `http://${ph.address}:${ph.port}/?t=${ph.token}` : '');
  const ta = $('#set-phone-url');
  ta.value = url; ta.hidden = !url;
  sizePhoneUrl();
  const st = $('#phone-state');
  const n = `${ph.clients} phone${ph.clients === 1 ? '' : 's'} connected`;
  if (ph.error) st.textContent = `Not serving: ${ph.error}`;
  else if (!ph.enabled) st.textContent = ph.tailscale ? `Off. This machine is ${ph.tailscale} on the tailnet.` : 'Off. Tailscale is not running, so there is no tailnet address to serve on.';
  else if (ph.running && ph.bind === 'localhost' && ph.serve) st.textContent = `Behind Tailscale Serve: the link above is the HTTPS front door (${ph.serve}); the server itself listens on ${ph.address}:${ph.port}. ${n}. Open the link on the phone once; after that the app remembers it.`;
  else if (ph.running && ph.bind === 'localhost') st.textContent = `Serving on ${ph.address}:${ph.port} · ${n}. On no network of its own, and Tailscale Serve is not forwarding to this port, so the link above works only on this PC: run \`tailscale serve --bg https / http://localhost:${ph.port}\` once, which gives the page HTTPS and lets Chrome install it as an app.`;
  else if (ph.running) st.textContent = `Serving on ${ph.address}:${ph.port} · ${ph.clients} phone${ph.clients === 1 ? '' : 's'} connected. Open the link on the phone once; after that it is installable from Chrome's menu ("Install app"), which needs HTTPS — see mobile.md.`;
  else st.textContent = 'Starting…';
}
// the whole link, wrapped to fit; the box grows to its text
function sizePhoneUrl() {
  const ta = $('#set-phone-url'); if (!ta || ta.hidden) return;
  ta.rows = 1; ta.style.height = 'auto';
  if (ta.scrollHeight) ta.style.height = ta.scrollHeight + 2 + 'px';
}
function copyPhoneUrl() {
  const ta = $('#set-phone-url'); const v = ta.value;
  if (!v) return;
  deck.writeClipboard(v);
  try { ta.focus(); ta.select(); } catch { /* not focusable right now */ }
  const st = $('#settings-status'); st.textContent = 'Link copied.'; st.title = st.textContent;
}
$('#phone-copy').addEventListener('click', copyPhoneUrl);
$('#set-phone-url').addEventListener('click', copyPhoneUrl);   // clicking the link copies it too (2026-09-09)
// A new token locks out every phone that has the old one — that is the point of it.
$('#phone-newtoken').addEventListener('click', async () => {
  if (!confirm('Issue a new token? Any phone using the old link stops working until it opens the new one.')) return;
  const saved = await deck.saveSettings({ phone: { enabled: $('#set-phone-on').checked, port: $('#set-phone-port').value, bind: $('#set-phone-bind').value, newToken: true } });
  paintPhone(saved.phoneStatus || {});
});
$('#settings-btn').addEventListener('click', () => { if (settingsPanel.hidden) openSettings(); else closeSettings(); });
deck.onSettingsToggle(() => { if (settingsPanel.hidden) openSettings(); else closeSettings(); });   // Cmd+, on a Mac (main process)
// The panel stands above the tool row, so the settings button stays in view and closes it again;
// Esc closes it too, like the menus.
function placeSettingsPanel() {
  const tools = document.getElementById('sb-tools');
  const lift = tools ? tools.offsetHeight + 8 : 0;
  settingsPanel.style.bottom = lift + 'px';   // a breath of sidebar above the buttons, as the tiles have
  // The panel's height cap must be the room ABOVE that lift, not the whole sidebar: capped at 100 % it
  // could stand 34 px taller than the space and push its head — Save and Cancel — off the top of the
  // window once the settings grew past a screen (2026-09-10: "where the fuck is the option to save").
  settingsPanel.style.maxHeight = `calc(100% - ${lift}px)`;
  settingsPanel.style.width = ''; settingsPanel.style.left = ''; settingsPanel.style.right = '';   // within the sidebar
}
placeSettingsPanel();
window.addEventListener('resize', placeSettingsPanel);
document.addEventListener('keydown', ev => {
  if (ev.key !== 'Escape') return;
  if (!settingsPanel.hidden) { ev.preventDefault(); closeSettings(); return; }
  const mv = document.getElementById('moveall-menu');
  if (mv && !mv.hidden) { ev.preventDefault(); mv.hidden = true; }
});
$('#settings-close').addEventListener('click', () => closeSettings());

// ---- save
$('#settings-save').addEventListener('click', async () => {
  const status = $('#settings-status');
  // 1. accounts → alias file (keywords + folders), then re-read what main resolved
  const tableRows = [...document.querySelectorAll('#alias-rows .acct-row')].map(row => ({
    provider: row.dataset.provider || 'claude', id: row.dataset.id || null,
    keywords: row.querySelector('.a-kw').value, dir: row.querySelector('.a-dir').value, label: row.querySelector('.a-label').value,
    key: row.querySelector('.a-label').dataset.key, remote: row.querySelector('.a-rc') ? row.querySelector('.a-rc').value : '',
  }));
  // every provider's rows are in the one table; each goes back where its provider keeps it (splitAccountRows)
  const split = splitAccountRows(tableRows, !!document.getElementById('agy-settings'), acctSent.codexRows, acctSent.grokRows), rowsIn = split.claude;
  // Codex's and Grok's rows, and each saved account's remote control (2026-12-17), to a deck that sent them
  const agentsOut = {};
  if (acctSent.codexRows && split.codex) agentsOut.codexAccounts = split.codex;
  if (acctSent.grokRows && split.grok) agentsOut.grokAccounts = split.grok;
  if (acctSent.remote) { const rc = {}; for (const r of tableRows) if (r.id && (r.remote === 'on' || r.remote === 'off')) rc[`${r.provider}:${r.id}`] = r.remote; agentsOut.accountRemote = rc; }
  let saved;
  try {
    const resolved = await deck.saveAccounts(rowsIn.map(r => ({ keywords: r.keywords, dir: r.dir })));
    // 2. labels: key by email when known, else by the account's keyword
    const aliases = {};
    for (const r of rowsIn) {
      const kws = r.keywords.split(/[\s,]+/).filter(Boolean);
      const match = resolved.find(a => kws.some(k => a.keywords.includes(k)));
      const key = (match && (match.email || match.id)) || r.key || kws[0];
      // the row's own label too ("id:<id>"): two rows can sign in as the same person, and each keeps its own
      if (match && match.id && r.label.trim()) aliases[`id:${match.id}`] = r.label.trim();
      if (key && r.label.trim() && !(key in aliases)) aliases[key] = r.label.trim();   // (the first row of a sign-in names it)
    }
    const bars = {};
    for (const k of ['session', 'week', 'fable', 'context']) {
      const q = cls => document.querySelector(`#bar-rows .${cls}[data-bar="${k}"]`);
      bars[k] = { show: q('b-show').checked, name: q('b-name').value, from: q('b-from').value, to: q('b-to').value };
    }
    saved = await deck.saveSettings({
      ...rulesToSave(), ...agentsOut,
      aliases, aliasesExplicit: true, accountOrder: split.order, fontSize: $('#set-font').value, zoomFontSize: $('#set-zoomfont').value, fontFamily: effectiveFont(), cwd: $('#set-cwd').value, autoTrust: $('#set-autotrust').checked, resumeChoice: $('#set-resume').value, animations: $('#set-anim').checked, stateLine: $('#set-state-line').checked, auditorAutoSend: $('#set-auditor-autosend').checked, resumeAfterRestart: $('#set-resume-after-restart').checked, sessionsMayConnect: $('#set-sessions-connect').checked,
      effortStyle: $('#set-effort').value, ...($('#effort-look-rows') && $('#effort-look-rows').children.length ? { effortLook: effortLookFromForm() } : {}), sidebarSide: $('#set-side').value, pinSide: $('#set-pinside').value, newSessionPane: $('#set-newpane').value, driver: $('#set-driver').value, bars,
      barLabels: { time: $('#set-lbl-time').checked, day: $('#set-lbl-day').checked },
      barLabelMode: $('#set-lbl-mode').value,
      grid: { rows: $('#set-grid-rows').value, cols: $('#set-grid-cols').value },
      oneWindow: $('#set-one-window').checked, stepEscape: $('#set-step-esc').checked, shiftTapZoom: $('#set-shift-zoom').checked,
      ...($('#set-away') ? { awayMinutes: $('#set-away').value } : {}),
      asks: { deckThreshold: $('#set-ask-threshold').value.trim() === '' ? null : $('#set-ask-threshold').value, picker: $('#set-ask-picker').value,
        usePages: $('#set-ask-pages').checked, background: $('#set-ask-background').checked, showTile: $('#set-ask-tile').checked,
        showMarks: $('#set-ask-marks').checked, closeOnDone: $('#set-ask-close').checked },
      hibernate: { enabled: $('#set-hib-enabled').checked, idleMinutes: $('#set-hib-idle').value, keepPinned: $('#set-hib-pinned').checked },
      notify: { waiting: $('#set-notify-waiting').checked, done: $('#set-notify-done').checked, asks: $('#set-notify-asks').checked, minTurnSec: $('#set-notify-min').value, sound: $('#set-notify-sound').checked },
      msgLines: { normal: $('#set-msg-normal').value, wide: $('#set-msg-wide').value },
      ...($('#tb-rows') && $('#tb-rows').children.length ? { tileButtons: tileButtonsFromForm() } : {}),
      ...($('#toolhide-rows') && $('#toolhide-rows').children.length ? { toolHideOrder: toolHideFromForm() } : {}),
      phone: { enabled: $('#set-phone-on').checked, port: $('#set-phone-port').value, bind: $('#set-phone-bind').value },
      pages: pagesFromText($('#set-phone-pages').value),
      ...agySettingsToSave(split.gemini),
      ...claudeSettingsToSave(), ...agentSettingsToSave(),
      ...newlineKeysToSave(),
    });
    applyUiSettings(saved);
    if (saved.phoneStatus) paintPhone(saved.phoneStatus);
  } catch (e) { status.textContent = `Not saved: ${e.message || e}`; return; }
  state.settings.zoomFontSize = saved.zoomFontSize || 0;
  state.settings.fontSize = saved.fontSize; applyFontSize(saved.fontSize);
  state.settings.fontFamily = saved.fontFamily || ''; rememberFont(saved.fontFamily); applyFontFamily(state.settings.fontFamily);
  // 3. say so when the chosen font is not installed (the terminal silently falls back to Cascadia Mono)
  let note = 'Saved';
  const fam = (saved.fontFamily || '').trim();
  if (fam && document.fonts && typeof document.fonts.check === 'function' && !document.fonts.check(`12px "${fam.replace(/"/g, '')}"`)) {
    note = `Saved. "${fam}" is not installed on this machine, so Cascadia Mono is used until it is.`;
  }
  status.textContent = note; status.title = note;
  if (note === 'Saved') setTimeout(closeSettings, 400);
  else openSettings().then(() => { status.textContent = note; });
});
