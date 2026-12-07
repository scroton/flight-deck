'use strict';
// The tile buttons' cleaning (lib/tilebuttons.js) as fixtures for its C++ twin (core/deck/rules.cpp cleanTileButtons):
//   node core/test/deck/gen-tilebuttons.js      -> core/test/fixtures/deck/tilebuttons.json (checked in section `rules`)
const fs = require('fs'), path = require('path');
const TB = require(path.join(__dirname, '..', '..', '..', 'lib', 'tilebuttons.js'));
const base = { sleep: { on: true, label: 'zz' }, move: { on: false, label: 'go' } };
const cases = [
  [undefined], [null], [[]], ['x'], [{}],
  [{ sleep: { on: true } }],
  [{ move: { label: '  go to  ' }, nope: { on: false } }],
  [{ close: { on: 'no', label: 7 } }],
  [{ refresh: { label: 're\u0007fresh\nnow\u007f' } }],
  [{ refresh: { label: 'x'.repeat(40) } }],
  [{ wake: { label: 'x'.repeat(23) + '😀' } }],
  [{ wake: { label: 'x'.repeat(22) + '😀' } }],
  [{ resume: { label: '  spaced 　' } }],
  [{ special: { on: true, label: 'later' }, sleep: { on: false } }],
  [{ restart: [] }, base],
  [{ refresh: { on: false } }, base],
  [{ sleep: { label: '' } }, base],
  [{ sleep: { label: null } }, base],
  [undefined, base],
  [{ retry: { on: true } }, { retry: [], close: 'x' }],
];
const out = { defaults: TB.defaults(), cases: cases.map(([v, b]) => ({ in: v === undefined ? null : v, base: b === undefined ? null : b, out: TB.clean(v, b) })) };
const file = path.join(__dirname, '..', 'fixtures', 'deck', 'tilebuttons.json');
fs.writeFileSync(file, JSON.stringify(out, null, 2) + '\n');
console.log('wrote', file, out.cases.length, 'cases');
