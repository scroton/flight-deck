'use strict';
// core/test/deck/gen-trustscreen.js - core/test/fixtures/deck/trustscreen.json: the folder-trust prompt's SCREEN reading
// (lib/trustprompt.js screenTrust + probeStep, the REAL ones) over the screens test/trustprompt-unit.js names and more,
// and the dialog's byte streams the deck scenarios feed a tile: the recording (test/fixtures/startup-trust-prompt.raw,
// Claude Code 2.1.334: No first with the focus), its repaint with the marker on Yes, the older builds' order (Yes first
// with the focus), the variant of a folder with hooks, and two drawn with cursor moves - one the stream reader cannot
// read, one it misreads - each with what lib/trustprompt.js streamStep makes of it read as the stream.
// Every screen also carries `standing` (the dialog stands where it is drawn: a key may go) and `composer` (the program's
// input box: the session has opened), 2026-12-17: the dialog's words in a conversation never get a key. Both decks check
// themselves against this file (test/trustprompt-unit.js, core/test/deck/deck_test.cpp); the screens added for it say
// what they must give, and this script stops when lib/trustprompt.js gives something else.
//   node core/test/deck/gen-trustscreen.js
const fs = require('fs');
const path = require('path');
const ROOT = path.join(__dirname, '..', '..', '..');
const T = require(path.join(ROOT, 'lib', 'trustprompt.js'));

const M = '\u276f';
const HEAD = [
  ' Quick safety check: Is this a project you created or one you trust? (Like your own code, a well-known open source',
  " project, or work from your team). If not, take a moment to review what's in this folder first.",
  '',
  " Claude Code'll be able to read, edit, and execute files here. This is your home folder, so Yes lasts for this session only.",
  '',
];
const screen = (...opts) => [...HEAD, ...opts, '', ' Enter to confirm \u00b7 Esc to cancel'];
const screens = [
  ['2.1.334: No first with the focus', screen(` ${M} No, exit`, '   Yes, I trust this folder')],
  ['2.1.334: after Down, the marker on Yes', screen('   No, exit', ` ${M} Yes, I trust this folder`)],
  ['a folder with hooks: No, continue without these permissions', screen(` ${M} No, continue without these permissions`, '   Yes, I trust this folder')],
  ['a repository: Yes, I trust this folder and its repository', screen('   No, exit', ` ${M} Yes, I trust this folder and its repository`)],
  ['older builds: Yes first with the focus', screen(` ${M} Yes, I trust this folder`, '   No, exit')],
  ['the plain > marker', screen(' > Yes, I trust this folder', '   No, exit')],
  ['the marker touching its option', screen(`${M}No, exit`, '  Yes, I trust this folder')],
  ['the heading painted, the options not yet', HEAD],
  ['an empty screen', []],
  ['blank rows', ['', '', '']],
  ['the resume prompt behind it (Enter to confirm alone is not the prompt)', [' Resume from summary (recommended)', ` ${M} Resume full session as-is`, '', ' Enter to confirm \u00b7 Esc to cancel']],
  ['the last marker on screen decides', [`${M} Yes, I trust this folder`, ...screen(` ${M} No, exit`, '   Yes, I trust this folder')]],
  ['a line with both markers: Yes', [...HEAD, ` ${M} No, exit  ${M} Yes, I trust this folder`]],
  ['the prompt gone: another screen', [' Claude Code v2.1.334', ' > ']],
  ['the option without a marker', screen('   No, exit', '   Yes, I trust this folder')],
  ['a non-breaking space inside the words', [' Quick\u00a0safety check', ` ${M}\u00a0Yes,\u00a0I trust this folder`]],
];
// ---- Claude Code 2.1.352 (2026-12-18, the user's office deck: nine tiles left on the prompt by release 41): the footer in
// lower case and a "Folder: <path>" row under it; the dialog taller than the pane, its top scrolled off. The rows as his
// screenshot shows them (a home folder whose settings add a directory, hooks and plugins).
const S352 = (no, yes, ...tail) => [
  ' mcp__slack__slack_create_conversation, and 152 more',
  ' \u26a0This folder adds 1 directory to the workspace in',
  ' .claude/settings.json:',
  '   D:/scratchdir',
  ' These will apply without asking. Only proceed if you trust this',
  ' configuration.',
  ' \u26a0This folder configures hooks that can run commands without asking,',
  ' declared in .claude/settings.json',
  ' \u26a0This folder configures plugins',
  ' Trusting this folder loads .claude/settings.json (runs commands and',
  ' sets environment variables) and .mcp.json here or above (MCP servers).',
  ' Files here can run code and change settings without asking.',
  ' Security guide',
  no, yes,
  ...(tail.length ? tail : [' enter to confirm \u00b7 esc to cancel', ' Folder: C:\\Users\\demo']),
];
const NO352 = ` ${M} No, exit`, YES352 = '   Yes, I trust this folder', NO352B = '   No, exit', YES352B = ` ${M} Yes, I trust this folder`;
// a row no build has drawn yet: what a later Claude Code may add under the options
const LATER = ' Trust lasts for this run and is not saved';
// ---- where the dialog stands, and the input box (each with what it must give: [standing, composer])
const RULE = '\u2500'.repeat(60), TOP = '\u256d' + '\u2500'.repeat(40) + '\u256e', BOT = '\u2570' + '\u2500'.repeat(40) + '\u256f';
const WORDS = ['> what does the deck do with the trust prompt?', ' Quick safety check: Is this a project you created or one you trust?',
  ` ${M} Yes, I trust this folder`, '   No, exit', ' Enter to confirm', '', ' The deck answers it for you, once, at the start.'];
const placed = [
  ['the dialog\'s words in a conversation, its input box (2.x: two rules, the footer) below', [...WORDS, '', RULE, '> ', RULE, '  ? for shortcuts'], false, true],
  ['the dialog\'s words in a conversation, no input box yet', WORDS, false, false],
  ['the dialog\'s words alone at the end of the screen: they stand (position is all a screen tells)', WORDS.slice(0, 5), true, false],
  [`the input box: ${M} between two rules, no footer`, ['hello', RULE, `${M} `, RULE], false, true],
  ['the input box drawn with box edges', ['hello', TOP, '\u2502 > \u2502', BOT], false, true],
  ['a rule over a numbered dialog is not the input box', [RULE, ` ${M} 1. Yes, proceed`, '   2. No, exit', RULE], false, false],
  ['">>" between rules is not the input box', [RULE, '>> quoted', RULE], false, false],
  ['a box\'s bottom edge as the last row is the dialog\'s own', [' Quick safety check', ` ${M} No, exit`, '   Yes, I trust this folder', ' Enter to confirm', BOT], true, false],
  ['...a row after it that is not the dialog\'s: not standing', [' Quick safety check', ` ${M} No, exit`, '   Yes, I trust this folder', ' Enter to confirm', BOT, 'more'], false, false],
  ['2.1.352: the footer in lower case, a Folder row under it: No first with the focus', S352(NO352, YES352), true, false],
  ['2.1.352: after Down, the marker on Yes', S352(NO352B, YES352B), true, false],
  ['2.1.352 in a narrow pane: the folder\'s path wrapped over three more rows', S352(NO352, YES352, ' enter to confirm \u00b7 esc to cancel', ' Folder: C:\\Users\\demo\\Documents\\GitHub\\', ' a-long-folder-name-that-does-not-fit\\and', ' -another\\one', ' more'), true, false],
  ['...a fourth row after the label is not a wrapped value: not standing', S352(NO352, YES352, ' enter to confirm \u00b7 esc to cancel', ' Folder: C:\\Users\\demo', ' a', ' b', ' c', ' d'), false, false],
  ['a label row needs its colon and a short label: a sentence is none', S352(NO352, YES352, ' enter to confirm', ' The deck answers it for you: once, at the start, for the home folder.'), false, false],
  ['a row no build has drawn yet under the options: not standing on one look (oddLook decides)', S352(NO352, YES352, ' enter to confirm \u00b7 esc to cancel', LATER), false, false],
  ['the footer alone in upper case', [' Quick safety check', ` ${M} Yes, I trust this folder`, '   No, exit', ' ENTER TO CONFIRM \u00b7 ESC TO CANCEL'], true, false],
];
for (const [name, lines, standing, composer] of placed) {
  const s = T.screenTrust(lines);
  if (s.standing !== standing || s.composer !== composer) throw new Error(`lib/trustprompt.js on "${name}": standing ${s.standing}, composer ${s.composer}`);
  screens.push([name, lines]);
}
const out = { screens: [], streams: {}, streamReading: {} };
for (const [name, lines] of screens) {
  const s = T.screenTrust(lines);
  out.screens.push({ name, lines, prompt: s.prompt, marker: s.marker || '', standing: s.standing, composer: s.composer, odd: s.odd,
    fresh: T.probeStep(s, { attached: true, entered: false }), entered: T.probeStep(s, { attached: true, entered: true }) });
}

// ---- the byte streams
const raw = fs.readFileSync(path.join(ROOT, 'test', 'fixtures', 'startup-trust-prompt.raw'), 'utf8');
const NO_FIRST = `\r\n ${M} No, exit\x1b[109C\r\n   Yes, I trust this folder\x1b[93C`;
if (raw.indexOf(NO_FIRST) < 0) throw new Error('the recording is not the 2.1.334 dialog this expects');
const swap = s => raw.replace(NO_FIRST, s);
out.streams.recorded = raw;                                                                              // 2.1.334: No first, the focus on No
out.streams.recordedYes = swap(`\r\n   No, exit\x1b[111C\r\n ${M} Yes, I trust this folder\x1b[91C`);  // its repaint after Down
out.streams.olderBuild = swap(`\r\n ${M} Yes, I trust this folder\x1b[91C\r\n   No, exit\x1b[111C`);   // Yes first, the focus on Yes
out.streams.hooks = swap(`\r\n ${M} No, continue without these permissions\x1b[79C\r\n   Yes, I trust this folder\x1b[93C`);
out.streams.hooksYes = swap(`\r\n   No, continue without these permissions\x1b[81C\r\n ${M} Yes, I trust this folder\x1b[91C`);
// drawn with cursor moves: the option texts placed by absolute moves, the marker put in its row afterwards. Read as the
// stream (the CSI sequences stripped) there is no line that starts with the marker: the stream reader waits for ever.
const top = '\x1b[2J\x1b[H Quick safety check: Is this a project you created or one you trust?\r\n';
out.streams.cursorDrawn = top + '\x1b[5;4HNo, exit\x1b[6;4HYes, I trust this folder\x1b[6;2H' + M + '\x1b[8;2HEnter to confirm \u00b7 Esc to cancel';
// ...and one it MISREADS: the marker drawn first, after a line break, the No text then drawn on the row BELOW it, the Yes
// text in the marker's own row: the stream says "\n ❯ No, exit" (Down) while the screen shows the marker on Yes
out.streams.cursorMisread = top + '\r\n ' + M + ' \x1b[4;4HNo, exit\x1b[3;4HYes, I trust this folder\x1b[6;2HEnter to confirm \u00b7 Esc to cancel';
// 2.1.352's dialog (the footer in lower case, the Folder row), its repaint after Down; and one with a row the deck does
// not know, its repaint, and the same with a row that changes (a counter) - each a full repaint
const paint = lines => '\x1b[2J\x1b[H' + lines.join('\r\n');
out.streams.dialog352 = paint(S352(NO352, YES352));
out.streams.dialog352Yes = paint(S352(NO352B, YES352B));
out.streams.laterRow = paint(S352(NO352, YES352, ' enter to confirm \u00b7 esc to cancel', LATER));
out.streams.laterRowYes = paint(S352(NO352B, YES352B, ' enter to confirm \u00b7 esc to cancel', LATER));
out.streams.other = '\x1b[2J\x1b[H Claude Code v2.1.334\r\n\r\n > \x1b[K';                                 // after the answer: its own screen
const strip = s => s.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');                                            // main.js trustWatch.text
for (const [k, s] of Object.entries(out.streams)) out.streamReading[k] = T.streamStep(strip(s), { entered: false });
if (out.streamReading.cursorDrawn !== 'wait' || out.streamReading.cursorMisread !== 'down') throw new Error('the cursor-drawn dialogs do not do what they are for: ' + JSON.stringify(out.streamReading));

const file = path.join(ROOT, 'core', 'test', 'fixtures', 'deck', 'trustscreen.json');
fs.writeFileSync(file, JSON.stringify(out, null, 1) + '\n');
console.log(`wrote ${file}: ${out.screens.length} screens, ${Object.keys(out.streams).length} streams; the stream reader: ${JSON.stringify(out.streamReading)}`);
