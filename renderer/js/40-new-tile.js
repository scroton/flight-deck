'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- the "new" tile at the bottom
// One square per account of every provider (lib/providers.js allAccounts, the meta's `allAccounts`), each in its
// provider's colours (the meta's `providers`: a solid darker colour with white letters; 2026-12-07: "can we
// change these to be darker", then "B, solid colours with white letters"). A deck of an earlier build sends neither key: the same list is made
// here from what it does send (its Claude accounts, then the one Gemini button).
function accountSquares() {
  if (Array.isArray(state.allAccounts)) return state.allAccounts;
  const out = state.accounts.map(a => ({ provider: 'claude', id: a.id, label: a.label, title: `New Claude session in ${a.email || a.id}` }));
  if (state.agyOption) out.push({ provider: 'gemini', id: 'default', label: state.agyLabel, title: 'New Gemini session (agy)' });
  return out;
}
function renderNewTile() {
  const all = accountSquares();
  const sig = JSON.stringify([all.map(a => [a.provider, a.id, a.label]), (state.providers || []).map(p => [p.id, p.colour])]);
  if (sig === acctSig) return;
  acctSig = sig;
  newAccts.innerHTML = '';
  for (const sq of all) {
    const b = document.createElement('button');
    b.textContent = sq.label; b.title = sq.title || ''; b.dataset.provider = sq.provider; b.dataset.account = sq.id;
    const p = (state.providers || []).find(x => x.id === sq.provider);
    if (p && p.colour) for (const k of ['fill', 'border', 'text', 'hover']) if (p.colour[k]) b.style.setProperty(`--sq-${k}`, p.colour[k]);
    if (sq.provider === 'gemini') {
      // Gemini (agy): a square for the install the deck found, and one for each other Gemini account (another install)
      b.className = 'agy-new';
      b.addEventListener('click', ev => { ev.stopPropagation(); newAgyTile(sq.id); });
      newAccts.appendChild(b);
      continue;
    }
    const a = state.accounts.find(x => x.id === sq.id) || { id: sq.id, label: sq.label };
    b.addEventListener('click', async ev => { ev.stopPropagation(); const id = await deck.newTile({ kind: 'claude', account: a.id }); createTerm(id); placeNew(id); });
    // right-click: the same new session with Claude in Chrome on (`--chrome`; see browserMenu in 30-tiles.js),
    // or in a deck window of its own, or a cloud session of this account (48-cloud.js: the task first, then a
    // tile that is its claude.ai page)
    b.addEventListener('contextmenu', ev => {
      ev.preventDefault(); ev.stopPropagation();
      const items = [];
      if (state.browserOption) items.push({ label: `New ${a.label} session with the browser`, run: async () => { const id = await deck.newTile({ kind: 'claude', account: a.id, browser: true }); createTerm(id); placeNew(id); } });
      items.push({ label: `New ${a.label} session in a new window`, run: () => newSessionInNewWindow(a) });
      if (state.cloudOption) items.push({ label: `New ${a.label} cloud session…`, run: () => openCloudDialog(a) });
      if (items.length) showCtxMenu(ev, items);
    });
    newAccts.appendChild(b);
  }
}
// a new Gemini session on one Gemini account (none, or 'default' = the install the deck found)
async function newAgyTile(account) {
  try { const id = await deck.newTile({ kind: 'agy', ...(account && account !== 'default' ? { agyAccount: account } : {}) }); createTerm(id); placeNew(id); }
  catch (e) { console.error('new Gemini tile:', e); }
}
// 2026-10-21: a new session straight into a new deck window, filling it. window:open (main.js) is the
// drag-out path: it sizes the window at 80% of this one and takes x/y as the grab point, 40/20 inside its
// top-left corner, so this puts the window 10% in from this one's corner, on the same screen. Where no window
// can open (the browser desk answers null) the session is placed here instead.
async function newSessionInNewWindow(a) {
  const id = await deck.newTile({ kind: 'claude', account: a.id });
  createTerm(id);
  const opened = await openInNewWindow(id, screenX + outerWidth * 0.1 + 40, screenY + outerHeight * 0.1 + 20);
  if (opened == null) placeNew(id);
}
newTile.addEventListener('click', async ev => {
  if (ev.target.closest('button')) return;
  const id = await deck.newTile({ kind: 'shell' }); createTerm(id); placeNew(id);
});
