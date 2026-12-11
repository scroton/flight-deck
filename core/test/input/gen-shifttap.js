// core/test/input/gen-shifttap.js — the vectors of the lone-Shift-tap rule (renderer/js/84-shifttap.js = core/input/shifttap.hpp).
//   node core/test/input/gen-shifttap.js        -> core/test/input/shifttap-vectors.json
// Every case is a sequence of steps with what each release MUST answer, written by hand (`want`). The generator runs
// renderer/js/84-shifttap.js over them and refuses to write the file when the JS disagrees with a `want`; shifttap_test.cpp
// replays the file through the C++ copy, and test/shifttap-unit.js through the JS again.
const path = require('path');
const fs = require('fs');
const ShiftTap = require(path.join(__dirname, '..', '..', '..', 'renderer', 'js', '84-shifttap.js'));

const D = (t, f = {}) => ({ op: 'down', t, ...f });
const U = (t, want, f = {}) => ({ op: 'up', t, want, ...f });
const X = () => ({ op: 'cancel' });

const cases = [
  ['a tap: down, up 80 ms later', [D(1000), U(1080, true)]],
  ['released at the limit (300 ms) is still a tap', [D(1000), U(1300, true)]],
  ['one ms over the limit is not', [D(1000), U(1301, false)]],
  ['held for a second is not', [D(0), U(1000, false)]],
  ['typing a capital: the letter comes between', [D(0), X(), U(90, false)]],
  ['Shift+click, Shift+wheel: the mouse comes between', [D(0), X(), U(40, false)]],
  ['the keyboard went elsewhere and came back', [D(0), X(), U(100, false)]],
  ['a release with no press seen (the press was in another window)', [U(50, false)]],
  ['a second release answers nothing', [D(0), U(50, true), U(60, false)]],
  ['two taps in a row are two taps', [D(0), U(50, true), D(400), U(470, true)]],
  ['key repeats of the held Shift do not disarm it, the time limit does', [D(0), D(250, { repeat: true }), U(290, true)]],
  ['key repeats, then released late', [D(0), D(500, { repeat: true }), D(530, { repeat: true }), U(560, false)]],
  ['a repeat alone never arms (Shift was already down when the keys arrived)', [D(0, { repeat: true }), U(40, false)]],
  ['Ctrl is down at the press (Ctrl+Shift)', [D(0, { mods: true }), U(50, false)]],
  ['Alt goes down before the release (Alt+Shift, the layout switch)', [D(0), U(50, false, { mods: true })]],
  ['both Shift keys: the second press', [D(0), D(30, { both: true }), U(60, false)]],
  ['both Shift keys, seen as a repeat', [D(0), D(30, { repeat: true, both: true }), U(60, false)]],
  ['both Shift keys still down at the release', [D(0), U(60, false, { both: true })]],
  ['a mouse button is held at the press (a drag)', [D(0, { mouse: true }), U(50, false)]],
  ['a mouse button is held at the release', [D(0), U(50, false, { mouse: true })]],
  ['in a text box at the press', [D(0, { blocked: true }), U(50, false)]],
  ['a panel opened before the release', [D(0), U(50, false, { blocked: true })]],
  ['blocked while repeating disarms for good', [D(0), D(100, { repeat: true, blocked: true }), U(150, false)]],
  ['a blocked press, then a clean tap', [D(0, { blocked: true }), U(50, false), D(500), U(560, true)]],
  ['a cancelled press, then a clean tap', [D(0), X(), U(50, false), D(500), U(560, true)]],
  ['a fresh press re-arms and restarts the time', [D(0), D(280), U(560, true)]],
  ['the clock went backwards', [D(1000), U(900, false)]],
];

const out = { limit: ShiftTap.LIMIT_MS, settle: ShiftTap.SETTLE_MS, cases: [] };
let bad = 0;
for (const [name, steps] of cases) {
  const s = ShiftTap.make();
  steps.forEach((st, i) => {
    const f = { repeat: !!st.repeat, mods: !!st.mods, both: !!st.both, mouse: !!st.mouse, blocked: !!st.blocked };
    if (st.op === 'down') ShiftTap.down(s, st.t, f);
    else if (st.op === 'cancel') ShiftTap.cancel(s);
    else { const got = ShiftTap.up(s, st.t, f); if (got !== st.want) { bad++; console.log(`MISMATCH  ${name}  step ${i}: the JS says ${got}, the case wants ${st.want}`); } }
  });
  out.cases.push({ name, steps });
}
if (bad) { console.log(`${bad} mismatch(es): nothing written`); process.exit(1); }
const file = path.join(__dirname, 'shifttap-vectors.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log(`${out.cases.length} cases -> ${file}`);
