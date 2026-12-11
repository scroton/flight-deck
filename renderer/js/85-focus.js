'use strict';
/* global deck */
// The deck has a two-state focus model: the keyboard belongs to the deck's CHROME (sidebar, buttons,
// nothing in particular) until Enter or Space hands it to the shown terminal, and from then on every key
// is the terminal's until focus leaves it again. Everything keyed on that split lives here, and every
// key that depends on it asks the same gate:
//
//   Enter / Space   chrome -> put the cursor in the shown terminal
//   Up / Down       chrome, sidebar open, a tile selected -> previous / next tile        (F7)
//   1 … 9           the same gate -> the cell chord (25-layout.js)                       (F2, R2)
//   Q W E R / A S D F / Z X C V   the same gate, grids over nine cells only -> the same chord
//   Alt+digit       no gate: the same chord from anywhere, the terminal included (digits only)
//
// The gate is the whole feature. In the terminal the arrows are Claude Code's history navigation and the
// digits are text; a gate that leaks lets the deck eat keys the user meant for the session. Anything that
// wants a chrome-only key reuses `chromeHasKeyboard` / `tileKeysLive` rather than writing a second guard.

// A panel that owns the keyboard is open: settings, the move menu, elsewhere/past, search, the palette.
function panelOpen() {
  const open = id => { const el = document.getElementById(id); return el && !el.hidden; };
  return open('settings') || open('moveall-menu') || open('sendmany-menu') || open('pull-menu') || open('search-pane') || open('palette');
}
// Does the deck's chrome hold the keyboard for this event? False when focus is in a control (a rename
// box, the hold form, a button), inside a terminal, or a panel is open.
function chromeHasKeyboard(target) {
  const t = target;
  const tag = ((t && t.tagName) || '').toLowerCase();
  if (['input', 'textarea', 'select', 'button', 'a', 'label'].includes(tag) || (t && t.isContentEditable)) return false;
  if (t && t.closest && t.closest('.xterm')) return false;
  if (panelOpen()) return false;
  if (typeof askOpen === 'function' && askOpen()) return false;   // an ask screen is over the grid: no key places or steps a tile behind it
  return true;
}
// R2's gate, shared by F7's arrows and F2's digits: chrome has the keyboard AND the sidebar is open AND
// a tile is selected. With the sidebar collapsed there is nothing to step through or place.
function tileKeysLive(target) {
  return chromeHasKeyboard(target) && !sidebar.hidden && !!state.active;
}

window.addEventListener('keydown', ev => {
  // With Alt the chord works from ANYWHERE, the terminal included (2026-09-08: selecting a tile puts
  // the cursor in its terminal, so bare digits there are text for Claude Code, never a placement). By
  // physical key: with Alt down a Mac reports the Option glyph, not the digit. Before the modifier bail-out.
  if (ev.altKey && !ev.ctrlKey && !ev.metaKey && !ev.shiftKey && /^Digit[1-9]$/.test(ev.code)) {
    if (ev.repeat) return;
    ev.preventDefault();
    chordDown(ev.code, Number(ev.code.slice(5)));
    return;
  }
  if (ev.ctrlKey || ev.altKey || ev.metaKey) return;
  if (ev.key === 'Enter' || ev.key === ' ') {
    if (!chromeHasKeyboard(ev.target)) return;
    const r = state.active && terms.get(state.active);
    if (!r) return;
    ev.preventDefault();
    // the keys go to the session: the asks tile is no longer the selection (not while an ask screen is over the
    // terminals - 49-asks.js hands the focus straight back to it)
    if (typeof asksBlur === 'function' && !(typeof askOpen === 'function' && askOpen())) asksBlur();
    r.term.focus();
    return;
  }
  // F7: Up / Down step tiles in sidebar order, wrapping — the same step F11 / F12 make from any focus.
  // preventDefault, or the arrow also scrolls the sidebar under the tile that activate() just scrolled
  // into view.
  if (ev.key === 'ArrowUp' || ev.key === 'ArrowDown') {
    if (ev.shiftKey || !tileKeysLive(ev.target)) return;
    ev.preventDefault();
    stepTile(ev.key === 'ArrowUp' ? -1 : 1);
    return;
  }
  // F2 / R2: bare digits place the selected tile — held together they make a half or the whole window.
  // Gated per key on the way down; the release side is in 25-layout.js. Auto-repeat is not a new press.
  if (/^[1-9]$/.test(ev.key)) {
    if (ev.repeat || ev.shiftKey || !tileKeysLive(ev.target)) return;
    ev.preventDefault();
    chordDown(`Digit${ev.key}`, Number(ev.key));
    return;
  }
  // On a grid of more than nine cells the letter block under the digits joins the chord, by physical key
  // (25-layout.js letterCell). Same gate as the digits; a letter outside the grid is left alone.
  const lc = letterCell(ev.code);
  if (lc) {
    if (ev.repeat || ev.shiftKey || !tileKeysLive(ev.target)) return;
    ev.preventDefault();
    chordDown(ev.code, lc);
  }
}, true);

// ---- A tap of Shift alone is another zoom key (Settings > Layout, off by default; 2026-12-09: "the single
// press and the guards, but not double tapped"). The rule is 84-shifttap.js (one function per event, tested against
// the vectors the native shell's copy is tested with); this is only what the page knows about the moment:
//   - any other key, a mouse button, the wheel or the window losing the keyboard ends a press in progress;
//   - so does a key the page never sees: F5 F6 F7 F9 F11 F12 and the palette's chord are taken by the main process
//     (before-input-event; in a browser by bridge.js, at capture), and only what they DO arrives here, as the deck's
//     view events. Without that, Shift+F6 zoomed twice;
//   - Ctrl / Alt / Cmd held, both Shift keys, a mouse button held: never a tap;
//   - not in a text box (xterm's own hidden textarea is the terminal, not a text box), not with a panel or a menu
//     open, not while a tile is being picked for a connection or an input method composes, not on a touch device (a
//     phone keyboard's Shift is a key of its own);
//   - keys typed inside an ask page or a cloud page never arrive here (they are other documents): no tap there.
// A tap acts a moment after the RELEASE (ShiftTap.SETTLE_MS), unless a key or a button goes down in that moment,
// and then as the zoom key does: a walk is committed first, an open ask screen closes, else the selected pane zooms
// or the grid comes back (25-layout.js zoomKey).
const shiftTap = ShiftTap.make();
let shiftSides = 0, mouseButtons = 0, shiftTapTimer = 0;   // which Shift keys are down (1 left, 2 right); the mouse buttons held; a tap waiting out its quiet moment
function shiftTapBlocked(ev) {
  if (state.settings.shiftTapZoom !== true) return true;
  if (ev.isComposing) return true;
  if (window.matchMedia && window.matchMedia('(pointer: coarse)').matches) return true;
  if (typeof connectPick !== 'undefined' && connectPick) return true;
  const t = ev.target, tag = ((t && t.tagName) || '').toLowerCase();
  const inTerminal = !!(t && t.closest && t.closest('.xterm'));
  if (!inTerminal && (['input', 'textarea', 'select'].includes(tag) || (t && t.isContentEditable))) return true;
  if (panelOpen() || document.querySelector('.ctx-menu')) return true;
  return false;
}
const shiftTapFlags = ev => ({ repeat: ev.repeat, mods: ev.ctrlKey || ev.altKey || ev.metaKey, both: shiftSides === 3, mouse: mouseButtons > 0, blocked: shiftTapBlocked(ev) });
const shiftTapDropWaiting = () => { if (shiftTapTimer) { clearTimeout(shiftTapTimer); shiftTapTimer = 0; } };
// something else happened: a press in progress is no tap, and a tap waiting out its quiet moment is dropped
function shiftTapStop() { ShiftTap.cancel(shiftTap); shiftTapDropWaiting(); }
window.addEventListener('keydown', ev => {
  if (ev.key !== 'Shift') { shiftTapStop(); return; }
  shiftTapDropWaiting();
  const side = ev.location === 2 ? 2 : 1;
  if (!ev.repeat && (shiftSides & side)) shiftSides = 0;     // its release never arrived (Windows drops one when both were down)
  shiftSides |= side;
  ShiftTap.down(shiftTap, performance.now(), shiftTapFlags(ev));
}, true);
window.addEventListener('keyup', ev => {
  if (ev.key !== 'Shift') return;
  const f = shiftTapFlags(ev);
  shiftSides = ev.shiftKey ? shiftSides & ~(ev.location === 2 ? 2 : 1) : 0;
  if (!ShiftTap.up(shiftTap, performance.now(), f)) return;
  ev.preventDefault();
  shiftTapDropWaiting();
  shiftTapTimer = setTimeout(() => {
    shiftTapTimer = 0;
    console.info('[key] a tap of Shift: the zoom key');
    if (typeof stepPreviewCommit === 'function') stepPreviewCommit();   // as any key that is not a step does (25-layout.js)
    zoomKey();
  }, ShiftTap.SETTLE_MS);
}, true);
for (const type of ['mousedown', 'mouseup']) window.addEventListener(type, ev => { mouseButtons = ev.buttons; shiftTapStop(); }, true);
for (const type of ['dragend', 'drop']) window.addEventListener(type, () => { mouseButtons = 0; }, true);   // a drag ends with no mouseup
window.addEventListener('wheel', () => shiftTapStop(), { capture: true, passive: true });
window.addEventListener('blur', () => { shiftTapStop(); shiftSides = 0; mouseButtons = 0; });
for (const name of ['onRedraw', 'onZoom', 'onAsks', 'onTileStep', 'onPalette', 'onSidebarToggle', 'onSettingsToggle']) {
  if (typeof deck[name] === 'function') deck[name](() => shiftTapStop());   // a key the page never saw did this
}
