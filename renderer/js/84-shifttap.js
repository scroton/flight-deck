'use strict';
// A lone tap of Shift as a key of its own (Settings > Layout > "A tap of Shift alone zooms": another zoom key; the user
// 2026-12-09: "the single press and the guards, but not double tapped"). The whole rule is here, and nothing else:
// no DOM, no clock, no Windows. It loads two ways, as lib/layout.js does: as a classic script in the renderer
// (window.ShiftTap, used by renderer/js/85-focus.js) and with require() under node (test/shifttap-unit.js,
// core/test/input/gen-shifttap.js). The native shell's copy is core/input/shifttap.hpp, tested against the same
// vectors (core/test/input/shifttap-vectors.json).
//
// A tap ACTS ON THE RELEASE, and only when all of this held:
//   - the press was a fresh one (never a key repeat: a Shift that was already down when the keys arrived arms nothing);
//   - nothing else happened between press and release: any other key, a mouse button, the wheel, the window losing
//     the keyboard (the caller says so with cancel()). Typing a capital always has the letter's key-down in between;
//   - Ctrl, Alt and Win / Cmd were up at the press and at the release (`mods`);
//   - one Shift only (`both`: the other Shift is down too);
//   - no mouse button was held at the press or the release (`mouse`: a drag, a Shift+click in progress);
//   - the place allows it at both ends (`blocked`: a text box, a panel, a menu, an input method composing, the
//     setting off);
//   - it was released within LIMIT_MS of the press: a Shift held while thinking is not a tap.
// What a tap cannot tell apart is listed where the setting is described (docs/HANDOFF.md 2026-12-09): a quick Shift
// pressed and let go for nothing, and a Shift+key hotkey that another program swallows.
(function (root, factory) {
  const api = factory();
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.ShiftTap = api;
})(typeof self !== 'undefined' ? self : this, function () {
  const LIMIT_MS = 300;
  // A tap that passed is acted on only after this quiet moment, and any key or mouse button that goes down in it
  // drops the tap (the caller's timer). Windows sends a Shift-UP of its own before a numpad key pressed with Shift
  // while NumLock is on, with the key's down right behind it: without the wait that release read as a tap.
  const SETTLE_MS = 30;
  const make = () => ({ armed: false, at: 0 });
  const bad = f => !!(f && (f.mods || f.both || f.mouse || f.blocked));
  // Shift went down at time t (ms). f: { repeat, mods, both, mouse, blocked }
  function down(s, t, f) {
    if (f && f.repeat) { if (bad(f)) s.armed = false; return; }
    s.armed = !bad(f);
    s.at = t;
  }
  // anything else happened: another key, a mouse button, the wheel, the keyboard gone elsewhere
  function cancel(s) { s.armed = false; }
  // Shift came up at time t. true = it was a tap: act now. f: { mods, both, mouse, blocked }
  function up(s, t, f, limit) {
    const was = s.armed;
    s.armed = false;
    const held = t - s.at;
    return was && !bad(f) && held >= 0 && held <= (limit === undefined ? LIMIT_MS : limit);
  }
  return { LIMIT_MS, SETTLE_MS, make, down, cancel, up };
});
