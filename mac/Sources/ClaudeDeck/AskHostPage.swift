// mac/Sources/ClaudeDeck/AskHostPage.swift — the ask pane's HOST DOCUMENT: the page the pane's WKWebView loads
// (deckask://pane/host, served from memory by AskSchemeHandler in AskPane.swift). It is renderer/js/49-asks.js's
// pane, PORTED AS JAVASCRIPT, function for function and with the same names (openAskPane, paintAskPane, askSection,
// makeFrame, paintRecent, paintAskHead, askLoad, askGet, askCollect, askDone, askCopy, askDiscard …), on the same
// elements and css rules as renderer/style.css (#ask-pane …), so the layout and the behaviour are the Electron
// pane's by construction. Each ask page is the skill's own, in a SANDBOXED <iframe> (opaque origin), and talks to
// this document over the skill's host bridge (postMessage: ready, change, height, answers / load, get, clear, lock).
//
// HOW THIS DIFFERS FROM THE WINDOWS PANE (windows/src/asks.hpp): there the host document decides nothing and C++
// computes every text; here the document IS the pane's logic, because the logic already exists in JavaScript
// (49-asks.js) and a Swift copy of it would be a third copy to keep. What Swift keeps is what is needed while no
// web view exists (the asks tile, the marks, F7 / Cmd+Shift+A, the tile menu, a toast: AskModel in AskPane.swift),
// the web view's life, the deck calls, the clipboard, links and downloads.
//
// THE WIRE (both directions JSON objects):
//   Swift -> here   window.deckIn(m): {op:'state', ...the deck's asks state}, {op:'open', mode, scrollTo},
//                   {op:'close'}, {op:'reply', rid, ok, value | error}, {op:'focus'}
//   here -> Swift   window.webkit.messageHandlers.deck.postMessage(m): {ev:'ready'}, {ev:'call', rid, fn, args},
//                   {ev:'fire', fn, args}, {ev:'closed', toTile}, {ev:'mode', mode}, {ev:'note', text, ms},
//                   {ev:'clipboard', text}
//   Swift takes a message only from the MAIN frame at deckask://pane (AskPane.userContentController): a framed page
//   is sandboxed and can reach Swift only through this document's relay, which checks it (the message's source is a
//   frame made here, it names that frame's page, its origin is opaque).
//
// Tested on Windows in headless Edge against a fake page that speaks the skill's bridge: mac/Tests/askhost-test.
// The Swift around it is UNBUILT here (mac/README.md); the CI builds it (.github/workflows/mac.yml).
import Foundation

enum AskHostPage {
  /// mac/Tests/askhost-test/run.ps1 reads the text between the `#"""` line and the `"""#` line: keep each on a line of its own.
  static let html = #"""
<!doctype html>
<html><head><meta charset="utf-8"><title>asks</title>
<style>
:root { --bg: #0c0c0c; --tile-border: #2c2c2c; --fg: #ececec; --fg-dim: #9a9a9a; --fg-faint: #6a6a6a; --green: #3ecf5a;
  --btn: #262626; --btn-border: #383838; --danger: #c94a4a; --ask: #6aa9ff; --ask-ink: #0b1220; --ask-dim: #4a6c99; }
* { box-sizing: border-box; }
[hidden] { display: none !important; }
html, body { margin: 0; height: 100%; background: var(--bg); color: var(--fg);
  font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", system-ui, sans-serif; font-size: 13px; overflow: hidden; }
button { font: inherit; color: inherit; cursor: pointer; }
.t-ask { flex: 0 0 auto; display: inline-block; min-width: 15px; height: 13px; padding: 0 3px; border: 1px solid var(--ask);
  color: var(--ask); font-size: 10px; line-height: 11px; font-weight: 700; text-align: center; font-variant-numeric: tabular-nums; }
.t-ask::before { content: "?"; margin-right: 1px; opacity: .75; }
.t-ask.drafted { background: var(--ask); color: var(--ask-ink); }
.t-ask.sent { border-color: var(--ask-dim); color: var(--ask-dim); }
.t-ask.sent::before { content: ""; margin: 0; }
.t-ask.summary { border-color: var(--ask-dim); color: var(--ask-dim); }
.t-ask.summary::before { content: ""; margin: 0; }
#ask-pane { position: absolute; inset: 0; display: flex; flex-direction: column; background: var(--bg); outline: none; }
#ask-pane .ap-bar { flex: 0 0 auto; display: flex; align-items: baseline; gap: 10px; padding: 4px 8px; background: #0f0f0f; border-bottom: 1px solid var(--tile-border); }
#ask-pane .ap-title { font-weight: 600; font-size: 13px; }
#ask-pane .ap-hint { flex: 1 1 auto; color: var(--fg-faint); font-size: 11.5px; }
#ask-pane .ap-close { background: transparent; border: 0; color: var(--fg-dim); font-size: 16px; line-height: 16px; padding: 0 4px; }
#ask-pane .ap-close:hover { color: var(--fg); background: #1f1f1f; }
#ask-pane .ap-scroll { flex: 1 1 auto; overflow-y: auto; overflow-x: hidden; }
#ask-pane .ap-list { display: flex; flex-direction: column; }
#ask-pane .ap-empty { padding: 16px; color: var(--fg-dim); }
#ask-pane .ap-note { position: absolute; left: 50%; bottom: 14px; transform: translateX(-50%); max-width: 80%; padding: 6px 12px;
  background: #1c1c1c; border: 1px solid #3a3a3a; color: var(--fg); font-size: 12.5px; z-index: 5; }
.ap-sess { border-bottom: 1px solid var(--tile-border); }
.ap-head { position: sticky; top: 0; z-index: 2; background: #141414; border-bottom: 1px solid var(--tile-border); border-left: 2px solid var(--ask); padding: 4px 8px 5px; }
.ap-who { display: flex; align-items: baseline; gap: 6px; min-width: 0; }
.ap-who .t-ask { align-self: center; }
.ap-abbr { color: var(--fg-dim); font-weight: 600; }
.ap-name { font-weight: 600; font-size: 13.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
.ap-meta { color: var(--fg-faint); font-size: 11.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; flex: 1 1 auto; }
.ap-row, .ap-confirm { display: flex; align-items: center; gap: 4px; margin-top: 4px; flex-wrap: wrap; }
.ap-head button { height: 22px; padding: 0 10px; font-size: 12px; background: var(--btn); border: 1px solid var(--btn-border); border-radius: 0; color: var(--fg); }
.ap-head button:hover:not(:disabled) { filter: brightness(1.25); }
.ap-head button:disabled { opacity: .4; cursor: default; }
.ap-head button.primary { background: var(--ask); border-color: var(--ask); color: var(--ask-ink); font-weight: 600; }
.ap-head button.danger { background: var(--danger); border-color: var(--danger); color: #fff; }
.ap-count { color: var(--fg-dim); font-size: 12px; margin-left: 6px; font-variant-numeric: tabular-nums; }
.ap-flash { color: var(--green); font-size: 12px; flex: 1 1 auto; min-width: 0; }
.ap-head button.ap-discard { margin-left: auto; background: transparent; border-color: transparent; color: var(--fg-faint); }
.ap-head button.ap-discard:hover:not(:disabled) { color: var(--danger); border-color: #3a2424; filter: none; }
.ap-confirm-text { color: var(--fg); font-size: 12px; margin-right: 8px; }
.ap-body { display: flex; flex-direction: column; padding: 0 8px 6px; }
.ap-round { display: flex; flex-direction: column; }
.ap-rnote { color: var(--fg-dim); font-size: 11.5px; padding: 6px 0 0; }
.ap-frame { display: block; width: 100%; height: 320px; border: 0; background: var(--bg); }
.ap-recent .ap-rhead { border-left-color: var(--fg-faint); }
.ap-lrows { display: flex; flex-direction: column; gap: 2px; padding-top: 4px; }
.ap-lrow { display: flex; flex-direction: column; border: 1px solid var(--tile-border); background: #121212; }
.ap-lhead { display: flex; align-items: baseline; gap: 6px; padding: 3px 6px; cursor: pointer; min-width: 0; }
.ap-lhead:hover { background: #1b1b1b; }
.ap-lchev::before { content: "\25B8"; color: var(--fg-faint); font-size: 10px; }
.ap-lrow.open .ap-lchev::before { content: "\25BE"; }
.ap-lbody { padding: 0 6px 6px; }
.ap-lines { margin: 4px 0 0; padding: 4px 6px; background: var(--bg); border: 1px solid var(--tile-border); white-space: pre-wrap; font: 12px/1.4 "SF Mono", Menlo, Monaco, monospace; color: var(--fg); }
.ap-board .ap-head { border-left-color: var(--fg-dim); }
.ap-board textarea { display: block; width: 100%; min-height: 40px; margin-top: 4px; padding: 3px 6px; background: #111; color: var(--fg); border: 1px solid var(--btn-border); border-radius: 0; font: inherit; resize: vertical; }
.ap-bline { border: 1px solid var(--tile-border); background: #121212; padding: 3px 6px 5px; margin-top: 2px; }
.ap-bline.reply { margin-left: 16px; }
.ap-bline.user { border-left: 2px solid var(--ask); }
.ap-bhead { display: flex; align-items: baseline; gap: 6px; min-width: 0; }
.ap-bid { color: var(--fg-faint); font-variant-numeric: tabular-nums; font-size: 11.5px; }
.ap-btext { white-space: pre-wrap; overflow-wrap: anywhere; margin-top: 2px; }
.ap-bline button { height: 18px; padding: 0 8px; font-size: 11.5px; background: var(--btn); border: 1px solid var(--btn-border); border-radius: 0; color: var(--fg); margin-left: auto; flex: 0 0 auto; }
.ap-bline button + button { margin-left: 0; }
.ap-launch .ap-head { border-left-color: var(--green); }
.ap-run .ap-head { border-left-color: var(--ask); }
.ap-run .ap-rguide { white-space: pre-wrap; color: var(--fg); margin: 2px 0 5px; }
.ap-run .ap-rstate { margin: 2px 0 4px; color: var(--green); }
.ap-run .ap-rstate.bad { color: #ff8a80; }
.ap-run .ap-lines { overflow-wrap: anywhere; }
.ap-run .ap-rfact { color: var(--fg-dim); }
.ap-run .ap-rfact b { color: var(--fg); font-weight: 600; }
.ap-run.any { background: #1d0f0f; }
.ap-run.any .ap-head { border-left: 6px solid #e5484d; background: #2b1414; }
.ap-run.any .ap-lnrow { border-color: #7a2c2c; background: #190d0d; }
.ap-run .ap-rstripe { display: none; height: 10px; margin: -4px -8px 6px -8px; background: repeating-linear-gradient(135deg, #e5484d 0 12px, #1a0808 12px 24px); }
.ap-run.any .ap-rstripe { display: block; }
.ap-run .ap-rband { color: #ff8a80; font-weight: 700; margin: 2px 0 4px; }
.ap-run .ap-rfoot { padding: 2px 8px 6px; }
.ap-run .ap-rfoot button { height: 22px; padding: 0 10px; font-size: 12px; background: var(--btn); border: 1px solid var(--btn-border); border-radius: 0; color: var(--fg); }
.ap-run .ap-rfoot button:hover:not(:disabled) { filter: brightness(1.25); }
.ap-run .ap-rfoot button:disabled { opacity: .4; cursor: default; }
.ap-run .ap-rfoot button.primary { background: var(--ask); border-color: var(--ask); color: var(--ask-ink); font-weight: 600; }
.ap-run.any .ap-rfoot button.ap-rgo { background: #c94a4a; border-color: #c94a4a; color: #fff; }
.ap-run .ap-rread { display: block; align-self: flex-start; margin-top: 2px; }
.ap-lnote { white-space: pre-wrap; overflow-wrap: anywhere; color: var(--fg); margin: 2px 0 5px; }
.ap-lnrows { gap: 2px; padding-top: 4px; }
.ap-lnrow { display: flex; flex-direction: column; gap: 3px; border: 1px solid var(--tile-border); background: #121212; padding: 4px 6px 5px; }
.ap-lnline { display: flex; align-items: baseline; gap: 6px; min-width: 0; }
.ap-lnrow button { height: 22px; padding: 0 10px; font-size: 12px; background: var(--btn); border: 1px solid var(--btn-border); border-radius: 0; color: var(--fg); }
.ap-lnrow button:hover:not(:disabled) { filter: brightness(1.25); }
.ap-lnrow button:disabled { opacity: .4; cursor: default; }
.ap-lnrow button.primary { background: var(--ask); border-color: var(--ask); color: var(--ask-ink); font-weight: 600; }
.ap-lnrow button.ap-tick { flex: 0 0 auto; align-self: center; width: 14px; height: 14px; padding: 0; font-size: 10px; line-height: 12px; background: transparent; color: var(--green); }
.ap-lnrow.started .ap-name { color: var(--fg-dim); }
.ap-n { color: var(--fg-faint); font-variant-numeric: tabular-nums; }
.ap-does { color: var(--fg-dim); font-size: 12px; }
.ap-state { color: var(--fg-faint); font-size: 11.5px; }
.ap-state.bad { color: var(--danger); }
.ap-round.blocked { position: relative; }
.ap-round.blocked::after { content: ""; position: absolute; inset: 0; cursor: not-allowed; }
</style></head>
<body><div id="ask-pane" tabindex="-1" hidden><div class="ap-bar"><span class="ap-title"></span><span class="ap-hint"></span><button type="button" class="ap-close" title="Close">&times;</button></div>
<div class="ap-scroll"><div class="ap-list"></div><div class="ap-empty" hidden></div></div><div class="ap-note" hidden></div></div>
<script>
(function () {
  'use strict';
  const H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.deck;
  const tell = m => { try { if (H) H.postMessage(m); } catch (e) { /* closing */ } };

  // ---- the deck, as preload.js's `deck` is to 49-asks.js: calls answered by Swift (DeckConnection.call)
  let rid = 0;
  const pending = new Map();
  const call = (fn, args) => new Promise((res, rej) => { const r = ++rid; pending.set(r, { res, rej }); tell({ ev: 'call', rid: r, fn, args: args || [] }); });
  const deck = {
    askDraftGet: id => call('askDraftGet', [id]),
    askLogState: id => call('askLogState', [id]),
    askDraft: (id, payload) => tell({ ev: 'fire', fn: 'askDraft', args: [id, payload] }),
    askClear: id => call('askClear', [id]),
    askDone: (sid, pages) => call('askDone', [sid, pages]),
    askDismiss: sid => call('askDismiss', [sid]),
    writeClipboard: text => { tell({ ev: 'clipboard', text }); return Promise.resolve(); },
    boardPost: (text, replyTo, all) => call('boardPost', all ? [text, null, true] : [text, replyTo || null]),   // the person's own line, or reply, on the board (core/deck/board.hpp)
    // the session launch pages (core/deck/launchpages.hpp). Start is not a deck call from here: Swift makes the tile
    // (the window's own new-tile path) from the page's id and the row's folder, and answers like a call.
    launchAsk: (id, dir) => call('launchAsk', [id, dir]),
    launchTick: (id, dir, on) => call('launchTick', [id, dir, on]),
    launchDismiss: id => call('launchDismiss', [id]),
    launchSend: (id, dir) => call('launchSend', [id, dir]),   // a page of text for sessions that already run: a row's text typed into the session it names
    // (0.9.15) approve a send row's text ahead, or take the approval back: `seen` is the text this page showed, and the deck
    // refuses when the file says something else by now
    launchApprove: (id, dir, on, seen) => call('launchApprove', [id, dir, on, seen]),
    launchStart: (id, dir) => new Promise((res, rej) => { const r = ++rid; pending.set(r, { res, rej }); tell({ ev: 'launchStart', rid: r, id, dir }); }),
    launchOpen: id => tell({ ev: 'launchOpen', id }),
    // a page whose button runs commands (core/deck/runpage.hpp): `sha` is of what this pane showed, `read` the rows ticked
    runShow: id => call('runShow', [id]), runStart: (id, sha, read) => call('runStart', [id, sha, read]), runStop: id => call('runStop', [id]),
  };

  // ---- the deck's state (Swift sends it with every meta: AskPane.statePayload)
  const st = { asks: [], askLog: [], launches: [], board: null, tiles: [], accounts: [], cfg: {}, kh: {}, guest: false, guestWhy: '', remote: false, base: 'deckask://pane' };
  const askFrames = new Map();     // page id -> a waiting page's frame { id, sid, kind: 'ask', frame, wrap, note, ready, legacy, prog, waiters }
  const logFrames = new Map();     // page id -> an answered page's read-only frame { ..., kind: 'log' }
  const askSections = new Map();   // session id -> { el, head, body }
  let askPaneMode = null;          // null = closed, 'all', a session id, or 'log:<page id>'
  const RECENT = '__recent';
  const recentOpen = new Set();
  const askMovedSeen = new Set();
  let askReq = 0;
  const askKh = () => st.kh || {};
  const ASK_DEFAULTS = { showTile: true, showMarks: true, closeOnDone: true };
  const askCfg = () => Object.assign({}, ASK_DEFAULTS, st.cfg || {});
  const roundsOf = s => (s && Array.isArray(s.rounds) ? s.rounds : []);
  const askSession = sid => st.asks.find(s => s.sessionId === sid) || null;
  const askTileOf = sid => st.tiles.find(t => t.kind === 'claude' && t.sessionId === sid) || null;
  const acct = id => st.accounts.find(a => a.id === id) || null;
  const tileTitle = t => t.title || (t.kind === 'cloud' ? 'New cloud session' : t.kind === 'shell' ? 'Shell' : 'New session');   // 30-tiles.js
  const askOpenCount = s => roundsOf(s).reduce((n, r) => n + Math.max(0, (r.total || 0) - (r.answered || 0)), 0);
  const askFrameProg = id => { const f = askFrames.get(id); return f && f.prog ? f.prog : null; };
  const askDrafted = s => roundsOf(s).reduce((n, r) => n + (r.sent ? 0 : Math.max(r.drafted || 0, (askFrameProg(r.id) || {}).drafted || 0)), 0);
  const askUnsent = s => roundsOf(s).some(r => !r.sent);
  // a SUMMARY page (the summarize-ask skill) waits for nobody unless it has questions of its own: no number, no pulse, a Dismiss button
  const askWants = s => roundsOf(s).some(r => !r.sent && !(r.kind === 'summary' && (r.total || 0) <= (r.answered || 0)));
  const askSummary = s => roundsOf(s).some(r => !r.sent && r.kind === 'summary');
  const askToRead = s => askSummary(s) && !askWants(s);
  function asksWaitText(list) {
    const q = list.filter(s => !askToRead(s)).length, rd = list.length - q;
    return [q && `${q} session${plural(q)} waiting`, rd && (rd === 1 ? '1 summary to read' : `${rd} summaries to read`)].filter(Boolean).join(' · ');
  }
  const askLastLog = sid => st.askLog.find(e => e.sessionId === sid) || null;
  function askName(s) { const t = askTileOf(s.sessionId); return t ? tileTitle(t) : (s.title || s.name || ''); }
  function askAbbr(s) { const t = askTileOf(s.sessionId); const a = t ? acct(t.account) : null; return a && a.abbr ? a.abbr : ''; }
  const askTime = v => { if (v == null || v === '') return ''; const d = new Date(v); return isNaN(d) ? '' : d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) + (new Date().toDateString() === d.toDateString() ? '' : ' ' + d.toLocaleDateString([], { month: 'short', day: 'numeric' })); };
  const guestLine = () => `Read-only here: ${st.guestWhy || 'another deck is serving the ask pages'}. Answer on that deck, or in the session's terminal.`;
  const plural = n => (n === 1 ? '' : 's');
  const show = v => (v == null ? '?' : String(v));

  function askMarkInfo(sessionId) {
    const s = sessionId ? askSession(sessionId) : null;
    if (!s) return null;
    const open = askOpenCount(s), drafted = askDrafted(s);
    const key = askKh().asks || 'Cmd+Shift+A';
    if (askToRead(s)) return { kind: 'summary', text: 'i', title: `a summary to read; nothing on it needs an answer (${key})` + (drafted ? `; ${drafted} comment${plural(drafted)} not sent yet` : '') };
    const kind = !askUnsent(s) ? 'sent' : drafted ? 'drafted' : 'waiting';
    const title = kind === 'sent' ? 'answers sent; the session has not read them yet'
      : kind === 'drafted' ? `${drafted} of ${open} answered on the page, not sent yet (${key})`
        : `${open} question${plural(open)} waiting on an ask page (${key})`;
    return { kind, text: kind === 'sent' ? '✓' : String(open), title };
  }
  function paintAskMark(el, sessionId) {
    if (!el) return;
    const m = askMarkInfo(sessionId);
    el.hidden = !m;
    if (!m) return;
    el.classList.toggle('drafted', m.kind === 'drafted');
    el.classList.toggle('sent', m.kind === 'sent');
    el.classList.toggle('summary', m.kind === 'summary');
    if (el.textContent !== m.text) el.textContent = m.text;
    if (el.title !== m.title) el.title = m.title;
  }

  // ---- the pane
  const askPane = document.getElementById('ask-pane');
  const askList = askPane.querySelector('.ap-list'), askScroll = askPane.querySelector('.ap-scroll'), noteEl = askPane.querySelector('.ap-note');
  askPane.querySelector('.ap-close').addEventListener('click', () => closeAskPane());
  // Esc in this document closes the pane; Esc inside a page stays the page's (a key in a frame never reaches here)
  askPane.addEventListener('keydown', ev => { if (ev.key === 'Escape') { ev.preventDefault(); closeAskPane(); } });
  const recentSec = document.createElement('section'); recentSec.className = 'ap-sess ap-recent'; recentSec.style.order = '100000'; recentSec.hidden = true;
  recentSec.innerHTML = '<div class="ap-head ap-rhead"><div class="ap-who"><span class="ap-name">Recently answered</span><span class="ap-meta"></span></div></div><div class="ap-body ap-lrows"></div>';
  askList.appendChild(recentSec);

  // paneNote (20-terminals.js): over the pane while it is open; the deck window's own note once it is closed
  let noteT = null;
  function paneNote(text, ms = 2500) {
    if (!askOpen()) { tell({ ev: 'note', text, ms }); return; }
    noteEl.textContent = text; noteEl.hidden = false;
    clearTimeout(noteT); noteT = setTimeout(() => { noteEl.hidden = true; }, ms);
  }

  const askOpen = () => !!askPaneMode;
  const logModeId = () => (askPaneMode && askPaneMode.startsWith('log:') ? askPaneMode.slice(4) : null);
  const launchModeId = () => (askPaneMode && askPaneMode.startsWith('launch:') ? askPaneMode.slice(7) : null);
  const launchById = id => st.launches.find(l => l.id === id) || null;
  function openAskPane(mode, scrollTo) {
    if (!mode) return;
    if (mode.startsWith('launch:') && !launchById(mode.slice(7))) { askPaneMode = null; askPane.hidden = true; tell({ ev: 'closed', toTile: null }); tell({ ev: 'note', text: 'That launch page is not on the list any more.', ms: 2500 }); return; }
    if (mode !== 'all' && mode !== 'board' && !mode.startsWith('log:') && !mode.startsWith('launch:') && !askSession(mode)) { askPaneMode = null; askPane.hidden = true; tell({ ev: 'closed', toTile: null }); tell({ ev: 'note', text: 'No questions from this session.', ms: 2500 }); return; }
    askPaneMode = mode;
    askPane.hidden = false;
    if (mode.startsWith('log:')) recentOpen.add(mode.slice(4));
    paintAskPane();
    // every frame gets the latest drafts (another window or the phone may have moved them on)
    for (const fr of askFrames.values()) if (fr.ready && askVisible(fr.sid)) askLoad(fr);
    requestAnimationFrame(() => {
      scrollTarget = mode === 'all' ? scrollTo || null : null; scrollUntil = Date.now() + 2500;
      rescroll();
      askPane.focus({ preventScroll: true });
    });
  }
  // `quiet`: Swift closed it (F7, a tile click …) and knows; otherwise Swift is told, with the tile to go to
  function closeAskPane(opts = {}) {
    if (!askPaneMode) return;
    const wasLog = logModeId();
    askPaneMode = null;
    askPane.hidden = true;
    noteEl.hidden = true;
    if (wasLog) recentOpen.delete(wasLog);
    for (const sid of askSections.keys()) askConfirmOff(sid);
    if (!opts.quiet) tell({ ev: 'closed', toTile: opts.toTile || null });
  }
  const askVisible = sid => askPaneMode === 'all' || askPaneMode === sid;

  const askSrc = id => `${st.base}/ask/${encodeURIComponent(id)}.html?embed=deck&theme=dark`;
  function askSection(s) {
    let sec = askSections.get(s.sessionId);
    if (sec) return sec;
    const el = document.createElement('section'); el.className = 'ap-sess'; el.dataset.sid = s.sessionId;
    const head = document.createElement('div'); head.className = 'ap-head';
    head.innerHTML = '<div class="ap-who"><span class="ap-mark t-ask"></span><span class="ap-abbr"></span><span class="ap-name"></span><span class="ap-meta"></span></div>'
      + '<div class="ap-row"><button type="button" class="ap-done primary">Done</button><button type="button" class="ap-dismiss" hidden>Dismiss</button><button type="button" class="ap-copy">Copy all</button>'
      + '<button type="button" class="ap-term"></button><span class="ap-count"></span><span class="ap-flash" aria-live="polite"></span>'
      + '<button type="button" class="ap-discard">Discard answers…</button></div>'
      + '<div class="ap-confirm" hidden><span class="ap-confirm-text"></span><button type="button" class="ap-keep primary">Keep them</button><button type="button" class="ap-discard-yes danger">Discard</button></div>';
    const body = document.createElement('div'); body.className = 'ap-body';
    el.append(head, body);
    const sid = s.sessionId;
    const guarded = f => ev => { if (ev.currentTarget.disabled) return; if (st.guest) { askFlash(sid, guestLine(), 6000); return; } f(ev); };
    head.querySelector('.ap-done').addEventListener('click', guarded(() => askDone(sid)));
    head.querySelector('.ap-dismiss').addEventListener('click', ev => { if (st.guest) { askFlash(sid, guestLine(), 6000); return; } askDismiss(sid, ev.currentTarget); });
    head.querySelector('.ap-copy').addEventListener('click', () => askCopy(sid));
    head.querySelector('.ap-term').addEventListener('click', () => askToTerminal(sid));
    head.querySelector('.ap-discard').addEventListener('click', guarded(() => askConfirmOn(sid)));
    head.querySelector('.ap-keep').addEventListener('click', () => askConfirmOff(sid));
    head.querySelector('.ap-discard-yes').addEventListener('click', guarded(() => askDiscard(sid)));
    askList.appendChild(el);
    sec = { el, head, body };
    askSections.set(sid, sec);
    return sec;
  }
  // the deck's own sandbox list (lib/phone.js, the /ask/ route); the page arrives under its sandbox CSP as well
  const SANDBOX = 'allow-scripts allow-popups allow-popups-to-escape-sandbox allow-downloads';
  function makeFrame(map, container, kind, id, sid, label) {
    let fr = map.get(id);
    if (fr) return fr;
    const wrap = document.createElement('div'); wrap.className = 'ap-round'; wrap.dataset.id = id;
    const note = document.createElement('div'); note.className = 'ap-rnote'; note.hidden = true;
    const frame = document.createElement('iframe');
    frame.className = 'ap-frame'; frame.title = label;
    frame.setAttribute('sandbox', SANDBOX);
    frame.setAttribute('allow', 'clipboard-read; clipboard-write');
    frame.src = askSrc(id);
    wrap.append(note, frame);
    container.appendChild(wrap);
    fr = { id, sid, kind, frame, wrap, note, ready: false, legacy: false, prog: null, waiters: new Map() };
    map.set(id, fr);
    // A page made before the skill learned the host bridge never says "ready": a waiting one shows its own bar and
    // its own Copy all / Done (AskPane saves that Done's download where the skill looks); an answered one cannot be
    // shown read-only, so its answer lines show instead. (A page the deck does not have is the same: no "ready".)
    frame.addEventListener('load', () => setTimeout(() => {
      if (fr.ready || map.get(id) !== fr) return;
      fr.legacy = true;
      if (kind === 'log') { frame.remove(); paintAskPane(); return; }
      frame.style.height = '75vh'; paintAskPane();
    }, 1500));
    return fr;
  }
  function dropFrame(map, id) { const fr = map.get(id); if (!fr) return; for (const w of fr.waiters.values()) w(null); fr.wrap.remove(); map.delete(id); }

  function paintAskPane() {
    const bar = askPane.querySelector('.ap-title'), hint = askPane.querySelector('.ap-hint');
    const live = new Set(st.asks.map(s => s.sessionId));
    // a session whose pages all went (it read its answers): its section goes. Showing only it, the pane shows its
    // answers read-only instead (until it asks again), or closes when they are not in the log.
    for (const [sid, sec] of askSections) if (!live.has(sid)) {
      for (const [id, fr] of askFrames) if (fr.sid === sid) dropFrame(askFrames, id);
      sec.el.remove(); askSections.delete(sid);
    }
    // the launch page on show left the list (every row started, or dismissed): the pane closes and says so
    if (launchModeId() && !launchById(launchModeId())) {
      const was = launchTitle;
      closeAskPane(); paneNote(`${was ? `"${was}"` : 'That launch page'} is off the list: ${launchRunPage ? 'every command of it ran, or you left them. Its tile shows the result' : launchSendPage ? 'every row of it is sent, or it was dismissed' : 'every session of it is started, or it was dismissed'}.`, 6000);
      paintLaunches();                              // (its section goes)
      return;
    }
    if (askPaneMode && askPaneMode !== 'all' && askPaneMode !== 'board' && !logModeId() && !launchModeId() && !live.has(askPaneMode)) {
      const gone = askPaneMode, last = askLastLog(gone);
      // its page was pushed out by another session's newer one: follow it there (their answers came over with it)
      const heir = st.asks.find(x => roundsOf(x).some(r => (r.replaces || []).some(p => p.sessionId === gone)));
      if (heir) {
        const p = roundsOf(heir).flatMap(r => r.replaces || []).filter(q => q.sessionId === gone);
        const n = p.reduce((k, q) => k + (q.moved || 0), 0);
        askPaneMode = heir.sessionId; tell({ ev: 'mode', mode: askPaneMode });
        paneNote(`That page was replaced by ${askName(heir)}'s newer one${n ? `; your ${n} answer${plural(n)} came over` : ''}.`, 6000);
      } else if (last) { askPaneMode = `log:${last.id}`; recentOpen.add(last.id); tell({ ev: 'mode', mode: askPaneMode }); }
      else { const t = askTileOf(gone); closeAskPane(); paneNote(`${t ? tileTitle(t) : 'The session'} has read its answers.`); return; }
    }
    if (!askOpen()) return;
    const lid = logModeId();
    st.asks.forEach((s, i) => {
      const sec = askSection(s);
      sec.el.style.order = String(i);               // reorder by CSS, never by moving the node: a moved iframe reloads
      const vis = askVisible(s.sessionId);
      sec.el.hidden = !vis;
      const rs = roundsOf(s);
      const want = new Set(rs.map(r => r.id));
      for (const [id, fr] of askFrames) if (fr.sid === s.sessionId && !want.has(id)) dropFrame(askFrames, id);
      if (vis) rs.forEach((r, k) => {
        const fr = makeFrame(askFrames, sec.body, 'ask', r.id, s.sessionId, `${s.name} round ${show(r.round)}`);
        fr.wrap.style.order = String(k);
        // sent (or another deck serves the pages: the guest is read-only): the page is locked
        if ((r.sent || st.guest) && fr.ready && !fr.locked) { fr.locked = true; askPost(fr, { askpage: 'lock' }); askEnsureLocked(fr); }
        const several = rs.length > 1, picker = r.source === 'picker';
        const parts = [];
        if (fr.legacy) parts.push('Made by an older ask-page skill, so Done above cannot read it: use the page\'s own Copy all answers (then paste in the terminal) or its Done (saves the answers file the session watches for).');
        if (several) parts.push(`Round ${show(r.round)}` + (r.title ? ` · ${r.title}` : ''));
        for (const p of r.replaces || []) {
          const whose = p.sessionId && p.sessionId !== s.sessionId ? `${p.name || 'another session'}'s round ${show(p.round)}` : `round ${show(p.round)}`;
          parts.push(`Replaces ${whose}` + (p.moved ? `: your ${p.moved} answer${plural(p.moved)} there came over` : ''));
          if (p.moved && !askMovedSeen.has(`${r.id}<${p.id}`)) { askMovedSeen.add(`${r.id}<${p.id}`); askFlash(s.sessionId, `A newer page replaced ${whose}; your ${p.moved} answer${plural(p.moved)} came over.`, 8000); }
        }
        if (s.ended && k === 0) parts.push('Its session has ended: Done still saves the answers file, but nothing reads it until the session is resumed or another session takes this page over');
        if (r.sent) parts.push(`Sent ${askTime(r.sent.at)}${r.sent.how === 'file' ? ' as its answers file' : ''}: read-only, waiting for the session to read it`);
        else if (picker) parts.push('From Claude Code\'s picker: it is also open in the session\'s terminal, and Done presses Esc there first');
        else if (r.background) parts.push('Also asked in the session\'s terminal: answer either place');
        const txt = parts.join(' · ');
        fr.note.hidden = !txt; if (fr.note.textContent !== txt) fr.note.textContent = txt;
      });
      paintAskHead(s.sessionId);
    });
    paintRecent(lid);
    paintBoard();
    paintLaunches();
    const empty = askPane.querySelector('.ap-empty');
    empty.hidden = !!st.asks.length || !!lid || st.askLog.length > 0 || st.launches.length > 0 || askPaneMode === 'board';
    empty.textContent = 'No questions waiting. Sessions that ask on a page show up here and in the asks tile.';
    const nb = st.board ? (st.board.count || 0) : 0;
    const lnid = launchModeId();
    if (askPaneMode === 'board') bar.textContent = `Board · ${nb ? `${nb} line${plural(nb)}` : 'nothing on it yet'}`;
    else if (askPaneMode === 'all') bar.textContent = st.asks.length ? `Asks · ${asksWaitText(st.asks)}` : st.launches.length ? (st.launches.some(l => l.kind !== 'send' && l.kind !== 'run') ? 'Asks · sessions to start' : st.launches.some(l => l.kind === 'send') ? 'Asks · text to send to sessions' : 'Asks · commands to run') : 'Asks · nothing waiting';
    else if (lnid) { const l = launchById(lnid); if (l) { launchTitle = l.title || ''; launchSendPage = l.kind === 'send'; launchRunPage = l.kind === 'run'; } bar.textContent = `${launchRunPage ? (l && l.look === 'cleanup' ? 'Clean up' : 'Run commands') : launchSendPage ? 'Send to sessions' : 'Start sessions'} · ${launchTitle}`; }
    else if (lid) { const e = st.askLog.find(x => x.id === lid); bar.textContent = e ? `${askLogName(e)} · answered ${askTime(e.at)} · read-only` : 'Answered'; }
    else { const s = askSession(askPaneMode); bar.textContent = s ? (askToRead(s) ? `${askName(s)} · summary` : `${askName(s)} asks`) : 'Asks'; }
    const key = `${askKh().zoom || 'Cmd+Shift+Enter'} or ${askKh().asks || 'Cmd+Shift+A'}`;   // both close every ask screen (asksZoom; 2026-11-29)
    hint.textContent = askPaneMode === 'board' ? `${key} closes · Enter posts · a reply is typed to the session that wrote the line`
      : lnid ? (launchRunPage ? `${key} closes · nothing runs before you press Run` : launchSendPage ? `${key} closes · Send types a row's text, as it is, into the session the row names, as your own paste would arrive`
                               : `${key} closes · Start opens a tile on the row's account, names it and its session, and types its ask`)
      : lid ? `${key} closes · it shows here until the session asks again`
      : st.guest ? `${key} closes · read-only: ${st.guestWhy || 'another deck is serving the ask pages'}`
        : `${key} closes · Done sends that session its answers`;
  }
  function askLogName(e) { const t = askTileOf(e.sessionId); return t ? tileTitle(t) : (e.title || e.name || ''); }
  // the recently answered list: every one in the every-session view, one in the log view; a row opens read-only
  function paintRecent(lid) {
    const show_ = askPaneMode === 'all' ? st.askLog.length > 0 : !!lid;
    recentSec.hidden = !show_;
    const head = recentSec.querySelector('.ap-rhead');
    head.hidden = !!lid;                                   // the log view: the bar says what it is
    recentSec.querySelector('.ap-meta').textContent = `the last ${st.askLog.length} you answered, every session · read-only`;
    const list = lid ? st.askLog.filter(e => e.id === lid) : (show_ ? st.askLog : []);
    const rowsEl = recentSec.querySelector('.ap-lrows');
    const want = new Set(list.map(e => e.id));
    for (const el of [...rowsEl.children]) if (!want.has(el.dataset.id)) { dropFrame(logFrames, el.dataset.id); el.remove(); }
    list.forEach((e, i) => {
      let row = null;
      for (const el of rowsEl.children) if (el.dataset.id === e.id) { row = el; break; }
      if (!row) {
        row = document.createElement('div'); row.className = 'ap-lrow'; row.dataset.id = e.id;
        row.innerHTML = '<div class="ap-lhead"><span class="ap-lchev"></span><span class="ap-abbr"></span><span class="ap-name"></span><span class="ap-meta"></span></div><div class="ap-lbody"></div>';
        row.querySelector('.ap-lhead').addEventListener('click', () => { if (logModeId()) return; if (recentOpen.has(e.id)) recentOpen.delete(e.id); else recentOpen.add(e.id); paintAskPane(); });
        rowsEl.appendChild(row);
      }
      row.style.order = String(i);
      const t = askTileOf(e.sessionId), a = t ? acct(t.account) : null;
      row.querySelector('.ap-abbr').textContent = a && a.abbr ? a.abbr : '';
      row.querySelector('.ap-name').textContent = askLogName(e);
      const rb = e.replacedBy, lines = Array.isArray(e.lines) ? e.lines : [];
      row.querySelector('.ap-meta').textContent = [e.name, `round ${show(e.round)}`, `${lines.length} answer${plural(lines.length)}`, `${e.how || ''} ${askTime(e.at)}`,
        rb && `replaced by ${rb.sessionId && rb.sessionId !== e.sessionId ? `${rb.name || 'another session'}'s ` : ''}round ${show(rb.round)}`].filter(Boolean).join(' · ');
      const open = !!lid || recentOpen.has(e.id);
      row.classList.toggle('open', open);
      const body = row.querySelector('.ap-lbody');
      body.hidden = !open;
      if (!open) { dropFrame(logFrames, e.id); return; }
      // e.url || !canWebview (49-asks.js): a remote always asks the deck for the page; the in-process deck only when the file is there
      const fr = (st.remote || e.url) ? makeFrame(logFrames, body, 'log', e.id, e.sessionId, `${e.name} round ${show(e.round)}, answered`) : null;
      // no page any more, or one from before the bridge: the answer lines, as they were sent
      let pre = body.querySelector('.ap-lines');
      if (!fr || fr.legacy) {
        if (!pre) { pre = document.createElement('pre'); pre.className = 'ap-lines'; body.appendChild(pre); }
        pre.textContent = lines.join('\n') || '(no answers)';
      } else if (pre) pre.remove();
    });
  }
  function paintAskHead(sid) {
    const s = askSession(sid), sec = askSections.get(sid);
    if (!s || !sec) return;
    const h = sec.head, t = askTileOf(sid), rs = roundsOf(s);
    paintAskMark(h.querySelector('.ap-mark'), sid);
    h.querySelector('.ap-abbr').textContent = askAbbr(s);
    h.querySelector('.ap-name').textContent = askName(s);
    const last = rs[rs.length - 1];
    const asked = last && last.created ? askTime(last.created) : '';
    h.querySelector('.ap-meta').textContent = [s.name, s.account, rs.length > 1 ? `${rs.length} pages` : `round ${last ? show(last.round) : '?'}`, asked && `asked ${asked}`, s.ended ? 'session ended' : !t && 'outside the deck'].filter(Boolean).join(' · ');
    let total = 0, answered = 0, later = 0;
    for (const r of rs) { const p = askFrameProg(r.id); total += r.total || 0; answered += p ? p.answered : (r.answered || 0); later += p ? p.later : (r.later || 0); }
    const unsent = askUnsent(s);
    h.querySelector('.ap-count').textContent = askToRead(s) && !total ? 'a summary: comments are optional' : `${answered} of ${total} answered` + (later ? `, ${later} later` : '') + (unsent ? '' : ' · sent');
    const done = h.querySelector('.ap-done');
    done.disabled = !unsent || !!sec.busy || st.guest;
    done.textContent = unsent ? 'Done' : 'Sent';
    done.title = st.guest ? guestLine() : !unsent ? 'Sent; it shows read-only until the session reads it' : s.ended ? 'Its session has ended: save the answers file next to the page; it is read when the session is resumed' : t ? 'Save the answers file next to the page and tell the session where it is, in one line (after its turn, if it is busy)' : 'Save the answers file next to the page; the session picks it up';
    const dis = h.querySelector('.ap-dismiss'); dis.hidden = !askSummary(s) || st.guest;
    if (!dis.classList.contains('danger')) { dis.textContent = 'Dismiss'; dis.title = 'Put the summary away; the session is told nothing. It stays under Recently answered'; }
    const term = h.querySelector('.ap-term');
    term.textContent = t ? 'Answer in the terminal' : 'Answer in its terminal';
    term.title = t ? `Close this and go to the session (${askKh().asks || 'Cmd+Shift+A'} brings it back)` : 'It runs outside the deck: close this and answer it there';
    h.querySelector('.ap-discard').disabled = st.guest || !askDrafted(s);
    paintFlash(sec);
  }
  // the section's line of text: a flash while it lasts, else (a guest) why it is read-only
  function paintFlash(sec) { const f = sec.head.querySelector('.ap-flash'); const t = sec.flash || (st.guest ? guestLine() : ''); if (f.textContent !== t) f.textContent = t; }
  function askFlash(sid, text, ms = 5000) {
    const sec = askSections.get(sid); if (!sec) return;
    sec.flash = text; paintFlash(sec);
    clearTimeout(sec.flashT); sec.flashT = setTimeout(() => { sec.flash = ''; paintFlash(sec); }, ms);
  }

  // ---- the bridge to the framed pages (the skill's page.html, "the host bridge")
  const askPost = (fr, m) => { try { fr.frame.contentWindow.postMessage(Object.assign({ id: fr.id }, m), '*'); } catch (e) { /* reloading */ } };
  async function askLoad(fr) {
    if (fr.kind === 'log') {
      let s = null; try { s = await deck.askLogState(fr.id); } catch (e) { s = null; }
      askPost(fr, { askpage: 'load', state: s || {}, readonly: true });
      askEnsureLocked(fr);
      return;
    }
    const r = roundsOf(askSession(fr.sid)).find(x => x.id === fr.id);
    let s = null; try { s = await deck.askDraftGet(fr.id); } catch (e) { s = null; }
    const ro = !!(r && r.sent) || st.guest;                // a guest's pages are read-only: the deck takes no draft
    askPost(fr, { askpage: 'load', state: s || {}, readonly: ro });   // the deck's copy is the one every view shares
    if (ro) { fr.locked = true; askEnsureLocked(fr); }
  }
  // A page built before the skill's read-only lock still takes clicks: one that does not say it is locked gets a
  // cover over its frame, so what was sent stays as it was sent
  function askEnsureLocked(fr) { askGet(fr).then(m => { if (!m || m.locked !== true) fr.wrap.classList.add('blocked'); }); }
  function askGet(fr, ms = 3000) {
    return new Promise(res => {
      const req = ++askReq;
      const timer = setTimeout(() => { fr.waiters.delete(req); res(null); }, ms);
      fr.waiters.set(req, m => { clearTimeout(timer); res(m); });
      askPost(fr, { askpage: 'get', req });
    });
  }
  window.addEventListener('message', ev => {
    const m = ev.data;
    if (!m || typeof m !== 'object' || typeof m.askpage !== 'string') return;
    let fr = null;
    for (const map of [askFrames, logFrames]) for (const x of map.values()) if (x.frame.contentWindow === ev.source) { fr = x; break; }
    if (!fr || m.id !== fr.id) return;
    if (ev.origin !== 'null' && ev.origin !== location.origin) return;     // a sandboxed page's origin is opaque
    const prog = () => ({ drafted: +m.drafted || 0, answered: +m.answered || 0, later: +m.later || 0, total: +m.total || 0 });
    if (m.askpage === 'ready') { fr.ready = true; if (fr.kind === 'ask') fr.prog = prog(); if (m.h) fr.frame.style.height = `${m.h}px`; askLoad(fr); rescroll(); }
    else if (m.askpage === 'change') {
      if (fr.kind !== 'ask' || fr.locked || st.guest) return;
      fr.prog = prog();
      deck.askDraft(fr.id, { state: m.state || {}, drafted: fr.prog.drafted, answered: fr.prog.answered, later: fr.prog.later, total: fr.prog.total });
      paintAskHead(fr.sid);
    } else if (m.askpage === 'height') { if (m.h > 0) fr.frame.style.height = `${Math.ceil(m.h)}px`; rescroll(); }
    else if (m.askpage === 'answers') { const w = fr.waiters.get(m.req); if (w) { fr.waiters.delete(m.req); w(m); } }
  });

  // ---- the buttons
  async function askCollect(sid) {
    const s = askSession(sid); if (!s) return null;
    const pages = [];
    let old = 0;
    for (const r of roundsOf(s)) {
      if (r.sent) continue;                             // already sent: read-only until the session reads it
      const fr = askFrames.get(r.id);
      if (fr && fr.legacy) { old++; continue; }        // an older page: its own buttons answer it
      if (!fr || !fr.ready) { askFlash(sid, 'The page is still loading; try again in a moment.'); return null; }
      const m = await askGet(fr);
      if (!m || !m.answers) { askFlash(sid, 'The page did not answer; try again.'); return null; }
      pages.push({ id: r.id, answers: m.answers });
    }
    if (!pages.length && old) { askFlash(sid, 'This page was made by an older ask-page skill: use its own Copy all answers or Done.', 8000); return null; }
    return pages;
  }
  // the Copy-all text (lib/asks.js composeDone): each page's Copy-all lines, headed by its page id
  function askText(pages) {
    return pages.filter(p => (p.answers.lines || []).some(l => String(l).trim())).map(p => [p.id, ...p.answers.lines].join('\n')).join('\n');
  }
  async function askDone(sid) {
    const all = await askCollect(sid); if (!all) return;
    const pages = all.filter(p => askText([p]).trim());      // a page nobody touched stays open (a summary beside questions)
    if (!pages.length) { const s0 = askSession(sid); askFlash(sid, s0 && askSummary(s0) ? 'Nothing written yet: comment, or press Dismiss.' : 'Nothing answered yet: pick an option or a reply, or type in a box.'); return; }
    const sec = askSections.get(sid), btn = sec && sec.head.querySelector('.ap-done');
    if (sec) sec.busy = true;
    if (btn) btn.disabled = true;
    try {
      const res = (await deck.askDone(sid, pages)) || {};
      for (const p of pages) { const fr = askFrames.get(p.id); if (fr) { fr.locked = true; askPost(fr, { askpage: 'lock' }); askEnsureLocked(fr); } }
      const t = askTileOf(sid), s = askSession(sid);
      let msg;
      // every Done saves the answers file next to the page; a session in this deck (res.tileId) also gets ONE line naming it
      if (!res.tileId && s && s.ended) msg = `Saved the answers file for ${s.name}. Its session has ended, so it is read when the session is resumed.`;
      else if (!res.tileId) msg = `Saved the answers file for ${s ? s.name : 'it'} (it runs outside the deck); it picks it up if it is watching.`;
      else if (res.esc) msg = 'Done: saved the answers file, pressed Esc on its picker, then told it where the file is.';
      else if (t && (t.status === 'busy' || t.status === 'waiting' || t.status === 'asleep' || t.status === 'starting')) msg = `Done: saved the answers file; ${tileTitle(t)} gets one line naming it as soon as it is back at its prompt.`;
      else msg = 'Done: saved the answers file, and one line naming it goes in as your next message.';
      // Done closes a session's ask (Settings -> Asks, on by default); the every-session view stays open while
      // another session still waits
      const others = st.asks.some(x => x.sessionId !== sid && askUnsent(x));
      const close = askCfg().closeOnDone !== false && (askPaneMode === sid || (askPaneMode === 'all' && !others));
      if (sec) sec.busy = false;
      if (close) { closeAskPane({ toTile: t && res.tileId && askPaneMode === sid ? t.id : null }); paneNote(msg, 5000); }
      else askFlash(sid, msg, 8000);
    } catch (e) {
      if (sec) sec.busy = false;
      askFlash(sid, String((e && e.message) || e), 8000);
      if (btn) btn.disabled = false;
    }
  }
  // Dismiss: the session's summary goes off the list, and nothing is typed into the session. Comments written on it and
  // not sent would be lost, so then the button asks once more.
  async function askDismiss(sid, btn) {
    const s = askSession(sid); if (!s) return;
    const n = roundsOf(s).reduce((k, r) => k + (r.sent || r.kind !== 'summary' ? 0 : Math.max(r.drafted || 0, (askFrameProg(r.id) || {}).drafted || 0)), 0);
    if (n && btn && !btn.classList.contains('danger')) {
      btn.classList.add('danger'); btn.textContent = `Sure? ${n} comment${plural(n)} not sent`;
      clearTimeout(btn._t); btn._t = setTimeout(() => { btn.classList.remove('danger'); paintAskHead(sid); }, 6000);
      return;
    }
    if (btn) { clearTimeout(btn._t); btn.classList.remove('danger'); }
    const others = st.asks.some(x => (x.sessionId !== sid ? askUnsent(x) : roundsOf(x).some(r => !r.sent && r.kind !== 'summary')));
    try {
      await deck.askDismiss(sid);
      const msg = 'Summary dismissed; the session was told nothing.';
      if (askCfg().closeOnDone !== false && !others) { closeAskPane({}); paneNote(msg, 4000); } else askFlash(sid, msg);
    } catch (e) { askFlash(sid, String((e && e.message) || e), 8000); }
  }
  async function askCopy(sid) {
    const pages = await askCollect(sid); if (!pages) return;
    const text = askText(pages);
    if (!text.trim()) { askFlash(sid, 'Nothing answered yet.'); return; }
    await deck.writeClipboard(text);
    const n = text.split('\n').length;
    askFlash(sid, `Copied ${n} line${plural(n)}: paste them into the session's terminal.`);
  }
  function askToTerminal(sid) { const t = askTileOf(sid); closeAskPane({ toTile: t ? t.id : null }); }
  function askConfirmOn(sid) {
    const sec = askSections.get(sid), s = askSession(sid); if (!sec || !s) return;
    const n = askDrafted(s); if (!n) return;
    sec.head.querySelector('.ap-row').hidden = true;
    const c = sec.head.querySelector('.ap-confirm'); c.hidden = false;
    c.querySelector('.ap-confirm-text').textContent = `Discard the ${n} answer${plural(n)} in progress for ${askName(s)}? The questions stay; you answer them in the terminal.`;
    // hard to misclick: the safe choice is where Done was, and Discard only arms after a moment
    const yes = c.querySelector('.ap-discard-yes'); yes.disabled = true; setTimeout(() => { yes.disabled = false; }, 700);
    c.querySelector('.ap-keep').focus();
  }
  function askConfirmOff(sid) {
    const sec = askSections.get(sid); if (!sec) return;
    sec.head.querySelector('.ap-row').hidden = false; sec.head.querySelector('.ap-confirm').hidden = true;
  }
  async function askDiscard(sid) {
    const s = askSession(sid); if (!s) return;
    for (const r of roundsOf(s)) { if (r.sent) continue; const fr = askFrames.get(r.id); if (fr) askPost(fr, { askpage: 'clear' }); try { await deck.askClear(r.id); } catch (e) { /* gone */ } }
    askConfirmOff(sid);
    askToTerminal(sid);                 // the same as opening it, entering nothing, and answering in the terminal
  }

  // The row asked for, at the top. On a first open the pages above it are still loading (a frame is 320px until its
  // page says how tall it is), so the place is taken again as each one grows, for a moment, until the person
  // scrolls, clicks or types (windows/src/asks.hpp's host document does the same).
  let scrollTarget = null, scrollUntil = 0;
  function rescroll() {
    if (Date.now() > scrollUntil) return;
    const target = scrollTarget === RECENT ? recentSec : scrollTarget && askSections.get(scrollTarget) ? askSections.get(scrollTarget).el : null;
    askScroll.scrollTop = target ? target.offsetTop : 0;
  }
  for (const ev of ['wheel', 'mousedown', 'keydown']) window.addEventListener(ev, () => { scrollUntil = 0; }, { capture: true, passive: true });

  // ---- the board (core/deck/board.hpp): its own mode. The lines newest first, a box to post or reply (Enter posts,
  // Shift+Enter is a new line). As the Windows pane draws it (windows/src/asks.hpp render, the host's board()).
  let boardSec = null, boardReplyTo = '', boardFlashText = '', boardFlashT = 0;
  const setText = (el, text) => { if (el.textContent !== text) el.textContent = text; };
  function boardFlash(text, ms = 6000) { boardFlashText = text; clearTimeout(boardFlashT); boardFlashT = setTimeout(() => { boardFlashText = ''; paintBoard(); }, ms); paintBoard(); }
  // `all` (0.9.14): the person's own line for every session - the deck types it to each as it works (core boardPost)
  async function boardSend(all) {
    all = all === true;
    const box = boardSec && boardSec.querySelector('.ap-bbox');
    const text = box ? box.value.trim() : '';
    if (!text) { boardFlash('Nothing typed.', 3000); return; }
    const to = boardReplyTo;
    if (all && to) { boardFlash('An answer goes to the session that wrote the line: press Not a reply first.'); return; }
    try {
      const res = all ? await deck.boardPost(text, '', true) : await deck.boardPost(text, to);
      boardReplyTo = ''; box.value = '';
      if (all) {
        const told = (res && res.told) || 0;
        boardFlash(`${(res && res.id) || 'It'}${res && res.everyone ? ` is on the board, for every session: typed now to the ${told} that ${told === 1 ? 'is' : 'are'} working, to the others when they next work.` : ' is on the board. This deck is older than 0.9.14: it was typed to no session.'}`, 9000);
        return;
      }
      boardFlash(`${(res && res.id) || 'It'}${to ? ` is on the board. The deck types it to the session that wrote ${to}, if that session is still here.` : ' is on the board.'}`);
    } catch (e) { boardFlash(String(e.message || e), 12000); }
  }
  function paintBoard() {
    const B = askPaneMode === 'board' ? (st.board || { lines: [], count: 0 }) : null;
    if (!B) { if (boardSec) boardSec.hidden = true; return; }
    if (!boardSec) {
      boardSec = document.createElement('section'); boardSec.className = 'ap-sess ap-board'; boardSec.style.order = '-1';
      boardSec.innerHTML = '<div class="ap-head"><div class="ap-who"><span class="ap-name">Board</span><span class="ap-meta"></span></div>'
        + '<textarea class="ap-bbox" rows="2"></textarea>'
        + '<div class="ap-row"><button type="button" class="ap-bpost primary">Post</button><button type="button" class="ap-ball" hidden>To every session</button><button type="button" class="ap-boff" hidden>Not a reply</button><span class="ap-flash" aria-live="polite"></span></div></div><div class="ap-body ap-blines"></div>';
      const box = boardSec.querySelector('.ap-bbox');
      boardSec.querySelector('.ap-bpost').addEventListener('click', () => boardSend(false));
      { const all = boardSec.querySelector('.ap-ball'); all.title = 'Put the line on the board and have the deck type it to every session: now to each that is working, to the others when they next work. None is woken for it. 400 characters at most.'; all.addEventListener('click', () => boardSend(true)); }
      boardSec.querySelector('.ap-boff').addEventListener('click', () => { boardReplyTo = ''; paintBoard(); });
      box.addEventListener('keydown', ev => { if (ev.key === 'Enter' && !ev.shiftKey && !ev.ctrlKey && !ev.metaKey && !ev.altKey && !ev.isComposing) { ev.preventDefault(); boardSend(); } });
      askList.appendChild(boardSec);
      requestAnimationFrame(() => box.focus());
    }
    boardSec.hidden = false;
    const lines = Array.isArray(B.lines) ? B.lines : [];
    const nb = B.count || 0;
    const box = boardSec.querySelector('.ap-bbox');
    box.placeholder = boardReplyTo ? `Your answer to ${boardReplyTo}: it is typed to the session that wrote it. Enter posts.` : 'Write on the board. Enter posts it for whoever reads the board; Shift+Enter is a new line.';
    setText(boardSec.querySelector('.ap-meta'), nb ? `${nb} line${plural(nb)}${B.hint ? ' · idle sessions are told of new lines' : ' · sessions read it when they choose'}` : 'Nothing on it yet. Sessions post with deck-board; you can write here.');
    setText(boardSec.querySelector('.ap-flash'), boardFlashText);
    setText(boardSec.querySelector('.ap-bpost'), boardReplyTo ? `Reply to ${boardReplyTo}` : 'Post');
    boardSec.querySelector('.ap-boff').hidden = !boardReplyTo;
    boardSec.querySelector('.ap-ball').hidden = !!boardReplyTo || B.everyone === false;   // not an answer, not with the setting off
    const rowsEl = boardSec.querySelector('.ap-blines');
    const want = new Set(lines.map(l => l.id));
    for (const el of [...rowsEl.children]) if (!want.has(el.dataset.id)) el.remove();
    lines.slice().reverse().forEach((L, i) => {
      let row = null;
      for (const el of rowsEl.children) if (el.dataset.id === L.id) { row = el; break; }
      if (!row) {
        row = document.createElement('div'); row.className = 'ap-bline'; row.dataset.id = L.id;
        row.innerHTML = '<div class="ap-bhead"><span class="ap-bid"></span><span class="ap-name"></span><span class="ap-meta"></span><button type="button" class="ap-bgo">Go to it</button><button type="button" class="ap-breply"></button></div><div class="ap-btext"></div>';
        row.querySelector('.ap-breply').addEventListener('click', () => { boardReplyTo = boardReplyTo === L.id ? '' : L.id; paintBoard(); boardSec.querySelector('.ap-bbox').focus(); });
        row.querySelector('.ap-bgo').addEventListener('click', () => { if (L.tile) closeAskPane({ toTile: L.tile }); });
        rowsEl.appendChild(row);
      }
      row.style.order = String(i);
      row.classList.toggle('reply', !!L.replyTo); row.classList.toggle('user', !!L.user);
      setText(row.querySelector('.ap-bid'), L.id);
      setText(row.querySelector('.ap-name'), L.user ? 'You' : (L.title || '(no title)'));
      setText(row.querySelector('.ap-meta'), [L.user || !L.kind || L.kind === 'claude' ? '' : L.kind, L.user ? '' : (L.account || ''), askTime(L.at), L.replyTo ? `reply to ${L.replyTo}` : '',
        Array.isArray(L.to) && L.to.length ? 'for ' + L.to.slice(0, 3).join(', ') + (L.to.length > 3 ? ` and ${L.to.length - 3} more` : '') : ''].filter(Boolean).join(' · '));   // (a line with --to: board.hpp)
      setText(row.querySelector('.ap-btext'), L.text || '');
      row.querySelector('.ap-bgo').hidden = !L.open;
      setText(row.querySelector('.ap-breply'), boardReplyTo === L.id ? 'Replying' : 'Reply');
    });
  }
  // ---- the session launch pages: 'launch:<page id>' shows one alone, 'all' shows them under the asks. The rows and
  // buttons of the Windows pane (windows/src/asks.hpp render + launchUi, askcards.hpp launchSection), from meta.launches.
  // Nothing of a run's own LAUNCH.html is loaded: a page out of a run folder must not be able to start a session.
  const launchSecs = new Map();    // launch page id -> its section
  const launchShown = new Set();   // '<page id>\n<dir>': the rows whose ask is shown
  const launchText = new Map();    // the same key -> the ask, as the deck read it
  const launchFlashes = new Map(); // page id -> { text, timer }
  let launchSure = '', launchSureT = 0;   // 'dismiss\n<page id>' / 'all\n<page id>': that button was pressed once and asks "sure?"
  let launchTitle = '';            // the page the pane shows alone (said when it leaves the list)
  let launchSendPage = false;      // ...and whether it is text for sessions that already run (core/deck/launchpages.hpp "send")
  let launchRunPage = false;       // ...or commands to run (core/deck/runpage.hpp)
  const joinDot = parts => parts.filter(Boolean).join(' · ');
  const set = (el, text) => { if (el.textContent !== text) el.textContent = text; };
  function launchFlash(id, text, ms = 6000) {
    const was = launchFlashes.get(id); if (was) clearTimeout(was.timer);
    launchFlashes.set(id, { text, timer: setTimeout(() => { launchFlashes.delete(id); paintLaunches(); }, ms) });
    paintLaunches();
  }
  function setLaunchSure(v) {
    launchSure = v; clearTimeout(launchSureT); launchSureT = 0;
    if (v) launchSureT = setTimeout(() => { launchSureT = 0; launchSure = ''; paintLaunches(); }, 6000);
    paintLaunches();
  }
  // a row can be started when the deck has its account; a send page's row can be sent when the deck found the session it names
  const launchFound = r => !!(r.to && typeof r.to === 'object' && typeof r.to.id === 'string');
  const launchCanStart = (r, send) => !(r.started && typeof r.started === 'object') && (send === true ? launchFound(r) : !!(r.acct && typeof r.acct === 'object')) && !st.guest;
  // a send page's "Send all": every row that can be sent, one after another; the first the deck refuses stops the rest and says why
  async function launchSendAll(id, rows) {
    let ok = 0;
    for (let i = 0; i < rows.length; i++) {
      try { await deck.launchSend(id, rows[i].dir); ok++; }
      catch (e) { launchFlash(id, `"${rows[i].tile}" was not sent: ${e.message || e}. ${ok ? `${ok} sent before it; the` : 'The'} rest were left.`, 15000); return; }
    }
    launchFlash(id, `Sent to ${ok} session${plural(ok)}: each is typed its text as soon as it can take it.`, 8000);
  }
  // every row that can be started, one after another; the first that is refused stops the rest and says why
  async function launchStartAll(id, rows) {
    let ok = 0;
    for (let i = 0; i < rows.length; i++) {
      launchFlash(id, `Starting "${rows[i].tile}" (${i + 1} of ${rows.length})…`, 20000);
      try { await deck.launchStart(id, rows[i].dir); ok++; }
      catch (e) { launchFlash(id, `"${rows[i].tile}" was not started: ${e.message || e}. ${ok ? `${ok} started before it; the` : 'The'} rest were left.`, 15000); return; }
    }
    launchFlash(id, `${ok} session${plural(ok)} starting: each ask is typed at its tile's first prompt.`, 8000);
  }
  async function launchUi(what, id, dir) {
    const l = launchById(id);
    if (!l) return;
    const send = l.kind === 'send';                   // text for sessions that already run: Send in the place of Start
    // a "sure?" stands for one press: this press answers it, or (any other button) takes it back
    const sure = launchSure;
    if (sure && sure !== (what === 'launch-dismiss' ? 'dismiss\n' : what === 'launch-start-all' ? 'all\n' : '?\n') + id) setLaunchSure('');
    if (what === 'launch-dismiss') {
      if (sure !== 'dismiss\n' + id) { setLaunchSure('dismiss\n' + id); return; }
      launchSure = ''; clearTimeout(launchSureT);
      try { await deck.launchDismiss(id); } catch (e) { launchFlash(id, String(e.message || e)); }
      return;
    }
    if (l.kind === 'run') { runUi(what, l, dir); return; }
    if (what === 'launch-start-all') {
      const rows = (l.rows || []).filter(r => launchCanStart(r, send)).map(r => ({ dir: r.dir, tile: r.tile }));
      if (!rows.length) return;
      if (sure !== 'all\n' + id) { setLaunchSure('all\n' + id); return; }
      launchSure = ''; clearTimeout(launchSureT);
      if (send) launchSendAll(id, rows); else launchStartAll(id, rows);
      return;
    }
    if (what === 'launch-open') { deck.launchOpen(id); return; }
    const r = (l.rows || []).find(x => x.dir === dir);
    if (!r) return;
    const key = id + '\n' + dir, tile = r.tile || '';
    if (what === 'launch-start' && send) {
      if (!launchCanStart(r, true)) return;
      try {
        const res = await deck.launchSend(id, dir) || {};
        launchFlash(id, `Sent to "${res.title || tile}": ` + (res.when === 'idle' ? 'it is typed at its idle prompt.' : res.state === 'busy' ? 'it is typed between two of its steps.'
          : res.state === 'asleep' ? 'the session is woken and it is typed at its prompt.' : 'it is typed at its prompt.'), 8000);
      } catch (e) { launchFlash(id, `"${tile}" was not sent: ${e.message || e}`, 12000); }
    } else if (what === 'launch-start') {
      if (!launchCanStart(r)) return;
      launchFlash(id, `Starting "${tile}"…`, 20000);
      try { await deck.launchStart(id, dir); launchFlash(id, `"${tile}" is starting, named so: its ask is typed at its first prompt.`); }
      catch (e) { launchFlash(id, `"${tile}" was not started: ${e.message || e}`, 12000); }
    } else if (what === 'launch-copy-rename') { deck.writeClipboard(r.rename || ''); launchFlash(id, `Copied: ${r.rename || ''}`); }
    else if (what === 'launch-copy-ask' || what === 'launch-show') {
      const copy = what === 'launch-copy-ask';
      if (!copy && launchShown.has(key)) { launchShown.delete(key); paintLaunches(); return; }
      try {
        const res = await deck.launchAsk(id, dir);
        const text = String((res && res.text) || '');
        launchText.set(key, text);
        if (copy) { deck.writeClipboard(text); launchFlash(id, `${send ? 'The text for' : 'The ask of'} "${tile}" is on the clipboard (${res && res.chars != null ? res.chars : text.length} characters).`); }
        else { launchShown.add(key); paintLaunches(); }
      } catch (e) { launchFlash(id, String(e.message || e), 12000); }
    } else if (what === 'launch-tick') { try { await deck.launchTick(id, dir, !(r.started && typeof r.started === 'object')); } catch (e) { launchFlash(id, String(e.message || e)); } }
    else if (what === 'launch-approve' && send) {
      // (0.9.15) approve the text this page shows, or take a standing approval back. What was shown goes with the call:
      // the deck refuses when the file says something else by now, so nobody approves a text they did not read.
      if (st.guest) return;
      const ap = r.approved && typeof r.approved === 'object' ? r.approved : null, stands = !!ap && !ap.void;
      if (!stands && !(launchShown.has(key) && launchText.has(key))) { launchFlash(id, `Show the text of "${tile}" first: you approve what you have read.`, 8000); return; }
      try {
        const res = await deck.launchApprove(id, dir, !stands, stands ? '' : launchText.get(key)) || {};
        // (the deck tells the session that made the page, in one line at its idle prompt; when it could not, it says why)
        const chars = res.chars != null ? res.chars : launchText.get(key).length;
        launchFlash(id, stands ? `The approval of the text for "${tile}" was taken back.`
          : res.told ? `Approved for "${tile}" (${chars} characters): the page's session "${res.session || ''}" is told, and may send exactly this text as yours. Nothing was typed into "${tile}".`
          : `Approved for "${tile}" (${chars} characters): the page's session may send exactly this text as yours. It was not told: ${res.why || 'this deck did not say why'}.`, 10000);
      } catch (e) { launchFlash(id, `"${tile}" was not approved: ${e.message || e}`, 12000); }
    }
  }
  // ---- a page whose button runs commands (core/deck/runpage.hpp; windows/src/asks.hpp runModel + runSection + runUi, the
  // same words). Its rows are what the deck read when this pane opened it, never the record's words; its look is the deck's
  // answer too. The red one is for commands nothing has checked.
  const runs = new Map();          // page id -> { shown, built, error, asked, read: Set of the rows ticked as read }
  const runMine = new Set();       // pressed in this window: its tile is placed here
  const runOf = id => { let p = runs.get(id); if (!p) { p = { shown: null, built: undefined, error: '', asked: false, read: new Set() }; runs.set(id, p); } return p; };
  async function runAsk(id, built) {
    const p = runOf(id);
    if (p.asked) return;
    p.asked = true;
    try { const r = await deck.runShow(id); p.error = ''; if (!p.shown || p.shown.sha !== r.sha) p.read.clear(); p.shown = r; }   // (other words than before: read them anew)
    catch (e) { p.error = String(e.message || e); p.shown = null; p.read.clear(); }
    p.asked = false; p.built = built;
    paintLaunches();
  }
  async function runUi(what, l, dir) {
    const id = l.id, p = runOf(id), ran = l.ran && typeof l.ran === 'object' ? l.ran : null;
    if (what === 'run-tick') {
      if (ran || st.guest || !p.shown) return;
      if (p.read.has(dir)) p.read.delete(dir); else p.read.add(dir);
      paintLaunches();
    } else if (what === 'run-go') {
      if (st.guest || !p.shown || ran) return;
      runMine.add(id);
      try { const r = await deck.runStart(id, p.shown.sha, [...p.read].sort()) || {}; if (typeof r.tile === 'string' && runMine.delete(id)) tell({ ev: 'runTile', id, tile: r.tile }); }
      catch (e) { runMine.delete(id); launchFlash(id, `Nothing was run: ${e.message || e}.`, 15000); runAsk(id, l.built); }
    } else if (what === 'run-stop') {
      try { await deck.runStop(id); runMine.delete(id); launchFlash(id, 'Taken back: nothing was run.', 8000); } catch (e) { launchFlash(id, String(e.message || e), 8000); }
    } else if (what === 'run-tile') { if (ran && typeof ran.tile === 'string') tell({ ev: 'runTile', id, tile: ran.tile }); }
    else if (what === 'run-copy') {
      const all = p.shown ? p.shown.rows.map(r => r.command).join('\n') : '';
      if (all) { deck.writeClipboard(all); launchFlash(id, 'The commands are on the clipboard.'); }
    }
  }
  function paintRun(L, k, one) {
    const id = L.id;
    let el = launchSecs.get(id);
    if (!el) {
      el = document.createElement('section'); el.dataset.launch = id;
      el.innerHTML = '<div class="ap-head"><div class="ap-rstripe"></div><div class="ap-who"><span class="ap-name"></span><span class="ap-meta"></span></div><div class="ap-rband"></div>'
        + '<div class="ap-lnote"></div><div class="ap-rguide"></div><div class="ap-rstate"></div></div><div class="ap-body ap-lnrows"></div>'
        + '<div class="ap-row ap-rfoot"><button type="button" class="ap-rgo primary"></button><button type="button" class="ap-rstop">Take it back</button><button type="button" class="ap-rtile">Go to its tile</button>'
        + '<button type="button" class="ap-dismiss"></button><button type="button" class="ap-rcopy">Copy all</button><span class="ap-count"></span><span class="ap-flash" aria-live="polite"></span></div>';
      for (const [cls, what] of [['ap-rgo', 'run-go'], ['ap-rstop', 'run-stop'], ['ap-rtile', 'run-tile'], ['ap-dismiss', 'launch-dismiss'], ['ap-rcopy', 'run-copy']])
        el.querySelector('.' + cls).addEventListener('click', ev => { if (!ev.currentTarget.disabled) launchUi(what, id, ''); });
      askList.appendChild(el); launchSecs.set(id, el);
    }
    el.style.order = String(50000 + k);
    el.hidden = !(askOpen() && (askPaneMode === 'all' || one === id));
    if (el.hidden) return;
    const p = runOf(id);
    if (!p.asked && p.built !== (L.built || 0)) { runAsk(id, L.built || 0); }
    const S = p.shown, got = !!S, calm = got && S.look === 'cleanup', ran = L.ran && typeof L.ran === 'object' ? L.ran : null, state = ran ? ran.state : '';
    const maker = typeof L.maker === 'string' ? L.maker : '', problem = got ? String(S.problem || '') : p.error, closes = !!L.close && !!maker;
    const rows = got && Array.isArray(S.rows) ? S.rows : [], n = rows.length, left = calm ? 0 : rows.filter(r => !p.read.has(r.dir)).length;
    el.className = 'ap-sess ap-run ' + (calm ? 'cleanup' : 'any');
    const text = (cls, t) => { const e = el.querySelector(cls); e.hidden = !t; set(e, t || ''); return e; };
    text('.ap-name', `${calm ? 'Clean up' : 'Run commands'}: ${L.title || ''}`);
    text('.ap-meta', joinDot([maker ? `made by "${maker}"` : 'its session is not open', L.built ? askTime(L.built) : '']));
    text('.ap-rband', calm || !got ? '' : 'WRITTEN BY A SESSION. NOTHING HAS CHECKED THESE COMMANDS.');
    text('.ap-lnote', L.note || '');
    let guide = !got ? (p.error ? '' : 'Reading the commands…')
      : calm ? 'The session may not remove these itself. The deck runs its own clean-up tool: it looks at each thing once more and skips what changed since.'
      : 'They run on this Mac with all your rights, as if you had typed them. Be certain of each one before you tick it: that it names the right folder or program, and that you can live with what it changes. '
        + 'If a line is not clear to you, don\'t run it: ask the session.';
    if (got && L.why) guide += `\nWhy the session does not run them itself: ${L.why}`;
    if (got && !calm && S.cwd) guide += `\nEach one starts in the folder ${S.cwd}`;
    if (got && L.close && !maker && !ran) guide += '\nThe tile of its session is not open any more: nothing is closed first.';
    if (got && closes) guide += `\nFirst the deck closes the tile "${maker}", once it has finished its turn. You can open that session again from the past sessions.`;
    text('.ap-rguide', guide);
    let say = '', bad = false;
    if (ran) {
      const at = askTime(ran.at), note = ran.note || '';
      if (state === 'wait') say = `You pressed Run ${at}. It waits for "${maker}"${note ? `: ${note}` : ' to finish'}. Nothing has run yet.`;
      else if (state === 'closing') say = 'Closing its session\'s tile, then it runs.';
      else if (state === 'running') say = `Running since ${at} in its own tile.`;
      else { say = `You pressed Run ${at}: ${note}.`; bad = true; }
    } else if (problem) { say = `Cannot be run: ${problem}.`; bad = true; }
    text('.ap-rstate', say).classList.toggle('bad', bad);
    const cmds = `${n} command${plural(n)}`;
    const go = text('.ap-rgo', ran || !got ? '' : calm ? (closes ? 'Run and close the session' : 'Run the clean-up') : closes ? `Run ${cmds} and close the session` : `Run ${cmds}`);
    go.disabled = !(got && !ran && !problem && !left && n && !st.guest);
    go.title = left ? 'Tick every command as read first' : 'Opens a terminal tile and runs exactly what stands here, in this order. The first that fails stops the rest.';
    text('.ap-count', ran || !got || calm ? '' : `${n - left} of ${n} read`);
    el.querySelector('.ap-rstop').hidden = state !== 'wait';
    el.querySelector('.ap-rtile').hidden = !(ran && typeof ran.tile === 'string' && state !== 'stopped');
    text('.ap-dismiss', launchSure === 'dismiss\n' + id ? 'Sure? Take it off the list' : ran ? 'Dismiss' : 'Leave them');
    const fl = launchFlashes.get(id); text('.ap-flash', fl ? fl.text : '');
    const canTick = !calm && !ran && !problem && !st.guest;
    const rowsEl = el.querySelector('.ap-lnrows'), key = JSON.stringify([calm, canTick, rows, [...p.read].sort()]);
    if (rowsEl.dataset.key === key) return;
    rowsEl.dataset.key = key; rowsEl.textContent = '';
    rows.forEach((R, i) => {
      const row = document.createElement('div'); row.className = 'ap-lnrow'; row.dataset.dir = R.dir;
      const head = document.createElement('div'); head.className = 'ap-lnline';
      const nm = document.createElement('span'); nm.className = 'ap-name'; nm.textContent = `${i + 1}. ${R.what || ''}`; head.append(nm); row.append(head);
      for (const [lab, v] of [['', R.does], ['Changes:', R.changes], ['Can it be undone:', R.undo], [calm ? 'Why it is safe:' : 'The session says it checked:', R.checked]]) {
        if (!v) continue;
        const d = document.createElement('div'); d.className = 'ap-rfact';
        if (lab) { const b = document.createElement('b'); b.textContent = lab + ' '; d.append(b); }
        d.append(v); row.append(d);
      }
      const pre = document.createElement('pre'); pre.className = 'ap-lines'; pre.textContent = R.command; row.append(pre);
      if (!calm) {
        const on = p.read.has(R.dir), b = document.createElement('button'); b.type = 'button'; b.className = 'ap-rread' + (on ? ' primary' : '');
        b.textContent = on ? '✓ I read this command' : 'I read this command'; b.disabled = !canTick; b.addEventListener('click', () => launchUi('run-tick', id, R.dir)); row.append(b);
      }
      rowsEl.append(row);
    });
  }
  function paintLaunches() {
    const one = launchModeId();
    const want = new Set(st.launches.map(l => l.id));
    for (const [id, el] of [...launchSecs]) if (!want.has(id)) { el.remove(); launchSecs.delete(id); }
    for (const k of [...launchShown]) if (!want.has(k.slice(0, k.indexOf('\n')))) { launchShown.delete(k); launchText.delete(k); }
    for (const id of [...runs.keys()]) if (!want.has(id)) { runs.delete(id); runMine.delete(id); }
    st.launches.forEach((L, k) => {
      const id = L.id;
      if (L.kind === 'run') { paintRun(L, k, one); return; }
      let el = launchSecs.get(id);
      if (!el) {
        el = document.createElement('section'); el.className = 'ap-sess ap-launch'; el.dataset.launch = id;
        el.innerHTML = '<div class="ap-head"><div class="ap-who"><span class="ap-name"></span><span class="ap-meta"></span></div><div class="ap-lnote" hidden></div>'
          + '<div class="ap-row"><button type="button" class="ap-all"></button><button type="button" class="ap-dismiss"></button><button type="button" class="ap-open">Open the page</button>'
          + '<span class="ap-count"></span><span class="ap-flash" aria-live="polite"></span></div></div><div class="ap-body ap-lnrows"></div>';
        el.querySelector('.ap-all').addEventListener('click', () => launchUi('launch-start-all', id, ''));
        el.querySelector('.ap-dismiss').addEventListener('click', () => launchUi('launch-dismiss', id, ''));
        el.querySelector('.ap-open').addEventListener('click', () => launchUi('launch-open', id, ''));
        el.querySelector('.ap-open').title = "The run's own LAUNCH.html, in the browser";
        askList.appendChild(el); launchSecs.set(id, el);
      }
      el.style.order = String(50000 + k);
      el.hidden = !(askOpen() && (askPaneMode === 'all' || one === id));
      if (el.hidden) return;
      const rows = Array.isArray(L.rows) ? L.rows : [];
      // a page of text for sessions that already run ("send"): Send in the place of Start, the session the deck found for
      // each row in the place of an account, no rename (windows/src/asks.hpp render, the same words)
      const send = L.kind === 'send', idleOnly = L.when === 'idle';
      const toStart = rows.filter(r => launchCanStart(r, send)).length;
      set(el.querySelector('.ap-name'), `${send ? 'Send to sessions' : 'Start sessions'}: ${L.title || ''}`);
      set(el.querySelector('.ap-meta'), joinDot([L.run || '', L.built ? `built ${askTime(L.built)}` : '']));
      { const nt = el.querySelector('.ap-lnote'); nt.hidden = !L.note; set(nt, L.note || ''); }   // the page's note for the person, as it was written
      set(el.querySelector('.ap-count'), `${L.started || 0} of ${L.total || 0} ${send ? 'sent' : 'started'}`);
      el.querySelector('.ap-all').title = send ? 'Send every row that is not sent yet, one after another: each row\'s text is typed into the session it names. Asks once more before it does.'
        : 'Start every row that is not started yet, one after another: each a new tile on its row\'s account. Asks once more before it does.';
      el.querySelector('.ap-dismiss').title = send ? 'Take this page off the list. What was sent stays sent; building the page again lists it again. Asks once more before it does.'
        : 'Take this page off the list. The sessions already started stay as they are; building the page again lists it again. Asks once more before it does.';
      const fl = launchFlashes.get(id); set(el.querySelector('.ap-flash'), fl ? fl.text : '');
      const all = el.querySelector('.ap-all'), allSure = launchSure === 'all\n' + id;
      all.hidden = toStart < 2; set(all, toStart < 2 ? '' : allSure ? `Sure? ${send ? 'Send to' : 'Start'} ${toStart} sessions` : `${send ? 'Send' : 'Start'} all (${toStart})`); all.classList.toggle('primary', allSure);
      set(el.querySelector('.ap-dismiss'), launchSure === 'dismiss\n' + id ? 'Sure? Dismiss' : 'Dismiss');
      el.querySelector('.ap-open').hidden = !(typeof L.page === 'string' && L.page) || st.remote;
      const rowsEl = el.querySelector('.ap-lnrows');
      const dirs = new Set(rows.map(r => r.dir));
      for (const r of [...rowsEl.children]) if (!dirs.has(r.dataset.dir)) r.remove();
      rows.forEach((R, i) => {
        let row = null;
        for (const r of rowsEl.children) if (r.dataset.dir === R.dir) { row = r; break; }
        if (!row) {
          row = document.createElement('div'); row.className = 'ap-lnrow'; row.dataset.dir = R.dir;
          row.innerHTML = '<div class="ap-lnline"><button type="button" class="ap-tick"></button><span class="ap-n"></span><span class="ap-name"></span><span class="ap-meta"></span></div>'
            + '<div class="ap-does"></div><div class="ap-state"></div>'
            + '<div class="ap-row"><button type="button" class="ap-start primary">Start</button><button type="button" class="ap-cask">Copy ask</button>'
            + '<button type="button" class="ap-cren">Copy rename</button><button type="button" class="ap-show"></button><button type="button" class="ap-appr" hidden></button></div><pre class="ap-lines" hidden></pre>';
          for (const [cls, what] of [['ap-tick', 'launch-tick'], ['ap-start', 'launch-start'], ['ap-cask', 'launch-copy-ask'], ['ap-cren', 'launch-copy-rename'], ['ap-show', 'launch-show'], ['ap-appr', 'launch-approve']])
            row.querySelector('.' + cls).addEventListener('click', ev => { if (ev.currentTarget.disabled) return; launchUi(what, id, R.dir); });
          rowsEl.appendChild(row);
        }
        row.style.order = String(i);
        const key = id + '\n' + R.dir;
        if (send) {
          const mark = R.started && typeof R.started === 'object' ? R.started : null, to = R.to && typeof R.to === 'object' ? R.to : {}, found = launchFound(R);
          const toTitle = to.title || '(no title)', why = to.why ? to.why.charAt(0).toUpperCase() + to.why.slice(1) : '';
          const doing = to.state === 'busy' ? 'working' : to.state === 'asleep' ? 'asleep: it is woken for it' : to.state === 'waiting' ? 'waiting on a question' : (to.state || '');
          const whoIs = [to.account || '', doing].filter(Boolean).join(', ');
          let state = '';
          // 0.9.15: a row approved ahead (core/deck/launchpages.hpp "A ROW THE PERSON APPROVED AHEAD"). The page says whether an
          // approval can do anything here (L.approve); the row says whether one stands, or went void when its text changed.
          // Approving needs the text on show: the person approves what they read.
          const shown = launchShown.has(key), textShown = shown && launchText.has(key);
          const may = L.approve === true && !mark, ap = may && R.approved && typeof R.approved === 'object' ? R.approved : null;
          const apOn = !!ap && !ap.void, apVoid = !!ap && !!ap.void, apAt = ap ? askTime(ap.at) : '';
          // 0.9.14: what became of the held text (a deck from before it says nothing of this, and the row is as it was)
          let notTyped = false;
          if (mark) {
            // (0.9.14) mark.by: the page's own session sent it, marked as its own; (0.9.15) or as the person's: they approved that text
            state = (mark.how !== 'sent' ? 'Ticked by hand ' : mark.by && typeof mark.approved === 'number' ? `Sent by its session "${mark.by}" as your own words (you approved this text ${askTime(mark.approved)}), `
              : mark.by ? `Sent by its session "${mark.by}", marked as that session's, ` : 'Sent here ') + askTime(mark.at) + (found && mark.how === 'sent' ? ` · to "${toTitle}"` : '');
            if (mark.how !== 'sent') { /* ticked by hand: nothing was held */ }
            else if (typeof mark.typed === 'number') { state += ` · typed ${askTime(mark.typed)}` + (mark.note ? ` (${mark.note})` : ''); notTyped = !!mark.note; }
            else if (mark.note) { state += ` · ${mark.note}`; notTyped = true; }
            else if (mark.wait) state += ' · not typed yet';
          }
          else if (!found) state = `${why || 'The deck cannot say which session this row is for'}: Send is off, Copy text still works`;
          else state = `Goes to "${toTitle}"` + (whoIs ? ` (${whoIs})` : '');
          if (apVoid) state = `The text changed after you approved it (${apAt}): the approval is void. Read it and approve again, or send it yourself`;
          else if (apOn) state += ` · you approved this text ${apAt}: its session may send it as yours`;
          row.classList.toggle('started', !!mark);
          const tick = row.querySelector('.ap-tick'); set(tick, mark ? '\u2713' : '');
          tick.title = mark ? 'Sent. Click to untick it' : 'Not sent. Click to tick it by hand, when you pasted it yourself';
          set(row.querySelector('.ap-n'), `${R.order != null ? R.order : i + 1}.`); set(row.querySelector('.ap-name'), R.tile || ''); set(row.querySelector('.ap-meta'), '');
          const does = row.querySelector('.ap-does'); does.hidden = !R.does; set(does, R.does || '');
          const stEl = row.querySelector('.ap-state'); stEl.hidden = !state; set(stEl, state); stEl.classList.toggle('bad', (!mark && !found) || notTyped || apVoid);
          const start = row.querySelector('.ap-start'); set(start, 'Send'); start.disabled = !launchCanStart(R, true);
          start.title = mark ? 'Sent already. Untick it to send it again.' : !found ? 'The deck did not find the session this row names'
            : `Types this row's text, as it is, into "${toTitle}"` + (idleOnly ? ' at its idle prompt' : ': between two of its steps if it is working, at its prompt if it is idle');
          const cask = row.querySelector('.ap-cask'); set(cask, 'Copy text'); cask.title = "The row's text, as it is in its file now, onto the clipboard";
          row.querySelector('.ap-cren').hidden = true;      // nothing is started: no rename to copy
          set(row.querySelector('.ap-show'), shown ? 'Hide the text' : 'Show the text');
          { const appr = row.querySelector('.ap-appr'); appr.hidden = !may; set(appr, !may ? '' : apOn ? `Approved ${apAt}` : apVoid ? 'Approve again' : 'Approve');
            appr.disabled = !may || st.guest || !(apOn || textShown);
            appr.title = !may ? '' : st.guest ? "Only the deck's own person approves a text"
              : apOn ? 'You approved exactly this text: the session that made this page may send it, and the deck types it as yours. Click to take the approval back'
              : !textShown ? 'Show the text first: you approve what you have read'
              : 'Approve exactly this text: the session that made this page is told, and may then send it; the deck types it as yours, with no "from a session" line. Nothing is typed into this row\'s session now'; }
          const pre = row.querySelector('.ap-lines'); pre.hidden = !(shown && launchText.has(key)); set(pre, shown && launchText.has(key) ? launchText.get(key) : '');
          return;
        }
        { const cask = row.querySelector('.ap-cask'); set(cask, 'Copy ask'); cask.title = 'The ask, as it is in its ASK.md now, onto the clipboard'; set(row.querySelector('.ap-start'), 'Start'); row.querySelector('.ap-cren').hidden = false; }
        const mark = R.started && typeof R.started === 'object' ? R.started : null, acct = R.acct && typeof R.acct === 'object' ? R.acct : null;
        const open = typeof R.tileId === 'string';
        const acctName = acct ? (acct.label || acct.id || '') : (R.account || '');
        let state = '';
        if (mark) state = (mark.how === 'deck' ? 'Started here ' : mark.how === 'seen' ? 'A tile with this name was seen ' : 'Ticked by hand ') + askTime(mark.at) + (open ? ' · its tile is open' : '');
        // what became of its ask (2026-12-31: a Gemini session sat idle without it, and the row said "Started"); a deck from before says nothing of it
        const askNote = mark && mark.how === 'deck' && typeof mark.note === 'string' ? mark.note : '';
        if (askNote) state += ` · its ask: ${askNote}`;
        else if (mark && mark.how === 'deck' && mark.wait === true) state += ' · its ask is not typed yet';
        else if (!mark && !acct && typeof R.why === 'string' && R.why) state = `${R.why}: Start is off, Copy ask still works`;   // (a Gemini or Codex row: the deck's own reason)
        else if (!mark && !acct) state = `No account in this deck's Settings is kept in ${R.account || '(none named)'}: Start is off, Copy ask still works`;
        const startTip = mark ? 'Started already. Untick it to start it again.' : !acct && typeof R.why === 'string' && R.why ? R.why : !acct ? "The deck does not know the row's account"
          : typeof R.ai === 'string' && R.ai ? `A new ${acctName} tile, named "${R.tile || ''}"; its ask is typed at its first prompt` + (R.model ? `; it starts on the program's own model (the row says "${R.model}": set it in the tile's Model menu)` : '')
          : `A new tile on ${acctName}, named "${R.tile || ''}"; its ask is typed at its first prompt` + (typeof R.modelId === 'string' ? `; model ${R.modelId}${typeof R.effort === 'string' ? `, effort ${R.effort}` : ''}` : R.model ? `; "${R.model}" is not a model the deck knows, so the account's default` : '');
        row.classList.toggle('started', !!mark);
        const tick = row.querySelector('.ap-tick'); set(tick, mark ? '\u2713' : '');
        tick.title = mark ? 'Started. Click to untick it (a tile with this name ticks it again)' : 'Not started. Click to tick it by hand';
        set(row.querySelector('.ap-n'), `${R.order != null ? R.order : i + 1}.`); set(row.querySelector('.ap-name'), R.tile || ''); set(row.querySelector('.ap-meta'), joinDot([acctName, R.model || '']));
        const does = row.querySelector('.ap-does'); does.hidden = !R.does; set(does, R.does || '');
        const stEl = row.querySelector('.ap-state'); stEl.hidden = !state; set(stEl, state); stEl.classList.toggle('bad', (!mark && !acct) || !!askNote);
        const start = row.querySelector('.ap-start'); start.disabled = !launchCanStart(R); start.title = startTip;
        { const cren = row.querySelector('.ap-cren'); cren.title = R.rename || ''; cren.hidden = !R.rename; }   // (no /rename in that program: nothing to copy)
        const shown = launchShown.has(key);
        set(row.querySelector('.ap-show'), shown ? 'Hide the ask' : 'Show the ask');
        const pre = row.querySelector('.ap-lines'); pre.hidden = !(shown && launchText.has(key)); set(pre, shown && launchText.has(key) ? launchText.get(key) : '');
      });
    });
  }

  // ---- Swift's messages
  function setState(m) {
    const wasGuest = st.guest;
    st.board = m.board && typeof m.board === 'object' ? m.board : null;
    for (const k of ['asks', 'askLog', 'launches', 'tiles', 'accounts']) st[k] = Array.isArray(m[k]) ? m[k] : [];
    st.cfg = m.cfg && typeof m.cfg === 'object' ? m.cfg : {};
    st.kh = m.kh && typeof m.kh === 'object' ? m.kh : {};
    st.guest = !!m.guest; st.guestWhy = String(m.guestWhy || '');
    st.remote = !!m.remote;
    if (typeof m.base === 'string' && m.base) st.base = m.base;
    // the pages already up are locked (a guest now) or loaded again unlocked (this deck serves them now): made afresh
    if (st.guest !== wasGuest) { for (const id of [...askFrames.keys()]) dropFrame(askFrames, id); for (const sid of askSections.keys()) askConfirmOff(sid); }
    // commands this window was told to run while their session still worked: their tile is there now
    for (const l of st.launches) if (l.kind === 'run' && l.ran && typeof l.ran === 'object' && typeof l.ran.tile === 'string' && runMine.delete(l.id)) tell({ ev: 'runTile', id: l.id, tile: l.ran.tile });
    if (askOpen() || askSections.size) paintAskPane();      // 49-asks.js paintAsks
  }
  window.deckIn = m => {
    if (!m || typeof m !== 'object') return;
    if (m.op === 'state') setState(m);
    else if (m.op === 'open') openAskPane(m.mode, m.scrollTo);
    else if (m.op === 'close') closeAskPane({ quiet: true });
    else if (m.op === 'focus') askPane.focus({ preventScroll: true });
    else if (m.op === 'reply') {
      const p = pending.get(m.rid); if (!p) return;
      pending.delete(m.rid);
      if (m.ok) p.res(m.value === undefined ? null : m.value); else p.rej(new Error(String(m.error || 'failed')));
    }
  };
  tell({ ev: 'ready' });
})();
</script></body></html>
"""#
}
