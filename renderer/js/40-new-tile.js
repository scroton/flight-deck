'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- the "new" tile at the bottom
// One square per account of every provider (lib/providers.js allAccounts, the meta's `allAccounts`), each in its
// provider's colours (the meta's `providers`: a solid darker colour with white letters; 2026-12-07: "can we
// change these to be darker", then "B, solid colours with white letters"). A deck of an earlier build sends neither key: the same list is made
// here from what it does send (its Claude accounts, then the one Gemini button).
// Codex and Grok (a native deck's, 2026-12-17): one square each after the rest, where the deck offers them (meta
// codexOption, grokOption: installed here, switched on), in their own colours (style.css .ag-codex / .ag-grok), as the
// Windows shell adds them (windows/src/sidebar.cpp layoutAccts). A computer with no Claude (meta claudeFound false): no
// Claude square at all.
function accountSquares() {
  let out;
  if (Array.isArray(state.allAccounts)) out = state.allAccounts.slice();
  else {
    out = state.accounts.map(a => ({ provider: 'claude', id: a.id, label: a.label, title: `New Claude session in ${a.email || a.id}` }));
    if (state.agyOption) out.push({ provider: 'gemini', id: 'default', label: state.agyLabel, title: 'New Gemini session (agy)' });
  }
  if (state.claudeFound === false) out = out.filter(sq => sq.provider !== 'claude');
  for (const k of ['codex', 'grok']) {
    if (out.some(sq => sq.provider === k)) continue;   // (a deck that lists them there itself)
    if (k === 'codex' ? state.codexOption : state.grokOption) out.push({ provider: k, id: k, label: agentLabel(k), title: k === 'codex' ? 'New Codex session' : 'New Grok session' });
  }
  return out;
}
// The line a computer missing any of the four programs gets under the squares: what the deck found here and what it did
// not (meta claudeFound, agyFound, codexFound, grokFound), so an empty row of squares is never the whole story. '' = say
// nothing (all four here, or a deck of an earlier build that sends no claudeFound). The text and the condition are the
// native deck's (windows/src/sidebar.cpp foundLine; decided 2026-12-17: "as native").
function foundLine() {
  if (!state.programsKnown) return '';
  const all = [['Claude', state.claudeFound !== false], ['Gemini', !!state.agyFound], ['Codex', !!state.codexFound], ['Grok', !!state.grokFound]];
  const yes = all.filter(x => x[1]).map(x => x[0]), no = all.filter(x => !x[1]).map(x => x[0]);
  if (!no.length) return '';
  if (!yes.length) return 'No AI program found (Claude, Gemini, Codex, Grok): install one, or give its path in Settings > Providers';
  return `Found: ${yes.join(', ')}. Not found: ${no.join(', ')}`;
}
const SQUARE_KIND = { claude: 'claude', gemini: 'agy', codex: 'codex', grok: 'grok' };   // a square's provider -> the tile kind its colours are under
function renderNewTile() {
  const all = accountSquares(), found = foundLine();
  const sig = JSON.stringify([all.map(a => [a.provider, a.id, a.label]), (state.providers || []).map(p => [p.id, p.colour]), found]);
  if (sig === acctSig) return;
  acctSig = sig;
  newAccts.innerHTML = '';
  let line = newTile.querySelector('.new-found');
  if (found && !line) { line = document.createElement('div'); line.className = 'new-found'; newAccts.after(line); }
  if (line) { line.hidden = !found; line.textContent = found; }
  for (const sq of all) {
    const b = document.createElement('button');
    b.textContent = sq.label; b.title = sq.title || ''; b.dataset.provider = sq.provider; b.dataset.account = sq.id;
    const p = (state.providers || []).find(x => x.id === sq.provider);
    if (p && p.colour) for (const k of ['fill', 'border', 'text', 'hover']) if (p.colour[k]) b.style.setProperty(`--sq-${k}`, p.colour[k]);
    const tone = SQUARE_KIND[sq.provider] ? ` ag-${SQUARE_KIND[sq.provider]}` : '';
    if (sq.provider === 'gemini') {
      // Gemini (agy): a square for the install the deck found, and one for each other Gemini account (another install)
      b.className = 'agy-new' + tone;
      b.addEventListener('click', ev => { ev.stopPropagation(); newAgyTile(sq.id); });
      remoteSquareMenu(b, 'gemini', sq, on => newAgyTile(sq.id, { remoteControl: on }));
      newAccts.appendChild(b);
      continue;
    }
    if (sq.provider === 'codex' || sq.provider === 'grok') {
      // one square per account (a native deck's allAccounts, 2026-12-17): the click names it; the fallback square of a
      // deck of an earlier build has the kind as its id, which that deck does not read
      b.className = `${sq.provider}-new${tone}`;
      const listed = Array.isArray(sq.provider === 'codex' ? state.codexAccounts : state.grokAccounts);
      b.addEventListener('click', ev => { ev.stopPropagation(); newAgentTile(sq.provider, listed ? sq.id : ''); });
      if (sq.provider === 'grok') remoteSquareMenu(b, 'grok', sq, on => newAgentTile('grok', listed ? sq.id : '', { remoteControl: on }));
      newAccts.appendChild(b);
      continue;
    }
    b.className = tone.trim();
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
      for (const on of remoteNewChoices('claude', a.id)) items.push({ label: `New ${a.label} session ${remoteWords(on)}`, run: async () => { const id = await deck.newTile({ kind: 'claude', account: a.id, remoteControl: on }); createTerm(id); placeNew(id); } });
      if (items.length) showCtxMenu(ev, items);
    });
    newAccts.appendChild(b);
  }
}
// a new Gemini session on one Gemini account (none, or 'default' = the install the deck found); `more`: { remoteControl }
async function newAgyTile(account, more = {}) {
  try { const id = await deck.newTile({ kind: 'agy', ...(account && account !== 'default' ? { agyAccount: account } : {}), ...more }); createTerm(id); placeNew(id); }
  catch (e) { console.error('new Gemini tile:', e); }
}
// a new Codex or Grok session on one of its accounts (codexAccount / grokAccount; none named: the deck takes the only one,
// else the one in the program's own folder); `more`: { remoteControl }
async function newAgentTile(kind, account, more = {}) {
  try { const id = await deck.newTile({ kind, ...(account ? { [`${kind}Account`]: account } : {}), ...more }); createTerm(id); placeNew(id); }
  catch (e) { console.error(`new ${kind} tile:`, e); }
}
// a Gemini or Grok square's right-click: a new session with / without remote control where that differs from its account's
// (30-tiles.js remoteNewChoices; 2026-12-17)
function remoteSquareMenu(b, provider, sq, go) {
  const id = provider === 'gemini' && (sq.id === 'default' || !sq.id) && (state.agyAccounts || [])[0] ? state.agyAccounts[0].id : sq.id;
  b.addEventListener('contextmenu', ev => {
    const choices = remoteNewChoices(provider, id);
    if (!choices.length) return;
    ev.preventDefault(); ev.stopPropagation();
    showCtxMenu(ev, choices.map(on => ({ label: `New ${sq.label} session ${remoteWords(on)}`, run: () => go(on) })));
  });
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
