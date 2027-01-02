'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- tiles
const PIN_SVG = '<svg viewBox="0 0 16 16"><path d="M9.5 1.5 14.5 6.5 12 7l-2.2 2.2.7 4.3L9 15l-3-3-4 4-1-1 4-4-3-3 1.5-1.5 4.3.7L10 5z"/></svg>';
const renameFns = new Map();   // tileId -> opens that tile's rename box (built in ensureTileEl)
function startRename(id) { const f = renameFns.get(id); if (f) f(); }

function ensureTileEl(id) {
  let el = tileEls.get(id);
  if (el) return el;
  el = document.createElement('div');
  el.className = 'tile'; el.dataset.id = id;
  el.innerHTML = `
    <span class="t-pin-zone"></span><span class="t-pin" title="Pin">${PIN_SVG}</span>
    <div class="t-top"><span class="t-abbr" hidden></span><span class="t-cloud" hidden title="cloud session: runs on claude.ai, not on this machine">${CLOUD_SVG}</span><div class="t-title"></div><span class="t-ask" hidden></span><span class="t-link" hidden></span><span class="t-effort" hidden title="effort level of the last answer"></span><span class="t-quad" hidden title="where this session sits in the layout"></span><div class="t-age"></div></div>
    <div class="t-sub" hidden><span class="t-acct-name"></span><span class="t-cloud t-cloud-sub" hidden title="cloud session: runs on claude.ai, not on this machine">${CLOUD_SVG}</span><span class="t-status"></span></div>
    <div class="t-state" hidden></div>
    <div class="t-bars">${BARS_HTML}
    </div>
    <div class="t-msg" hidden></div>
    <div class="t-cxask" hidden></div>
    <div class="t-held" hidden></div>
    <div class="t-diverged" hidden></div>
    <div class="t-actions" hidden></div>`;
  // Click vs double-click (2026-09-10; replaces the tap/hold split of 2026-09-06). A single click
  // SELECTS the tile and never places it — with a layout in force an unplaced tile is selected in the
  // sidebar and no pane changes. A DOUBLE-click places it: it takes the pane (or the empty slot) that was
  // selected before the first click (R12 adoption, 25-layout.js layoutAdopt). Drag, the digit chord and
  // F11/F12 place as before. The first click of a double-click has already made this tile the selection,
  // so the pane to take is remembered from before it.
  let beforeClick = null;
  el.addEventListener('click', ev => {
    if (ev.target.closest('button, .t-pin')) return;
    if (state.active !== id) beforeClick = state.active;
    activate(id, { adopt: false });
  });
  el.addEventListener('dblclick', ev => {
    if (ev.target.closest('button, .t-pin')) return;
    if (isPlaced(id) || !beforeClick || beforeClick === id) return;
    if (state.zoom) {
      // (0.9.19) zoomed, and the tile has no pane in this window: it takes the first free cell under the zoom and the
      // zoom moves to it (activate: the zoom follows a selection that has a pane). No free cell: refused with the
      // note, as before - taking a pane would change the grid unseen.
      const taken = new Set(); for (const set of Object.values(state.layout)) for (const k of set) taken.add(k);
      const cell = Layout.fullSet(GRID()).find(k => !taken.has(k));
      if (!cell) { zoomBlocks(); return; }
      state.layout = Layout.place(state.layout, id, [cell], GRID()).layout;
      activate(id, { adopt: false });
      persistLayout();
      beforeClick = null;
      return;
    }
    state.active = beforeClick;            // activate() adopts against the previous selection
    activate(id);
    beforeClick = null;
  });
  el.querySelector('.t-pin').addEventListener('click', ev => {
    ev.stopPropagation();
    const t = state.tiles.find(x => x.id === id);
    if (t) deck.pin(id, !t.pinned);
  });
  // right click: rename the tile (deck-only title; Enter saves, Esc cancels, empty restores the session's own title)
  el.addEventListener('contextmenu', ev => {
    ev.preventDefault(); ev.stopPropagation();
    if (typeof openTileMenu === 'function') openTileMenu(ev, id); else startRename(id);   // menu in 35-groups.js
  });
  renameFns.set(id, () => {
    const titleEl = el.querySelector('.t-title');
    if (titleEl.querySelector('input')) return;
    const t = state.tiles.find(x => x.id === id);
    const input = document.createElement('input');
    input.className = 'rename'; input.type = 'text'; input.value = (t && t.title) || '';
    input.placeholder = 'tile title';
    titleEl.textContent = ''; titleEl.appendChild(input);
    renaming.add(id); el.classList.add('renaming');
    const finish = (save) => {
      if (!renaming.has(id)) return;
      renaming.delete(id); el.classList.remove('renaming');
      const v = input.value;
      input.remove();
      if (save) deck.renameTile(id, v);
      renderTiles();
    };
    input.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Enter') finish(true); else if (e.key === 'Escape') finish(false); });
    input.addEventListener('blur', () => finish(true));
    input.addEventListener('click', e => e.stopPropagation());
    input.addEventListener('mousedown', e => e.stopPropagation());
    input.focus(); input.select();
  });
  // drag & drop. Every tile can START a drag (F4: any tile can be dropped onto the terminal area,
  // 25-layout.js); what a drop MEANS is decided by where it lands. Dropped on another tile it is the
  // sidebar reorder, which is pinned-tiles-only on both ends — so the sidebar handlers check the source
  // (dragSrcId, since dataTransfer is unreadable during dragover) as well as the target.
  el.addEventListener('dragstart', ev => {
    ev.dataTransfer.setData('text/plain', id); ev.dataTransfer.effectAllowed = 'move';
    dragSrcId = id;
    el.classList.add('dragging');
  });
  el.addEventListener('dragend', ev => {
    el.classList.remove('dragging'); clearDropMarks(); hidePreview();
    const src = dragSrcId; dragSrcId = null;
    // F5: let go outside this window (nothing took the drop, pointer beyond the viewport) -> a new deck
    // window opens there with this tile filling it. Inside the window, a missed drop is just a missed drop.
    const outside = ev.clientX < 0 || ev.clientY < 0 || ev.clientX > window.innerWidth || ev.clientY > window.innerHeight;
    if (dragRescued) { dragRescued = false; return; }   // a cancelled stranded drag ends nowhere (25-layout.js)
    if (src && outside && ev.dataTransfer && ev.dataTransfer.dropEffect === 'none') openInNewWindow(src, ev.screenX, ev.screenY);
  });
  el.addEventListener('dragover', ev => {
    const t = state.tiles.find(x => x.id === id), s = state.tiles.find(x => x.id === dragSrcId);
    if (!t || !t.pinned || !s || !s.pinned) return;
    ev.preventDefault(); ev.dataTransfer.dropEffect = 'move';
    const r = el.getBoundingClientRect(); const before = ev.clientY < r.top + r.height / 2;
    clearDropMarks(); el.classList.add(before ? 'drop-before' : 'drop-after');
  });
  el.addEventListener('dragleave', () => el.classList.remove('drop-before', 'drop-after'));
  el.addEventListener('drop', ev => {
    ev.preventDefault();
    const src = ev.dataTransfer.getData('text/plain');
    const target = state.tiles.find(x => x.id === id), source = state.tiles.find(x => x.id === src);
    if (!src || src === id || !target || !target.pinned || !source || !source.pinned) { clearDropMarks(); return; }
    const before = el.classList.contains('drop-before');
    clearDropMarks();
    const ids = state.tiles.filter(x => x.pinned).map(x => x.id).filter(x => x !== src);
    const at = ids.indexOf(id);
    ids.splice(before ? at : at + 1, 0, src);
    deck.reorder(ids);
  });
  tilesEl.appendChild(el);
  tileEls.set(id, el);
  return el;
}
function clearDropMarks() { for (const el of tileEls.values()) el.classList.remove('drop-before', 'drop-after'); }

function renderTiles() {
  const seen = new Set();
  for (const t of state.tiles) { seen.add(t.id); updateTile(t, ensureTileEl(t.id)); }
  for (const [id, el] of tileEls) if (!seen.has(id)) { el.remove(); tileEls.delete(id); actionSig.delete(id); delete state.confirm[id]; }
  // keep DOM order equal to state order
  let i = 0;
  for (const t of state.tiles) { const el = tileEls.get(t.id); if (tilesEl.children[i] !== el) tilesEl.insertBefore(el, tilesEl.children[i] || null); i++; }
  if (typeof applySearchFilter === 'function') applySearchFilter();   // search pane (46-search.js) hides non-matching tiles
  if (typeof layoutGroups === 'function') layoutGroups();             // grouped view (35-groups.js) adds divider bars
  paintPaneNames();                                                   // every pane wears its tile's name (20-terminals.js)
  if (typeof paintCloudPanes === 'function') paintCloudPanes();      // a cloud tile's pane is its claude.ai page (48-cloud.js)
  paintWindowTitle();                                                 // one session filling the window names it (25-layout.js)
  if (typeof paintAsks === 'function') paintAsks();                  // the asks tile and the ask pane (49-asks.js)
}

function setText(el, text) { if (el.textContent !== text) el.textContent = text; }
// The name a tile goes by everywhere it is written: the sidebar line, the pane label (20-terminals.js).
function tileTitle(t) { return t.title || (t.kind === 'shell' ? shellName() : t.kind === 'cloud' ? 'New cloud session' : t.kind === 'agy' ? 'Gemini' : t.kind === 'codex' ? 'Codex' : t.kind === 'grok' ? 'Grok' : 'New session'); }
// A Codex or a Grok tile's label: its square's words (meta codexLabel, grokLabel; "cx" / "gk" when the deck sends none,
// as windows/src/sidebar.cpp codexLabel / grokLabel). One sign-in each, so one label for every tile of the kind.
const agentLabel = kind => (kind === 'codex' ? state.codexLabel || 'cx' : kind === 'grok' ? state.grokLabel || 'gk' : '');
// a Codex or Grok tile's label: its account's (meta codexAccounts / grokAccounts, 2026-12-17); a deck of an earlier build
// has one account and lists none: the square's. An account that is not in Settings: the id the tile carries.
function agentAccountLabel(t) {
  const list = t.kind === 'codex' ? state.codexAccounts : t.kind === 'grok' ? state.grokAccounts : null, id = t.kind === 'codex' ? t.codexAccount : t.grokAccount;
  if (!Array.isArray(list)) return agentLabel(t.kind);
  const a = list.find(x => x.id === id);
  return (a && a.label) || id || agentLabel(t.kind);
}
// REMOTE CONTROL, as "with the browser" (2026-12-17): the choices that differ from what an account's new session gets, or
// from what a tile's next start uses (its meta `remote`: { can, own, account, next }). Grok: "without" only; Codex none.
function remoteNewChoices(provider, id) {
  if (!state.accountRemote || provider === 'codex') return [];
  const v = state.accountRemote[`${provider}:${id}`] || '', out = [];
  if (provider !== 'grok' && v !== 'on') out.push(true);
  if (v !== 'off') out.push(false);
  return out;
}
function remoteRefreshChoices(t) {
  const r = t.remote; if (!r || !Array.isArray(r.can)) return [];
  const out = [];
  if (r.can.includes('on') && r.next !== true) out.push(true);
  if (r.can.includes('off') && r.next !== false) out.push(false);
  return out;
}
const remoteWords = on => on ? 'with remote control' : 'without remote control';
// A Codex tile's effort: its meta `effort` when the deck sends one, else the last word of codexModel ("gpt-6.3-astra low");
// a Grok tile's: the meta's alone (windows/src/sidebar.cpp). Every other kind: its meta `effort`.
function effortOf(t) {
  if (t.effort) return t.effort;
  if (t.kind !== 'codex') return '';
  const m = String(t.codexModel || ''), sp = m.lastIndexOf(' ');
  return sp >= 0 && sp + 1 < m.length ? m.slice(sp + 1) : '';
}
// the tile kinds that wear an effort, a last answer and their provider's colours (2026-12-17: Codex and Grok too)
const agentTile = t => !!t && (t.kind === 'claude' || t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok');
// "its turn is busy" for what a refresh would lose (windows/src/sidebar.cpp: a Codex tile's turn is codexState, a Grok
// tile's grokState; their status is "shell" while they run)
const turnBusy = t => !!t && (t.status === 'busy' || (t.kind === 'codex' && t.codexState === 'busy') || (t.kind === 'grok' && t.grokState === 'busy'));
// THE LOOK OF EACH EFFORT LEVEL (2026-12-17: "can we move more granular display of effort levels to user
// settings?"): settings.effortLook, an entry per level - low, medium, high, xhigh, max, ultracode; any other word a program
// reports takes high's - each { show: '' | 'tag' | 'color' | 'both' | 'none', color: '' | '#rrggbb', motion: true | false }.
// '' = as effortStyle (the one setting, still every level's default) / the built-in colour; motion (max's drift,
// ultracode's pulse) is on unless false. No object, no entry, or a word or colour this does not know = the look before.
// An ultracode tile takes ultracode's entry. A tile with no level: effortStyle alone, no colour of its own.
// A colour of one's own replaces the tag's text colour (its border a darker mix of it) and the edge's colour, the max
// rainbow and the ultracode purple included (style.css: --e-own, --e-own-dark over the built-in values).
const EFFORT_LOOK_LEVELS = ['low', 'medium', 'high', 'xhigh', 'max', 'ultracode'];
const EFFORT_LOOK_SHOWS = ['tag', 'color', 'both', 'none'];
const effortDark = hex => '#' + [1, 3, 5].map(i => Math.round(parseInt(hex.slice(i, i + 2), 16) * 0.5).toString(16).padStart(2, '0')).join('');
function effortLookOf(level, ultra, settings) {
  const s = settings || {};
  const style = s.effortStyle === 'color' || s.effortStyle === 'none' ? s.effortStyle : 'tag';
  const key = ultra ? 'ultracode' : !level ? '' : EFFORT_LOOK_LEVELS.includes(level) ? level : 'high';
  const all = s.effortLook && typeof s.effortLook === 'object' ? s.effortLook : {};
  const look = key && Object.prototype.hasOwnProperty.call(all, key) && all[key] && typeof all[key] === 'object' ? all[key] : {};
  const how = EFFORT_LOOK_SHOWS.includes(look.show) ? look.show : style;
  const own = typeof look.color === 'string' && /^#[0-9a-f]{6}$/i.test(look.color) ? look.color.toLowerCase() : '';
  return { tag: how === 'tag' || how === 'both', color: how === 'color' || how === 'both', own, ownDark: own ? effortDark(own) : '', still: look.motion === false };
}
// a tile's look on its element: the classes e-tag (its tag shows), e-color (its edge), e-own (a colour of its own, in
// --e-own / --e-own-dark), e-still (no drift, no pulse)
function applyEffortLook(el, t) {
  const ultra = !!t.ultracode, look = effortLookOf(agentTile(t) || ultra ? String(effortOf(t) || '').toLowerCase() : '', ultra, state.settings);
  el.classList.toggle('e-tag', look.tag); el.classList.toggle('e-color', look.color);
  el.classList.toggle('e-own', !!look.own); el.classList.toggle('e-still', look.still);
  if (look.own) { el.style.setProperty('--e-own', look.own); el.style.setProperty('--e-own-dark', look.ownDark); }
  else if (el.style.getPropertyValue('--e-own')) { el.style.removeProperty('--e-own'); el.style.removeProperty('--e-own-dark'); }
}
// Tiles that belong to an account: a Claude session on this machine, or one in the cloud (48-cloud.js).
const hasAcct = t => !!t && (t.kind === 'claude' || t.kind === 'cloud');

// Fill a bar block (.t-bars with .s-*, .w-*, .f-* rows) for an account. showFable: also the
// Fable-scoped weekly window when the account reports one.
// ---- colour ramps from Settings: hex → hex along the shorter hue arc, by usage percent
function hexToHsl(hex) {
  const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex || '');
  if (!m) return [0, 0, 50];
  const r = parseInt(m[1], 16) / 255, g = parseInt(m[2], 16) / 255, b = parseInt(m[3], 16) / 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b), l = (max + min) / 2;
  if (max === min) return [0, 0, l * 100];
  const d = max - min, s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  let h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [h * 60, s * 100, l * 100];
}
function rampAt(from, to, t) {
  const a = hexToHsl(from), b = hexToHsl(to);
  let dh = b[0] - a[0]; if (dh > 180) dh -= 360; if (dh < -180) dh += 360;
  const h = (a[0] + dh * t + 360) % 360, s = a[1] + (b[1] - a[1]) * t, l = a[2] + (b[2] - a[2]) * t;
  return `hsl(${h.toFixed(0)} ${s.toFixed(0)}% ${l.toFixed(0)}%)`;
}
function rampColor(bar, used) {
  const t = Math.max(0, Math.min(100, used)) / 100;
  return `linear-gradient(90deg, ${rampAt(bar.from, bar.to, Math.max(0, t - 0.12))}, ${rampAt(bar.from, bar.to, t)})`;
}
const DEFAULT_BARS = {
  session: { show: true, name: 'Session (5 h)', from: '#22c55e', to: '#ef4444' },
  week:    { show: true, name: 'Week', from: '#22c55e', to: '#ef4444' },
  fable:   { show: true, name: 'Fable (if applicable)', from: '#22d3ee', to: '#d946ef' },
  context: { show: true, name: 'Context', from: '#fbbf24', to: '#f97316' },
};
const barCfg = k => (state.settings.bars && state.settings.bars[k]) || DEFAULT_BARS[k];

// Fill a bar block for an account. opts: { fable: show the Fable-scoped window, context: percent for the context bar }
function applyBars(bars, accountId, opts = {}) {
  const u = opts.usage !== undefined ? opts.usage : state.usage[accountId];   // opts.usage: a Gemini tile's quota (state.agyUsage)
  // seen: a week read off the program's own screen (a Grok tile's footer, "Weekly limit left: 5%"; 2026-12-17): the week
  // bar alone, its label the time it was seen (no reset time is said there)
  const seen = !!(u && u.seen && u.week);
  const ok = !!(u && u.session && u.week) || seen;
  bars.classList.toggle('unavailable', !ok);
  const labels = state.settings.barLabels || { time: true, day: true };
  const countdown = state.settings.barLabelMode === 'countdown';
  // countdown mode: hours until the session reset; days until the week reset, hours under 24 h; one line
  // when both windows reset at the same moment (everything resets together)
  const sameReset = countdown && u && u.session && u.week && u.session.resetsAt && u.week.resetsAt
    && Math.abs(new Date(u.session.resetsAt) - new Date(u.week.resetsAt)) < 60_000;
  bars.querySelector('.s-lbl').hidden = !labels.time;
  bars.querySelector('.w-lbl').hidden = !labels.day || sameReset;
  bars.querySelector('.bars-lbls').hidden = !labels.time && !labels.day;
  const fmtSession = countdown ? fmtUntilHours : fmtResetTime;
  const fmtWeek = countdown ? fmtUntilDays : fmtResetDay;
  const setBar = (key, lbl, fill, seg, fmt, avail = ok) => {
    const cfg = barCfg(key), row = bars.querySelector(fill).parentElement, l = lbl ? bars.querySelector(lbl) : null;
    row.hidden = !cfg.show || (key === 'fable' && !seg) || (key === 'context' && seg == null);
    const f = bars.querySelector(fill);
    if (avail && seg && seg.used != null) {
      const used = Math.max(0, Math.min(100, seg.used));
      if (l) setText(l, fmt(seg.resetsAt));
      f.style.width = `${used}%`;
      // a Codex tile's context has three levels of its own (core/deck/codex.hpp contextOf); a Grok tile's the same
      const cx = key === 'context' && (opts.codexContext || opts.grokContext);
      f.style.background = cx ? ({ red: '#ef4444', yellow: '#fbbf24' }[cx.level] || '#22c55e') : rampColor(cfg, used);
      row.title = `${cfg.name}: ${Math.round(used)}%` + (cx ? ` used (${Math.round(cx.tokens / 1000)}k of ${Math.round(cx.window / 1000)}k tokens)${cx.level === 'red' ? ': compact at the next safe moment' : cx.level === 'yellow' ? ': prepare for compaction' : ''}` : '');
    } else { if (l) setText(l, '—'); f.style.width = '0%'; row.title = cfg.name; }
  };
  setBar('session', '.s-lbl', '.s-fill', u && u.session, fmtSession);
  setBar('week', '.w-lbl', '.w-fill', u && u.week, seen ? (() => new Date(u.at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })) : fmtWeek);
  if (seen) { bars.querySelector('.s-fill').parentElement.hidden = true; bars.querySelector('.s-lbl').hidden = true;
    bars.querySelector('.w-fill').parentElement.title = `week: ${Math.round(u.week.used)}% (its screen said: Weekly limit left: ${Math.round(u.week.left)}%, at the time on the left)`; }
  const fable = opts.fable && u && Array.isArray(u.scoped) ? u.scoped.find(x => /fable/i.test(x.model)) : null;
  setBar('fable', null, '.f-fill', fable, null);
  setBar('context', null, '.c-fill', opts.context == null ? null : { used: opts.context }, null, true);
  const note = bars.querySelector('.t-bars-note');
  if (note) {
    let noteText = '';
    if (u && u.state === 'expired') noteText = 'usage unavailable: login expired, a running session in this account refreshes it';
    else if (u && u.state === 'no-credentials') noteText = 'usage unavailable: not logged in';
    else if (u && u.state === 'error' && !ok) noteText = `usage unavailable: ${u.error || 'error'}`;
    else if (u && u.state === 'rate-limited' && !ok) noteText = 'usage: rate limited, retrying later';
    note.hidden = !noteText; setText(note, noteText);
  }
}
const BARS_HTML = `
      <div class="bars-lbls"><span class="bar-lbl s-lbl">—</span><span class="bar-lbl w-lbl">—</span></div>
      <div class="bars-rows">
        <div class="bar s-bar" title=""><div class="fill s-fill"></div></div>
        <div class="bar w-bar" title=""><div class="fill w-fill"></div></div>
        <div class="bar f-bar f-row" hidden title="Fable weekly usage"><div class="fill f-fill"></div></div>
        <div class="bar c-bar" hidden title="Context"><div class="fill c-fill"></div></div>
      </div>
      <div class="t-bars-note" hidden></div>`;

function updateTile(t, el) {
  const isActive = t.id === state.active;
  const a = hasAcct(t) ? acct(t.account) : null;
  const busy = t.status === 'busy' || t.agyState === 'busy' || t.codexState === 'busy' || t.grokState === 'busy';   // a Gemini tile: agy's statusLine (main.js agyLive); a native deck's Codex or Grok tile: its session files
  const isCloud = t.kind === 'cloud';
  el.classList.toggle('active', isActive);
  el.classList.toggle('cloud', isCloud);
  el.classList.toggle('agy', t.kind === 'agy');
  el.classList.toggle('claude', t.kind === 'claude' || isCloud);   // the provider's tint (style.css .tile.claude / .tile.agy)
  el.classList.toggle('codex', t.kind === 'codex');                // ...and a Codex or Grok tile's (style.css: the one table)
  el.classList.toggle('grok', t.kind === 'grok');
  el.classList.toggle('pinned', !!t.pinned);
  el.classList.toggle('desk-attn', !!t.attention);   // a desk the Claude on-call just opened here (main.js openDeskRequest): pulses until typed into
  el.draggable = true;
  // the little 2×2 beside the age says where a placed session sits; hidden when it is not in a layout.
  // R5: every window lists every session, so a tile placed in ANOTHER window shows the glyph dimmed with
  // that window's number — selecting it here brings it into this window (main evicts it from the other).
  const quad = el.querySelector('.t-quad'), g = GRID(), N = g.rows * g.cols;
  const occ = Layout.occupancy(state.layout, t.id, g);
  const elsewhere = !occ && t.inWindow != null && t.inWindow !== state.windowIndex;
  quad.hidden = !occ && !elsewhere;
  quad.classList.toggle('elsewhere', elsewhere);
  quad.title = elsewhere ? `in deck window ${t.inWindow + 1} — select to bring it here` : 'where this session sits in the layout';
  if (!quad.hidden) {
    // the glyph mirrors the grid shape (R×C cells) with the occupied ones lit; rebuild the cells only when
    // the count changes, but keep the column count in sync every time (a stale one survives a rebuild guard)
    if (quad.children.length !== N) quad.innerHTML = '<i></i>'.repeat(N);
    quad.style.gridTemplateColumns = `repeat(${g.cols}, 1fr)`;
    quad.classList.toggle('g4', g.rows > 3 || g.cols > 3);   // a fourth row or column: a bigger glyph (style.css)
    const cells = quad.children;
    for (let k = 1; k <= N; k++) cells[k - 1].classList.toggle('on', !!(occ && occ.includes(k)));
  }
  el.classList.toggle('placed', !!occ);
  el.classList.toggle('elsewhere', elsewhere);
  el.querySelector('.t-pin').classList.toggle('on', !!t.pinned);

  // line 1: [abbr] title age — the abbreviation only when the account has one
  const abbrEl = el.querySelector('.t-abbr');
  const abbr = t.kind === 'agy' ? agyAccountLabel(t) : t.kind === 'codex' || t.kind === 'grok' ? agentAccountLabel(t) : (a && a.abbr);   // a Gemini tile wears its button's label (another Gemini account's: that account's); a Codex or Grok tile its square's
  abbrEl.hidden = !abbr;
  if (abbr) { setText(abbrEl, abbr); abbrEl.classList.toggle('busy', busy); }
  // the cloud mark sits right after the account's name: the abbreviation on line 1, or the name on line 2
  const cloudTop = el.querySelector('.t-top .t-cloud'), cloudSub = el.querySelector('.t-cloud-sub');
  cloudTop.hidden = !(isCloud && a && a.abbr);
  cloudSub.hidden = !(isCloud && !(a && a.abbr));
  cloudTop.classList.toggle('busy', busy); cloudSub.classList.toggle('busy', busy);
  const titleEl = el.querySelector('.t-title');
  const title = tileTitle(t);
  if (!renaming.has(t.id) && titleEl.textContent !== title) titleEl.textContent = title;
  titleEl.classList.toggle('untitled', !t.title && t.kind !== 'shell');
  const ageEl = el.querySelector('.t-age');
  setText(ageEl, fmtAge(state.now - (t.lastAt || state.now)));
  // The age's tooltip tells the sleep story: why an idle-looking tile is still running, or since when it
  // has been asleep. Hibernation is invisible when it works, and "why is this one still up?" is the
  // question that gets asked. Claude tiles only; a shell never sleeps and says so.
  if (t.kind === 'claude') {
    const tip = t.status === 'asleep' ? `asleep since ${t.sleptAt ? new Date(t.sleptAt).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : '?'}`
      : t.sleepBlocker ? `awake: ${t.sleepBlocker}` : 'awake: may sleep at the next check';
    if (ageEl.title !== tip) ageEl.title = tip;
  } else if (t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok') {   // (windows/src/sidebar.cpp, word for word: they sleep too since release 41)
    const sid = t.kind === 'agy' ? t.conversationId : t.kind === 'codex' ? t.codexSession : t.grokSession;
    let tip = t.kind === 'agy' ? (sid ? `Gemini (agy), conversation ${sid}: a refresh, a restart or its wake resumes it` : 'Gemini (agy): its conversation is kept from its first prompt on')
      : sid ? `${t.kind === 'codex' ? 'Codex' : 'Grok'}, session ${sid}: a refresh, a restart or its wake resumes it` : t.kind === 'codex' ? 'Codex: its session is kept once Codex has made it' : 'Grok: its session is kept from its start';
    tip = t.status === 'asleep' ? `asleep since ${t.sleptAt ? new Date(t.sleptAt).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : '?'}: ${tip}`
      : `${tip}\nawake: ${t.sleepBlocker || 'may sleep at the next check'}`;
    if (ageEl.title !== tip) ageEl.title = tip;
  } else if (isCloud) {
    const tip = t.cloudError ? `cloud session; its status could not be read: ${t.cloudError}` : 'cloud session: runs on claude.ai, never sleeps';
    if (ageEl.title !== tip) ageEl.title = tip;
  } else if (ageEl.title) ageEl.title = '';
  // questions on an ask page: waiting (hollow) or answers in progress (filled) — 49-asks.js
  const askSig = typeof paintAskMark === 'function' ? paintAskMark(el.querySelector('.t-ask'), (typeof askIdOf === 'function' && (askSession(askIdOf(t)) || {}).sessionId) || (t.kind === 'claude' ? t.sessionId : null)) : '';
  // its connections to other sessions (lib/links.js): ⇄ and how many; the tooltip names them
  const linkSig = paintLinkMark(el.querySelector('.t-link'), t);
  const effortEl = el.querySelector('.t-effort');
  // Ultracode is a mode on top of an effort level (xhigh by default, max when switched on at max), so while it
  // is on the tag names the mode and the tooltip the level. Claude Code itself calls xhigh + workflows "ultracode".
  const ultra = t.kind === 'claude' && !!t.ultracode;
  const effortText = t.modelPending ? 'restart pending' : (ultra ? 'ultracode' : effortOf(t));   // a model / effort change waits for the next idle (lib/tilemodel.js)
  effortEl.hidden = !(agentTile(t) && effortText);
  if (effortText) setText(effortEl, effortText);
  const effortTip = t.modelPending ? 'a model / effort change takes effect when this tile next goes idle; the first answer after it re-reads its context' : ultra ? `ultracode on · effort ${t.effort || '?'}` : 'effort level of the last answer';
  if (t.kind === 'agy' && effortEl.title !== (t.agyModel || 'effort')) effortEl.title = t.agyModel || 'effort';
  else if ((t.kind === 'codex' || t.kind === 'grok') && effortEl.title !== ((t.kind === 'codex' ? t.codexModel : t.grokModel) || 'effort')) effortEl.title = (t.kind === 'codex' ? t.codexModel : t.grokModel) || 'effort';   // its model, as the shell's tooltip
  else if (t.kind !== 'agy' && t.kind !== 'codex' && t.kind !== 'grok' && effortEl.title !== effortTip) effortEl.title = effortTip;
  // refit whenever anything sharing the line changed: sidebar width, abbreviation, effort, age text, title text
  const fitKey = `${sidebar.clientWidth}|${abbrEl.hidden ? '' : abbrEl.textContent}|${cloudTop.hidden ? '' : 'c'}|${effortEl.hidden ? '' : effortText}|${el.querySelector('.t-age').textContent}|${title}|${askSig}|${linkSig}`;
  if (!renaming.has(t.id) && titleEl.dataset.fitted !== fitKey) fitTitle(titleEl, fitKey);

  // line 2: account label when there is no abbreviation, plus status words
  let statusText = '';
  if (t.exited && t.elsewhere) statusText = t.elsewhere === 'deck' ? 'open in the other deck' : 'open elsewhere';   // the same-session guard
  // its account is not in Settings (meta accountGone, 2026-12-08): it stays here, not started; the move buttons take it to one that is
  else if (t.exited && t.accountGone) statusText = `account ${t.accountGone.id} is not in Settings`;
  // a move to another account is out (meta moving: its label; 2026-12-17): its files are being compared and copied
  else if (t.moving) statusText = `moving to ${t.moving}…`;
  else if (t.exited) statusText = isCloud && !t.cloudId ? 'no cloud session made' : t.exitCode === 0 || t.exitCode == null ? 'exited' : `exited (${t.exitCode})`;
  else if (t.status === 'asleep') statusText = 'asleep';
  // a Grok tile (native deck): what it waits for (meta grokWaitingFor); the order is windows/src/sidebar.cpp's
  else if (t.kind === 'grok' && t.grokState === 'waiting' && t.grokWaitingFor) statusText = ({ permission: 'waits for a yes or no', question: 'asked you something', plan: 'a plan to review', limit: 'usage limit reached' })[t.grokWaitingFor] || 'waiting for you';
  else if (t.status === 'waiting' || t.agyState === 'waiting' || t.codexState === 'waiting' || t.grokState === 'waiting') statusText = 'waiting for you';   // a Gemini tile: agy's statusLine bridge
  else if (t.status === 'starting') statusText = isCloud ? 'making the cloud session' : 'starting';
  else if (t.status === 'archived') statusText = 'archived';
  // a Codex tile on Codex's own sandbox setup screen: nothing typed reaches it yet; a Grok tile on one of Grok's first-run screens
  else if (t.kind === 'codex' && t.codexState === 'setup') statusText = 'Codex is setting up its sandbox';
  else if (t.kind === 'grok' && t.grokState === 'setup') statusText = "Grok's first-run screen is up (sign-in, folder trust or a notice): nothing is typed into it";
  // a Gemini tile at its prompt with a background task it started still open (meta agyTasks, 2026-12-08): a restart would end it
  else if (t.kind === 'agy' && t.agyState !== 'busy' && Array.isArray(t.agyTasks) && t.agyTasks.length) statusText = t.agyTasks.length === 1 ? '1 background task' : `${t.agyTasks.length} background tasks`;
  // a Codex tile (native deck, 2026-12-16): it asked its person something and works on; or its turn is over and a command of its still runs
  else if (t.kind === 'codex' && busy && typeof t.codexQuestion === 'string') statusText = 'asked you something';
  else if (t.kind === 'codex' && !busy && Array.isArray(t.codexTasks) && t.codexTasks.length) statusText = t.codexTasks.length === 1 ? '1 job still running' : `${t.codexTasks.length} jobs still running`;
  // ...and a Grok tile whose turn is over with a background command of its still running
  else if (t.kind === 'grok' && !busy && Array.isArray(t.grokTasks) && t.grokTasks.length) statusText = t.grokTasks.length === 1 ? '1 job still running' : `${t.grokTasks.length} jobs still running`;
  // Pause / Resume (main.js, lib/pause.js): the deck's word goes first
  const pw = pauseWords(t);
  if (pw) statusText = statusText ? `${pw} · ${statusText}` : pw;
  const showName = hasAcct(t) && !(a && a.abbr);
  const sub = el.querySelector('.t-sub');
  sub.hidden = !(showName || statusText);          // the line only exists when it has something to say
  const nameEl = el.querySelector('.t-acct-name');
  nameEl.hidden = !showName;
  if (showName) { setText(nameEl, acctLabel(t.account)); nameEl.classList.toggle('busy', busy); }
  const st = el.querySelector('.t-status');
  // under auto, WHICH screen is sizing this session is per-session news: say it on the tile. Under a claim
  // (office / phone / remote) every session follows the same screen and the driver button says so.
  if (t.mirror && (state.settings.driver || 'auto') === 'auto') {
    const by = t.sizeBy === 'remote' ? 'on the remote desk' : t.sizeBy === 'office' ? 'sized by the office deck' : 'on your phone';
    statusText = statusText ? `${statusText} · ${by}` : by;
  }
  setText(st, statusText && showName ? `· ${statusText}` : statusText);
  st.classList.toggle('exited', !!t.exited);
  st.classList.toggle('asleep', t.status === 'asleep');
  st.classList.toggle('waiting', !t.exited && (t.status === 'waiting' || t.agyState === 'waiting' || t.codexState === 'waiting' || t.grokState === 'waiting'));
  st.classList.toggle('paused', !!pw);
  const pauseTip = pw ? pauseTipOf(t) : '';
  if (st.title !== pauseTip) st.title = pauseTip;
  // The tile itself dims while the session is not running: the sidebar is read at a glance, and 'asleep'
  // as a word on one line is not enough to tell twenty-four tiles apart.
  el.classList.toggle('asleep', t.status === 'asleep');

  // line 3: where the conversation stands — the DECIDE the session asks you, else what it waits on, else
  // Claude Code's recap, else the last message (lib/stateline.js). The name is written from the first message
  // and goes stale; this line follows the conversation. While a turn runs it shows what the session says it is
  // doing, or the last turn's line dimmed until it says something.
  const stEl = el.querySelector('.t-state');
  const sl = hasAcct(t) && t.state && t.state.text ? t.state : null;
  stEl.hidden = !sl;
  const needsYou = !!(sl && sl.needsYou && !busy && !t.exited);
  el.classList.toggle('needs-you', needsYou);
  if (sl) {
    const working = busy && sl.from === 'latest';   // mid-turn narration: current, not stale
    setText(stEl, `${sl.needsYou ? '👉' : sl.from === 'waiting' ? '⏸' : working ? '⋯' : '·'} ${sl.text}`);
    stEl.classList.toggle('decide', needsYou);
    stEl.classList.toggle('stale', busy && !working);
    const tip = `${sl.needsYou ? 'Needs you' : sl.from === 'waiting' ? 'Waiting on' : sl.from === 'recap' ? 'Recap' : working ? 'Working on' : 'Last message'}: ${sl.text}`;
    if (stEl.title !== tip) stEl.title = tip;
  }

  // usage bars (Claude tiles, here or in the cloud: the account's usage, and the session's context)
  const bars = el.querySelector('.t-bars');
  // a Gemini tile: agy's quota, its Gemini models' 5 h and week: from its own statusLine when the bridge runs (t.agyUsage),
  // else from the deck's `agy usage --json` poll (main.js syncAgyUsage); its context from the statusLine
  const agyU = t.kind === 'agy' ? (t.agyUsage || state.agyUsage) : null;
  const cxU = t.kind === 'codex' && (t.codexUsage || t.context != null);   // a native deck's Codex tile: its own limits and context
  const gkU = t.kind === 'grok' && (t.grokUsage || t.context != null);     // a native deck's Grok tile: the week its footer said (grokUsage, 2026-12-17) and its context
  bars.hidden = !hasAcct(t) && !agyU && !cxU && !gkU;
  if (hasAcct(t)) applyBars(bars, t.account, { fable: /fable/i.test(t.model || ''), context: t.context });
  else if (agyU) applyBars(bars, null, { usage: agyU.error ? { state: 'error', error: agyU.error } : agyU, context: t.context });
  else if (cxU) applyBars(bars, null, { usage: t.codexUsage || null, context: t.context, codexContext: t.codexContext });
  else if (gkU) applyBars(bars, null, { usage: t.grokUsage || null, context: t.context, grokContext: t.grokContext });
  // effort as colour: a class per level (styled only when body.effort-color is set)
  for (const c of [...el.classList]) if (c.startsWith('effort-')) el.classList.remove(c);
  if (agentTile(t) && effortOf(t)) el.classList.add(`effort-${String(effortOf(t)).toLowerCase()}`);   // a Codex or Grok tile too (2026-12-17)
  el.classList.toggle('ultracode', !!t.ultracode);   // ultracode is on (at any effort): purple pulse
  applyEffortLook(el, t);                            // and how its level is shown: settings.effortLook over effortStyle

  // last message box
  const msg = el.querySelector('.t-msg');
  const showMsg = (hasAcct(t) || t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok') && !!t.lastText && !busy;   // a Codex or Grok tile's last answer too (its session files: 2026-12-17)
  msg.hidden = !showMsg;
  if (showMsg) setText(msg, t.lastText.replace(/\r/g, '').split('\n').map(l => l.trimEnd()).filter(l => l.trim()).join('\n'));

  // a question Codex asked while it works on, with its options as buttons (meta codexQuestion / codexOptions / codexAnswer)
  renderCodexAsk(t, el.querySelector('.t-cxask'));
  // prompts the deck is holding for this session (every tile, so a glance shows what is scheduled)
  renderHeld(t, el.querySelector('.t-held'));
  renderDiverged(t, el.querySelector('.t-diverged'));

  // actions (selected tile only)
  const actions = el.querySelector('.t-actions');
  actions.hidden = !isActive;
  if (isActive) renderActions(t, actions);
}

// The held-prompt rows: time, the first line of the text, its state, and a remove cross. A row whose
// time has passed but is still waiting says why (busy, waiting for you, no prompt yet).
const heldSig = new Map();
const HHMM = m => `${String(Math.floor(((m % 1440) + 1440) % 1440 / 60)).padStart(2, '0')}:${String(((m % 60) + 60) % 60).padStart(2, '0')}`;
// how a special prompt's timing reads in the list, per kind
function heldWhen(i) {
  if (i.src === 'board') return 'brd';   // a line of the deck's board
  if (i.src === 'link') return 'lnk';    // a connected session's message
  if (i.kind === 'next') return 'next turn';
  if (i.kind === 'typed') return 'as if typed';
  if (i.kind === 'recurring') return `every ${i.everyMin}m` + ((i.startMin !== i.endMin) ? ` ${HHMM(i.startMin)}–${HHMM(i.endMin)}` : '');
  if (i.kind === 'triggered') return `⚑ ${i.trigger}`;
  return fmtHeldTime(i.at);   // timed
}
// A move userswitch refused as DIVERGED (2026-11-27): the tile runs on the source again; this strip says what each copy
// holds and offers the three ways on. Words and numbers come from main (lib/diverge.js stripView).
const divSig = new Map();
// A question Codex asked while it works on (request_user_input_async; 2026-12-17: it is text in its transcript, not
// a picker, and could not be clicked): the question, shortened, and its options as small buttons in one row that wraps.
// A click types that option as the person's answer (the deck's codexAnswer: the held path, at Codex's idle prompt with
// an empty composer, confirmed as usual; while Codex works it waits, and the tile says so). Several questions in one
// call: the text and no buttons (the deck sends no options). Answered or asked anew: gone. A deck without the call
// (deck.codexAnswer missing): the text only. PURE: what the tile shows, or null.
function codexAskView(t, canAnswer) {
  if (!t || t.kind !== 'codex' || typeof t.codexQuestion !== 'string' || !t.codexQuestion) return null;
  const q = t.codexQuestion.replace(/\s+/g, ' ').trim();
  const options = canAnswer && Array.isArray(t.codexOptions) ? t.codexOptions.map((o, i) => ({ o, i })).filter(x => typeof x.o === 'string' && x.o.trim()) : [];   // (each keeps its index: the deck's)
  const a = t.codexAnswer && typeof t.codexAnswer.text === 'string' ? t.codexAnswer : null;
  return {
    text: q.length > 160 ? q.slice(0, 159).trimEnd() + '…' : q, full: t.codexQuestion,
    options: options.map(({ o, i }) => ({ i, label: o.length > 40 ? o.slice(0, 39).trimEnd() + '…' : o, full: o, chosen: !!a && a.text === o })),
    queued: a ? (t.codexState === 'busy' ? 'Your answer goes in when Codex is idle' : a.note ? `Your answer waits: ${a.note}` : 'Your answer is going in') : '',
  };
}
const cxAskSig = new Map();
function renderCodexAsk(t, box) {
  const v = codexAskView(t, typeof deck.codexAnswer === 'function');
  const sig = JSON.stringify(v);
  if (cxAskSig.get(t.id) === sig) return;
  cxAskSig.set(t.id, sig);
  box.innerHTML = '';
  box.hidden = !v;
  if (!v) return;
  const q = document.createElement('div'); q.className = 'cx-q'; q.textContent = `Codex asks: ${v.text}`; q.title = v.full; box.appendChild(q);
  if (v.options.length) {
    const row = document.createElement('div'); row.className = 'cx-opts';
    for (const o of v.options) {
      const b = document.createElement('button'); b.textContent = o.label; b.title = `Answer: ${o.full}`; if (o.chosen) b.className = 'chosen';
      b.addEventListener('click', ev => { ev.stopPropagation(); deck.codexAnswer(t.id, o.i).catch(e => { const r = terms.get(t.id); if (r) r.term.write(`\r\n\x1b[31m[claude-deck] ${e && e.message || e}\x1b[0m\r\n`); }); });
      row.appendChild(b);
    }
    box.appendChild(row);
  }
  if (v.queued) { const n = document.createElement('div'); n.className = 'cx-note'; n.textContent = v.queued; box.appendChild(n); }
}
function renderDiverged(t, box) {
  const d = t.diverged || null;
  const sig = JSON.stringify(d);
  if (divSig.get(t.id) === sig) return;
  divSig.set(t.id, sig);
  box.innerHTML = '';
  box.hidden = !d;
  if (!d) return;
  const span = (cls, text, parent) => { const e = document.createElement('div'); e.className = cls; e.textContent = text; (parent || box).appendChild(e); return e; };
  span('dv-title', `The move to ${d.target.label} was refused: each copy has entries the other lacks.`);
  const n = v => v == null ? '?' : v;
  for (const side of [d.source, d.target]) span('dv-side', `${side.label}: ${n(side.only)} only here · ${n(d.shared)} shared · last active ${side.lastText}`).dataset.side = side === d.source ? 'source' : 'target';
  const choose = (choice) => deck.divergedChoice(t.id, choice).catch(e => { const r = terms.get(t.id); if (r) r.term.write(`\r\n\x1b[31m[claude-deck] ${e && e.message || e}\x1b[0m\r\n`); });
  const row = (label, cls, note, choice) => {
    const r = document.createElement('div'); r.className = 'dv-row';
    const b = document.createElement('button'); b.textContent = label; b.dataset.choice = choice; if (cls) b.className = cls;
    b.addEventListener('click', ev => { ev.stopPropagation(); choose(choice); });
    const sz = document.createElement('span'); sz.className = 'dv-size'; sz.textContent = note;
    r.append(b, sz); box.appendChild(r);
  };
  row(`Move anyway: ${d.target.label}'s copy is backed up`, 'danger', `${d.source.label}'s copy, ${d.source.sizeText}, moves over`, 'force');
  row(`Use ${d.target.label}'s copy`, '', `${d.target.label}'s copy, ${d.target.sizeText}; ${d.source.label}'s is backed up first`, 'target');
  row(`Stay on ${d.source.label}`, 'primary', `${d.source.label}'s copy, ${d.source.sizeText}, as it was`, 'stay');
}
function renderHeld(t, box) {
  const items = Array.isArray(t.held) ? t.held : [];
  const mail = Array.isArray(t.auditorMail) ? t.auditorMail : [];   // a child's files from its auditor (lib/auditors.js)
  const sig = JSON.stringify([items.map(i => [i.id, i.kind, i.at, i.everyMin, i.trigger, i.state, i.note, i.text.slice(0, 60)]), mail.map(m => [m.id, m.state, m.sentAt, m.firstLine])]);
  if (heldSig.get(t.id) === sig) return;
  heldSig.set(t.id, sig);
  box.innerHTML = '';
  box.hidden = !items.length && !mail.length;
  for (const m of mail) box.appendChild(auditorMailRow(m));
  for (const i of items) {
    const row = document.createElement('div'); row.className = `held-row ${i.state === 'sent' && i.note ? 'due' : i.state}`;   // ("arrived?" is something to look at: amber)
    const when = document.createElement('span'); when.className = 'held-when'; when.textContent = heldWhen(i);
    when.title = i.src === 'board' ? 'a line from the deck\'s board' : i.src === 'link' ? 'a message from a connected session' : i.kind === 'timed' ? new Date(i.at).toLocaleString() : `${i.kind} prompt`;
    const text = document.createElement('span'); text.className = 'held-text';
    text.textContent = i.text.split('\n')[0].slice(0, 120);
    text.title = i.text;
    const st = document.createElement('span'); st.className = 'held-state';
    // recurring/triggered never end; show them as "on" when idle-waiting
    const standing = i.kind === 'recurring' || i.kind === 'triggered';
    st.textContent = i.state === 'sending' ? 'typing' : i.state === 'due' ? 'waiting'
      : i.state === 'sent' ? (i.note ? 'arrived?' : 'sent') : i.state === 'failed' ? 'failed'
      : standing ? 'on' : 'held';
    if (i.note) st.title = i.note;
    const x = document.createElement('button'); x.className = 'held-x'; x.textContent = '×'; x.title = 'forget this prompt';
    x.addEventListener('click', ev => { ev.stopPropagation(); deck.holdRemove(i.id); });
    row.append(when, text, st, x);
    box.appendChild(row);
  }
}
// 06:30 today, 'tue 06:30' further out
function fmtHeldTime(ms) {
  const d = new Date(ms), now = new Date();
  const hm = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  if (d.toDateString() === now.toDateString()) return hm;
  const tomorrow = new Date(now); tomorrow.setDate(now.getDate() + 1);
  if (d.toDateString() === tomorrow.toDateString()) return `tomorrow ${hm}`;
  return `${['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'][d.getDay()]} ${hm}`;
}
// "‖ pausing" / "‖ paused" / "resuming", "until restart", "resume queued" (lib/pause.js view), or ''. The mark stays
// until the session gets another prompt (2026-11-24); the deck's PAUSE, a pasted one and a typed one alike.
const PAUSE_GLYPH = '\u2016';
function pauseWords(t) {
  const p = t && !t.exited ? t.pause : null;
  if (!p) return '';
  if (p.state === 'resuming') return 'resuming';
  if (p.by === 'resume') return 'resume queued';   // Resume picked on a tile that was not paused (lib/pause.js)
  return `${PAUSE_GLYPH} ${p.want ? `${p.state}, resume queued` : p.untilRestart ? `${p.state} until restart` : p.state}`;
}
// the four reasons for a pause (lib/pause.js KINDS; 2026-12-01): the menus' words for each
//   label: the Pause submenu's row; resume: the Resume submenu's; why: the palette's ("Pause session: PC restart");
//   after: the palette's Resume rows ("Resume session: after a PC restart"); for: the tooltip's
const PAUSE_KINDS = [
  { kind: 'deck', label: 'Deck restart', resume: 'After a deck restart', why: 'deck restart', after: 'after a deck restart', for: 'a deck restart' },
  { kind: 'pc', label: 'PC restart', resume: 'After a PC restart', why: 'PC restart', after: 'after a PC restart', for: 'a PC restart' },
  { kind: 'account', label: 'Account switch', resume: 'After an account switch', why: 'account switch', after: 'after an account switch', for: 'an account switch' },
  { kind: 'wifi', label: 'Wi-Fi drop', resume: 'After a Wi-Fi drop', why: 'Wi-Fi drop', after: 'after a Wi-Fi drop', for: 'a Wi-Fi drop' },
];
const PAUSE_RESTARTS = PAUSE_KINDS.filter(k => k.kind === 'deck' || k.kind === 'pc');   // "until restart" makes sense for these
const pauseKindOf = k => PAUSE_KINDS.find(x => x.kind === k) || PAUSE_KINDS[0];
function pauseTipOf(t) {
  const p = t.pause;
  if (!p || p.state === 'resuming') return 'the deck typed RESUME; plain again once that turn ends';
  const why = pauseKindOf(p.kind).for;
  if (p.by === 'resume') return `Resume picked (not paused): the RESUME for ${why} goes when its turn ends`;
  return `${p.by === 'prompt' ? 'a PAUSE prompt was sent to this session' : `paused by the deck for ${why}`}; the mark goes with the next prompt it gets (RESUME or any other)`;
}
// One file from the auditor, on its child's tile: "from auditor 1, 15:02", its first line, and its state; one waiting
// for Send (settings auditorAutoSend off) has Send and a drop cross
function auditorMailRow(m) {
  const row = document.createElement('div'); row.className = `held-row ${m.state === 'sent' ? 'sent' : 'due'}`;
  const d = m.sentAt ? new Date(m.sentAt) : null;
  const when = document.createElement('span'); when.className = 'held-when';
  when.textContent = d ? `from ${m.from}, ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}` : `from ${m.from}`;
  when.title = `${m.name}${d ? `, typed ${d.toLocaleString()}` : ''}: the deck types it as your own message`;
  const text = document.createElement('span'); text.className = 'held-text'; text.textContent = m.firstLine || m.name; text.title = m.firstLine || m.name;
  const st = document.createElement('span'); st.className = 'held-state';
  st.textContent = m.state === 'sent' ? 'sent' : m.state === 'hold' ? 'waits for Send' : 'when idle';
  row.append(when, text, st);
  if (m.state === 'hold') {
    const send = document.createElement('button'); send.className = 'held-x held-send'; send.textContent = 'Send'; send.title = 'type it into this session now, or when its turn ends';
    send.addEventListener('click', ev => { ev.stopPropagation(); deck.auditorSend(m.id).catch(e => console.error(e)); });
    const x = document.createElement('button'); x.className = 'held-x'; x.textContent = '×'; x.title = 'do not send it (the file goes to the inbox\'s refused folder)';
    x.addEventListener('click', ev => { ev.stopPropagation(); deck.auditorDrop(m.id).catch(e => console.error(e)); });
    row.append(send, x);
  }
  return row;
}
// Make… : [role, row, name word, hint]. Chat and QB only where the deck takes a role (meta `auditorRoles`)
const MAKE_ROLES = [
  ['auditor', 'Auditor', 'auditor', 'the deck types the AUDITOR prompt into it'],
  ['chat', 'Chat', 'chat', 'the one tile you talk to: it answers from the QB\'s files and passes your words on'],
  ['qb', 'QB (4+ working sessions)', 'QB', 'a quarterback: it routes the other sessions and does none of their work'],
];
const roleWord = role => (MAKE_ROLES.find(r => r[0] === role) || MAKE_ROLES[0])[2];
// A QB and a chat are asked for the RUN's name: "ORDERS" makes the tile "ORDERS \u00b7 QB" (lib/auditors.js ROLE_TAG, runOf)
const ROLE_TAG = { qb: ' \u00b7 QB', chat: ' \u00b7 Chat' };
const runOf = s => { const i = String(s).lastIndexOf(' \u00b7 '); return i > 0 ? String(s).slice(0, i) : String(s); };
const roleAsks = role => (ROLE_TAG[role] ? `the run's name (the tile becomes "<name>${ROLE_TAG[role]}")` : 'auditor name');
// what the name box offers: "auditor <k>", the smallest k no such tile has; for a QB or a chat the run that has the other of
// the two and not this one, else "Run <k>" (lib/auditors.js nextString, nextRun)
function nextAuditorString(role) {
  const all = state.tiles.filter(x => x.auditor).map(x => String(x.auditor.string)), used = new Set(all.map(s => s.toLowerCase()));
  const has = s => used.has(s.toLowerCase()), mine = ROLE_TAG[role], other = ROLE_TAG[role === 'qb' ? 'chat' : 'qb'];
  if (mine) for (const s of all) if (s.endsWith(other) && !has(runOf(s) + mine)) return runOf(s);
  for (let k = 1; ; k++) if (mine ? !has(`Run ${k}${mine}`) && !has(`Run ${k}${other}`) : !has(`auditor ${k}`)) return mine ? `Run ${k}` : `auditor ${k}`;
}
// whose child a tile can be: an auditor's or a QB's; a QB only a chat's, and a chat has one (lib/auditors.js setChild)
function auditorParents(t) {
  const qb = !!t.auditor;
  return state.tiles.filter(x => x.auditor && x.id !== t.id && !x.exited
    && (qb ? x.auditor.role === 'chat' && !(x.auditor.children || []).some(c => c.id !== t.id) : x.auditor.role !== 'chat'));
}
// Auditors and their children for one tile (lib/auditors.js): the tile menu (ev: where it opened) and the palette
// (flat: one row per auditor instead of a second menu) list the same
function auditorItems(t, ev, flat) {
  const items = [];
  if (!t || (t.kind !== 'claude' && t.kind !== 'agy' && t.kind !== 'codex' && t.kind !== 'grok') || t.exited) return items;   // a Gemini tile too (2026-12-03); Codex and Grok (release 41)
  // (a Codex or Grok tile only where the deck audits them: a deck of release 41 sends their `links`; an older one refuses)
  if ((t.kind === 'codex' || t.kind === 'grok') && !Array.isArray(t.links)) return items;
  // (a call's `note` - a Grok auditor asks before each file it writes - is said in the pane: paneNote, 25-layout.js)
  const say = p => Promise.resolve(p).then(r => { if (r && typeof r.note === 'string' && typeof paneNote === 'function') paneNote(r.note, 6000); }).catch(e => console.error(e));
  const at = ev || { clientX: Math.round(window.innerWidth / 2) - 100, clientY: Math.round(window.innerHeight / 3) };
  const later = f => (ev ? f() : setTimeout(f, 0));   // from the palette: after the click that ran it (document click closes menus)
  if (t.auditor) {
    const n = (t.auditor.children || []).length;
    const word = roleWord(t.auditor.role);
    items.push({ label: `Rename ${word}…`, hint: 'its children are renamed with it', run: () => later(() => promptInline(at, roleAsks(t.auditor.role), v => say(deck.makeAuditor(t.id, v)), t.auditor.role ? runOf(t.auditor.string) : t.auditor.string)) });
    items.push({ label: `Un-make ${word} (${n} ${n === 1 ? 'child' : 'children'})`, hint: 'its children end with it', run: () => say(deck.unmakeAuditor(t.id)) });
    if (t.auditor.role !== 'qb') return items;                 // a QB goes on: it can be a chat's child
  } else if (!t.child) {
    const make = role => () => later(() => promptInline(at, roleAsks(role), v => say(role === 'auditor' ? deck.makeAuditor(t.id, v) : deck.makeAuditor(t.id, v, role)), nextAuditorString(role)));
    if (!state.auditorRoles) items.push({ label: 'Make auditor…', hint: MAKE_ROLES[0][3], run: make('auditor') });   // a deck from before the roles
    else if (flat) for (const [role, row, word, hint] of MAKE_ROLES) items.push({ label: role === 'qb' ? `Make ${row}…` : `Make ${word}…`, hint, run: make(role) });
    else { const sub = MAKE_ROLES.map(([role, row, , hint]) => ({ label: row, title: hint, run: make(role) })); items.push({ label: 'Make…', hint: 'an auditor, a chat or a QB', sub, run: () => showCtxMenu(at, sub) }); }
  }
  const auds = auditorParents(t);
  if (auds.length && flat) {
    for (const a of auds) if (!(t.child && t.child.parent === a.id)) items.push({ label: `Set as child of ${a.auditor.string}`, hint: `the deck tells the ${roleWord(a.auditor.role)}; nothing is typed here`, run: () => say(deck.setAuditorChild(t.id, a.id)) });
  } else if (auds.length) {
    const sub = auds.map(a => ({ label: a.auditor.string, checked: !!(t.child && t.child.parent === a.id), run: () => say(deck.setAuditorChild(t.id, a.id)) }));
    items.push({ label: 'Set as child of…', hint: t.auditor ? 'the chats' : 'the auditors and QBs', sub, run: () => showCtxMenu(at, sub) });
  }
  if (t.child) items.push({ label: `Un-child (child ${t.child.n} of ${t.child.auditorName})`, hint: `the ${roleWord(t.child.role)}'s files no longer reach it`, run: () => say(deck.unchildTile(t.id)) });
  for (const m of (t.auditorMail || [])) if (m.state === 'hold') items.push({ label: `Send ${m.name} from ${m.from}`, hint: m.firstLine || '', run: () => say(deck.auditorSend(m.id)) });
  return items;
}
// Connected sessions (lib/links.js; 2026-12-03): "Connect with…" another Claude or Gemini tile (2026-12-08), then an optional "what for?" line
// (Enter alone = none), and the tile's links, each with Disconnect. Only when the deck sends `links` with the tile (a deck
// without connections sends none). The tile menu (ev: where it opened) and the palette (flat: one row each) list the same.
const linkName = x => (x && (x.title || (x.sessionId ? x.sessionId.slice(0, 8) : ''))) || 'a session';
// Who a tile CAN connect with: the other live Claude sessions and Gemini tiles it has no link to yet. The list and the
// picking mode share it.
// (not a tile whose account a rule hides links from: meta hiddenFeatures, lib/accountrules.js - the deck refuses it too)
const linkKind = x => !!x && ((x.kind === 'claude' && x.sessionId) || x.kind === 'agy' || x.kind === 'codex' || x.kind === 'grok') && !x.exited && !(Array.isArray(x.hiddenFeatures) && x.hiddenFeatures.includes('links'));
function connectCandidates(t) {
  if (!linkKind(t) || !Array.isArray(t.links)) return [];
  const linked = new Set(t.links.map(l => l.other));
  return state.tiles.filter(x => x.id !== t.id && linkKind(x) && !linked.has(x.id));
}
// the "what for?" box, then the deck's connectTiles (Enter alone = no purpose)
function connectAsk(fromId, otherId, at) {
  promptInline(at, 'what for? (optional; Enter)', v => Promise.resolve(deck.connectTiles(fromId, otherId, v)).catch(e => console.error(e)), '', { allowEmpty: true });
}
// PICKING MODE (2026-12-07: "can I click the tile instead of the list?"). "Connect with…" lights the tiles it can connect with
// (.pick-ok, crosshair) and dims the rest (.pick-dim: itself, the ones already linked, shells, ended ones). A click on a lit tile
// asks "what for?" and connects, and is NOT a click on the tile (no select). Esc, a click anywhere else, a right click, or another
// menu cancels. connectPick: { fromId, name, at, ok: Set of ids } or null.
let connectPick = null;
function connectPickStart(t, at) {
  connectPickEnd();
  const ok = new Set(connectCandidates(t).map(x => x.id));
  if (!ok.size) return;
  connectPick = { fromId: t.id, name: linkName(t), at, ok };
  let h = document.getElementById('connect-pick-hint');
  if (!h) { h = document.createElement('div'); h.id = 'connect-pick-hint'; document.body.appendChild(h); }
  h.textContent = `Click a tile or a pane to connect it with ${connectPick.name} · Esc cancels`;   // a pane counts as its tile (2026-12-09)
  h.hidden = false;
  paintConnectPick();
}
function connectPickEnd() {
  if (!connectPick) return false;
  connectPick = null;
  const h = document.getElementById('connect-pick-hint'); if (h) h.hidden = true;
  paintConnectPick();
  return true;
}
function paintConnectPick() {
  for (const [id, el] of tileEls) {
    el.classList.toggle('pick-ok', !!connectPick && connectPick.ok.has(id));
    el.classList.toggle('pick-dim', !!connectPick && !connectPick.ok.has(id));
  }
  for (const [id, r] of terms) r.wrap.classList.toggle('pick-ok', !!connectPick && connectPick.ok.has(id));   // its pane is lit too
  document.body.classList.toggle('connect-picking', !!connectPick);
}
document.addEventListener('click', ev => {
  if (!connectPick) return;
  const el = ev.target.closest && (ev.target.closest('.tile') || ev.target.closest('.term'));   // a tile, or a session's pane
  const id = el && el.dataset.id;
  const from = connectPick;
  connectPickEnd();
  if (id && from.ok.has(id)) { ev.preventDefault(); ev.stopImmediatePropagation(); connectAsk(from.fromId, id, { clientX: ev.clientX, clientY: ev.clientY }); }
  else if (el) { ev.preventDefault(); ev.stopImmediatePropagation(); }   // a tile that cannot be connected: cancels, and is not selected either
}, true);
// while picking, a press on a pane is the mode's: it selects nothing and the terminal under it sees nothing
document.addEventListener('mousedown', ev => { if (connectPick && ev.target.closest && ev.target.closest('.term')) { ev.preventDefault(); ev.stopImmediatePropagation(); } }, true);
document.addEventListener('dblclick', ev => { if (document.body.classList.contains('connect-picking')) { ev.preventDefault(); ev.stopImmediatePropagation(); } }, true);
document.addEventListener('contextmenu', () => { connectPickEnd(); }, true);
window.addEventListener('keydown', ev => { if (ev.key === 'Escape' && connectPick) { ev.preventDefault(); ev.stopPropagation(); connectPickEnd(); } }, true);
function linkItems(t, ev, flat) {
  const items = [];
  if (!linkKind(t) || !Array.isArray(t.links)) return items;
  const say = p => Promise.resolve(p).catch(e => console.error(e));
  const at = ev || { clientX: Math.round(window.innerWidth / 2) - 100, clientY: Math.round(window.innerHeight / 3) };
  const later = f => (ev ? f() : setTimeout(f, 0));
  const linked = new Set(t.links.map(l => l.other));
  const others = connectCandidates(t);
  const hint = 'each is told who the other is and how to message it; nothing is sent as you';
  const connect = x => later(() => connectAsk(t.id, x.id, at));
  if (flat) for (const x of others) items.push({ label: `Connect with ${linkName(x)}`, hint, run: () => connect(x) });
  else if (others.length) {
    // 2026-12-07: "Connect with…" starts PICKING (click a tile; connectPickStart), the list stays under "From a list…"
    // (the tile may be in the deck's other window)
    const sub = others.map(x => ({ label: linkName(x), run: () => connect(x) }));
    items.push({ label: 'Connect with… (click a tile)', hint: 'the tiles it can connect with light up: click one', run: () => connectPickStart(t, at) });
    items.push({ label: 'From a list…', hint, sub, run: () => showCtxMenu(at, sub) });
  }
  const rows = t.links.map(l => {
    const o = state.tiles.find(x => x.id === l.other);
    const how = `${l.channel === 'native' ? 'their own messaging' : 'through the deck'}${l.by === 'me' ? ', this session opened it' : l.by === 'other' ? ', the other session opened it' : ''}${l.purpose ? `: ${l.purpose}` : ''}`;
    return { label: `Disconnect ${o ? linkName(o) : (l.otherTitle || l.other.slice(0, 8))}`, hint: `link ${l.id}, ${how}`, title: `link ${l.id}, ${how}`, run: () => say(deck.disconnectLink(l.id)) };
  });
  if (flat || rows.length === 1) items.push(...rows);
  else if (rows.length) items.push({ label: `Connected (${rows.length})`, sub: rows, run: () => showCtxMenu(at, rows) });
  return items;
}
// ⇄ n on line 1 while the tile has connections; -> a signature for the title's fit
function paintLinkMark(el, t) {
  const n = Array.isArray(t.links) ? t.links.length : 0;
  el.hidden = !n;
  if (!n) return '';
  setText(el, `\u21c4${n > 1 ? ` ${n}` : ''}`);
  const tip = `connected with ${t.links.map(l => { const o = state.tiles.find(x => x.id === l.other); return o ? linkName(o) : (l.otherTitle || 'a session'); }).join(', ')}`;
  if (el.title !== tip) el.title = tip;
  return `${n}`;
}
// Pause / Resume / Pause until restart for one tile: the tile menu and the palette (88-palette.js) list the same.
// Each is a submenu of the reasons (lib/pause.js PAUSE_PROMPTS; 2026-12-01): { label, palette, hint, sub: [{ label,
// palette, run, checked }] } - the tile menu shows `sub`, the palette one row per reason ("<palette>: <its palette>").
// Resume is there for a tile that is not paused too (the user, the same day); Pause until restart only for the two restarts.
function pauseItems(t) {
  const items = [];
  // a Claude session, or a Gemini tile (2026-12-08: Pause covers Gemini tiles; its status is 'shell' while it runs), or a
  // Codex or Grok tile (a native deck's, 2026-12-17: windows/src/app.cpp pauseItems): a reason is listed only where that
  // tile's text for it is not blank (35-groups.js tileHasPause), and a row with no reason left is not shown. A Grok tile
  // gets no Esc: the deck types its PAUSE only while it is idle, and refuses it otherwise (core/deck/deck_more.cpp)
  if (!t || (t.kind !== 'claude' && t.kind !== 'agy' && t.kind !== 'codex' && t.kind !== 'grok') || t.exited) return items;
  const has = (name, k) => typeof tileHasPause !== 'function' || tileHasPause(t, name, k);
  const p = t.pause;
  if (t.status !== 'asleep' && t.status !== 'off' && (!p || p.state === 'resuming')) {
    const a = PAUSE_KINDS.filter(k => has('pause', k.kind)), b = PAUSE_RESTARTS.filter(k => has('pause', k.kind));
    if (a.length) items.push({ label: 'Pause', palette: 'Pause session', hint: t.kind === 'grok' ? 'the PAUSE prompt, typed only while it is idle' : 'Esc, then the PAUSE prompt',
      sub: a.map(k => ({ kind: k.kind, label: k.label, palette: k.why, run: () => deck.pauseTile(t.id, { kind: k.kind }) })) });
    if (b.length) items.push({ label: 'Pause until restart', palette: 'Pause session until restart', hint: 'resumed by itself at the next deck start',
      sub: b.map(k => ({ kind: k.kind, label: k.label, palette: k.why, run: () => deck.pauseTile(t.id, { untilRestart: true, kind: k.kind }) })) });
  }
  // Resume: paused or not (a queued or typed one is already on its way); the tick = what it was paused for
  const paused = !!(p && (p.state === 'pausing' || p.state === 'paused') && p.by !== 'resume');
  const r = PAUSE_KINDS.filter(k => has('resume', k.kind));
  if (!(p && (p.state === 'resuming' || p.want)) && r.length) {
    items.push({ label: 'Resume', palette: 'Resume session', hint: paused ? 'when its turn ends' : 'not paused: the RESUME prompt when its turn ends',
      sub: r.map(k => ({ kind: k.kind, label: k.resume, palette: k.after, checked: paused && pauseKindOf(p.kind).kind === k.kind, run: () => deck.resumeTile(t.id, { kind: k.kind }) })) });
  }
  return items;
}

// The Special prompt form: one message plus a KIND — next turn, at a time, recurring, or triggered
// (R17). The deck holds it and types it into this session when the condition is met, the way a person
// would, and only when the session is idle at its prompt.
function renderHoldForm(t, box, rerender) {
  const local = (ms) => { const d = new Date(ms); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 16); };
  const hhmm = (ms) => { const d = new Date(ms); return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`; };
  const minutesOf = (v) => { const m = /^(\d{1,2}):(\d{2})$/.exec(v || ''); return m ? (+m[1] % 24) * 60 + (+m[2] % 60) : 0; };

  const form = document.createElement('div'); form.className = 'hold-form';

  // kind picker
  const kinds = [['next', 'Next turn'], ['typed', 'As if typed'], ['timed', 'At a time'], ['recurring', 'Recurring'], ['triggered', 'Triggered']];
  const tabs = document.createElement('div'); tabs.className = 'sp-kinds';
  let kind = 'next';
  const panes = {};
  const note = document.createElement('div'); note.className = 'confirm-text';
  const NOTES = {
    next: 'Sent as soon as this session finishes its current turn and is idle at its prompt.',
    typed: 'Typed in and entered right away, without interrupting: a busy session sees it at its next step, as when you type into it yourself. Never typed into a question the session is asking: it waits for that to be answered.',
    timed: 'Held on the desktop and typed in at the time you set; if the session is busy then, as soon as it is idle afterward.',
    recurring: 'While the deck is running and the time of day is in the window, sent every N minutes.',
    triggered: 'Sent when the named trigger goes true — a session with the deck skill can raise it.',
  };
  function selectKind(k) {
    kind = k;
    for (const b of tabs.children) b.classList.toggle('on', b.dataset.k === k);
    for (const key of Object.keys(panes)) panes[key].hidden = key !== k;
    note.textContent = NOTES[k];
  }
  for (const [k, label] of kinds) {
    const b = document.createElement('button'); b.className = 'sp-kind'; b.dataset.k = k; b.textContent = label;
    b.addEventListener('click', ev => { ev.stopPropagation(); selectKind(k); });
    tabs.appendChild(b);
  }

  const ta = document.createElement('textarea'); ta.className = 'hold-text'; ta.placeholder = 'the prompt'; ta.rows = 3; ta.spellcheck = false;

  // timed pane: a datetime plus the account's reset times as picks
  const timedPane = document.createElement('div'); timedPane.className = 'sp-pane'; panes.timed = timedPane;
  const u = (state.usage || {})[t.account] || {};
  const AFTER = 5 * 60 * 1000, picks = [];
  const addPick = (label, iso) => { const ms = Date.parse(iso || ''); if (ms > Date.now()) picks.push({ label, ms: ms + AFTER }); };
  addPick('session reset +5m', u.session && u.session.resetsAt);
  addPick('week reset +5m', u.week && u.week.resetsAt);
  for (const sc of (u.scoped || [])) addPick(`${sc.model || 'model'} reset +5m`, sc.resetsAt);
  picks.push({ label: 'in 1 h', ms: Date.now() + 3600 * 1000 });
  const time = document.createElement('input'); time.type = 'datetime-local'; time.className = 'hold-time'; time.value = local(picks[0].ms);
  const whenRow = document.createElement('div'); whenRow.className = 'hold-when'; whenRow.appendChild(time);
  for (const pk of picks) { const b = document.createElement('button'); b.className = 'hold-pick'; b.textContent = `${pk.label} ${fmtHeldTime(pk.ms)}`; b.addEventListener('click', ev => { ev.stopPropagation(); time.value = local(pk.ms); }); whenRow.appendChild(b); }
  timedPane.appendChild(whenRow);

  // recurring pane: interval + a from/to time-of-day window
  const recPane = document.createElement('div'); recPane.className = 'sp-pane'; panes.recurring = recPane;
  const every = document.createElement('input'); every.type = 'number'; every.min = '1'; every.max = '1440'; every.value = '30'; every.className = 'sp-num';
  const from = document.createElement('input'); from.type = 'time'; from.className = 'sp-time'; from.value = '09:00';
  const to = document.createElement('input'); to.type = 'time'; to.className = 'sp-time'; to.value = '17:00';
  const rf = document.createElement('div'); rf.className = 'sp-fields';
  rf.append(mkLabel('every', every), mkLabel('min, between', from), mkLabel('and', to));
  recPane.appendChild(rf);

  // triggered pane: a trigger name (datalist of known triggers)
  const trigPane = document.createElement('div'); trigPane.className = 'sp-pane'; panes.triggered = trigPane;
  const trig = document.createElement('input'); trig.type = 'text'; trig.className = 'sp-trig'; trig.placeholder = 'trigger name'; trig.setAttribute('list', 'sp-trig-list');
  const dl = document.createElement('datalist'); dl.id = 'sp-trig-list';
  for (const tr of (state.triggers || [])) { const o = document.createElement('option'); o.value = tr.name; dl.appendChild(o); }
  const trigHint = document.createElement('div'); trigHint.className = 'confirm-text sp-hint';
  trigHint.textContent = 'Sent when this trigger turns on. Adding the prompt does not turn it on: a session does, with the deck skill. Pick one the deck knows, or type a new name (the deck creates it, off).';
  trigPane.append(mkLabel('trigger', trig), dl, trigHint);

  const row = document.createElement('div'); row.className = 'btn-row';
  const add = document.createElement('button'); add.textContent = 'add'; add.className = 'primary';
  const cancel = document.createElement('button'); cancel.textContent = 'cancel';
  const err = document.createElement('span'); err.className = 'confirm-text hold-err';
  add.addEventListener('click', ev => {
    ev.stopPropagation();
    if (!ta.value.trim()) { err.textContent = 'nothing to send'; return; }
    let spec = { kind, text: ta.value };
    if (kind === 'timed') { const at = Date.parse(time.value); if (!(at > Date.now())) { err.textContent = 'that time has passed'; return; } spec.at = at; }
    else if (kind === 'recurring') { spec.everyMin = +every.value; spec.startMin = minutesOf(from.value); spec.endMin = minutesOf(to.value); }
    else if (kind === 'triggered') { if (!trig.value.trim()) { err.textContent = 'name a trigger'; return; } spec.trigger = trig.value.trim(); }
    deck.holdAdd(t.id, spec).then(() => { delete state.confirm[t.id]; rerender(); }).catch(e => { err.textContent = String(e && e.message || e); });
  });
  cancel.addEventListener('click', ev => { ev.stopPropagation(); delete state.confirm[t.id]; rerender(); });
  for (const n of [ta, time, every, from, to, trig]) { n.addEventListener('click', ev => ev.stopPropagation()); n.addEventListener('keydown', ev => ev.stopPropagation()); }
  row.append(add, cancel, err);
  form.append(tabs, note, ta, timedPane, recPane, trigPane, row);
  box.appendChild(form);
  selectKind('next');
  requestAnimationFrame(() => ta.focus());
}
function mkLabel(text, input) { const l = document.createElement('label'); l.className = 'sp-lab'; const s = document.createElement('span'); s.textContent = text; l.append(s, input); return l; }

function renderActions(t, box) {
  const c = state.confirm[t.id];
  const others = state.accounts.filter(a => a.id !== t.account);
  // Settings -> Tiles -> Tile buttons (lib/tilebuttons.js): which buttons this strip shows, in whose words. A deck that
  // predates the setting sends none: the strip as it was then (sleep on, special off).
  const tbs = state.settings.tileButtons || null;
  const shows = id => tbs ? !!(tbs[id] && tbs[id].on) : id !== 'special';
  const words = (id, own) => (tbs && tbs[id] && tbs[id].label) || own;
  const sig = JSON.stringify([t.kind, t.account, t.exited, t.status === 'asleep', c, others.map(a => a.id + a.label), 'browser' in t, t.browser, t.cloudId || null, tbs,
    t.codexAccount || t.grokAccount || null, t.kind === 'codex' ? state.codexAccounts : t.kind === 'grok' ? state.grokAccounts : null, t.remote || null]);
  if (actionSig.get(t.id) === sig) return;
  actionSig.set(t.id, sig);
  box.innerHTML = '';
  const row = document.createElement('div'); row.className = 'btn-row';
  const btn = (label, cls, fn) => { const b = document.createElement('button'); b.textContent = label; if (cls) b.className = cls; b.addEventListener('click', ev => { ev.stopPropagation(); fn(); }); row.appendChild(b); return b; };
  // an icon in place of the word (2026-11-23: sleep, close): its tooltip says the word
  const iconBtn = (name, tip, fn) => { const b = btn('', 'icon', fn); b.innerHTML = TILE_ICONS[name]; b.dataset.icon = name; b.title = tip; b.setAttribute('aria-label', tip); return b; };
  // ... unless the user gave it words of their own (Settings): then the words
  const iconOr = (id, tip, fn) => { const w = words(id, ''); if (!w) return iconBtn(id, tip, fn); const b = btn(w, '', fn); b.title = tip; return b; };
  const text = (s) => { const span = document.createElement('span'); span.className = 'confirm-text'; span.textContent = s; box.appendChild(span); };
  const rerender = () => { actionSig.delete(t.id); renderTiles(); };
  const report = (e) => { const r = terms.get(t.id); if (r) r.term.write(`\r\n\x1b[31m[claude-deck] ${e && e.message || e}\x1b[0m\r\n`); };
  box.appendChild(row);
  // c.browser (set by the right-click on `open …` / `refresh`): turn Claude in Chrome on or off as it restarts
  const browserWord = (c && c.browser === true ? ' with the browser on' : c && c.browser === false ? ' with the browser off' : '')
    + (c && c.remote === true ? ' with remote control on' : c && c.remote === false ? ' with remote control off' : '');   // (2026-12-17)
  const browserOpts = c && (typeof c.browser === 'boolean' || typeof c.remote === 'boolean')
    ? Object.assign({}, typeof c.browser === 'boolean' ? { browser: c.browser } : {}, typeof c.remote === 'boolean' ? { remoteControl: c.remote } : {}) : undefined;

  // A cloud tile: nothing runs here, so nothing here can be lost — no confirmations. Its page reloads, opens in
  // the default browser, or the tile goes (the session keeps running in the cloud and Elsewhere lists it).
  if (t.kind === 'cloud') {
    if (t.cloudId) {
      if (shows('reload')) btn(words('reload', 'reload'), '', () => { cloudRedraw(t.id); deck.refreshTile(t.id); }).title = 'Load the session\'s page again';
      if (shows('browser')) btn(words('browser', 'browser'), '', () => openCloudOutside(t)).title = 'Open the session on claude.ai in your browser';
    } else if (t.exited && shows('retry')) btn(words('retry', 'retry'), '', () => deck.restartTile(t.id)).title = 'Run claude --cloud with the same task again';
    if (shows('close')) iconOr('close', t.cloudId ? 'Remove the tile. The session keeps running in the cloud; Elsewhere lists it.' : t.exited ? 'Remove' : 'Stop and remove the tile', () => deck.closeTile(t.id));
    requestAnimationFrame(() => fitButtons(row));
    return;
  }

  if (c && c.kind === 'move' && t.kind === 'agy') {   // a Gemini conversation to another Gemini account (another agy install)
    text(`Move this Gemini conversation to ${c.label}? Its agy stops; the conversation is copied to that install and resumed there.`);
    btn(`Move to ${c.label}`, 'danger', () => { delete state.confirm[t.id]; deck.moveTile(t.id, c.account).catch(report); rerender(); });
    btn('Cancel', '', () => { delete state.confirm[t.id]; rerender(); });
    return;
  }
  if (c && c.kind === 'move' && (t.kind === 'codex' || t.kind === 'grok')) {   // a Codex or Grok session to another account of its provider (2026-12-17)
    const name = t.kind === 'codex' ? 'Codex' : 'Grok';
    text(`Move this ${name} session to ${c.label}? It stops; its session files are copied to that account (nothing is deleted here) and it resumes there.`);
    btn(`Move to ${c.label}`, 'danger', () => { delete state.confirm[t.id]; deck.moveTile(t.id, c.account).catch(report); rerender(); });
    btn('Cancel', '', () => { delete state.confirm[t.id]; rerender(); });
    return;
  }
  if (c && c.kind === 'move') {
    text(`Move this session to ${acctLabel(c.account)}${browserWord}? This window closes and reopens there.`);
    btn(`Move to ${acctLabel(c.account)}`, 'danger', () => { delete state.confirm[t.id]; deck.moveTile(t.id, c.account, browserOpts).catch(report); rerender(); });
    btn('Cancel', '', () => { delete state.confirm[t.id]; rerender(); });
    return;
  }
  if (c && c.kind === 'refresh') {
    text(turnBusy(t) ? `Refresh this session${browserWord}? It is busy, so the turn in progress is lost.` : `Refresh this session${browserWord}? The process restarts and resumes where it was.`);
    btn('Refresh', 'danger', () => { delete state.confirm[t.id]; deck.refreshTile(t.id, browserOpts); rerender(); });
    btn('Cancel', '', () => { delete state.confirm[t.id]; rerender(); });
    return;
  }
  if (c && c.kind === 'hold') { row.remove(); renderHoldForm(t, box, rerender); return; }
  if (c && c.kind === 'close') {
    text(t.exited ? 'Remove this tile?' : 'Close this session? The process is killed.');
    btn(t.exited ? 'Remove' : 'Close', 'danger', () => { delete state.confirm[t.id]; deck.closeTile(t.id); rerender(); });
    btn('Cancel', '', () => { delete state.confirm[t.id]; rerender(); });
    return;
  }
  if (t.kind === 'claude') {
    // open in a terminal: "Bring it here" ends that process and resumes it here (Elsewhere's flow); resume looks again
    if (t.exited && t.elsewhere === 'terminal' && deck.bringHere && shows('bringHere')) btn(words('bringHere', 'bring it here'), '', () => deck.bringHere(t.id)).title = 'This session runs in another window: end it there and resume it here';
    if (t.exited) { if (shows('resume')) btn(words('resume', 'resume'), '', () => deck.restartTile(t.id)).title = t.elsewhere ? 'Look again: resumed here only if nothing else has it open' : ''; }
    // Sleeping is not closing and not exiting: the session is intact on disk and one click brings the
    // process back. Say 'wake' / 'sleep' rather than start/stop so it never reads as losing anything.
    else if (t.status === 'asleep') { if (shows('wake')) btn(words('wake', 'wake'), '', () => deck.wakeTile(t.id)); }
    else if (t.sessionId && shows('sleep')) iconOr('sleep', 'Sleep', () => deck.sleepTile(t.id).catch(report));
    // "↪ vv": move the session to that account (U+21AA, the curved arrow - 2026-11-23); words of the user's own
    // stand in for the arrow, the account's label still follows
    if (shows('move')) for (const a of others) {
      const b = btn(`${words('move', '↪')} ${a.label}`, 'move', () => { state.confirm[t.id] = { kind: 'move', account: a.id }; rerender(); });
      browserMenu(t, b, `Move to ${a.label} ${browserPhrase(t)}`, browser => { state.confirm[t.id] = { kind: 'move', account: a.id, browser }; rerender(); });
      b.title = `Move to ${a.label}` + (b.title ? `\n${b.title}` : '');
    }
    // the special prompt (next turn / at a time / recurring / triggered): off the strip since 2026-11-23 (it is in the
    // tile menu), back as a choice in Settings (off unless turned on)
    if (!t.exited && t.status !== 'asleep' && shows('special')) btn(words('special', 'special'), '', () => { state.confirm[t.id] = { kind: 'hold' }; rerender(); }).title = 'Special prompt: next turn, at a time, recurring or on a trigger';
  } else {
    if (t.exited && shows('restart')) btn(words('restart', 'restart'), '', () => deck.restartTile(t.id));
    // a Gemini, Codex or Grok tile sleeps too (release 41): its own session resumed at its wake (the deck's `sleepable`:
    // running, its session on disk; the deck refuses a sleep mid-turn, with a job or text typed and not sent, and says why)
    else if (t.status === 'asleep' && (t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok')) { if (shows('wake')) btn(words('wake', 'wake'), '', () => deck.wakeTile(t.id)); }
    else if (t.sleepable && shows('sleep')) iconOr('sleep', 'Sleep', () => deck.sleepTile(t.id).then(ok => { if (!ok && t.sleepBlocker) paneNote(`Not put to sleep: ${t.sleepBlocker}`, 4000); }).catch(report));
    // a Gemini tile takes special prompts too (2026-12-03): the same button, where Settings shows it
    if ((t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok') && !t.exited && shows('special')) btn(words('special', 'special'), '', () => { state.confirm[t.id] = { kind: 'hold' }; rerender(); }).title = 'Special prompt: next turn, at a time, recurring or on a trigger';   // a Codex or Grok tile too (windows/src/sidebar.cpp)
// a Gemini tile: "↪ <label>" for each other Gemini account (another agy install, Settings > Gemini): its conversation
    // moves there (2026-12-03; built, not run against a real second install)
    if (t.kind === 'agy' && shows('move')) for (const a of (state.agyAccounts || []).filter(x => x.id !== (t.agyAccount || 'default'))) {
      const b = btn(`${words('move', '↪')} ${a.label}`, 'move', () => { state.confirm[t.id] = { kind: 'move', account: a.id, label: a.label }; rerender(); });
      b.title = `Move this Gemini conversation to ${a.label} (another agy install)`;
    }
    // a Codex or Grok tile: "↪ <label>" for each other account of its provider (meta codexAccounts / grokAccounts, 2026-12-17)
    const agents = t.kind === 'codex' ? state.codexAccounts : t.kind === 'grok' ? state.grokAccounts : null;
    if (Array.isArray(agents) && shows('move') && !t.moving) for (const a of agents.filter(x => x.id !== (t.kind === 'codex' ? t.codexAccount : t.grokAccount))) {
      const b = btn(`${words('move', '↪')} ${a.label}`, 'move', () => { state.confirm[t.id] = { kind: 'move', account: a.id, label: a.label }; rerender(); });
      b.title = `Move this ${t.kind === 'codex' ? 'Codex' : 'Grok'} session to ${a.label} (its files are copied there)`;
    }
  }
  if (!t.exited && t.status !== 'asleep' && shows('refresh')) {
    const b = btn(words('refresh', 'refresh'), '', () => { if (t.fresh) { deck.refreshTile(t.id); return; } state.confirm[t.id] = { kind: 'refresh' }; rerender(); });   // same rule as close
    browserMenu(t, b, `Refresh ${browserPhrase(t)}`, browser => { if (t.fresh) { deck.refreshTile(t.id, { browser }); return; } state.confirm[t.id] = { kind: 'refresh', browser }; rerender(); },
      remoteRefreshChoices(t).map(on => ({ label: `Refresh ${remoteWords(on)}`, run: () => { state.confirm[t.id] = { kind: 'refresh', remote: on }; rerender(); } })));
  }
  if (shows('close')) iconOr('close', t.exited ? 'Remove' : 'Close', () => { if (t.fresh || t.exited) { deck.closeTile(t.id); return; } state.confirm[t.id] = { kind: 'close' }; rerender(); });
  requestAnimationFrame(() => fitButtons(row));
}
// a Gemini tile's label: its Gemini account's (Settings > Gemini accounts), the default install's = the button's label
function agyAccountLabel(t) {
  const a = (state.agyAccounts || []).find(x => x.id === (t.agyAccount || 'default'));
  return (a && a.label) || t.agyAccount || state.agyLabel;   // (an account that is not in Settings: the id the tile carries)
}
// the strip's icons (inline SVG, currentColor; 1em square so fitButtons() shrinks them with the words): a crescent
// moon with a "z" in its hollow for sleep, an X for close
const TILE_ICONS = {
  sleep: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z" fill="currentColor"/><path d="M14.5 2h7l-7 7h7" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  close: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5.5 5.5l13 13M18.5 5.5l-13 13" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"/></svg>',
};

// Claude in Chrome from the tile buttons: right-click `open …` or `refresh` for the same action with the
// browser switched on, or off when this session already runs with it. t.browser is true / false / null
// (null = the account's own default); a main process that predates the option sends no key, and then
// nothing is offered rather than a menu item that would quietly do a plain refresh.
function browserPhrase(t) { return t.browser === true ? 'without the browser' : 'with the browser'; }
// `more`: other rows of the same menu (2026-12-17: the refresh with / without remote control, any kind that has the choice)
function browserMenu(t, b, label, go, more = []) {
  const withBrowser = t.kind === 'claude' && ('browser' in t);
  if (!withBrowser && !more.length) return;
  const next = t.browser !== true;
  const items = (withBrowser ? [{ label, run: () => go(next) }] : []).concat(more);
  b.title = `right-click: ${items.map(i => i.label.charAt(0).toLowerCase() + i.label.slice(1)).join('; ')}`;
  b.addEventListener('contextmenu', ev => { ev.preventDefault(); ev.stopPropagation(); showCtxMenu(ev, items); });
}

// Shrink a button row's font until every button fits on the single line (down to 7.5px).
function fitButtons(row) {
  if (!row || !row.isConnected) return;
  const buttons = [...row.querySelectorAll('button')];
  if (!buttons.length) return;
  let size = 11;
  // an icon button keeps a little more padding than the words (2026-11-23)
  const apply = () => { for (const b of buttons) { const icon = b.classList.contains('icon'); b.style.fontSize = `${size}px`; b.style.paddingLeft = b.style.paddingRight = icon ? (size < 9.5 ? '4px' : '6px') : size < 9.5 ? '2px' : '3px'; } };
  apply();
  let guard = 0;
  while (row.scrollWidth > row.clientWidth + 0.5 && size > 7.5 && guard++ < 20) { size -= 0.5; apply(); }
}
// Title: 14px when it fits one line, otherwise the largest size down to 9px that does; at 9px it wraps.
function fitTitle(titleEl, key) {
  if (!titleEl.isConnected || titleEl.offsetParent === null) return;   // not laid out yet: retried on the next tick
  let size = 14;
  const oneLine = () => titleEl.getBoundingClientRect().height <= size * 1.25 + 1.5;
  titleEl.style.fontSize = `${size}px`;
  let guard = 0;
  while (!oneLine() && size > 8 && guard++ < 20) { size -= 0.5; titleEl.style.fontSize = `${size}px`; }   // floor 8px, then it wraps
  titleEl.dataset.fitted = key || '';
}
// sidebar resized: forget every fit key so the next render refits each title
function fitAllTitles() { for (const el of tileEls.values()) el.querySelector('.t-title').dataset.fitted = ''; renderTiles(); }
new ResizeObserver(() => { fitAllTitles(); document.body.classList.toggle('sb-wide', sidebar.clientWidth > 400); }).observe(sidebar);
document.body.classList.toggle('sb-wide', sidebar.clientWidth > 400);

function fitActiveButtons() { const el = state.active && tileEls.get(state.active); if (el) fitButtons(el.querySelector('.btn-row')); }
new ResizeObserver(() => fitActiveButtons()).observe(sidebar);
