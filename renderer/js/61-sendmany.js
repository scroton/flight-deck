'use strict';
/* global deck */
// Classic scripts share one global scope; load order = the numeric prefix (see index.html).
// ---------------------------------------------------------------- send one thing to several sessions (feat/send-many)
// 2026-12-07: "some method (like the mass switching) to send the prompts to multiple sessions (compact, pause, resume,
// any others that make sense for multiple at once)". The panel sits beside the move-all one (60-move.js) and only LOOPS over
// the per-tile calls the tile's own menu makes (35-groups.js prepCompactItems and End session, 30-tiles.js pauseItems, the Special prompt):
// each ticked tile gets its own call, so a RESUME names that tile's own pause file (the deck fills it in per tile).
// Make auditor / children, Connect, models and moves are not here on purpose.
const sendMenu = $('#sendmany-menu');
const SM_ACTIONS = [
  ['compact', 'Prepare for compaction'], ['end', 'End session'], ['pause', 'Pause'], ['pauseRestart', 'Pause until restart'],
  ['resume', 'Resume'], ['prompt', 'A prompt of my own'],
];
const sm = { action: 'compact', sub: {}, want: new Set(), result: null, busy: false };
// the sub-choices of each action, from the tile menu's own lists: [value, label, tooltip]
function smSubs(action) {
  if (action === 'compact') return PREP_COMPACT_VARIANTS.map(([label, variant, title]) => [variant, label, title]);
  if (action === 'pause') return PAUSE_KINDS.map(k => [k.kind, k.label, `Pause for ${k.for}: Esc, then the PAUSE prompt`]);
  if (action === 'pauseRestart') return PAUSE_RESTARTS.map(k => [k.kind, k.label, `Pause for ${k.for}; resumed by itself at the next deck start`]);
  if (action === 'resume') return PAUSE_KINDS.map(k => [k.kind, k.resume, `Resume ${k.after}: when its turn ends`]);
  return [];
}
const smSub = () => { const l = smSubs(sm.action); return l.some(s => s[0] === sm.sub[sm.action]) ? sm.sub[sm.action] : (l[0] ? l[0][0] : null); };
const smActionLabel = () => SM_ACTIONS.find(a => a[0] === sm.action)[1];
// what is sent, in words ("Prepare for compaction (Park)")
function smWhat() {
  const s = smSubs(sm.action).find(x => x[0] === smSub());
  return sm.action === 'prompt' ? 'your prompt' : s ? `${smActionLabel()}: ${s[1]}` : smActionLabel();   // End session has no sub-choice
}
// Can this tile take the chosen action? The SAME conditions as its right-click menu; '' = yes, else the reason.
function smWhy(t) {
  if (t.kind === 'cloud') return 'a cloud session';
  if (sm.action === 'prompt') {   // a Codex or Grok tile takes a prompt of one's own too (2026-12-17; windows/src/app.cpp smWhy)
    if (t.kind !== 'claude' && t.kind !== 'agy' && t.kind !== 'codex' && t.kind !== 'grok') return 'not a Claude, Gemini, Codex or Grok session';
    return t.exited ? 'the session has exited' : '';
  }
  const pauseAct = sm.action === 'pause' || sm.action === 'pauseRestart' || sm.action === 'resume';   // these reach a Gemini tile too (2026-12-08)
  // ...and so do Prepare for compaction and End session, with Gemini's own texts (2026-12-09), each row only where a Gemini
  // tile has a text for it: the chosen variant's, or End session's (2026-12-16; 35-groups.js tileHasPrep / tileHasEnd)
  const lifeAct = sm.action === 'compact' || sm.action === 'end';
  const has = kind => typeof tileHasPrep === 'function' && (sm.action === 'compact' ? tileHasPrep({ kind }, smSub()) : sm.action === 'end' && tileHasEnd({ kind }));
  const gemAct = pauseAct || (lifeAct && has('agy'));
  // ...and a Codex or Grok tile (a native deck's, 2026-12-17) each where its own text for the chosen sub-choice is not
  // blank: the reason's Pause / Resume text, or the variant's, or End session's (35-groups.js tileHasPause)
  const agentAct = kind => (pauseAct ? typeof tileHasPause === 'function' && tileHasPause({ kind }, sm.action === 'resume' ? 'resume' : 'pause', smSub()) : lifeAct && has(kind));
  if (t.kind !== 'claude' && !(gemAct && t.kind === 'agy') && !((t.kind === 'codex' || t.kind === 'grok') && agentAct(t.kind))) return gemAct ? 'not a Claude or Gemini session' : 'not a Claude session';
  if (t.exited) return 'the session has exited';
  if (sm.action === 'compact' || sm.action === 'end') return '';
  const items = pauseItems(t);                       // 30-tiles.js: the rows its menu would show
  const label = sm.action === 'resume' ? 'Resume' : sm.action === 'pause' ? 'Pause' : 'Pause until restart';
  if (items.some(i => i.label === label)) return '';
  if (sm.action === 'resume') return 'already resuming';
  return t.status === 'asleep' || t.status === 'off' ? 'asleep or off' : 'already paused';
}
// What keeps a session active (2026-12-08: "some indication of which are considered active"): the restart strip's
// own rows (meta.restart.blockers, sent armed or not; 82-restart.js restartInfo). '' = quiet.
function smBusy(id) {
  const rows = ((typeof restartInfo !== 'undefined' && restartInfo && restartInfo.blockers) || []).filter(b => b.id === id);
  return rows.length ? rows[0].reason + (rows.length > 1 ? `  +${rows.length - 1} more` : '') : '';
}
const smName = t => `${t.kind === 'agy' ? (agyAccountLabel(t) || 'Gemini') : t.kind === 'codex' || t.kind === 'grok' ? agentAccountLabel(t) : acctLabel(t.account)}  ${t.title || 'New session'}`;
const smPaused = t => !!(t.pause && (t.pause.state === 'pausing' || t.pause.state === 'paused') && t.pause.by !== 'resume');
// (not a tile whose account a rule hides "Send to several" from: meta hiddenFeatures, lib/accountrules.js)
const smHidden = t => Array.isArray(t.hiddenFeatures) && t.hiddenFeatures.includes('send');
const smTiles = () => state.tiles.filter(t => (t.kind === 'claude' || t.kind === 'agy' || t.kind === 'codex' || t.kind === 'grok') && !smHidden(t));   // a Codex or Grok tile too (2026-12-17)
const smTicked = () => smTiles().filter(t => sm.want.has(t.id) && !smWhy(t));
// `pre` (the restart strip's "Pause these…"): { action, ids } - that action chosen, exactly those sessions ticked
function openSendMenu(pre) {
  sm.want = new Set(smTiles().filter(t => !t.exited).map(t => t.id));   // every running session of the four kinds (one the action cannot reach is dimmed)
  if (pre && pre.action && Array.isArray(pre.ids)) { sm.action = pre.action; sm.want = new Set(pre.ids); }
  sm.result = null; sm.busy = false;
  $('#sm-text').value = ''; $('#sm-typed').checked = false;
  $('#sm-confirm').textContent = '';
  const sel = $('#sm-action'); sel.innerHTML = '';
  for (const [v, l] of SM_ACTIONS) { const o = document.createElement('option'); o.value = v; o.textContent = l; sel.appendChild(o); }
  sel.value = sm.action;
  if (typeof moveMenu !== 'undefined') moveMenu.hidden = true;
  renderSendMenu();
  sendMenu.hidden = false;
  requestAnimationFrame(() => { const el = $('#sendmany-menu .menu-title'); let size = 12; el.style.fontSize = `${size}px`; let g = 0; while (el.scrollWidth > el.clientWidth && size > 8 && g++ < 20) { size -= 0.5; el.style.fontSize = `${size}px`; } });
}
function renderSendMenu() {
  // the quick picks: All, None, one per account that has a session
  const q = $('#sm-quick'); q.innerHTML = '';
  const quick = (label, fn, cls) => { const b = document.createElement('button'); b.className = 'mode-btn ' + (cls || ''); b.textContent = label; b.addEventListener('click', ev => { ev.stopPropagation(); fn(); smPaint(); }); q.appendChild(b); };
  quick('All', () => { sm.want = new Set(smTiles().filter(t => !smWhy(t)).map(t => t.id)); }, 'sm-all');
  quick('None', () => { sm.want = new Set(); }, 'sm-none');
  quick('Busy', () => { sm.want = new Set(smTiles().filter(t => smBusy(t.id) && !smWhy(t)).map(t => t.id)); }, 'sm-busy');   // the ones the restart strip would wait on
  // Paused (2026-12-08: "an option for 'paused' and maybe an option to resume"): the paused sessions, and the one
  // thing there is to send them - the action becomes Resume
  if (smTiles().some(smPaused)) quick('Paused', () => { sm.action = 'resume'; const sel = $('#sm-action'); if (sel) sel.value = 'resume'; sm.want = new Set(smTiles().filter(t => smPaused(t) && !smWhy(t)).map(t => t.id)); }, 'sm-paused');
  // one per account that has a session here, of either provider (the same day: "can we also add gm to this")
  const accts = [...new Set(smTiles().filter(t => t.kind === 'claude').map(t => t.account))];
  for (const a of accts) quick(acctLabel(a), () => { sm.want = new Set(smTiles().filter(t => t.kind === 'claude' && t.account === a && !smWhy(t)).map(t => t.id)); }, 'sm-acct');
  const gems = [...new Set(smTiles().filter(t => t.kind === 'agy').map(t => t.agyAccount || ''))];
  for (const g of gems) quick(agyAccountLabel({ agyAccount: g }) || 'Gemini', () => { sm.want = new Set(smTiles().filter(t => t.kind === 'agy' && (t.agyAccount || '') === g && !smWhy(t)).map(t => t.id)); }, 'sm-acct sm-gem');
  // ...and Codex's and Grok's (one sign-in each, their own: windows/src/app.cpp smAcct "c:codex", "x:grok")
  // (one quick pick per Codex or Grok account, 2026-12-17: windows/src/app.cpp smAcct "c:<id>", "x:<id>")
  for (const k of ['codex', 'grok']) {
    const accts = [...new Set(smTiles().filter(t => t.kind === k).map(t => (k === 'codex' ? t.codexAccount : t.grokAccount) || ''))];
    for (const id of accts) quick(agentAccountLabel({ kind: k, [`${k}Account`]: id }), () => { sm.want = new Set(smTiles().filter(t => t.kind === k && ((k === 'codex' ? t.codexAccount : t.grokAccount) || '') === id && !smWhy(t)).map(t => t.id)); }, `sm-acct sm-${k}`);
  }
  smPaint();
}
// the part that changes with the action or a tick: the sub-choice select, the text box, the rows, the button
function smPaint() {
  const subs = smSubs(sm.action), sub = $('#sm-sub'), cur = smSub();
  $('#sm-sub-line').hidden = !subs.length; $('#sm-text').hidden = sm.action !== 'prompt'; $('#sm-typed-line').hidden = sm.action !== 'prompt';
  sub.innerHTML = '';
  for (const [v, l, tip] of subs) { const o = document.createElement('option'); o.value = v; o.textContent = l; o.title = tip; if (v === cur) o.selected = true; sub.appendChild(o); }
  sub.title = (subs.find(s => s[0] === cur) || [])[2] || '';
  const box = $('#sm-pick'); box.innerHTML = '';
  const list = smTiles();
  if (!list.length) { const d = document.createElement('div'); d.className = 'hint'; d.textContent = 'No sessions are open here.'; box.appendChild(d); }
  for (const t of list) {
    const why = smWhy(t), on = !why && sm.want.has(t.id);
    const row = document.createElement('label'); row.className = 'pick-row' + (on ? ' sel' : '') + (why ? ' off' : ''); row.dataset.id = t.id;
    if (why) row.title = `Cannot ${sm.action === 'prompt' ? 'take a prompt' : smActionLabel().toLowerCase()}: ${why}`;
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.dataset.id = t.id; cb.checked = on; cb.disabled = !!why;
    cb.addEventListener('change', () => { if (cb.checked) sm.want.add(t.id); else sm.want.delete(t.id); smPaint(); });
    const body = document.createElement('div'); body.className = 'pk-body';
    const title = document.createElement('div'); title.className = 'pk-title'; title.textContent = smName(t); body.appendChild(title);
    const bz = smBusy(t.id);
    if (bz) { const u = document.createElement('div'); u.className = 'pk-busy'; u.textContent = bz; u.title = bz; body.appendChild(u); }
    const r = sm.result && sm.result.refused.find(x => x.id === t.id);
    if (r) { const u = document.createElement('div'); u.className = 'pk-usage'; u.textContent = `refused: ${r.why}`; body.appendChild(u); }
    row.append(cb, body); box.appendChild(row);
  }
  const n = smTicked().length, btn = $('#sm-send');
  btn.textContent = `Send to ${n} session${n === 1 ? '' : 's'}`; btn.disabled = n === 0 || sm.busy;
}
$('#sm-action').addEventListener('change', ev => { sm.action = ev.target.value; $('#sm-confirm').textContent = ''; sm.result = null; smPaint(); });
$('#sm-sub').addEventListener('change', ev => { sm.sub[sm.action] = ev.target.value; smPaint(); });
// what one tile's own menu row does, as a promise (a failure is the tile's, not the batch's)
function smSendOne(t, sub, text) {
  if (sm.action === 'compact') {
    return prepCompactQueue(t.id, sub, t.status === 'busy');   // 35-groups.js: the two or three held prompts, in order (a busy tile's first as `typed`)
  }
  if (sm.action === 'end') return endSessionQueue(t.id, t.status === 'busy');   // 35-groups.js: one prompt (a busy tile's as `typed`, in plain words)
  if (sm.action === 'prompt') return deck.holdAdd(t.id, { kind: $('#sm-typed').checked ? 'typed' : 'next', text });
  const item = pauseItems(t).find(i => i.label === (sm.action === 'resume' ? 'Resume' : sm.action === 'pause' ? 'Pause' : 'Pause until restart'));
  const s = item && item.sub.find(x => x.kind === sub);   // (by its reason: a Codex or Grok tile's rows hold only the reasons it has a text for)
  if (!s) return Promise.reject(new Error(smWhy(t) || 'not available now'));
  return Promise.resolve(s.run());
}
async function smSendAll(ids, sub, text) {
  const box = $('#sm-confirm'); sm.busy = true; smPaint(); box.textContent = 'Sending…';
  const refused = []; let ok = 0;
  for (const id of ids) {
    const t = state.tiles.find(x => x.id === id);
    try { if (!t) throw new Error('the session is gone'); await smSendOne(t, sub, text); ok++; }
    catch (e) { refused.push({ id, why: String(e && e.message || e) }); }
  }
  sm.busy = false; sm.result = { ok, n: ids.length, refused };
  if (!refused.length) { box.textContent = ''; sendMenu.hidden = true; return; }
  box.textContent = `Sent to ${ok} of ${ids.length}.`;
  smPaint();
}
$('#sm-send').addEventListener('click', ev => {
  ev.stopPropagation();
  const box = $('#sm-confirm'), ticked = smTicked(), n = ticked.length;
  const text = $('#sm-text').value.trim();
  if (!n) return;
  if (sm.action === 'prompt' && !text) { box.textContent = 'Type the prompt first.'; return; }
  box.innerHTML = '';
  const q = document.createElement('span'); q.textContent = `Send ${smWhat()} to ${n} session${n === 1 ? '' : 's'}? `;
  const yes = document.createElement('button'); yes.textContent = 'Yes'; yes.className = 'danger'; yes.id = 'sm-yes';
  const no = document.createElement('button'); no.textContent = 'No'; no.id = 'sm-no';
  yes.addEventListener('click', ev2 => { ev2.stopPropagation(); smSendAll(ticked.map(t => t.id), smSub(), text); });
  no.addEventListener('click', ev2 => { ev2.stopPropagation(); box.textContent = ''; });
  box.append(q, yes, no);
});
$('#sendmany-btn').addEventListener('click', ev => { ev.stopPropagation(); if (sendMenu.hidden) openSendMenu(null); else sendMenu.hidden = true; });
document.addEventListener('click', ev => { if (!ev.target.closest('#sendmany-menu, #sendmany-btn')) sendMenu.hidden = true; });
document.addEventListener('keydown', ev => { if (ev.key === 'Escape' && !sendMenu.hidden) { ev.preventDefault(); sendMenu.hidden = true; } });
