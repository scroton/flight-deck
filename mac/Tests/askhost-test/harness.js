// mac/Tests/askhost-test/harness.js - drives the Mac ask pane's host document (AskHostPage.swift) as AskPane.swift
// does, in a real browser engine (headless Edge on Windows: Blink, not WebKit), with fake ask pages that speak the
// skill's host bridge (fakepage.html). run.ps1 puts the PRELUDE before the host document's own script (it stands in
// for WKScriptMessageHandler: window.webkit.messageHandlers.deck) and the DRIVER after it.
// Each check prints `ok   <name>` or `FAIL <name>  got: ...` into the results element (id askhost-results), which run.ps1 reads.

// ---------------------------------------------------------------- PRELUDE
window.__msgs = [];
window.__reply = null;                        // m -> { ok, value | error }: the deck's answer to a call
window.webkit = { messageHandlers: { deck: { postMessage: m => {
  const c = JSON.parse(JSON.stringify(m));    // what reaches Swift is a copy (WKScriptMessage.body)
  window.__msgs.push(c);
  if ((c.ev === 'call' || c.ev === 'launchStart') && window.__reply) { const r = window.__reply(c); setTimeout(() => window.deckIn(Object.assign({ op: 'reply', rid: c.rid }, r)), 5); }
} } } };
// ---------------------------------------------------------------- PRELUDE END

// ---------------------------------------------------------------- DRIVER
(async function () {
  const PAGES = '__PAGES__';
  const out = [];
  let passed = 0, failed = 0;
  const check = (name, ok, got) => { if (ok) passed++; else failed++; out.push((ok ? 'ok   ' : 'FAIL ') + name + (ok || got === undefined ? '' : '  got: ' + JSON.stringify(got))); };
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  let cursor = 0;                             // messages before it were looked at already
  const mark = () => { cursor = window.__msgs.length; return cursor; };
  async function waitFor(pred, ms = 4000) {
    const t0 = Date.now();
    for (;;) {
      for (let i = cursor; i < window.__msgs.length; i++) if (pred(window.__msgs[i])) { cursor = i + 1; return window.__msgs[i]; }
      if (Date.now() - t0 > ms) return null;
      await sleep(20);
    }
  }
  const since = (k, pred) => window.__msgs.slice(k).filter(pred);
  // what a framed page says only to the test (__test_state)
  const winMsgs = [];
  window.addEventListener('message', ev => { if (ev.data && ev.data.askpage === '__test_state') winMsgs.push(ev.data); });
  async function pageState(frame, id) {
    const n = winMsgs.length;
    frame.contentWindow.postMessage({ askpage: '__test_state', id }, '*');
    for (let i = 0; i < 100 && winMsgs.length === n; i++) await sleep(20);
    return winMsgs[n] || null;
  }
  const $ = s => document.querySelector(s);
  const pane = document.getElementById('ask-pane');
  const title = () => pane.querySelector('.ap-title').textContent;
  const hint = () => pane.querySelector('.ap-hint').textContent;
  const deckIn = m => window.deckIn(m);

  try {
    check('host: says ready', !!(await waitFor(m => m.ev === 'ready')));
    const drafts = { ask_t1: { q1: { pick: 'o:1', text: '' } }, ask_t3: { q1: { pick: 'o:2', text: '' } } };
    window.__reply = m => {
      if (m.fn === 'askDraftGet') return { ok: true, value: drafts[m.args[0]] || null };
      if (m.fn === 'askLogState') return { ok: true, value: { q1: { pick: 'o:2' } } };
      if (m.fn === 'askDone') return { ok: true, value: { how: 'file', files: ['/Users/t/x.answers.json'], tileId: 'T1' } };
      if (m.fn === 'askClear') return { ok: true, value: true };
      return { ok: false, error: 'unexpected call ' + m.fn };
    };
    const tiles = [{ id: 'T1', kind: 'claude', sessionId: 'S1', title: 'Tile one', account: 'a1', status: 'idle' },
      { id: 'T2', kind: 'claude', sessionId: 'S2', title: 'Tile two', account: 'a1', status: 'busy' }];
    const base = { op: 'state', asks: [], askLog: [], tiles, accounts: [{ id: 'a1', abbr: 'vv' }], cfg: {},
      kh: { asks: 'Cmd+Shift+A', zoom: 'Cmd+Shift+Enter' }, guest: false, guestWhy: '', remote: false, base: PAGES };
    const R1 = { id: 'ask_t1', round: 1, total: 2, answered: 0, drafted: 1, created: Date.now() - 60000 };
    const S1 = { sessionId: 'S1', name: 'sess-one', account: 'vv', rounds: [R1], total: 2, latest: new Date().toISOString() };

    // ---- open: every session's asks
    mark();
    deckIn(Object.assign({}, base, { asks: [S1] }));
    deckIn({ op: 'open', mode: 'all' });
    await sleep(60);
    check('open: the pane shows', !pane.hidden);
    check('open: the bar', title() === 'Asks · 1 session waiting', title());
    check('open: the hint names both keys', hint() === 'Cmd+Shift+Enter or Cmd+Shift+A closes · Done sends that session its answers', hint());
    const sec = $('.ap-sess[data-sid="S1"]');
    check('section: the tile title and the account abbr', !!sec && sec.querySelector('.ap-name').textContent === 'Tile one' && sec.querySelector('.ap-abbr').textContent === 'vv');
    check('section: the meta line', !!sec && /^sess-one · vv · round 1 · asked /.test(sec.querySelector('.ap-meta').textContent), sec && sec.querySelector('.ap-meta').textContent);
    check('section: the mark (1 drafted of 2 open)', !!sec && sec.querySelector('.ap-mark').textContent === '2' && sec.querySelector('.ap-mark').classList.contains('drafted'));
    const fr = sec && sec.querySelector('iframe');
    check('frame: sandboxed with the deck\'s list', !!fr && fr.getAttribute('sandbox') === 'allow-scripts allow-popups allow-popups-to-escape-sandbox allow-downloads', fr && fr.getAttribute('sandbox'));
    check('frame: the page as the deck frames it', !!fr && fr.src === PAGES + '/ask/ask_t1.html?embed=deck&theme=dark', fr && fr.src);
    const get = await waitFor(m => m.ev === 'call' && m.fn === 'askDraftGet');
    check('ready -> askDraftGet(the page id)', !!get && get.args[0] === 'ask_t1', get);
    const d1 = await waitFor(m => m.ev === 'fire' && m.fn === 'askDraft');
    check('load (the deck\'s draft) -> the page\'s change -> askDraft with it', !!d1 && d1.args[0] === 'ask_t1' && d1.args[1].state.q1.pick === 'o:1' && d1.args[1].total === 2 && d1.args[1].drafted === 1, d1);
    await sleep(60);
    check('height: as the page says', fr.style.height === '222px', fr.style.height);

    // ---- a change on the page
    fr.contentWindow.postMessage({ askpage: '__test_set', id: 'ask_t1', qid: 'q2', text: 'hello' }, '*');
    const d2 = await waitFor(m => m.ev === 'fire' && m.fn === 'askDraft' && m.args[1].state.q2);
    check('a change on the page -> askDraft (state, drafted, answered, later, total)', !!d2 && d2.args[1].state.q2.text === 'hello' && d2.args[1].drafted === 2 && d2.args[1].answered === 2 && d2.args[1].later === 0, d2);
    await sleep(30);
    check('the head counts the page\'s own progress', sec.querySelector('.ap-count').textContent === '2 of 2 answered', sec.querySelector('.ap-count').textContent);

    // ---- what is NOT passed on
    let k = mark();
    fr.contentWindow.postMessage({ askpage: '__test_spoof', id: 'ask_t1' }, '*');
    window.postMessage({ askpage: 'change', id: 'ask_t1', state: { evil: 1 }, drafted: 9 }, '*');    // this window, not a frame
    await sleep(150);
    check('a page naming another page, or a message not from a frame: nothing reaches the deck', since(k, m => m.ev === 'fire').length === 0, since(k, m => m.ev === 'fire'));

    // ---- Copy all
    mark();
    sec.querySelector('.ap-copy').click();
    const cp = await waitFor(m => m.ev === 'clipboard');
    check('Copy all: the page id, then its lines (lib/asks.js composeDone)', !!cp && cp.text === 'ask_t1\nq1: o:1\nq2: hello', cp);
    await sleep(20);
    check('Copy all: the flash', /^Copied 3 lines: paste them into the session's terminal\.$/.test(sec.querySelector('.ap-flash').textContent), sec.querySelector('.ap-flash').textContent);

    // ---- Done
    mark();
    sec.querySelector('.ap-done').click();
    const done = await waitFor(m => m.ev === 'call' && m.fn === 'askDone');
    check('Done -> askDone(session, [{ id, answers }])', !!done && done.args[0] === 'S1' && done.args[1].length === 1 && done.args[1][0].id === 'ask_t1' && done.args[1][0].answers.id === 'ask_t1' && done.args[1][0].answers.lines.length === 2, done);
    const closed = await waitFor(m => m.ev === 'closed');
    check('Done closes the every-session view (closeOnDone; nobody else waits), no tile to go to', !!closed && closed.toTile === null && pane.hidden, closed);
    const note = await waitFor(m => m.ev === 'note');
    check('Done: the note once the pane is closed', !!note && note.text === 'Done: saved the answers file, and one line naming it goes in as your next message.', note);
    const st1 = await pageState(fr, 'ask_t1');
    check('Done locks the page', !!st1 && st1.locked === true, st1);

    // ---- sent: one session's view
    const S1sent = Object.assign({}, S1, { rounds: [Object.assign({}, R1, { sent: { at: Date.now(), how: 'file' } })] });
    mark();
    deckIn(Object.assign({}, base, { asks: [S1sent] }));
    deckIn({ op: 'open', mode: 'S1' });
    await sleep(60);
    check('one session\'s view: the bar', title() === 'Tile one asks', title());
    check('one session\'s view: the hint', hint() === 'Cmd+Shift+Enter or Cmd+Shift+A closes · Done sends that session its answers', hint());
    const doneBtn = sec.querySelector('.ap-done');
    check('sent: Done reads Sent and is off', doneBtn.textContent === 'Sent' && doneBtn.disabled);
    check('sent: the round\'s note', /^Sent .*as its answers file: read-only, waiting for the session to read it$/.test(fr.parentNode.querySelector('.ap-rnote').textContent), fr.parentNode.querySelector('.ap-rnote').textContent);

    // ---- the session read it: its last answers, read-only
    const L1 = { id: 'ask_l1', sessionId: 'S1', name: 'sess-one', account: 'vv', title: 'T', round: 1, at: Date.now(), how: 'saved to a file', lines: ['q1: yes', 'q2: no'], url: null };
    mark();
    deckIn(Object.assign({}, base, { asks: [], askLog: [L1] }));
    const md = await waitFor(m => m.ev === 'mode');
    check('its page read: the pane follows to its last answers', !!md && md.mode === 'log:ask_l1', md);
    await sleep(30);
    const lrow = $('.ap-lrow[data-id="ask_l1"]');
    check('log view: the answer lines (no page file)', !!lrow && lrow.querySelector('.ap-lines') && lrow.querySelector('.ap-lines').textContent === 'q1: yes\nq2: no');
    check('log view: the bar says read-only', / · answered .* · read-only$/.test(title()), title());
    check('log view: the hint', hint() === 'Cmd+Shift+Enter or Cmd+Shift+A closes · it shows here until the session asks again', hint());
    check('the session\'s section is gone', !$('.ap-sess[data-sid="S1"]'));

    // ---- Esc in the host document closes the pane
    mark();
    pane.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    const c2 = await waitFor(m => m.ev === 'closed');
    check('Esc in the pane closes it', !!c2 && pane.hidden, c2);

    // ---- read, with nothing in the log: closed, and said
    deckIn(Object.assign({}, base, { asks: [S1] }));
    deckIn({ op: 'open', mode: 'S1' });
    await sleep(60);
    mark();
    deckIn(Object.assign({}, base, { asks: [], askLog: [] }));
    const c3 = await waitFor(m => m.ev === 'closed'), n3 = await waitFor(m => m.ev === 'note');
    check('read, nothing in the log: closed, and the note says so', !!c3 && !!n3 && n3.text === 'Tile one has read its answers.', n3);

    // ---- Discard: the confirm, the 700 ms arm, askClear, then the session's terminal
    const S2 = { sessionId: 'S2', name: 'sess-two', account: 'vv', rounds: [{ id: 'ask_t3', round: 1, total: 2, answered: 0, drafted: 1 }], total: 2 };
    mark();
    deckIn(Object.assign({}, base, { asks: [S2] }));
    deckIn({ op: 'open', mode: 'S2' });
    await waitFor(m => m.ev === 'fire' && m.fn === 'askDraft' && m.args[0] === 'ask_t3');
    const sec2 = $('.ap-sess[data-sid="S2"]'), fr3 = sec2.querySelector('iframe');
    check('busy session: Answer in the terminal names the key', sec2.querySelector('.ap-term').textContent === 'Answer in the terminal' && /Cmd\+Shift\+A brings it back/.test(sec2.querySelector('.ap-term').title));
    sec2.querySelector('.ap-discard').click();
    await sleep(30);
    const conf = sec2.querySelector('.ap-confirm'), yes = sec2.querySelector('.ap-discard-yes');
    check('Discard asks first, the safe choice where Done was, Discard not armed yet', !conf.hidden && sec2.querySelector('.ap-row').hidden && yes.disabled && /^Discard the 1 answer in progress for Tile two\?/.test(conf.querySelector('.ap-confirm-text').textContent), conf.querySelector('.ap-confirm-text').textContent);
    yes.click(); await sleep(30);
    check('Discard: a click before the arm does nothing', since(cursor, m => m.ev === 'call' && m.fn === 'askClear').length === 0);
    await sleep(800);
    check('Discard: armed after 700 ms', !yes.disabled);
    mark();
    yes.click();
    const clr = await waitFor(m => m.ev === 'call' && m.fn === 'askClear');
    check('Discard -> askClear(the page)', !!clr && clr.args[0] === 'ask_t3', clr);
    const c4 = await waitFor(m => m.ev === 'closed');
    check('Discard: then the session\'s terminal (the tile)', !!c4 && c4.toTile === 'T2', c4);
    const st3 = await pageState(fr3, 'ask_t3');
    check('Discard clears the page', !!st3 && st3.cleared === 1 && Object.keys(st3.state).length === 0, st3);

    // ---- guest: another deck serves the pages; read-only here
    mark();
    deckIn(Object.assign({}, base, { asks: [S2], guest: true, guestWhy: 'the office deck serves them' }));
    deckIn({ op: 'open', mode: 'S2' });
    await waitFor(m => m.ev === 'call' && m.fn === 'askDraftGet' && m.args[0] === 'ask_t3');
    await sleep(120);
    const fr3g = sec2.querySelector('iframe');
    check('guest: the frame was made afresh', !!fr3g && fr3g !== fr3);
    check('guest: Done and Discard off', sec2.querySelector('.ap-done').disabled && sec2.querySelector('.ap-discard').disabled);
    check('guest: the line says why', sec2.querySelector('.ap-flash').textContent === 'Read-only here: the office deck serves them. Answer on that deck, or in the session\'s terminal.', sec2.querySelector('.ap-flash').textContent);
    check('guest: the hint', hint() === 'Cmd+Shift+Enter or Cmd+Shift+A closes · read-only: the office deck serves them', hint());
    const stg = await pageState(fr3g, 'ask_t3');
    check('guest: the page is loaded read-only', !!stg && stg.locked === true, stg);
    k = mark();
    fr3g.contentWindow.postMessage({ askpage: '__test_force_change', id: 'ask_t3', qid: 'q2', text: 'nope' }, '*');
    await sleep(150);
    check('guest: a change on the page never reaches the deck', since(k, m => m.ev === 'fire').length === 0, since(k, m => m.ev === 'fire'));
    deckIn({ op: 'close' });
    await sleep(20);
    check('Swift closes it (op close): hidden, and not told back', pane.hidden && since(k, m => m.ev === 'closed').length === 0);

    // ---- a page made before the bridge (never says ready)
    const S3 = { sessionId: 'S3', name: 'sess-three', account: 'vv', rounds: [{ id: 'ask_legacy1', round: 1, total: 1, answered: 0 }], total: 1 };
    deckIn(Object.assign({}, base, { asks: [S3] }));
    deckIn({ op: 'open', mode: 'S3' });
    await sleep(1900);
    const sec3 = $('.ap-sess[data-sid="S3"]'), fr4 = sec3 && sec3.querySelector('iframe');
    check('an older page: its own bar (75vh) and the note', !!fr4 && fr4.style.height === '75vh' && /^Made by an older ask-page skill/.test(fr4.parentNode.querySelector('.ap-rnote').textContent), fr4 && fr4.style.height);
    check('an older page outside the deck: "Answer in its terminal"', sec3.querySelector('.ap-term').textContent === 'Answer in its terminal');
    k = mark();
    sec3.querySelector('.ap-done').click();
    await sleep(60);
    check('an older page: Done says to use its own buttons, calls nothing', /^This page was made by an older ask-page skill/.test(sec3.querySelector('.ap-flash').textContent) && since(k, m => m.ev === 'call').length === 0, sec3.querySelector('.ap-flash').textContent);

    // ---- a page replaced by another session's newer one: the pane follows, the answers came over
    const S4 = { sessionId: 'S4', name: 'sess-four', account: 'vv', rounds: [{ id: 'ask_t4', round: 1, total: 2, answered: 0 }], total: 2 };
    const S5 = { sessionId: 'S5', name: 'sess-five', account: 'vv', rounds: [{ id: 'ask_t5', round: 2, total: 2, answered: 0, replaces: [{ id: 'ask_t4', sessionId: 'S4', name: 'sess-four', round: 1, moved: 2 }] }], total: 2 };
    deckIn(Object.assign({}, base, { asks: [S4] }));
    deckIn({ op: 'open', mode: 'S4' });
    await sleep(60);
    mark();
    deckIn(Object.assign({}, base, { asks: [S5] }));
    const md5 = await waitFor(m => m.ev === 'mode');
    await sleep(30);
    check('replaced: the pane follows to the newer page', !!md5 && md5.mode === 'S5', md5);
    check('replaced: the note over the pane', pane.querySelector('.ap-note').textContent === 'That page was replaced by sess-five\'s newer one; your 2 answers came over.' && !pane.querySelector('.ap-note').hidden, pane.querySelector('.ap-note').textContent);
    const sec5 = $('.ap-sess[data-sid="S5"]');
    check('replaced: the round note says whose round it replaces', !!sec5 && /Replaces sess-four's round 1: your 2 answers there came over/.test(sec5.querySelector('.ap-rnote').textContent), sec5 && sec5.querySelector('.ap-rnote').textContent);

    // ---- recently answered, in the every-session view: a row opens its page read-only (remote: a frame)
    mark();
    deckIn(Object.assign({}, base, { asks: [], askLog: [Object.assign({}, L1, { id: 'ask_t1' })], remote: true }));
    deckIn({ op: 'open', mode: 'all', scrollTo: '__recent' });
    await sleep(60);
    check('nothing waiting: the bar', title() === 'Asks · nothing waiting', title());
    const rrow = $('.ap-lrow[data-id="ask_t1"]');
    check('recently answered: a row, closed', !!rrow && !rrow.classList.contains('open'));
    rrow.querySelector('.ap-lhead').click();
    const ls = await waitFor(m => m.ev === 'call' && m.fn === 'askLogState');
    check('a row opened: its page read-only (askLogState)', !!ls && ls.args[0] === 'ask_t1' && rrow.classList.contains('open') && !!rrow.querySelector('iframe'), ls);
    const stl = await pageState(rrow.querySelector('iframe'), 'ask_t1');
    check('the answered page is locked, with the log\'s state', !!stl && stl.locked === true && stl.state.q1.pick === 'o:2', stl);
    deckIn({ op: 'close' });

    // ---- a call the deck refuses: said in the section
    window.__reply = m => (m.fn === 'askDone' ? { ok: false, error: 'none of these pages is that session\'s' } : m.fn === 'askDraftGet' ? { ok: true, value: null } : { ok: true, value: null });
    const S6 = { sessionId: 'S1', name: 'sess-one', account: 'vv', rounds: [{ id: 'ask_t6', round: 1, total: 2, answered: 0 }], total: 2 };
    mark();
    deckIn(Object.assign({}, base, { asks: [S6], remote: false }));
    deckIn({ op: 'open', mode: 'S1' });
    await waitFor(m => m.ev === 'fire' && m.fn === 'askDraft' && m.args[0] === 'ask_t6');
    const sec6 = $('.ap-sess[data-sid="S1"]'), fr6 = sec6.querySelector('iframe[src*="ask_t6"]');
    sec6.querySelector('.ap-done').click();
    await sleep(80);
    check('Done with nothing answered: said, nothing sent', /^Nothing answered yet/.test(sec6.querySelector('.ap-flash').textContent), sec6.querySelector('.ap-flash').textContent);
    fr6.contentWindow.postMessage({ askpage: '__test_set', id: 'ask_t6', qid: 'q1', text: 'x' }, '*');
    await waitFor(m => m.ev === 'fire' && m.fn === 'askDraft' && m.args[1].state.q1);
    sec6.querySelector('.ap-done').click();
    await waitFor(m => m.ev === 'call' && m.fn === 'askDone');
    await sleep(60);
    check('a refused Done: the deck\'s words, Done on again, the pane stays', sec6.querySelector('.ap-flash').textContent === 'none of these pages is that session\'s' && !sec6.querySelector('.ap-done').disabled && !pane.hidden, sec6.querySelector('.ap-flash').textContent);

    // ---- the board (meta.board): its own mode; the lines newest first; a line and a reply written from the pane
    {
      deckIn({ op: 'close' });
      const t0 = Date.now();
      const BD = { count: 2, newest: 'b-0002', hint: false, lines: [
        { id: 'b-0001', n: 1, at: t0 - 600000, user: false, tile: 'T1', title: 'density refactor', account: 'vv', kind: 'claude', replyTo: null, text: 'starting the job density refactor', open: true },
        { id: 'b-0002', n: 2, at: t0 - 300000, user: false, tile: 'gone', title: 'the other one', account: 'ts', kind: 'codex', replyTo: 'b-0001', text: 'stop, that one is mine', open: false }] };
      const posted = [];
      window.__reply = m => {
        if (m.fn === 'boardPost') {
          posted.push(m.args);
          if (m.args[0] === 'refuse me') return { ok: false, error: 'an empty line' };
          if (m.args[0] === 'an older deck') return { ok: true, value: { id: 'b-0009' } };   // (a deck before 0.9.14: it knows no third argument)
          return { ok: true, value: m.args[2] === true ? { id: 'b-000' + (2 + posted.length), everyone: true, sessions: 5, told: 2 } : { id: 'b-000' + (2 + posted.length) } };
        }
        return { ok: false, error: 'unexpected call ' + m.fn };
      };
      deckIn(Object.assign({}, base, { board: BD }));
      deckIn({ op: 'open', mode: 'board' });
      await sleep(80);
      const bs = $('.ap-board'), box = bs && bs.querySelector('.ap-bbox');
      const bl = n => bs.querySelectorAll('.ap-bline')[n];
      const ordered = () => [...bs.querySelectorAll('.ap-bline')].sort((a, b) => (+a.style.order) - (+b.style.order)).map(e => e.dataset.id).join();
      check('board: its own mode: the bar says how many lines; no session section shows; no "nothing waiting"', !pane.hidden && title() === 'Board · 2 lines' && !!bs && !bs.hidden && pane.querySelector('.ap-empty').hidden && /Enter posts/.test(hint()), [title(), hint()]);
      check('board: the lines newest first, each with its id, who wrote it, the account and what it answers', ordered() === 'b-0002,b-0001'
        && bl(0).querySelector('.ap-name').textContent + '|' + bl(1).querySelector('.ap-name').textContent === 'the other one|density refactor'
        && /^codex · ts · .* · reply to b-0001$/.test(bs.querySelector('.ap-bline[data-id="b-0002"] .ap-meta').textContent)
        && bs.querySelector('.ap-bline[data-id="b-0002"]').classList.contains('reply') && bs.querySelector('.ap-bline[data-id="b-0001"] .ap-btext').textContent === 'starting the job density refactor', [ordered(), bs.querySelector('.ap-bline[data-id="b-0002"] .ap-meta').textContent]);
      check('board: Go to it only where the tile is still in the deck', !bs.querySelector('.ap-bline[data-id="b-0001"] .ap-bgo').hidden && bs.querySelector('.ap-bline[data-id="b-0002"] .ap-bgo').hidden);
      mark();
      bs.querySelector('.ap-bpost').click(); await sleep(40);
      check('board: Post with an empty box posts nothing and says so', posted.length === 0 && bs.querySelector('.ap-flash').textContent === 'Nothing typed.');
      box.value = 'hello from the pane';
      box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
      const c1 = await waitFor(m => m.ev === 'call' && m.fn === 'boardPost'); await sleep(60);
      check('board: Enter posts the line as boardPost(text, null); the box is emptied and the pane says its id', !!c1 && JSON.stringify(c1.args) === '["hello from the pane",null]' && box.value === '' && bs.querySelector('.ap-flash').textContent === 'b-0003 is on the board.', [c1 && c1.args, bs.querySelector('.ap-flash').textContent]);
      box.value = 'two\nlines';
      box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', shiftKey: true, bubbles: true, cancelable: true })); await sleep(40);
      check('board: Shift+Enter posts nothing', posted.length === 1);
      box.value = '';
      bs.querySelector('.ap-bline[data-id="b-0001"] .ap-breply').click(); await sleep(30);
      check('board: Reply makes the box an answer to that line', bs.querySelector('.ap-bpost').textContent === 'Reply to b-0001' && !bs.querySelector('.ap-boff').hidden && /^Your answer to b-0001/.test(box.placeholder) && bs.querySelector('.ap-bline[data-id="b-0001"] .ap-breply').textContent === 'Replying');
      box.value = 'and an answer'; mark();
      bs.querySelector('.ap-bpost').click();
      const c2 = await waitFor(m => m.ev === 'call' && m.fn === 'boardPost'); await sleep(60);
      check('board: the answer goes as boardPost(text, the line); after it the box is a new line again', !!c2 && JSON.stringify(c2.args) === '["and an answer","b-0001"]' && bs.querySelector('.ap-bpost').textContent === 'Post' && bs.querySelector('.ap-boff').hidden
        && /^b-0004 is on the board\. The deck types it to the session that wrote b-0001/.test(bs.querySelector('.ap-flash').textContent), bs.querySelector('.ap-flash').textContent);
      box.value = 'refuse me'; bs.querySelector('.ap-bpost').click(); await sleep(80);
      check('board: a refused post: the deck\'s words, and the text stays in the box', bs.querySelector('.ap-flash').textContent === 'an empty line' && box.value === 'refuse me');
      // "To every session" (0.9.14): the person's own line, typed to each session as it works
      {
        const allBtn = bs.querySelector('.ap-ball');
        check('board: To every session stands beside Post', !!allBtn && !allBtn.hidden && allBtn.textContent === 'To every session' && /None is woken/.test(allBtn.title), allBtn && [allBtn.hidden, allBtn.textContent]);
        box.value = 'the test port is down until three'; mark();
        allBtn.click();
        const c3 = await waitFor(m => m.ev === 'call' && m.fn === 'boardPost'); await sleep(60);
        check('board: it goes as boardPost(text, null, true); the pane says how many sessions were typed it now', !!c3 && JSON.stringify(c3.args) === '["the test port is down until three",null,true]' && box.value === ''
          && /is on the board, for every session: typed now to the 2 that are working, to the others when they next work\.$/.test(bs.querySelector('.ap-flash').textContent), [c3 && c3.args, bs.querySelector('.ap-flash').textContent]);
        box.value = 'an older deck'; mark(); allBtn.click();
        await waitFor(m => m.ev === 'call' && m.fn === 'boardPost'); await sleep(60);
        check('board: a deck that does not know it took the line and typed it to nobody: the pane says so', /This deck is older than 0\.9\.14/.test(bs.querySelector('.ap-flash').textContent), bs.querySelector('.ap-flash').textContent);
        bs.querySelector('.ap-bline[data-id="b-0001"] .ap-breply').click(); await sleep(30);
        check('board: while answering a line there is no To every session', allBtn.hidden && !bs.querySelector('.ap-boff').hidden);
        bs.querySelector('.ap-boff').click(); await sleep(30);
        check('board: Not a reply brings it back', !allBtn.hidden);
        deckIn(Object.assign({}, base, { board: Object.assign({}, BD, { everyone: false }) })); await sleep(40);
        check('board: with lines for every session turned off in Settings it is not offered', allBtn.hidden);
        deckIn(Object.assign({}, base, { board: Object.assign({}, BD, { everyone: true }) })); await sleep(40);
      }
      mark();
      bs.querySelector('.ap-bline[data-id="b-0001"] .ap-bgo').click();
      const gc = await waitFor(m => m.ev === 'closed');
      check('board: Go to it closes the pane and names the tile to select', !!gc && gc.toTile === 'T1' && pane.hidden, gc);
      deckIn({ op: 'open', mode: 'all' }); await sleep(60);
      check('board: it is not part of the view of all asks', !!$('.ap-board') && $('.ap-board').hidden);
      deckIn(Object.assign({}, base, { board: null })); deckIn({ op: 'open', mode: 'board' }); await sleep(60);
      check('board: a deck with no line yet: the board opens empty and says so', !pane.hidden && title() === 'Board · nothing on it yet' && $('.ap-board .ap-blines').children.length === 0 && /Nothing on it yet/.test($('.ap-board .ap-meta').textContent), title());
    }
    // ---- the session launch pages (meta.launches): the deck's own rows, never the run's LAUNCH.html
    {
    deckIn({ op: 'close' });
    const LP = { id: 'lp-aaaa1111bbbb', title: 'TOP RUN 9 (12-24)', run: '/Users/t/runs/TOP RUN 9', page: '/Users/t/runs/TOP RUN 9/LAUNCH.html', built: Date.now() - 120000, total: 3, started: 0, waiting: 3,
      rows: [{ dir: '0', order: 1, tile: 'TOP9 0 Control', account: '.claude-aa', acct: { id: 'claudeaa', label: 'claudeaa', abbr: 'aa' }, model: 'Opus 5.6, high', modelId: 'claude-opus-5-6', effort: 'high', does: 'the control work', started: null, tileId: null, rename: '/rename TOP9 0 Control' },
        { dir: '1', order: 2, tile: 'TOP9 1 Auditor', account: 'claudeaa', acct: { id: 'claudeaa', label: 'claudeaa', abbr: 'aa' }, model: 'Mystery 9', modelId: null, effort: null, does: 'audits', started: null, tileId: null, rename: '/rename TOP9 1 Auditor' },
        { dir: '2', order: 3, tile: 'TOP9 2 Nobody', account: '.claude-zz', acct: null, model: '', modelId: null, effort: null, does: '', started: null, tileId: null, rename: '/rename TOP9 2 Nobody' }] };
    const started = [];
    window.__reply = m => {
      if (m.ev === 'launchStart') { started.push(m.dir); return m.dir === '1' ? { ok: false, error: 'a tile named "TOP9 1 Auditor" is open already' } : { ok: true, value: null }; }
      if (m.fn === 'launchAsk') return m.args[1] === '2' ? { ok: false, error: 'there is no ASK.md at /Users/t/runs/TOP RUN 9/2/ASK.md' } : { ok: true, value: { text: 'Audit what the others push.', chars: 27, rename: '/rename x' } };
      if (m.fn === 'launchTick' || m.fn === 'launchDismiss') return { ok: true, value: null };
      return { ok: false, error: 'unexpected call ' + m.fn };
    };
    deckIn(Object.assign({}, base, { launches: [LP] }));
    mark();
    deckIn({ op: 'open', mode: 'launch:lp-nope' });
    check('launch: a page that is not listed does not open: closed, with a note', !!(await waitFor(m => m.ev === 'closed')) && pane.hidden);
    deckIn({ op: 'open', mode: 'launch:lp-aaaa1111bbbb' });
    await sleep(60);
    const ls = $('.ap-launch');
    const lrow = n => ls.querySelectorAll('.ap-lnrow')[n];
    check('launch: the page alone: its title in the bar, its section, three rows', !pane.hidden && title() === 'Start sessions · TOP RUN 9 (12-24)' && !!ls && !ls.hidden && ls.querySelector('.ap-name').textContent === 'Start sessions: TOP RUN 9 (12-24)'
      && ls.querySelector('.ap-count').textContent === '0 of 3 started' && ls.querySelectorAll('.ap-lnrow').length === 3, [title(), ls && ls.querySelector('.ap-count').textContent]);
    check('launch: a row says its name, account and model; Start is off where the deck has no account', lrow(0).querySelector('.ap-name').textContent === 'TOP9 0 Control' && lrow(0).querySelector('.ap-meta').textContent === 'claudeaa · Opus 5.6, high'
      && !lrow(0).querySelector('.ap-start').disabled && lrow(2).querySelector('.ap-start').disabled && /No account in this deck's Settings is kept in \.claude-zz/.test(lrow(2).querySelector('.ap-state').textContent), lrow(2).querySelector('.ap-state').textContent);
    check('launch: Start all counts the rows that can be started; Dismiss as it is', ls.querySelector('.ap-all').textContent === 'Start all (2)' && ls.querySelector('.ap-dismiss').textContent === 'Dismiss' && !ls.querySelector('.ap-open').hidden);
    mark();
    ls.querySelector('.ap-dismiss').click(); await sleep(40);
    check('launch: Dismiss asks once more and calls nothing yet', ls.querySelector('.ap-dismiss').textContent === 'Sure? Dismiss' && !since(0, m => m.fn === 'launchDismiss').length);
    lrow(1).querySelector('.ap-cren').click(); await sleep(40);
    const cpr = await waitFor(m => m.ev === 'clipboard');
    check('launch: another button takes the question back; Copy rename puts the /rename line on the clipboard', ls.querySelector('.ap-dismiss').textContent === 'Dismiss' && !!cpr && cpr.text === '/rename TOP9 1 Auditor' && ls.querySelector('.ap-flash').textContent === 'Copied: /rename TOP9 1 Auditor', cpr);
    lrow(1).querySelector('.ap-show').click();
    await waitFor(m => m.ev === 'call' && m.fn === 'launchAsk'); await sleep(60);
    check('launch: Show the ask asks the deck for it and shows it under its row', !lrow(1).querySelector('.ap-lines').hidden && lrow(1).querySelector('.ap-lines').textContent === 'Audit what the others push.' && lrow(1).querySelector('.ap-show').textContent === 'Hide the ask');
    lrow(0).querySelector('.ap-cask').click();
    const cpa = await waitFor(m => m.ev === 'clipboard'); await sleep(40);
    check('launch: Copy ask puts the ask on the clipboard and says how long it is', !!cpa && cpa.text === 'Audit what the others push.' && /is on the clipboard \(27 characters\)/.test(ls.querySelector('.ap-flash').textContent), ls.querySelector('.ap-flash').textContent);
    lrow(2).querySelector('.ap-cask').click(); await sleep(80);
    check('launch: a row with no ASK.md: the deck\'s words', /^there is no ASK\.md at /.test(ls.querySelector('.ap-flash').textContent), ls.querySelector('.ap-flash').textContent);
    mark();
    lrow(0).querySelector('.ap-start').click();
    const st0 = await waitFor(m => m.ev === 'launchStart'); await sleep(60);
    check('launch: Start sends Swift the page and the row, nothing else; the pane stays', !!st0 && st0.id === 'lp-aaaa1111bbbb' && st0.dir === '0' && Object.keys(st0).sort().join() === 'dir,ev,id,rid' && !pane.hidden && /is starting, named so/.test(ls.querySelector('.ap-flash').textContent), st0);
    lrow(2).querySelector('.ap-start').click(); await sleep(40);
    check('launch: a row that cannot be started sends nothing', started.join() === '0');
    ls.querySelector('.ap-all').click(); await sleep(40);
    check('launch: Start all asks once more', ls.querySelector('.ap-all').textContent === 'Sure? Start 2 sessions' && started.join() === '0');
    ls.querySelector('.ap-all').click(); await sleep(200);
    check('launch: ...then starts the rows one after another, and stops at the first the deck refuses, with its words', started.join() === '0,0,1' && /"TOP9 1 Auditor" was not started: a tile named "TOP9 1 Auditor" is open already\. 1 started before it; the rest were left\./.test(ls.querySelector('.ap-flash').textContent), [started, ls.querySelector('.ap-flash').textContent]);
    mark();
    lrow(0).querySelector('.ap-tick').click();
    const tk = await waitFor(m => m.ev === 'call' && m.fn === 'launchTick');
    check('launch: the tick by hand calls launchTick(id, dir, true)', !!tk && JSON.stringify(tk.args) === '["lp-aaaa1111bbbb","0",true]', tk);
    const LP2 = JSON.parse(JSON.stringify(LP)); LP2.started = 1; LP2.waiting = 2; LP2.rows[0].started = { at: Date.now(), how: 'deck' }; LP2.rows[0].tileId = 'T9';
    deckIn(Object.assign({}, base, { launches: [LP2] })); await sleep(40);
    check('launch: a started row: ticked, Start off, said how; Start all is gone with one row left', lrow(0).querySelector('.ap-tick').textContent === '\u2713' && lrow(0).querySelector('.ap-start').disabled && /^Started here .* · its tile is open$/.test(lrow(0).querySelector('.ap-state').textContent)
      && ls.querySelector('.ap-count').textContent === '1 of 3 started' && ls.querySelector('.ap-all').hidden, lrow(0).querySelector('.ap-state').textContent);
    // what became of its ask (2026-12-31): not typed yet, or typed and the session did nothing (red)
    LP2.rows[0].started = { at: Date.now(), how: 'deck', typed: null, note: null, wait: true };
    deckIn(Object.assign({}, base, { launches: [LP2] })); await sleep(40);
    check('launch: a started row whose ask is held still says so', / · its ask is not typed yet$/.test(lrow(0).querySelector('.ap-state').textContent) && !lrow(0).querySelector('.ap-state').classList.contains('bad'), lrow(0).querySelector('.ap-state').textContent);
    LP2.rows[0].started = { at: Date.now(), how: 'deck', typed: Date.now(), note: 'typed twice, but the session did not turn busy', wait: false };
    deckIn(Object.assign({}, base, { launches: [LP2] })); await sleep(40);
    check('launch: ...one whose ask did nothing says so, as something wrong', / · its ask: typed twice, but the session did not turn busy$/.test(lrow(0).querySelector('.ap-state').textContent) && lrow(0).querySelector('.ap-state').classList.contains('bad'), lrow(0).querySelector('.ap-state').textContent);
    LP2.rows[2].started = { at: Date.now(), how: 'hand' };
    deckIn(Object.assign({}, base, { launches: [LP2] })); await sleep(40);
    check('launch: a ticked row whose account is not in this deck says that it was ticked, nothing about the account', /^Ticked by hand /.test(lrow(2).querySelector('.ap-state').textContent) && !lrow(2).querySelector('.ap-state').classList.contains('bad'), lrow(2).querySelector('.ap-state').textContent);
    mark();
    ls.querySelector('.ap-open').click();
    const op = await waitFor(m => m.ev === 'launchOpen');
    check('launch: Open the page names the page by its id only (Swift has the path)', !!op && op.id === 'lp-aaaa1111bbbb' && Object.keys(op).sort().join() === 'ev,id', op);
    ls.querySelector('.ap-dismiss').click(); await sleep(30); ls.querySelector('.ap-dismiss').click();
    const dm = await waitFor(m => m.ev === 'call' && m.fn === 'launchDismiss');
    check('launch: Dismiss twice calls launchDismiss(id)', !!dm && JSON.stringify(dm.args) === '["lp-aaaa1111bbbb"]', dm);
    mark();
    deckIn(Object.assign({}, base, { launches: [] }));
    const lc = await waitFor(m => m.ev === 'closed'), ln = await waitFor(m => m.ev === 'note'); await sleep(40);
    check('launch: the page left the list: the pane closes and says so', !!lc && pane.hidden && !$('.ap-launch') && !!ln && /"TOP RUN 9 \(12-24\)" is off the list/.test(ln.text), ln);
    deckIn(Object.assign({}, base, { launches: [LP], remote: true }));
    deckIn({ op: 'open', mode: 'all' }); await sleep(60);
    check('launch: with all the asks: listed under them, "sessions to start" in the bar; a remote desk has no Open the page', title() === 'Asks · sessions to start' && !$('.ap-launch').hidden && $('.ap-launch .ap-open').hidden && pane.querySelector('.ap-empty').hidden, title());
    }
    // ---- a page of text for sessions that already run (meta.launches, kind 'send'; core/deck/launchpages.hpp): Send in
    // the place of Start, the session the deck found for each row in the place of an account
    {
    deckIn({ op: 'close' });
    const SP = { id: 'lp-5e5e2222cccc', kind: 'send', when: 'now', title: 'Night 4 moved', note: 'Paste now: the change is tonight.\nThe second row first.', run: '/Users/t/runs/NIGHT 4', page: null, built: Date.now() - 60000, total: 4, started: 0, waiting: 4,
      rows: [{ dir: '1', order: 1, tile: 'nt 1 night check', session: null, does: 'checks the night', started: null, to: { id: 'T1', title: 'NT · 1 Night check', kind: 'claude', state: 'busy', account: 'claudeaa' }, tileId: 'T1' },
        { dir: '2', order: 2, tile: 'NT 2 Builds', session: 'abcd1234', does: 'builds', started: null, to: { id: 'T2', title: 'NT · 2 Builds', kind: 'claude', state: 'asleep', account: 'claudeaa' }, tileId: 'T2' },
        { dir: '3', order: 3, tile: 'Twin', session: null, does: '', started: null, to: { why: '2 sessions here are named "Twin": the row must name one by its id' }, tileId: null },
        { dir: '4', order: 4, tile: 'NT 4 Refuser', session: null, does: '', started: null, to: { id: 'T4', title: 'NT 4 Refuser', kind: 'agy', state: 'idle', account: null }, tileId: 'T4' }] };
    const sent = [], sendFrom = window.__msgs.length;
    window.__reply = m => {
      if (m.ev === 'launchStart') { sent.push('START'); return { ok: false, error: 'a send page starts nothing' }; }
      if (m.fn === 'launchSend') { sent.push(m.args[1]); return m.args[1] === '4' ? { ok: false, error: 'there is no ASK.md at /Users/t/runs/NIGHT 4/4/ASK.md' }
        : { ok: true, value: { tile: 'T' + m.args[1], title: m.args[1] === '1' ? 'NT · 1 Night check' : 'NT · 2 Builds', state: m.args[1] === '1' ? 'busy' : 'asleep', chars: 22, when: 'now', pointer: false } }; }
      if (m.fn === 'launchAsk') return { ok: true, value: { text: 'Stop at the next step.', chars: 22, rename: null } };
      if (m.fn === 'launchTick' || m.fn === 'launchDismiss') return { ok: true, value: null };
      if (m.fn === 'launchApprove') return m.args[1] === '4' ? { ok: false, error: 'the text changed since you opened it: read it again (Hide the text, Show the text), then approve' }
        : { ok: true, value: !m.args[2] ? { approved: false } : window.__tellNo ? { approved: true, chars: 22, told: false, session: '', why: 'it is not open in this deck' } : { approved: true, chars: 22, told: true, session: 'NT planner', why: null } };
      return { ok: false, error: 'unexpected call ' + m.fn };
    };
    deckIn(Object.assign({}, base, { launches: [SP] }));
    deckIn({ op: 'open', mode: 'launch:lp-5e5e2222cccc' });
    await sleep(60);
    const ss = $('.ap-launch');
    const srow = n => ss.querySelectorAll('.ap-lnrow')[n];
    const stt = n => srow(n).querySelector('.ap-state').textContent;
    const fl = () => ss.querySelector('.ap-flash').textContent;
    check('send: the page alone: "Send to sessions" in the bar and on its section, its note as it was written, its count in "sent"', !pane.hidden && title() === 'Send to sessions · Night 4 moved' && !!ss && ss.querySelector('.ap-name').textContent === 'Send to sessions: Night 4 moved'
      && !ss.querySelector('.ap-lnote').hidden && ss.querySelector('.ap-lnote').textContent === 'Paste now: the change is tonight.\nThe second row first.' && ss.querySelector('.ap-count').textContent === '0 of 4 sent' && ss.querySelectorAll('.ap-lnrow').length === 4,
      [title(), ss && ss.querySelector('.ap-lnote').textContent, ss && ss.querySelector('.ap-count').textContent]);
    check('send: a row says which session the deck found for it, its account and what it is doing', stt(0) === 'Goes to "NT · 1 Night check" (claudeaa, working)' && stt(1) === 'Goes to "NT · 2 Builds" (claudeaa, asleep: it is woken for it)'
      && stt(3) === 'Goes to "NT 4 Refuser" (idle)' && !srow(0).querySelector('.ap-state').classList.contains('bad') && srow(0).querySelector('.ap-name').textContent === 'nt 1 night check' && srow(0).querySelector('.ap-meta').textContent === '', [stt(0), stt(1), stt(3)]);
    check('send: a row whose session the deck did not find: why, marked bad, and Send is off', stt(2) === '2 sessions here are named "Twin": the row must name one by its id: Send is off, Copy text still works'
      && srow(2).querySelector('.ap-state').classList.contains('bad') && srow(2).querySelector('.ap-start').disabled && !srow(0).querySelector('.ap-start').disabled, stt(2));
    check('send: the buttons are Send, Copy text and Show the text; no rename; Send all counts the rows whose session was found', srow(0).querySelector('.ap-start').textContent === 'Send' && srow(0).querySelector('.ap-cask').textContent === 'Copy text'
      && srow(0).querySelector('.ap-cren').hidden && srow(0).querySelector('.ap-show').textContent === 'Show the text' && ss.querySelector('.ap-all').textContent === 'Send all (3)' && ss.querySelector('.ap-open').hidden,
      [srow(0).querySelector('.ap-start').textContent, srow(0).querySelector('.ap-cask').textContent, ss.querySelector('.ap-all').textContent]);
    mark();
    srow(0).querySelector('.ap-cask').click();
    const cpt = await waitFor(m => m.ev === 'clipboard'); await sleep(40);
    check('send: Copy text puts the row\'s text on the clipboard and says how long it is', !!cpt && cpt.text === 'Stop at the next step.' && fl() === 'The text for "nt 1 night check" is on the clipboard (22 characters).', fl());
    mark();
    srow(1).querySelector('.ap-show').click();
    await waitFor(m => m.ev === 'call' && m.fn === 'launchAsk'); await sleep(60);
    check('send: Show the text shows it under its row', !srow(1).querySelector('.ap-lines').hidden && srow(1).querySelector('.ap-lines').textContent === 'Stop at the next step.' && srow(1).querySelector('.ap-show').textContent === 'Hide the text');
    mark();
    srow(2).querySelector('.ap-start').click(); await sleep(60);
    check('send: a row whose session was not found sends nothing', sent.length === 0 && !since(sendFrom, m => m.fn === 'launchSend').length);
    srow(0).querySelector('.ap-start').click();
    const sd = await waitFor(m => m.ev === 'call' && m.fn === 'launchSend'); await sleep(60);
    check('send: Send is a deck call with the page and the row, nothing else (never Swift\'s new-tile path), and says where it went and when it is typed', !!sd && JSON.stringify(sd.args) === '["lp-5e5e2222cccc","1"]' && sent.join() === '1'
      && fl() === 'Sent to "NT · 1 Night check": it is typed between two of its steps.' && !pane.hidden, [sd && sd.args, sent, fl()]);
    srow(1).querySelector('.ap-start').click(); await sleep(80);
    check('send: ...a session that sleeps: said so', sent.join() === '1,2' && fl() === 'Sent to "NT · 2 Builds": the session is woken and it is typed at its prompt.', fl());
    srow(3).querySelector('.ap-start').click(); await sleep(80);
    check('send: a row the deck refuses: its words', sent.join() === '1,2,4' && fl() === '"NT 4 Refuser" was not sent: there is no ASK.md at /Users/t/runs/NIGHT 4/4/ASK.md', fl());
    ss.querySelector('.ap-all').click(); await sleep(40);
    check('send: Send all asks once more', ss.querySelector('.ap-all').textContent === 'Sure? Send to 3 sessions' && sent.join() === '1,2,4');
    ss.querySelector('.ap-all').click(); await sleep(200);
    check('send: ...then sends the rows one after another, and stops at the first the deck refuses, with its words', sent.join() === '1,2,4,1,2,4' && fl() === '"NT 4 Refuser" was not sent: there is no ASK.md at /Users/t/runs/NIGHT 4/4/ASK.md. 2 sent before it; the rest were left.', [sent, fl()]);
    mark();
    srow(2).querySelector('.ap-tick').click();
    const stk = await waitFor(m => m.ev === 'call' && m.fn === 'launchTick');
    check('send: the tick by hand calls launchTick(id, dir, true)', !!stk && JSON.stringify(stk.args) === '["lp-5e5e2222cccc","3",true]', stk);
    const SP2 = JSON.parse(JSON.stringify(SP)); SP2.started = 2; SP2.waiting = 2; SP2.when = 'idle'; SP2.rows[0].started = { at: Date.now(), how: 'sent' }; SP2.rows[2].started = { at: Date.now(), how: 'hand' };
    deckIn(Object.assign({}, base, { launches: [SP2] })); await sleep(40);
    check('send: a sent row: ticked, Send off, said where it went; one ticked by hand says so; the count moves', srow(0).querySelector('.ap-tick').textContent === '\u2713' && srow(0).querySelector('.ap-start').disabled && /^Sent here .* · to "NT · 1 Night check"$/.test(stt(0))
      && /^Ticked by hand /.test(stt(2)) && !srow(2).querySelector('.ap-state').classList.contains('bad') && ss.querySelector('.ap-count').textContent === '2 of 4 sent' && ss.querySelector('.ap-all').textContent === 'Send all (2)', [stt(0), stt(2), ss.querySelector('.ap-all').textContent]);
    check('send: a page that says when: idle says so on Send', /at its idle prompt$/.test(srow(1).querySelector('.ap-start').title), srow(1).querySelector('.ap-start').title);
    // 0.9.14: a sent row says what became of its held text
    const SP3 = JSON.parse(JSON.stringify(SP2)); SP3.rows[0].started = { at: Date.now() - 60000, how: 'sent', wait: true, typed: null, note: null };
    deckIn(Object.assign({}, base, { launches: [SP3] })); await sleep(40);
    check('send: a sent row whose text is held still: not typed yet', /^Sent here .* · to "NT · 1 Night check" · not typed yet$/.test(stt(0)) && !srow(0).querySelector('.ap-state').classList.contains('bad'), stt(0));
    const SP4 = JSON.parse(JSON.stringify(SP3)); SP4.rows[0].started = { at: Date.now() - 60000, how: 'sent', wait: false, typed: Date.now(), note: null };
    deckIn(Object.assign({}, base, { launches: [SP4] })); await sleep(40);
    check('send: ...typed: the row says when', /^Sent here .* · to "NT · 1 Night check" · typed \S.*$/.test(stt(0)) && !/not typed/.test(stt(0)) && !srow(0).querySelector('.ap-state').classList.contains('bad'), stt(0));
    const SP5 = JSON.parse(JSON.stringify(SP3)); SP5.rows[0].started = { at: Date.now() - 60000, how: 'sent', wait: false, typed: null, note: 'not typed: its held text was removed first' };
    deckIn(Object.assign({}, base, { launches: [SP5] })); await sleep(40);
    check('send: ...removed before its turn: the row says so, as something wrong', / · not typed: its held text was removed first$/.test(stt(0)) && srow(0).querySelector('.ap-state').classList.contains('bad'), stt(0));
    const SP6 = JSON.parse(JSON.stringify(SP3)); SP6.rows[0].started = { at: Date.now() - 60000, how: 'sent', wait: true, typed: null, note: null, by: 'N6 planner' };
    deckIn(Object.assign({}, base, { launches: [SP6] })); await sleep(40);
    check('send: a row that its own session sent says which session, and that the text was marked as that session\'s', /^Sent by its session "N6 planner", marked as that session's, .* · not typed yet$/.test(stt(0)), stt(0));
    // 0.9.15: a row approved ahead. The page says whether an approval can do anything (approve: true); the row says
    // whether one stands or went void. Row 2's text is on show since "Show the text" above; row 1's is not.
    const apb = n => srow(n).querySelector('.ap-appr');
    deckIn(Object.assign({}, base, { launches: [SP] })); await sleep(40);
    check('approve: a page that does not offer it shows no Approve button', apb(0).hidden && apb(1).hidden && apb(3).hidden);
    const AP = JSON.parse(JSON.stringify(SP)); AP.approve = true; AP.by = 'T9';
    deckIn(Object.assign({}, base, { launches: [AP] })); await sleep(40);
    check('approve: a page that offers it: Approve on each row, off until the row\'s text is on show, and it says why', !apb(0).hidden && apb(0).textContent === 'Approve' && apb(0).disabled && /^Show the text first/.test(apb(0).title)
      && !apb(1).hidden && apb(1).textContent === 'Approve' && !apb(1).disabled && /^Approve exactly this text/.test(apb(1).title) && /the session that made this page is told, and may then send it/.test(apb(1).title) && /Nothing is typed into this row's session now$/.test(apb(1).title), [apb(0).title, apb(1).title, apb(1).disabled]);
    mark();
    apb(0).click(); await sleep(60);
    check('approve: a press on a row whose text is not on show calls nothing', !since(sendFrom, m => m.fn === 'launchApprove').length);
    apb(1).click();
    const av = await waitFor(m => m.ev === 'call' && m.fn === 'launchApprove'); await sleep(60);
    check('approve: Approve is a deck call with the page, the row, true and the text this page showed; nothing is sent, and the page says so', !!av && JSON.stringify(av.args) === '["lp-5e5e2222cccc","2",true,"Stop at the next step."]'
      && fl() === 'Approved for "NT 2 Builds" (22 characters): the page\'s session "NT planner" is told, and may send exactly this text as yours. Nothing was typed into "NT 2 Builds".' && since(sendFrom, m => m.fn === 'launchSend').length === 6, [av && av.args, fl()]);
    const AP2 = JSON.parse(JSON.stringify(AP)); AP2.rows[1].approved = { at: Date.now() - 30000, void: false };
    deckIn(Object.assign({}, base, { launches: [AP2] })); await sleep(40);
    check('approve: a row whose approval stands says when, and what its session may do', /^Approved \S/.test(apb(1).textContent) && !apb(1).disabled && /Click to take the approval back$/.test(apb(1).title)
      && /^Goes to "NT · 2 Builds" \(claudeaa, asleep: it is woken for it\) · you approved this text \S.*: its session may send it as yours$/.test(stt(1)) && !srow(1).querySelector('.ap-state').classList.contains('bad') && apb(0).textContent === 'Approve', [apb(1).textContent, stt(1)]);
    mark();
    apb(1).click();
    const au = await waitFor(m => m.ev === 'call' && m.fn === 'launchApprove'); await sleep(60);
    check('approve: a press on a standing approval takes it back: false and no text', !!au && JSON.stringify(au.args) === '["lp-5e5e2222cccc","2",false,""]' && fl() === 'The approval of the text for "NT 2 Builds" was taken back.', [au && au.args, fl()]);
    const AP3 = JSON.parse(JSON.stringify(AP)); AP3.rows[1].approved = { at: Date.now() - 30000, void: true };
    deckIn(Object.assign({}, base, { launches: [AP3] })); await sleep(40);
    check('approve: a text that changed after the approval: void, said as something wrong, and the button asks again', apb(1).textContent === 'Approve again' && !apb(1).disabled
      && /^The text changed after you approved it \(\S.*\): the approval is void\. Read it and approve again, or send it yourself$/.test(stt(1)) && srow(1).querySelector('.ap-state').classList.contains('bad'), [apb(1).textContent, stt(1)]);
    mark();
    srow(3).querySelector('.ap-show').click();
    await waitFor(m => m.ev === 'call' && m.fn === 'launchAsk'); await sleep(60);
    apb(3).click(); await sleep(80);
    check('approve: a row the deck refuses: its words', fl() === '"NT 4 Refuser" was not approved: the text changed since you opened it: read it again (Hide the text, Show the text), then approve', fl());
    const AP4 = JSON.parse(JSON.stringify(AP)); AP4.started = 1; AP4.waiting = 3; AP4.rows[1].started = { at: Date.now() - 1000, how: 'sent', wait: false, typed: Date.now(), note: null, by: 'N6 planner', approved: Date.now() - 60000 };
    deckIn(Object.assign({}, base, { launches: [AP4] })); await sleep(40);
    check('approve: a row its session sent on the approval says so: as the person\'s own words, and when they approved', /^Sent by its session "N6 planner" as your own words \(you approved this text \S.*\), .* · to "NT · 2 Builds" · typed \S.*$/.test(stt(1))
      && apb(1).hidden && !/marked as that session/.test(stt(1)), stt(1));
    deckIn(Object.assign({}, base, { guest: true, guestWhy: 'another deck serves', launches: [AP2] })); await sleep(40);
    check('approve: read-only here: the button is off', !apb(1).hidden && apb(1).disabled && /^Only the deck/.test(apb(1).title), apb(1).title);
    window.__tellNo = true;
    deckIn(Object.assign({}, base, { launches: [AP] })); await sleep(40);
    mark();
    apb(1).click();
    await waitFor(m => m.ev === 'call' && m.fn === 'launchApprove'); await sleep(60);
    check('approve: a page whose session the deck could not tell: the page says so, and why', fl() === 'Approved for "NT 2 Builds" (22 characters): the page\'s session may send exactly this text as yours. It was not told: it is not open in this deck.', fl());
    window.__tellNo = false;
    deckIn(Object.assign({}, base, { launches: [SP2] })); await sleep(40);
    check('send: nothing was started on any press', !sent.includes('START') && !since(sendFrom, m => m.ev === 'launchStart').length);
    mark();
    deckIn(Object.assign({}, base, { launches: [] }));
    const sc = await waitFor(m => m.ev === 'closed'), sn = await waitFor(m => m.ev === 'note'); await sleep(40);
    check('send: the page left the list: the pane closes and says every row is sent', !!sc && pane.hidden && !$('.ap-launch') && !!sn && /"Night 4 moved" is off the list: every row of it is sent, or it was dismissed\./.test(sn.text), sn);
    deckIn(Object.assign({}, base, { launches: [SP] }));
    deckIn({ op: 'open', mode: 'all' }); await sleep(60);
    check('send: with all the asks and nothing to start: "text to send to sessions" in the bar', title() === 'Asks · text to send to sessions' && !$('.ap-launch').hidden, title());
    // ---- start rows for sessions that are not Claude's (rows with `ai`; core/deck/deck_launch.cpp launchAgent): the
    // deck names the account or gives its reason, and the page says either as it is
    const GP = { id: 'lp-dddd2222eeee', title: 'SHELF RUN 3', run: '/Users/t/runs/SHELF RUN 3', page: null, built: Date.now() - 120000, total: 2, started: 0, waiting: 2,
      rows: [{ dir: '4', order: 1, tile: 'SHELF3 4 Gemini check', account: '', acct: { id: 'main', label: 'Gemini', abbr: '', ai: 'agy' }, model: 'Opus 5.5, high', modelId: null, effort: null, does: 'checks', started: null, tileId: null, rename: '/rename SHELF3 4 Gemini check', ai: 'agy', why: null },
        { dir: '5', order: 2, tile: 'SHELF3 5 Codex check', account: '', acct: null, model: '', modelId: null, effort: null, does: '', started: null, tileId: null, rename: '', ai: 'codex', why: 'Codex is not installed on this computer' }] };
    deckIn(Object.assign({}, base, { launches: [GP] }));
    deckIn({ op: 'open', mode: 'launch:lp-dddd2222eeee' }); await sleep(60);
    const gs = $('.ap-launch');
    const grow = n => gs.querySelectorAll('.ap-lnrow')[n];
    const gtip = grow(0).querySelector('.ap-start').title;
    check('launch, other kinds: a Gemini row says its account and can be started; the tip says what Start opens and that the model is the program\'s own', grow(0).querySelector('.ap-meta').textContent === 'Gemini · Opus 5.5, high'
      && !grow(0).querySelector('.ap-start').disabled && /^A new Gemini tile, named "SHELF3 4 Gemini check"; its ask is typed at its first prompt; it starts on the program's own model/.test(gtip) && !grow(0).querySelector('.ap-cren').hidden, [grow(0).querySelector('.ap-meta').textContent, gtip]);
    check('launch, other kinds: a row the deck cannot start says the deck\'s own reason; no Copy rename where the program has none; no Start all with one row to start',
      grow(1).querySelector('.ap-start').disabled && grow(1).querySelector('.ap-state').textContent === 'Codex is not installed on this computer: Start is off, Copy ask still works' && grow(1).querySelector('.ap-state').classList.contains('bad')
      && grow(1).querySelector('.ap-start').title === 'Codex is not installed on this computer' && grow(1).querySelector('.ap-cren').hidden && gs.querySelector('.ap-all').hidden,
      [grow(1).querySelector('.ap-state').textContent, grow(1).querySelector('.ap-cren').hidden, gs.querySelector('.ap-all').hidden]);
    }
    // ---- a page whose button runs commands (meta.launches, kind 'run'; core/deck/runpage.hpp). The words are the Windows pane's
    {
    deckIn({ op: 'close' });
    const RP = { id: 'lp-7777aaaa8888', kind: 'run', title: 'Two things', note: 'The night run needs these.', why: 'a rule stops it', run: '/Users/t/runs/R7', by: 'T1', maker: 'Tile one', close: false, look: 'any', built: Date.now() - 60000, total: 2, waiting: 2, started: 0, ran: null, rows: [] };
    const SHOW = { look: 'any', sha: 'f'.repeat(64), problem: null, cwd: '/Users/t/shelf', rows: [
      { dir: '1', what: 'Remove the old folder', does: 'it is not used', changes: 'deletes one folder', undo: 'no', checked: 'it is empty', command: 'rmdir "$HOME/old one"\n<b>x</b>' },
      { dir: '2', what: 'Write the list', does: '', changes: 'adds one file', undo: 'yes', checked: 'no such file', command: 'echo two > b.txt' }] };
    let show = SHOW, start = { ok: false, error: 'the page changed since you opened it, so nothing was run. Read it again' };
    window.__reply = m => m.fn === 'runShow' ? { ok: true, value: show } : m.fn === 'runStart' ? start : m.fn === 'runStop' || m.fn === 'launchDismiss' ? { ok: true, value: null } : { ok: false, error: 'unexpected call ' + m.fn };
    const put = async o => { deckIn(Object.assign({}, base, { launches: [Object.assign({}, RP, o)] })); await sleep(60); };
    const from = mark();
    await put({});
    check('run: nothing is asked of the deck while the page is not on show', !since(from, m => m.fn === 'runShow').length);
    deckIn({ op: 'open', mode: 'launch:lp-7777aaaa8888' }); await sleep(80);
    const sec = $('.ap-run'), go = () => sec.querySelector('.ap-rgo'), rd = k => sec.querySelectorAll('.ap-rread')[k], flash = () => sec.querySelector('.ap-flash').textContent, seen = e => getComputedStyle(e).display !== 'none';
    const starts = () => since(from, m => m.fn === 'runStart');
    check('run: the bar says what it is, and that nothing runs by itself', title() === 'Run commands · Two things' && /nothing runs before you press Run$/.test(hint()), [title(), hint()]);
    check('run: the red look: the stripes, and the words that nothing has checked them', sec.classList.contains('any') && seen(sec.querySelector('.ap-rstripe')) && sec.querySelector('.ap-rband').textContent === 'WRITTEN BY A SESSION. NOTHING HAS CHECKED THESE COMMANDS.' && /They run on this Mac with all your rights/.test(sec.querySelector('.ap-rguide').textContent) && /a rule stops it/.test(sec.querySelector('.ap-rguide').textContent) && /Each one starts in the folder \/Users\/t\/shelf/.test(sec.querySelector('.ap-rguide').textContent));
    check('run: each command in full, as text, with what it changes, whether it can be undone and what was checked', sec.querySelectorAll('pre').length === 2 && sec.querySelector('pre').textContent === SHOW.rows[0].command && !sec.querySelector('pre b') && /Changes: deletes one folder/.test(sec.textContent) && /Can it be undone: no/.test(sec.textContent) && /The session says it checked: it is empty/.test(sec.textContent));
    const colour = e => getComputedStyle(e).color + getComputedStyle(e).backgroundColor;
    check('run: its buttons can be read (the pane\'s own colours), and a tick is as wide as its words', colour(sec.querySelector('.ap-dismiss')) === 'rgb(236, 236, 236)rgb(38, 38, 38)' && colour(sec.querySelector('.ap-rcopy')) === 'rgb(236, 236, 236)rgb(38, 38, 38)' && rd(0).offsetWidth < 260, [colour(sec.querySelector('.ap-dismiss')), rd(0).offsetWidth]);
    check('run: Run is off while a command is not ticked', go().disabled && go().textContent === 'Run 2 commands' && sec.querySelector('.ap-count').textContent === '0 of 2 read');
    go().click(); rd(0).click(); await sleep(30);
    check('run: ...with one of two ticked too', go().disabled && sec.querySelector('.ap-count').textContent === '1 of 2 read' && /^✓/.test(rd(0).textContent) && !starts().length);
    await put({});
    check('run: a tick stays when the deck sends its state again', /^✓/.test(rd(0).textContent));
    rd(1).click(); await sleep(30);
    check('run: every one ticked: Run is on', !go().disabled && sec.querySelector('.ap-count').textContent === '2 of 2 read');
    show = Object.assign({}, SHOW, { sha: 'e'.repeat(64) });
    go().click(); await sleep(80);
    check('run: the press carries the fingerprint of what was on show and the rows read', JSON.stringify(starts().map(m => m.args)) === JSON.stringify([['lp-7777aaaa8888', 'f'.repeat(64), ['1', '2']]]), starts());
    check('run: refused (the page changed): the deck\'s words, the new text, and every tick is gone', /^Nothing was run: the page changed since you opened it/.test(flash()) && go().disabled && sec.querySelector('.ap-count').textContent === '0 of 2 read' && !since(from, m => m.ev === 'runTile').length, flash());
    rd(0).click(); rd(1).click(); await sleep(30); start = { ok: true, value: { state: 'running', tile: 'T77' } }; mark(); go().click();
    const rt = await waitFor(m => m.ev === 'runTile');
    check('run: started: Swift is told which tile to show', !!rt && rt.id === 'lp-7777aaaa8888' && rt.tile === 'T77', rt);
    await put({ waiting: 0, ran: { state: 'failed', note: 'row 1 of 2 failed, the rows after it were not run: see its tile', at: Date.now() - 1000, tile: 'T77' } });
    check('run: it failed: said, no Run any more, the way to its tile stays', /row 1 of 2 failed/.test(sec.querySelector('.ap-rstate').textContent) && sec.querySelector('.ap-rstate').classList.contains('bad') && go().hidden && !sec.querySelector('.ap-rtile').hidden && rd(0).disabled);
    // it closes its session first: the press waits, can be taken back, and the tile comes with a later state
    start = { ok: true, value: { state: 'wait', tile: null } };
    await put({ close: true, built: Date.now() });
    check('run: a page that closes its session says so, by the tile\'s name', /First the deck closes the tile "Tile one"/.test(sec.querySelector('.ap-rguide').textContent) && go().textContent === 'Run 2 commands and close the session');
    if (!/^✓/.test(rd(0).textContent)) rd(0).click(); await sleep(20); if (!/^✓/.test(rd(1).textContent)) rd(1).click(); await sleep(20);
    const k2 = mark(); go().click(); await sleep(60);
    await put({ close: true, ran: { state: 'wait', note: 'it is working', at: Date.now(), tile: null } });
    check('run: ...the press waits and says for what; it can be taken back', /It waits for "Tile one": it is working\. Nothing has run yet\./.test(sec.querySelector('.ap-rstate').textContent) && !sec.querySelector('.ap-rstop').hidden && !since(k2, m => m.ev === 'runTile').length);
    await put({ close: true, maker: null, ran: { state: 'running', note: '', at: Date.now(), tile: 'T78' } });
    check('run: ...its session closed, it runs: Swift is told the tile, once', JSON.stringify(since(k2, m => m.ev === 'runTile').map(m => m.tile)) === '["T78"]');
    await put({ close: true, maker: null, ran: { state: 'running', note: '', at: Date.now() - 5, tile: 'T78' } });
    check('run: ...and not again with the next state', since(k2, m => m.ev === 'runTile').length === 1);
    mark(); deckIn(Object.assign({}, base, { launches: [] }));
    const gone = await waitFor(m => m.ev === 'note');
    check('run: off the list: the pane closes and says where the result is', pane.hidden && !!gone && /every command of it ran, or you left them\. Its tile shows the result\.$/.test(gone.text), gone);
    // a command that cannot be shown truthfully; the calm look
    show = Object.assign({}, SHOW, { problem: 'the command of row 1 is refused: it holds a character that cannot be seen (U+202E)' });
    await put({ built: Date.now() + 5 }); deckIn({ op: 'open', mode: 'launch:lp-7777aaaa8888' }); await sleep(80);
    { const s2 = $('.ap-run'); check('run: a command the deck refuses: its words, nothing to tick or to run', /^Cannot be run: the command of row 1 is refused/.test(s2.querySelector('.ap-rstate').textContent) && s2.querySelector('.ap-rgo').disabled && s2.querySelector('.ap-rread').disabled); }
    deckIn(Object.assign({}, base, { launches: [] })); await sleep(40);
    show = Object.assign({}, SHOW, { look: 'cleanup' });
    await put({ look: 'cleanup' }); deckIn({ op: 'open', mode: 'launch:lp-7777aaaa8888' }); await sleep(80);
    { const s3 = $('.ap-run'); check('run: the clean-up tool\'s page is the calm one: no stripes, no warning band, no ticks, Run on', title() === 'Clean up · Two things' && s3.classList.contains('cleanup') && !seen(s3.querySelector('.ap-rstripe')) && s3.querySelector('.ap-rband').hidden && !s3.querySelector('.ap-rread') && !s3.querySelector('.ap-rgo').disabled && s3.querySelector('.ap-rgo').textContent === 'Run the clean-up', title()); }
    deckIn(Object.assign({}, base, { launches: [] })); await sleep(40);
    }
    // ---- a SUMMARY page (summarize-ask): waits for nobody; Dismiss puts it away and tells the session nothing
    {
    const replyWas = window.__reply; let refuse = false;
    window.__reply = m => (m.fn === 'askDismiss' ? (refuse ? { ok: false, error: 'no summary of that session' } : { ok: true, value: true }) : replyWas(m));
    const SR = { id: 'ask_t5', round: 1, kind: 'summary', notes: 3, total: 0, answered: 0, drafted: 0, created: Date.now() - 60000 };
    const SS = { sessionId: 'S2', name: 'sess-two', account: 'vv', rounds: [SR], total: 0, latest: new Date().toISOString() };
    const only = Object.assign({}, base, { asks: [SS], launches: [] });
    deckIn(only); deckIn({ op: 'open', mode: 'all' }); await sleep(80);
    const ss = () => $('.ap-sess[data-sid="S2"]'), dis = () => ss().querySelector('.ap-dismiss');
    check('summary: the bar counts it as one to read, not as waiting', title() === 'Asks \u00b7 1 summary to read', title());
    check('summary: the mark is an i, the count says comments are optional', ss().querySelector('.ap-mark').textContent === 'i' && ss().querySelector('.ap-count').textContent === 'a summary: comments are optional', [ss().querySelector('.ap-mark').textContent, ss().querySelector('.ap-count').textContent]);
    check('summary: Dismiss is there', !dis().hidden && dis().textContent === 'Dismiss', dis().textContent);
    deckIn(Object.assign({}, only, { asks: [S1, SS] })); await sleep(60);
    check('summary beside a page of questions: both counted, Dismiss only on the summary', title() === 'Asks \u00b7 1 session waiting \u00b7 1 summary to read' && $('.ap-sess[data-sid="S1"] .ap-dismiss').hidden && !dis().hidden, title());
    deckIn(Object.assign({}, only, { guest: true })); await sleep(40);
    check('summary: a guest has no Dismiss', dis().hidden);
    // comments written and not sent: it asks once more
    deckIn(Object.assign({}, only, { asks: [Object.assign({}, SS, { rounds: [Object.assign({}, SR, { drafted: 2 })] })] })); await sleep(40);
    let k0 = mark();
    dis().click(); await sleep(60);
    check('Dismiss with 2 comments not sent: the first press only asks', dis().textContent === 'Sure? 2 comments not sent' && !since(k0, m => m.fn === 'askDismiss').length, dis().textContent);
    refuse = true; dis().click();
    const c1 = await waitFor(m => m.ev === 'call' && m.fn === 'askDismiss'); await sleep(60);
    check('the second press sends it; a refusal is said and the pane stays', !!c1 && c1.args[0] === 'S2' && !pane.hidden && ss().querySelector('.ap-flash').textContent === 'no summary of that session', ss().querySelector('.ap-flash').textContent);
    refuse = false; deckIn(only); await sleep(40);
    k0 = mark(); dis().click();
    const c2 = await waitFor(m => m.ev === 'call' && m.fn === 'askDismiss'), cl = await waitFor(m => m.ev === 'closed'), nt = await waitFor(m => m.ev === 'note');
    check('nothing written: one press dismisses, the pane closes and says so; Done was never called', !!c2 && c2.args[0] === 'S2' && !!cl && pane.hidden && !!nt && nt.text === 'Summary dismissed; the session was told nothing.' && !since(k0, m => m.fn === 'askDone').length, nt);
    window.__reply = replyWas;
    }
  } catch (e) {
    check('the driver ran to its end', false, String(e && e.stack || e));
  }
  out.push(`${passed} passed, ${failed} failed`);
  const pre = document.createElement('pre'); pre.id = 'askhost-results'; pre.textContent = '\n' + out.join('\n') + '\n';
  document.body.appendChild(pre);
  document.title = `ASKHOST ${passed} passed, ${failed} failed`;
})();
// ---------------------------------------------------------------- DRIVER END
