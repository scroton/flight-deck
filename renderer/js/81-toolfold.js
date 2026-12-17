'use strict';
/* global showCtxMenu, state */
// The narrow sidebar's "..." menu (C10 / D1 of the three-deck audit, decided "as native": windows/src/ui.hpp toolHideNames,
// sidebar.cpp tools()). When the bottom row is too narrow for its icons they LEAVE it, one by one, in the person's hide
// order (2026-12-08: "an order of which icons to hide when the pane is made smaller; it doesn't change its order in
// the pane, but it is the order in which they disappear"), and a "..." button lists them. The row's own order is never
// touched; collapse, Settings and "..." never go. The order is settings.toolHideOrder (short words), Settings -> Tiles.
const TOOL_HIDE = [['sendmany-btn', 'send', 'Send to sessions'], ['moveall-btn', 'move', 'Move sessions'], ['drive-btn', 'drive', 'Who drives the size'],
  ['restart-btn', 'restart', 'Restart when quiet'], ['groups-btn', 'groups', 'Groups'], ['msgs-btn', 'messages', 'Messages'], ['bars-btn', 'bars', 'Usage bars'], ['search-btn', 'search', 'Search']];
// every icon exactly once: the words given first, in their order (unknown ones and repeats dropped), then the rest
function toolHideOrder(given) {
  const words = TOOL_HIDE.map(x => x[1]), out = [];
  for (const w of Array.isArray(given) ? given : []) if (words.includes(w) && !out.includes(w)) out.push(w);
  for (const w of words) if (!out.includes(w)) out.push(w);
  return out;
}
function foldTools() {
  const row = document.getElementById('sb-tools'), more = document.getElementById('more-btn');
  if (!row || !more) return;
  const order = toolHideOrder(state.settings && state.settings.toolHideOrder).map(w => TOOL_HIDE.find(x => x[1] === w));
  for (const [id] of TOOL_HIDE) { const b = document.getElementById(id); if (b) b.classList.remove('folded'); }
  more.hidden = true;
  const over = () => row.scrollWidth > row.clientWidth + 1;
  if (!over()) return;
  more.hidden = false;
  for (const [id] of order) {
    if (!over()) break;
    const b = document.getElementById(id);
    if (b && !b.hidden && getComputedStyle(b).display !== 'none') b.classList.add('folded');
  }
}
function openMoreMenu(ev) {
  const items = [];
  for (const [id, , label] of TOOL_HIDE) {
    const b = document.getElementById(id);
    if (b && b.classList.contains('folded')) items.push({ label: b.title ? `${label}` : label, title: b.title || '', run: () => b.click() });
  }
  if (items.length) showCtxMenu(ev, items);
}
(() => {
  const more = document.getElementById('more-btn'), row = document.getElementById('sb-tools');
  if (!more || !row) return;
  more.addEventListener('click', ev => { ev.stopPropagation(); openMoreMenu(ev); });
  if (typeof ResizeObserver === 'function') new ResizeObserver(() => foldTools()).observe(row);
  window.addEventListener('resize', foldTools);
})();
