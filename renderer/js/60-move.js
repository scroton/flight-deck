'use strict';
/* global Terminal, FitAddon, WebglAddon, deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- move every session (button left of the gear)
const moveMenu = $('#moveall-menu');
// Gemini accounts join the two lists when there are two or more (2026-12-09): a Gemini conversation moves between
// agy installs (main.js moveAgyTile), never to a Claude account. Their ids go as "g:<id>", as Send to several names
// them, and "as" lists only the accounts of the provider picked on top.
const moveGem = id => typeof id === 'string' && id.startsWith('g:');
function moveAccts() {
  const g = state.agyAccounts || [];
  return [...state.accounts.map(a => ({ id: a.id, label: a.label })), ...(g.length > 1 ? g.map(a => ({ id: `g:${a.id}`, label: a.label })) : [])];
}
const moveTilesOf = id => state.tiles.filter(t => (moveGem(id) ? t.kind === 'agy' && (t.agyAccount || 'default') === id.slice(2) : t.kind === 'claude' && t.account === id));
const moveLabel = id => { const a = moveAccts().find(x => x.id === id); return a ? a.label : acctLabel(id); };
function fillMoveTo() {
  const from = $('#move-from').value, to = $('#move-to'), was = to.value; to.innerHTML = '';
  for (const a of moveAccts().filter(x => moveGem(x.id) === moveGem(from))) { const o = document.createElement('option'); o.value = a.id; o.textContent = a.label; to.appendChild(o); }
  if ([...to.options].some(o => o.value === was) && moveGem(was) === moveGem(from)) to.value = was;
  else { const other = [...to.options].find(o => o.value !== from); if (other) to.value = other.value; }
}
function openMoveMenu() {
  const counts = {}; for (const t of state.tiles) if (t.kind === 'claude') counts[t.account] = (counts[t.account] || 0) + 1;
  const from = $('#move-from'), to = $('#move-to'); from.innerHTML = ''; to.innerHTML = '';
  for (const a of moveAccts()) {
    const o1 = document.createElement('option'); o1.value = a.id; o1.textContent = `${a.label} (${moveTilesOf(a.id).length})`; from.appendChild(o1);
  }
  // default: the account with the most open tiles → the first other account
  const busiest = Object.entries(counts).sort((x, y) => y[1] - x[1])[0];
  if (busiest) from.value = busiest[0];
  fillMoveTo();
  $('#move-continue').checked = localStorage.getItem('deck.movecontinue') === '1';   // ships off: it types into sessions
  $('#move-advanced').checked = localStorage.getItem('deck.moveadvanced') === '1';
  $('#move-all-confirm').textContent = '';
  refreshMoveBars();
  renderMovePick();
  syncMoveMode();
  moveMenu.hidden = false;
  requestAnimationFrame(fitMenuTitle);
}
// advanced: list the source account's sessions with checkboxes (title, recent message under it, ticked by default)
function renderMovePick() {
  const box = $('#move-pick'), on = $('#move-advanced').checked, from = $('#move-from').value;
  box.hidden = !on;
  if (!on) return;
  const keep = new Map([...box.querySelectorAll('input[type=checkbox]')].map(i => [i.dataset.id, i.checked]));
  box.innerHTML = '';
  const list = moveTilesOf(from);
  if (!list.length) { const d = document.createElement('div'); d.className = 'hint'; d.textContent = 'No sessions in this account.'; box.appendChild(d); return; }
  for (const t of list) {
    const row = document.createElement('label'); row.className = 'pick-row';
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.dataset.id = t.id; cb.checked = keep.has(t.id) ? keep.get(t.id) : true;
    row.classList.toggle('sel', cb.checked);
    cb.addEventListener('change', () => row.classList.toggle('sel', cb.checked));
    const body = document.createElement('div'); body.className = 'pk-body';
    const title = document.createElement('div'); title.className = 'pk-title'; title.textContent = t.title || 'New session';
    body.appendChild(title);
    if (t.lastText) { const m = document.createElement('div'); m.className = 'pk-msg'; m.textContent = t.lastText.replace(/\r/g, '').split('\n').map(l => l.trimEnd()).filter(l => l.trim()).join('\n'); body.appendChild(m); }
    if (t.lastText && /spend limit|usage limit|rate limit|limit resets|\/usage-credits|hit your/i.test(t.lastText)) { const u = document.createElement('div'); u.className = 'pk-usage'; u.textContent = 'usage notice'; body.appendChild(u); }
    row.append(cb, body); box.appendChild(row);
  }
}
$('#move-advanced').addEventListener('change', ev => { localStorage.setItem('deck.moveadvanced', ev.target.checked ? '1' : '0'); renderMovePick(); syncMoveMode(); });
// "all" / "these" buttons drive the hidden advanced checkbox
function syncMoveMode() { const these = $('#move-advanced').checked; $('#move-mode-all').classList.toggle('on', !these); $('#move-mode-these').classList.toggle('on', these); }
$('#move-mode-all').addEventListener('click', ev => { ev.stopPropagation(); const a = $('#move-advanced'); a.checked = false; a.dispatchEvent(new Event('change')); });
$('#move-mode-these').addEventListener('click', ev => { ev.stopPropagation(); const a = $('#move-advanced'); a.checked = true; a.dispatchEvent(new Event('change')); });
function fitMenuTitle() {
  const el = $('#moveall-menu .menu-title'); let size = 12; el.style.fontSize = `${size}px`;
  let guard = 0; while (el.scrollWidth > el.clientWidth && size > 8 && guard++ < 20) { size -= 0.5; el.style.fontSize = `${size}px`; }
}
$('#move-from').addEventListener('change', () => { fillMoveTo(); renderMovePick(); });
function pickedIds() { return $('#move-advanced').checked ? [...document.querySelectorAll('#move-pick input[type=checkbox]:checked')].map(i => i.dataset.id) : null; }
function refreshMoveBars() {
  for (const [sel, box] of [['#move-from', '#move-from-bars'], ['#move-to', '#move-to-bars']]) {
    const b = $(box); const id = $(sel).value;
    b.hidden = moveGem(id);   // the bars are a Claude account's
    if (b.hidden) continue;
    if (!b.firstElementChild) b.innerHTML = BARS_HTML;
    const hasFable = !!(state.usage[id] && (state.usage[id].scoped || []).some(x => /fable/i.test(x.model)));
    applyBars(b, id, { fable: hasFable });
  }
}
$('#move-from').addEventListener('change', refreshMoveBars);
$('#move-to').addEventListener('change', refreshMoveBars);
$('#moveall-btn').addEventListener('click', ev => { ev.stopPropagation(); if (moveMenu.hidden) openMoveMenu(); else moveMenu.hidden = true; });
document.addEventListener('click', ev => { if (!ev.target.closest('#moveall-menu, #moveall-btn')) moveMenu.hidden = true; });
$('#move-continue').addEventListener('change', ev => localStorage.setItem('deck.movecontinue', ev.target.checked ? '1' : '0'));
$('#move-all-btn').addEventListener('click', async ev => {
  ev.stopPropagation();
  const from = $('#move-from').value, to = $('#move-to').value, box = $('#move-all-confirm');
  const cont = $('#move-continue').checked;
  const only = pickedIds();                       // null = every session of the account
  const n = only ? only.length : moveTilesOf(from).length;
  if (from === to) { box.textContent = 'Pick two different accounts.'; return; }
  if (moveGem(from) !== moveGem(to)) { box.textContent = 'Pick two accounts of the same provider.'; return; }
  if (!n) { box.textContent = only ? 'No sessions ticked.' : `No ${moveLabel(from)} sessions are open here.`; return; }
  box.innerHTML = '';
  const q = document.createElement('span'); q.textContent = `Move ${n} ${moveLabel(from)} session${n === 1 ? '' : 's'} to ${moveLabel(to)}? Busy ones lose the turn in progress. `;
  const yes = document.createElement('button'); yes.textContent = 'Move them'; yes.className = 'danger';
  const no = document.createElement('button'); no.textContent = 'Cancel';
  yes.addEventListener('click', async ev2 => {
    ev2.stopPropagation(); box.textContent = 'Moving…';
    try {
      const r = await deck.moveAll(from, to, cont, only);
      box.textContent = `Moved ${r.moved}.` + (cont && r.usageSessions ? ` "continue" queued for ${r.usageSessions}.` : '') + (r.errors.length ? ` Failed: ${r.errors.join('; ')}` : '');
    } catch (e) { box.textContent = `Failed: ${e.message || e}`; }
  });
  no.addEventListener('click', ev2 => { ev2.stopPropagation(); box.textContent = ''; });
  box.append(q, yes, no);
});

