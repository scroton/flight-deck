'use strict';
// windows/web-test/web-page.js - the stand-in for a WEB TILE's site (windows/test/shell.ps1 -Only webtile). A test run
// maps a row's https origin onto this server (--web-base, loopback only; windows/src/cloud.hpp): no real site is ever
// loaded and no browser opened. Loopback only, nothing written but the port file.
//   node web-page.js <port file> [port]
const fs = require('fs');
const [portFile, portArg] = process.argv.slice(2);
if (!portFile) { console.error('usage: node web-page.js <port file> [port]'); process.exit(2); }

const esc = (s) => String(s).replace(/[<>&"]/g, '');
require('http').createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  if (u.pathname === '/away') { res.writeHead(302, { Location: 'https://elsewhere.example/landing' }); return res.end(); }
  if (u.pathname === '/signin') { res.writeHead(302, { 'Set-Cookie': 'standin=1; Path=/; Max-Age=31536000', Location: u.searchParams.get('back') || '/app' }); return res.end(); }
  if (u.pathname !== '/app') { res.writeHead(404); return res.end('nothing here'); }
  const signed = /(^|;\s*)standin=1/.test(req.headers.cookie || '');
  const row = esc(u.searchParams.get('row') || '-');
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(`<!doctype html><meta charset="utf-8"><title>stand-in ${row}</title><style>body{background:#1b1b19;color:#e8e6dc;font:14px/1.6 "Segoe UI",sans-serif;padding:16px}a{color:#9cc7f5}</style>
<p>stand-in page, row <b>${row}</b></p>
<p id="login">${signed ? 'signed in' : 'not signed in'}</p>
<p>loads: <b id="n"></b></p>
<p><a id="signin" href="/signin?back=${encodeURIComponent(req.url)}">sign in</a> &middot; <a id="in" href="/app?row=${row}&tab=2">inside the site</a>
 &middot; <a id="out" href="https://example.com/outside">another site</a> &middot; <a id="blank" target="_blank" href="https://example.org/new-window">new window</a></p>
<p><button id="ask">ask for rights</button> <button id="play">play a sound</button></p>
<p id="perm"></p><p id="sound">quiet</p>
<script>
var k='n:'+location.search, n=+(localStorage.getItem(k)||0)+1; localStorage.setItem(k,n); document.getElementById('n').textContent=n;
var got={};
function say(name, what){ got[name]=what; document.getElementById('perm').textContent=['mic','note','clip'].map(function(x){return x+':'+(got[x]||'?')}).join(' ') }
document.getElementById('ask').onclick=function(){
  navigator.mediaDevices.getUserMedia({audio:true}).then(function(s){s.getTracks().forEach(function(t){t.stop()});say('mic','GRANTED')},function(){say('mic','refused')});
  Notification.requestPermission().then(function(r){say('note',r)},function(){say('note','refused')});
  navigator.clipboard.readText().then(function(){say('clip','GRANTED')},function(){say('clip','refused')});   // what was read is never shown
};
document.getElementById('play').onclick=function(){          // four seconds of a faint tone
  var c=new AudioContext(), o=c.createOscillator(), g=c.createGain(); g.gain.value=0.01; o.connect(g); g.connect(c.destination); o.start();
  document.getElementById('sound').textContent='playing';
  setTimeout(function(){o.stop(); c.close(); document.getElementById('sound').textContent='quiet'},4000);
};
</script>`);
}).listen(+(portArg || 8827), '127.0.0.1', function () { fs.writeFileSync(portFile, String(this.address().port)); });
