'use strict';
// Claude Code's folder-trust prompt ("Quick safety check ... Yes, I trust this folder"): what is on the screen, and
// what the deck does about it. Claude Code asks it on every launch rooted at the home folder (home trust is
// session-only), and with Settings > "Answer the home-folder trust prompt automatically" the deck answers Yes.
//
// It loads two ways, as lib/layout.js does: as a classic script in the renderer (window.TrustPrompt), which reads its
// terminal's screen for main (70-meta.js onScreenProbe), and with require() in main (probeTrust, the stream cycle) and
// under node (test/trustprompt-unit.js). The native core's stream reading is core/deck/startup.cpp trustMarkerLine.
//
// The dialog as Claude Code 2.1.334 draws it (read from the binary, 2026-12-02): No is listed FIRST and has the focus;
// no numbers; y / n do nothing; a key within 150 ms of its first paint, or of the last key it refused, is refused and
// the dialog comes back with the focus on No again. Its No reads "No, exit", or "No, continue without these
// permissions" in a folder whose settings carry hooks or permissions; its Yes "Yes, I trust this folder", or "Yes, I
// trust this folder and its repository". Older builds put Yes first with the focus on it. So the deck reads where the
// marker IS, presses Down only when it is seen on No, and Enter only when it is seen on Yes: a misread can never
// confirm No (which quits the session).
(function (root, factory) {
  const api = factory();
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.TrustPrompt = api;
})(typeof self !== 'undefined' ? self : this, function () {
  // the prompt's own words; "Enter to confirm" is not one of them (the resume prompt behind it says that too)
  const PROMPT_RE = /Quick\s*safety\s*check|Yes,\s*I\s*trust\s*this\s*folder/;
  const OPTION_RE = /Yes,\s*I\s*trust\s*this\s*folder/;
  // a repaint this long (blanks not counted) without a word of the prompt is another screen, not a piece of the dialog
  const QUIET_MIN = 200;
  // the selection marker is ❯ in most builds and a plain > in some (seen 2026-09-03)
  const YES_RE = /[❯>]\s*Yes,\s*I\s*trust/;
  const NO_RE = /[❯>]\s*No,/;

  // ---- where the dialog STANDS, and the program's input box (2026-12-17; the native core's startup.cpp, the same rule)
  // A screen row without its leading blanks (spaces, tabs, no-break spaces) and box sides (U+2502)
  const rowBody = s => String(s || '').replace(/^[ \t\u00a0\u2502]+/, '');
  // a rule: nothing but box-drawing characters (U+2500..U+257F) and blanks, at least 8 of them horizontal
  const ACROSS = /[\u2500\u2501\u2504\u2505\u2508\u2509\u2550\u254c\u254d]/g;
  const isRule = s => /^[ \u2500-\u257f]*$/.test(String(s || '')) && (String(s || '').match(ACROSS) || []).length >= 8;
  // one of a dialog's options: "Yes, ...", "No, ...", "1. ..." (with or without its marker)
  const isOption = body => /^(?:[\u276f>][ \t\u00a0]*)?(?:Yes,|No,|\d+\.)/.test(body);
  // the dialog's footer, in either case: "Enter to confirm · Esc to cancel" (2.1.334), "enter to confirm · esc to cancel" (2.1.352)
  const isFooter = body => /enter to confirm/i.test(body) || /^esc to/i.test(body);
  // a row of the dialog that names something: a short label (a capital, then letters and blanks, 24 characters at most)
  // and a colon - "Folder: C:\Users\me", the last row of 2.1.352's dialog. A long value wraps: at most 3 more rows.
  const isLabelRow = body => /^[A-Z][A-Za-z ]{0,23}:(?: |$)/.test(body);
  // the same screen (its rows) as a short text: oddLook compares two looks with it
  const sigOf = lines => { const s = (lines || []).join('\n'); let h = 5381; for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0; return s.length + ':' + (h >>> 0).toString(36); };
  /// Claude Code's input box on a screen: a ">" / U+276F row (not one of a dialog's options) with a rule right above it
  /// and another within the 12 rows below it (the box's edges, or the two rules of 2.x), or its "? for shortcuts" footer.
  /// On screen, the session has OPENED: the folder-trust watch is over for that start.
  function composerSeen(lines) {
    const L = lines || [];
    for (let i = 0; i < L.length; i++) {
      const b = rowBody(L[i]);
      if (b.startsWith('? for shortcuts')) return true;
      if (!/^[\u276f>](?:[ \t\u00a0]|$)/.test(b) || isOption(b)) continue;
      if (i === 0 || !isRule(L[i - 1])) continue;
      for (let j = i + 1; j < L.length && j <= i + 12; j++) if (isRule(L[j])) return true;
    }
    return false;
  }

  /// The lines of the terminal's CURRENT screen (never the scrollback: an old frame's marker there must not outvote the
  /// one on screen) -> { prompt, marker: 'yes' | 'no' | null, onYes, onNo, standing, composer }. The last marker line on
  /// screen decides. standing: below the marked option nothing but the dialog's own rows (its other options, its footer,
  /// at most 4) and a box's bottom edge only as the last row - the dialog stands where Claude Code draws it, at the end of
  /// what is on screen; the dialog's WORDS in a conversation (a resumed session's history, a file shown) have the
  /// conversation and the input box below them, and never get a key. composer: composerSeen.
  /// 2026-12-18 (Claude Code 2.1.352): the footer in either case, and label rows ("Folder: ...", at most 3, each with at
  /// most 3 rows of a wrapped value) are the dialog's own. odd: the first row below the marked option that is none of
  /// the dialog's ('' when standing); sig: the screen, for oddLook.
  function screenTrust(lines) {
    const L = lines || [];
    let prompt = false, marker = null, at = -1;
    L.forEach((s, k) => {
      if (!s) return;
      if (PROMPT_RE.test(s)) prompt = true;
      const yes = YES_RE.test(s), no = !yes && NO_RE.test(s);
      if (yes) marker = 'yes';
      else if (no) marker = 'no';
      if (yes || no) at = k;
    });
    let standing = false, odd = '';
    if (marker) {
      let last = L.length; while (last > at + 1 && !rowBody(L[last - 1])) last--;
      let rows = 0, labels = 0, wrapped = 0, ok = true, afterLabel = false;
      for (let k = at + 1; k < last && ok; k++) {
        const b = rowBody(L[k]);
        if (!b) { afterLabel = false; continue; }
        if (isOption(b) || isFooter(b) || (k + 1 === last && isRule(L[k]))) { rows++; afterLabel = false; }
        else if (isLabelRow(b)) { labels++; afterLabel = true; wrapped = 0; }
        else if (afterLabel && ++wrapped <= 3) { /* a wrapped value */ }
        else { ok = false; odd = b; }
      }
      standing = ok && rows <= 4 && labels <= 3;
    }
    return { prompt, marker, onYes: marker === 'yes', onNo: marker === 'no', standing, composer: composerSeen(L), odd, sig: sigOf(L) };
  }

  /// A DIALOG THE DECK DOES NOT KNOW IN FULL (2026-12-18, the user: "is there any other way to make the check more robust"):
  /// the prompt and its marker on the screen, no input box, and a row under the marked option that is none of the
  /// dialog's rows the deck knows - a later Claude Code's new row. One look of that is "wait" (a conversation showing the
  /// dialog's words is painted with its input box, and that says "opened"); the SAME screen for ODD_LOOKS looks in a row
  /// (about 3 s: nothing is being painted, no session has opened under it) is the dialog. state: { sig, n }, kept by the
  /// caller for one answering; r: a probe's reply -> true once: the caller passes probeStep `tolerant` from then on and
  /// says so in the log, with the row. (The native core: startup.cpp trustOddLook.)
  const ODD_LOOKS = 5;
  function oddLook(state, r) {
    if (!r || !r.prompt || !(r.onYes || r.onNo) || r.standing !== false || r.composer || !r.sig) { state.sig = null; state.n = 0; return false; }
    if (r.sig === state.sig) state.n++; else { state.sig = r.sig; state.n = 1; }
    return state.n >= ODD_LOOKS;
  }

  /// The pty stream with its CSI sequences stripped (main.js trustWatch.text) -> 'yes' | 'no' | null: the marker of the
  /// last option line in it. The gap after the marker is drawn with a cursor move (ESC[4G in 2.1.260), not spaces, so
  /// once the CSI sequences are gone the marker and the option touch ("❯No, exit"): the gap is optional.
  function streamMarker(text) {
    const found = [...String(text || '').matchAll(/\n[ \t]*[❯>][ \t]*(No,|Yes,\s*I\s*trust)/g)];
    return found.length ? (/^Yes/.test(found[found.length - 1][1]) ? 'yes' : 'no') : null;
  }

  /// What the stream cycle does with ONE look: the text the pty wrote since the cycle's nudge (CSI stripped). ctx:
  /// { entered } = the deck has pressed Enter on this prompt. ->
  ///   'enter'    the marker is on Yes
  ///   'down'     the marker is on No
  ///   'answered' after the deck's Enter the repaint has no option any more
  ///   'quiet'    before any Enter: a full repaint of something else (two in a row = a person answered it; the caller counts)
  ///   'wait'     look again
  /// A look with NO text is never "answered" (2026-12-07: 20 tiles restarting at once, one tile's repaint
  /// came later than the 800 ms the cycle waits; the empty look ended the watch and the dialog stayed up, focus on No).
  /// Nor is a look that holds the dialog's top without its options yet (a long dialog arrives in pieces).
  function streamStep(text, ctx) {
    const s = String(text || ''), c = ctx || {};
    if (OPTION_RE.test(s)) { const at = streamMarker(s); return at === 'yes' ? 'enter' : at === 'no' ? 'down' : 'wait'; }
    const body = s.replace(/[ \t\r\n]+/g, '');
    if (c.entered) return body ? 'answered' : 'wait';
    if (PROMPT_RE.test(s)) return 'wait';
    return body.length >= QUIET_MIN ? 'quiet' : 'wait';
  }

  /// What main does with a probe's answer. reply: the renderer's { unknown } or screenTrust's fields; ctx: { attached
  /// (the tile's view has its data), entered (the deck has pressed Enter on this prompt) }. ->
  ///   'wait'     look again: no view yet, or the screen does not show the prompt or its marker (yet), or its words do
  ///              not STAND where the dialog is drawn (a conversation showing them)
  ///   'enter'    the marker is on Yes
  ///   'down'     the marker is on No
  ///   'answered' the prompt is gone after the deck's Enter
  ///   'opened'   the program's input box is on the screen: the session has opened, the watch is over (no key, ever)
  /// A screen without the prompt before any Enter is NOT "answered": the probe can reach the renderer before xterm has
  /// parsed the output that showed the prompt (term.write is asynchronous), or before the view is attached at all, and
  /// taking that as answered ended the watch with the prompt still up (2026-12-02: "inconsistent").
  function probeStep(reply, ctx) {
    const r = reply || {}, c = ctx || {};
    if (r.unknown || !c.attached) return 'wait';
    if (r.composer) return 'opened';
    if (!r.prompt) return c.entered ? 'answered' : 'wait';
    if (r.standing === false && !c.tolerant) return 'wait';   // (a reply without `standing` - a page of an earlier build - as before; tolerant: oddLook said yes)
    if (r.onYes) return 'enter';
    if (r.onNo) return 'down';
    return 'wait';
  }

  /// The session has OPENED (the folder-trust watch is over for that start): o = { live (its record: lib/sessions.js),
  /// pid (the tile's process), startedAt (the tile's start, ms), lastAt (its transcript's newest user/assistant record,
  /// ISO) } -> why, or null. Its record alive for THIS run (this process's, or one started since the tile's start: a moved
  /// session's claude.exe runs under Git Bash), or a record it wrote since the start (a move's copied records are older).
  function sessionOpened(o) {
    const l = o && o.live, start = (o && o.startedAt) || 0;
    if (l && l.alive && ((o.pid && l.pid === o.pid) || (l.startedAt || 0) >= start - 5000)) return 'its session record says it runs';
    if (o && o.lastAt && Date.parse(o.lastAt) >= start) return 'it wrote to its conversation';
    return null;
  }
  // one answering's limits (main.js TRUST_MAX_LOOKS / TRUST_MAX_MS) reached: another on a new paint, this many in all
  const MAX_ANSWERINGS = 3;

  return { screenTrust, composerSeen, streamMarker, streamStep, probeStep, oddLook, ODD_LOOKS, sessionOpened, MAX_ANSWERINGS, PROMPT_RE, OPTION_RE, QUIET_MIN };
});
