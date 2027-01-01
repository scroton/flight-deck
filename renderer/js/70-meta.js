'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- UI settings → CSS / body classes
let uiSig = '';
let lastMirrorSig = '';
let mirroredIds = new Set();      // the sessions this screen was last told to mirror (another screen drives their size)
function applyUiSettings(s) {
  if (s.asks) state.settings.asks = s.asks;          // Settings -> Asks (49-asks.js: the tile, the marks, Done)
  // Settings -> Tiles -> Tile buttons (30-tiles.js renderActions). Both callers hand the whole settings (the meta's, a
  // save's answer): none = a deck that predates the setting, and the strip as it was then
  state.settings.tileButtons = s.tileButtons || null;
  state.settings.newSessionPane = ['fill', 'none'].includes(s.newSessionPane) ? s.newSessionPane : 'one';   // 25-layout.js placeNew (0.9.18); nothing saved = one
  const sig = JSON.stringify([s.effortStyle, s.effortLook, s.sidebarSide, s.pinSide, s.bars, s.barLabels, s.barLabelMode, s.msgLines, s.animations, s.driver, s.oneWindow, s.stepEscape, s.shiftTapZoom, s.toolHideOrder, s.newlineKeys]);   // (every setting read below it)
  if (sig === uiSig) return;
  uiSig = sig;
  state.settings.oneWindow = s.oneWindow !== false;
  state.settings.stepEscape = s.stepEscape !== false;
  state.settings.shiftTapZoom = s.shiftTapZoom === true;   // 85-focus.js: a tap of Shift alone zooms
  document.body.classList.toggle('anim-on', s.animations !== false);   // gates the rainbow drift and the ultracode pulse
  state.settings.toolHideOrder = Array.isArray(s.toolHideOrder) ? s.toolHideOrder : null;
  if (typeof foldTools === 'function') foldTools();   // (the hide order may have changed: 81-toolfold.js)
  state.settings.effortStyle = s.effortStyle || 'tag';
  state.settings.effortLook = s.effortLook && typeof s.effortLook === 'object' ? s.effortLook : null;   // the look of each level (30-tiles.js effortLookOf)
  state.settings.newlineKeys = s.newlineKeys && typeof s.newlineKeys === 'object' ? s.newlineKeys : null;   // each kind's new-line keys (20-terminals.js shiftEnterBytes)
  state.settings.bars = s.bars || DEFAULT_BARS;
  state.settings.barLabels = s.barLabels || { time: true, day: true };
  state.settings.barLabelMode = s.barLabelMode || 'reset';
  state.settings.msgLines = s.msgLines || { normal: 3, wide: 10 };
  document.documentElement.style.setProperty('--msg-lines', String(state.settings.msgLines.normal));
  document.documentElement.style.setProperty('--msg-lines-wide', String(state.settings.msgLines.wide));
  document.body.classList.toggle('sb-right', s.sidebarSide === 'right');
  document.body.classList.toggle('pin-centre', s.pinSide === 'centre');
  state.settings.driver = driverMode(s.driver);       // 80-sidebar.js
  paintDrive();
  document.body.classList.toggle('effort-tag', state.settings.effortStyle === 'tag');
  document.body.classList.toggle('effort-color', state.settings.effortStyle === 'color');
  if (!moveMenu.hidden) refreshMoveBars();
}
document.body.classList.add('effort-tag');

// ---------------------------------------------------------------- meta stream
deck.onMeta(meta => applyMeta(meta));
deck.onActivate(id => { if (state.tiles.some(t => t.id === id)) activate(id); });   // a clicked notification toast
// main asks what the trust prompt looks like on a tile's SCREEN right now (see probeTrust in main.js)
// It answers once xterm has parsed everything written to the terminal so far (term.write is asynchronous, and the probe
// comes right behind the output it asks about), from the CURRENT screen only (lib/trustprompt.js screenTrust).
deck.onScreenProbe(({ id, req }) => {
  const r = terms.get(id);
  if (!r) { deck.screenProbeReply({ req, id, unknown: true }); return; }
  r.term.write('', () => {
    const t = r.term, b = t.buffer.active, lines = [];
    for (let i = b.baseY; i < b.baseY + t.rows; i++) { const l = b.getLine(i); lines.push(l ? l.translateToString(true) : ''); }
    const s = TrustPrompt.screenTrust(lines);
    deck.screenProbeReply({ req, id, prompt: s.prompt, onYes: s.onYes, onNo: s.onNo, standing: s.standing, composer: s.composer, odd: s.odd, sig: s.sig });
  });
});

// The pty has drifted from a pane THIS screen drives (meta says so: sizeBy is this kind of screen and there is
// no mirror), e.g. a remote desk's tab was hidden, the office resized the session meanwhile, and the tab is
// back with its panes the size they were — nothing changed here, so nothing was pushed. Put it back, at most
// once per session every 2.5 s (the phone page does the same: reassertSizeIfDrifted).
const reassertAt = new Map();
function reassertDriven() {
  if (typeof visibleIds !== 'function' || !(oneWindow() || document.hasFocus())) return;
  for (const id of visibleIds()) {
    const t = state.tiles.find(x => x.id === id), r = terms.get(id);
    if (!t || !r || t.sizeBy !== DRIVE_ME || mirrorOf(id) || !t.ptySize || zoomHidden(id)) continue;
    const { cols, rows } = r.term;
    if (!(cols > 1 && rows > 1) || (t.ptySize.cols === cols && t.ptySize.rows === rows)) continue;
    if (Date.now() - (reassertAt.get(id) || 0) < 2500) continue;
    reassertAt.set(id, Date.now());
    deck.resize(id, cols, rows);
  }
}
function applyMeta(meta) {
  // the window title (a session's name, or the count of open sessions) is painted by renderTiles below
  state.accounts = meta.accounts; state.tiles = meta.tiles; state.usage = meta.usage; state.now = meta.now;
  measureSidebarMin(state.accounts);   // the sidebar's narrowest follows the tile strip (80-sidebar.js); measured only when the accounts change
  state.asks = Array.isArray(meta.asks) ? meta.asks : [];   // sessions' ask pages waiting on you (49-asks.js)
  state.askLog = Array.isArray(meta.askLog) ? meta.askLog : [];   // the last pages you answered, newest first
  state.groups = Array.isArray(meta.groups) ? meta.groups : [];
  // the connected remote desk and the name it gave, if any: the driver button names it (80-sidebar.js)
  const rdBefore = JSON.stringify(state.remoteDesk || null);
  state.remoteDesk = meta.remoteDesk || null;
  if (JSON.stringify(state.remoteDesk) !== rdBefore) paintDrive();
  state.presence = meta.presence || null;   // where the user was last active, as the hosted sessions read it (lib/presence.js)
  if (meta.settings && (meta.settings.zoomFontSize || 0) !== (state.settings.zoomFontSize || 0)) {
    state.settings.zoomFontSize = meta.settings.zoomFontSize || 0; requestAnimationFrame(fitActive);
  }
  if (meta.settings && meta.settings.fontSize && meta.settings.fontSize !== state.settings.fontSize) {
    state.settings.fontSize = meta.settings.fontSize; applyFontSize(meta.settings.fontSize);
  }
  if (meta.settings && (meta.settings.fontFamily || '') !== (state.settings.fontFamily || '')) {
    state.settings.fontFamily = meta.settings.fontFamily || ''; applyFontFamily(state.settings.fontFamily);
  }
  if (meta.settings) applyUiSettings(meta.settings);
  if (meta.settings && meta.settings.grid) state.grid = meta.settings.grid;
  if (Array.isArray(meta.triggers)) state.triggers = meta.triggers;
  // the user's own prompt files in force, { id: text } (lib/prompts.js; read by 35-groups.js promptText), and the folder
  // they are in (the hint in Settings). A deck of an earlier build sends neither: every prompt is then the built-in.
  state.prompts = meta.prompts && typeof meta.prompts === 'object' ? meta.prompts : null;
  state.promptsDir = typeof meta.promptsDir === 'string' ? meta.promptsDir : '';
  if (typeof paintRestart === 'function') paintRestart(meta.restart, meta.pc);   // 82-restart.js
  // a phone attaching or leaving changes who owns the active terminal's size
  const mirrorSig = JSON.stringify((meta.tiles || []).map(t => [t.id, t.mirror && t.mirror.cols, t.mirror && t.mirror.rows]));
  if (mirrorSig !== lastMirrorSig) {
    lastMirrorSig = mirrorSig;
    // A session whose mirror just went away is one THIS screen now drives (the claim came here, or the screen
    // that drove it left): after the refit, say its size out loud. The fit alone only tells the pty when the
    // terminal's size CHANGES, and it does not when the mirror was never drawn (a window that got no frame
    // while it was minimised) — the pty would then stay at the other screen's size under a pane of ours.
    const now = new Set((meta.tiles || []).filter(t => t.mirror).map(t => t.id));
    const taken = [...mirroredIds].filter(id => !now.has(id));
    mirroredIds = now;
    // On the next frame, or 250 ms on when there is none: a minimised or covered window gets no frames, and
    // the size it now owns must still reach the pty (the same reason redrawTile uses a timer).
    let done = false;
    const run = () => {
      if (done) return; done = true;
      fitActive();
      for (const id of taken) {
        const r = terms.get(id);
        if (r && isVisible(id) && !mirrorOf(id) && (oneWindow() || document.hasFocus()) && r.term.cols > 1 && r.term.rows > 1) deck.resize(id, r.term.cols, r.term.rows);
      }
    };
    requestAnimationFrame(run); setTimeout(run, 250);
  } else reassertDriven();
  state.restoring = !!meta.restoring;
  state.browserOption = !!meta.browserOption;   // the main process takes { browser } on new / refresh / move
  state.auditorRoles = Array.isArray(meta.auditorRoles);   // makeAuditor takes a role: Make… > Auditor, Chat, QB (30-tiles.js auditorItems)
  state.modelOption = !!meta.modelOption;       // ... and { model, effort } on tile:set-model (35-groups.js modelMenuItems)
  state.models = Array.isArray(meta.models) ? meta.models : null;   // the deck's own Claude models (a native deck sends them; 35-groups.js tileModels)
  state.cloudOption = !!meta.cloudOption;       // the main process makes and holds cloud sessions (48-cloud.js)
  // Gemini (agy) tiles (main.js, lib/agy.js): only when agy is installed here; absent keys = no button, nothing else
  state.agyOption = !!meta.agyOption;
  state.agyLabel = meta.agyLabel || 'gm';
  state.agyRemoteControl = meta.agyRemoteControl === true;   // 2026-12-11 (the user, ask r34): what Settings gives; the tile menu's "As in Settings (on|off)"
  state.agyUsage = meta.agyUsage || null;
  // Gemini accounts (other agy installs; lib/agy.js): [{ id, label }], the default install first; one entry = no moves
  state.agyAccounts = Array.isArray(meta.agyAccounts) ? meta.agyAccounts : [];
  // Codex and Grok tiles (a native deck's, core/deck/deck.cpp): offered only when the deck says so; their labels ("cx",
  // "gk" when none). Found = installed here (Settings shows their sections); absent keys = not found, no square.
  state.codexOption = !!meta.codexOption; state.codexLabel = meta.codexLabel || 'cx';
  state.grokOption = !!meta.grokOption; state.grokLabel = meta.grokLabel || 'gk';
  // Codex and Grok accounts (a native deck's, 2026-12-17): [{ id, label }] each (null = a deck of an earlier build, one
  // account); remote control per account as it applies ({ "<provider>:<id>": "on" | "off" }; null = no choice to offer)
  state.codexAccounts = Array.isArray(meta.codexAccounts) ? meta.codexAccounts : null;
  state.grokAccounts = Array.isArray(meta.grokAccounts) ? meta.grokAccounts : null;
  state.accountRemote = meta.accountRemote && typeof meta.accountRemote === 'object' ? meta.accountRemote : null;
  state.agyFound = !!meta.agyFound; state.codexFound = !!meta.codexFound; state.grokFound = !!meta.grokFound;
  // A computer with no Claude Code (release 41, 2026-12-17): the deck says claudeFound false, and the pages show no Claude
  // square, no "New Claude session" row and no move of every session, and say what was found. A deck that sends no such
  // key (every one before release 41, the Electron deck) looks as before: missing = found.
  state.claudeFound = meta.claudeFound !== false;
  state.programsKnown = 'claudeFound' in meta;   // (a deck that looks for the four programs: the found line may speak)
  // every provider and every account of each (lib/providers.js; 2026-12-07): the new-session squares draw from
  // these. A deck of an earlier build sends neither: accountSquares() (40-new-tile.js) then makes them from the keys above.
  state.providers = Array.isArray(meta.providers) ? meta.providers : [];
  state.allAccounts = Array.isArray(meta.allAccounts) ? meta.allAccounts : null;
  // only a PUBLIC native build sends meta.edition ({ name }: core/deck/edition.hpp); this deck and the owner's native one send none
  state.edition = meta.edition && typeof meta.edition === 'object' ? meta.edition : null;
  // ... whose { moveAll: false } hides the move-every-session button (and its palette item, 88-palette.js); so does a
  // computer with no Claude (moves are between Claude accounts)
  { const off = !!(state.edition && state.edition.moveAll === false) || !state.claudeFound, b = document.getElementById('moveall-btn');
    if (b) b.style.display = off ? 'none' : '';
    if (off && !moveMenu.hidden) moveMenu.hidden = true; }
  if (meta.settings && meta.settings.cwd) state.settings.cwd = meta.settings.cwd;   // the cloud dialog's first folder
  const ids = new Set(meta.tiles.map(t => t.id));
  let created = false;
  for (const t of meta.tiles) if (!terms.has(t.id)) { createTerm(t.id); created = true; }
  for (const id of [...terms.keys()]) if (!ids.has(id)) disposeTerm(id);
  // a tile arriving late (the staggered restore) may already have a place in the layout: paint it.
  // Pruning waits until the restore is over, or a pane whose tile has not spawned yet would be dropped.
  if (created && !Layout.isEmpty(state.layout)) applyLayout();
  if (!state.restoring) pruneLayout();
  if (!state.active || !ids.has(state.active)) {
    // the selected tile is gone. In a layout, select a remaining pane. With no layout, only the PRIMARY
    // window falls back to the top sidebar tile (legacy full-bleed); a secondary window is layout-only, so
    // it stays empty rather than auto-placing a tile the user never dropped there (25-layout.js).
    const first = !Layout.isEmpty(state.layout) ? state.tiles.find(t => t.id === placedIds()[0])
      : ((state.windowIndex || 0) === 0 ? meta.tiles[0] : null);
    if (first) activate(first.id); else { state.active = null; applyLayout(); }
  } else {
    const r = terms.get(state.active); if (r && !r.wrap.classList.contains('active')) activate(state.active);
  }
  renderNewTile();
  renderTiles();
  if (!moveMenu.hidden) refreshMoveBars();
}
