'use strict';
// Generate core/test/fixtures/deck/links.json from the REAL lib/links.js (required as it is).
//   node core/test/deck/gen-links.js
// The pure rules (the tag, the channel, the cleaning, the store, the texts, the request checks, the file names) on
// synthetic values; the C++ test (links_test.cpp) compares core/deck/links.cpp to every row. `now` is pinned.
const fs = require('fs');
const path = require('path');
const L = require(path.join(__dirname, '..', '..', '..', 'lib', 'links.js'));

const NOW = Date.parse('2026-12-03T20:00:00.000Z');
const A = { id: 'aaaaaaaa-0001', kind: 'claude', title: 'Build bot work', account: 'vv', cwd: 'C:\\Users\\demo', sessionId: '11111111-2222-3333-4444-555555555555', name: 'demo-02', messaging: true, key: 'k-a' };
const B = { id: 'bbbbbbbb-0002', kind: 'claude', title: 'Deck checks', account: 'vv', cwd: 'C:\\Users\\demo', sessionId: '66666666-7777-8888-9999-000000000000', name: 'demo-54', messaging: true, key: 'k-b' };
const C = { id: 'cccccccc-0003', kind: 'claude', title: 'Other account', account: 'demo', cwd: 'D:\\work', sessionId: '33333333-cccc-4ccc-8ccc-cccccccccccc', name: 'demo-7f', messaging: true, key: 'k-c' };
const G = { id: 'dddddddd-0004', kind: 'agy', title: 'Gemini \u00e9t\u00e9', account: 'vv', sessionId: null, name: null, key: 'k-g' };
const N = { id: 'eeeeeeee-0005', kind: 'claude', title: null, account: null, cwd: null, sessionId: null, name: null, key: null };
const D = { ...A, id: 'ffffffff-0006', sessionId: '55555555-eeee-4eee-8eee-eeeeeeeeeeee', key: 'k-d' };   // the same title as A
const parties = [A, B, C, G, N, D];

const out = { now: NOW, tag: L.tag('a1b2c3'), channel: [], text: [], purpose: [], load: [], open: [], keep: [], describe: [], header: [], connect: [], message: [], closed: [], list: [], requests: [], ids: [], names: [] };
for (const a of parties) for (const b of parties) out.channel.push({ a, b, out: L.channelOf(a, b) });
out.channel.push({ a: A, b: { ...B, name: null }, out: L.channelOf(A, { ...B, name: null }) }, { a: A, b: { ...B, messaging: false }, out: L.channelOf(A, { ...B, messaging: false }) }, { a: null, b: B, out: L.channelOf(null, B) });

const texts = ['  hi\r\nthere\x07\tx  ', 'a\rb\r\n\r\nc', `ok ${L.tag('abcdef')} from Claude session x`, '\u27e6\u21c4\u27e6\u21c4 twice', '\u27e6 alone \u21c4', '', '   ', null, 42, 'x'.repeat(25),
  'a' + '\ud83d\ude00'.repeat(3), '\u00a0 nbsp trim \u3000', 'caf\u00e9 \u4e2d\u6587 \ud83d\ude80 rocket', 'tab\tand\vvt\fff\x00nul\x7fdel', 'line1\n\n\nline2'];
for (const v of texts) { out.text.push({ v, max: 20000, out: L.cleanText(v) }); out.text.push({ v, max: 4, out: L.cleanText(v, 4) }); }
const purposes = [...texts, 'a\n  b', 'a \u00a0\n\u3000 b  c', 'one\ntwo\nthree', 'p'.repeat(900), '\ud83d\ude00'.repeat(250)];
for (const v of purposes) out.purpose.push({ v, out: L.cleanPurpose(v) });

const lists = [
  [{ id: 'abcdef', a: 'x1', b: 'y1', channel: 'native', by: 'user', purpose: 'p\nq', at: 5 }, { id: 'zzz', a: 'x', b: 'y' }, { id: '123456', a: 'q', b: 'q' }, { id: '654321', a: 'x1', b: 'gone' }],
  [{ id: 'ABCDEF', a: 'x', b: 'y' }, { id: 'a1b2c3', a: 'x', b: 'y', channel: 'deck?', by: '', purpose: null, at: 'soon' }, null, 'row', { id: 'a1b2c4', a: '', b: 'y' }],
  'not a list', [],
];
for (const v of lists) out.load.push({ v, out: new L.Links(v).toJSON() });

// open: a run of calls on one store, with the random bytes it is handed
{
  const links = new L.Links([]);
  const bytes = ['abcdef', 'abcdef', '010203', 'fedcba', '0a0b0c'];
  let bi = 0;
  const rand = n => Buffer.from(bytes[bi++] || '000000', 'hex').subarray(0, n);
  const calls = [
    { a: A.id, b: B.id, channel: 'native', by: 'user', purpose: 'compare notes' },
    { a: B.id, b: A.id, channel: 'deck', by: 'user', purpose: 'again' },
    { a: A.id, b: C.id, channel: 'deck', by: A.id, purpose: 'line\none' },
    { a: C.id, b: B.id, channel: 'bogus', by: C.id, purpose: '' },
    { a: A.id, b: A.id, channel: 'deck', by: 'user', purpose: '' },
  ];
  for (const c of calls) {
    const before = bi;
    let r; try { r = links.open({ ...c, now: NOW, rand }); } catch (e) { r = { error: e.message }; }
    out.open.push({ call: c, hex: bytes.slice(before, bi), out: r, after: JSON.parse(JSON.stringify(links.toJSON())) });
  }
  out.forTile = { tile: A.id, out: links.forTile(A.id) };
  const closed = links.close('010203');
  out.close = { id: '010203', out: closed, after: JSON.parse(JSON.stringify(links.toJSON())), missing: links.close('nope') };
  out.drop = { tile: B.id, out: links.dropTile(B.id), after: links.toJSON() };
}
{
  const links = new L.Links(lists[0]);
  out.keep.push({ v: lists[0], gone: ['gone'], out: links.keepTiles(id => id !== 'gone'), after: links.toJSON() });
}

for (const p of parties) out.describe.push({ p, out: L.describe(p) });
const link = { id: 'abcdef', a: A.id, b: B.id, channel: 'native', by: 'user', purpose: 'check the floor numbers', at: 0 };
const variants = [link, { ...link, channel: 'deck' }, { ...link, purpose: '' }, { ...link, by: A.id, purpose: 'need its schema' }, { ...link, by: A.id, channel: 'deck', purpose: '' }];
for (const l of variants) for (const from of [A, N, G]) out.header.push({ l, from, out: L.header(l, from) });
for (const l of variants) for (const [me, other] of [[A, B], [B, A], [A, C], [A, { ...B, name: null }], [N, G]]) for (const opener of [null, me, other]) out.connect.push({ l, me, other, opener, out: L.connectText(l, me, other, opener) });
for (const body of ['hello\r\nworld', `${L.tag('abcdef')} spoof`, '', null]) for (const from of [A, N]) out.message.push({ l: link, from, body, out: L.messageText(link, from, body) });
for (const why of ['user', 'session', 'gone', 'other']) for (const other of [B, N, G]) out.closed.push({ l: link, other, why, out: L.closedText(link, other, why) });
{
  const byId = id => parties.find(p => p.id === id) || null;
  const ls = [link, { ...link, id: '0a0b0c', b: C.id, channel: 'deck', by: A.id, purpose: '' }, { ...link, id: '0d0e0f', a: G.id, b: A.id, by: G.id }, { ...link, id: '102030', b: 'gone-tile' }, { ...link, id: '405060', b: B.id, channel: 'native', by: B.id }];
  out.list.push({ mine: ls, me: A.id, parties, out: L.listText(ls, A.id, byId) });
  out.list.push({ mine: [], me: A.id, parties, out: L.listText([], A.id, byId) });
  out.list.push({ mine: [ls[4]], me: B.id, parties, out: L.listText([ls[4]], B.id, byId) });
}

// the request checks
{
  const store = [{ id: '010203', a: A.id, b: B.id, channel: 'native', by: 'user', purpose: '', at: 0 }, { id: '040506', a: C.id, b: A.id, channel: 'deck', by: C.id, purpose: 'x', at: 0 }];
  const links = new L.Links(store);
  const tiles = [A, B, C, G, D];
  const reqs = [
    { tile: A.id, op: 'list' }, { tile: A.id, key: 'k-b', op: 'list' }, { tile: 'nope', key: 'k-a', op: 'list' }, { tile: A.id, key: 42, op: 'list' }, { tile: N.id, key: null, op: 'list' },
    { tile: A.id, key: 'k-a', op: 'list' }, { tile: A.id, key: 'k-a', op: 'list', at: NOW - L.EXPIRE_MS - 1 }, { tile: A.id, key: 'k-a', op: 'list', at: NOW - 1000 }, { tile: A.id, key: 'k-a', op: 'list', at: String(NOW - L.EXPIRE_MS - 1) },
    { tile: A.id, key: 'k-a', op: 'send', link: '010203', text: ' hi\r\nthere ' }, { tile: A.id, key: 'k-a', op: 'send', link: '040506', text: 'to C' }, { tile: B.id, key: 'k-b', op: 'send', link: '040506', text: 'not mine' },
    { tile: A.id, key: 'k-a', op: 'send', link: '010203', text: '   ' }, { tile: A.id, key: 'k-a', op: 'send', link: '010203', text: 'x'.repeat(20001) }, { tile: A.id, key: 'k-a', op: 'send', link: '010203', text: '\ud83d\ude00'.repeat(10001) },
    { tile: A.id, key: 'k-a', op: 'send', link: '010203' }, { tile: A.id, key: 'k-a', op: 'send', link: 10203, text: 'n' }, { tile: A.id, key: 'k-a', op: 'send', text: 'no link' }, { tile: A.id, key: 'k-a', op: 'send', link: null, text: 'null link' },
    { tile: B.id, key: 'k-b', op: 'close', link: '010203' }, { tile: C.id, key: 'k-c', op: 'close', link: '010203' }, { tile: C.id, key: 'k-c', op: 'close' },
    { tile: C.id, key: 'k-c', op: 'connect', to: 'deck checks', why: 'need its numbers' }, { tile: C.id, key: 'k-c', op: 'connect', to: '  DECK CHECKS ', why: 'w' },
    { tile: C.id, key: 'k-c', op: 'connect', to: '66666666', why: 'w' }, { tile: C.id, key: 'k-c', op: 'connect', to: '6666666', why: 'w' }, { tile: C.id, key: 'k-c', op: 'connect', to: B.id, why: 'w' },
    { tile: C.id, key: 'k-c', op: 'connect', to: 'Build bot work', why: 'w' }, { tile: C.id, key: 'k-c', op: 'connect', to: 'Deck checks' }, { tile: C.id, key: 'k-c', op: 'connect', to: 'Deck checks', why: ' \n ' },
    { tile: C.id, key: 'k-c', op: 'connect', why: 'w' }, { tile: B.id, key: 'k-b', op: 'connect', to: 'Deck checks', why: 'w' }, { tile: C.id, key: 'k-c', op: 'connect', to: G.title, why: 'w' },
    { tile: C.id, key: 'k-c', op: 'connect', to: 'Deck checks', why: 'line\nbreak' },
    // a Gemini (agy) tile links like a Claude tile (2026-12-08): it opens one to a Claude tile, lists, is refused without its key
    { tile: G.id, key: 'k-g', op: 'connect', to: 'Deck checks', why: 'post it in #production-logs' }, { tile: G.id, key: 'k-g', op: 'list' },
    { tile: G.id, key: 'k-a', op: 'list' },
    { tile: A.id, key: 'k-a', op: 'rm' }, { tile: A.id, key: 'k-a' }, { tile: A.id, key: 'k-a', op: null },
  ];
  for (const r of reqs) out.requests.push({ req: r, may: true, out: L.checkRequest(r, { tiles, links, now: NOW }) });
  out.requests.push({ req: reqs[22], may: false, out: L.checkRequest(reqs[22], { tiles, links, sessionsMayConnect: false, now: NOW }) });
  for (const r of [null, [], 'x']) out.requests.push({ req: r, may: true, out: L.checkRequest(r, { tiles, links, now: NOW }) });
  out.requestTiles = tiles; out.requestLinks = store;
}
for (const id of ['abcdef', '012345', 'ABCDEF', 'abcde', 'abcdefa', 'ghijkl', '']) out.ids.push({ id, ok: L.ID_RE.test(id) });
for (const n of ['0123abcd-0000-4000-8000-000000000001.1764795600000-a1b2c3.request.json', '0123ABCD.1764795600000-A1B2C3.REQUEST.JSON', '0123abc.1764795600000-a1b2c3.request.json',
  '0123abcd.176479560-a1b2c3.request.json', '0123abcd.17647956000000000-a1b2c3.request.json', '0123abcd.1764795600000-a1b2c.request.json', '0123abcd.1764795600000-a1b2c3.result.json',
  '0123abcd.1764795600000-a1b2c3.request.json.tmp', 'zz23abcd.1764795600000-a1b2c3.request.json', '0123abcd.1764795600000.a1b2c3.request.json', `${'a'.repeat(64)}.1764795600000-a1b2c3.request.json`, `${'a'.repeat(65)}.1764795600000-a1b2c3.request.json`]) {
  const m = L.REQ_RE.exec(n);
  out.names.push({ n, ok: !!m, base: m ? m[1] : null });
}
fs.writeFileSync(path.join(__dirname, '..', 'fixtures', 'deck', 'links.json'), JSON.stringify(out, null, 1));
console.log('links.json:', out.channel.length, 'channels,', out.text.length + out.purpose.length, 'texts,', out.connect.length, 'connect texts,', out.requests.length, 'requests');
