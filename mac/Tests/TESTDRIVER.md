# The Mac shell's test driver

`ClaudeDeck --do "<steps>" --shot <png>` runs a script against the real window, writes pictures and a log, and exits.
It is the Mac twin of `windows/test/shell.ps1` + `windows/src/script.hpp`: same step words where the thing is the same,
same idea (the steps go through the handlers a hand reaches), same log name `<png>.log.txt`.
Code: `Sources/ClaudeDeck/TestDriver.swift` (the core words and dumps) and, for each feature package, the step and dump it
registers from its own file (tables below name the file).
**Written on Windows, and meant to be built and run on the GitHub macOS runner (`mac.yml`); no one has checked here that it runs** — read the `// VERIFY:` lines
(`grep -rn VERIFY Sources/ClaudeDeck/TestDriver.swift`).

Counts in this file (from the code, 2026-12-10):

| What | Count | Command |
|---|---|---|
| step words | 89 (36 core + 10 M03 + 43 package) | the `case "..."` words of `exec` and `m03Step` in `TestDriver.swift`, and the `m<nn>...` / `mfx1...` words of each `TestSteps.step`; `sort -u \| wc -l` |
| dumps | 28 (9 core + 5 M03 + 14 package) | the `case` words of `dump` and `m03Dump`, and the `what == ...` of each `TestSteps.dump` |
| zone kinds | 70 | `grep -oh 'TestZone("[a-z-]*"' *.swift \| sort -u` gives 59 (release 41 adds `cx-ask <tile>` and `cx-answer <tile> <index>` (Codex's question and its options), `square-menu <zone>` (a Gemini or Grok square's right-click menu, popped), `programs` (the found line, id `line`), `diverged` (arg force\|target\|stay) and `diverged-text`); plus 11 kinds that are passed as variables (below) |

## How a step is found

A step is `word args…`. `TestDriver.exec` takes the core words; `m03Step` takes M03's; anything else goes to each
`TestSteps.step { cmd, rest, args, win in … }` a package registered (`Registries.bootstrap` calls the package's
`register()`), in order; a closure answers `nil` = not mine, `true` = done, `false` = failed (counts in `failed=`).
No one takes it: `UNKNOWN STEP:`. Dumps work the same way (`TestSteps.dump`; no one takes it: `BAD DUMP:`).
A new package adds its words from its own file, never to the switch.

## Running it (on a Mac)

```
cd mac && swift build
.build/debug/ClaudeDeck --state-dir /tmp/deck-scratch --home /tmp/deck-home --shell /bin/bash --size 1400x900 \
  --after 1200 --shot /tmp/out/x.png --do "zone new-shell; wait 1500; text echo hi; key enter; wait 800; dump screen"
cat /tmp/out/x.png.log.txt
```

Or the canned runs (what CI does): `tools/ci-run.sh .build/debug/ClaudeDeck` — see "ci-run.sh" below.

## Options

Command-line options the driver takes (parsed in `AppDelegate.swift` `LaunchOptions`; none is read in a normal run):

| Option | Meaning |
|---|---|
| `--do "<steps>"` | the script; steps separated by `;`, words by spaces, `'quoted words'` may hold spaces |
| `--shot <png>` | the final picture, taken after the last step; names the log (`<png>.log.txt`) and the folder for `shot <name>` |
| `--after <ms>` | wait this long after the first `meta` before step 1 (default 1200) |
| `--size WxH` | the window's CONTENT size in points (default 1400x900; each side at least 200) |
| `--home <dir>` | the home the deck looks for accounts under (`DBOptions.home`); also exported as `HOME` |
| `--shell <path>` | the shell tile's program, through `$SHELL` (the bridge has no option for it) |
| `--shot-mode offscreen\|screencapture\|auto` | how a picture is made (below); default `auto` |
| `--state-dir <dir>` | the scratch deck's state folder; give every run its own |
| `--remote <link>` | drive a window of another deck (below) |
| `--serve <port>` | serve this deck on loopback (the remote runs start a scratch deck this way) |
| `--cloud-base <url>` | (M17) the address the cloud panes load; only `http://127.0.0.1:...` is taken, else none; driven runs only |
| `--web-grace <a>,<b>` | (M17) the second number (ms) is how long an off-screen cloud page is kept; driven runs only |
| `--persist-shells`, `--driver-claim`, `--stall-ms <n>` | (M18) the local deck's options, as `dump m18` reads them |
| `--forget` | (M21) forget the remembered deck link and mode |
| `--allow-claude` / `--no-claude`, `--asks` / `--no-asks`, `--assets <dir>`, `--wait-pid <pid>` | the app's own options; a driven run has Claude off and asks off by default |

Environment: `DECK_TEST_LINK` and `DECK_TEST_MODE` (M21) seed the in-memory link store of a driven run; `CLAUDE_DECK_FONTS`
adds a folder of fonts; `ASK_PAGE_STATE_DIR` turns the asks on; `HOME` / `SHELL` are set by `--home` / `--shell`.
For the CI scripts: `CI_RUNS_ONLY` (below).

`--do` or `--shot` implies `--test` (scratch ports 8811-8819, no Claude, no login-shell probe, no instance lock). Exit
code 0 if every step did what it said; 1 if a step named something that does not exist (`NO ZONE:`, `NO TILE:`,
`NO KEY:`, `NO MENU ROW:`, `BAD CALL:`, `BAD STEP:`, `UNKNOWN STEP:`, `BAD DUMP:`, `NO PANE:`, `NO CELL:` and the
packages' own `NO ...:` lines), a package step returned false, or the run timed out (50 s inside the process; the
runner's own alarm is 60 s). With no `meta` in 20 s the steps run anyway.
The log ends `DONE steps=<n> failed=<n>`. Only the first window is driven.

## Steps

All 89. "File" = where it is registered (`TestDriver.swift` = the core switch `exec`; `TestDriver.swift (M03)` = `m03Step`).
Mouse points are content-view points, top-left origin, y down. `'` stands for `"` in JSON arguments. `$sel` = the
selected tile's id in `call` and `event`.

| Step | Args | Does | File |
|---|---|---|---|
| `wait` | `<ms>` | let replies arrive (every step is followed by 120 ms anyway; the run loop keeps running) | TestDriver.swift |
| `click` / `dbl` / `rclick` / `move` | `<x> <y>` | a mouse event is built and given to `NSWindow.sendEvent` (hit-tests as a real one). An `NSButton`, or a click on a table row, is activated by its own action instead (those track the mouse in a loop a synthetic event would never leave); a text box takes focus | TestDriver.swift |
| `zone` / `dzone` / `rzone` | `<kind> [id] [arg]` | click / double-click / right-click the centre of a zone (a tile: its title line). `id`: a tile id, `sel` (the selected tile), `title:<prefix>` (label prefix, any kind), `-` any. Aliases: `new-shell` = `new-tile`, `new` = `new-acct`. `zone` runs a zone's own `activate` where it has one | TestDriver.swift |
| `menu` | `<label prefix>` | run the row of the menu the last `rclick` / `rzone` built (submenus searched). **The menu is never popped up** (NSMenu tracking blocks the run loop): `TestHooks.pop` keeps it and the row's own action is sent | TestDriver.swift |
| `key` / `keyup` / `tap` | `<spec>` | `cmd+shift+P`, `ctrl+c`, `alt+b`, `F5`, `enter`, `esc`, `up`, `pgdn`, `a` … `key` = down, `keyup` = up, `tap` = both. Modifiers: `ctrl`, `shift`, `alt`/`opt`/`option`, `cmd`/`command`/`meta`/`super`/`win`. Path below | TestDriver.swift |
| `text` | `<anything>` | typed characters, one key event each (to the end of the step; no `;`) | TestDriver.swift |
| `sel` | `<tile title prefix>` | select that tile (`activate`, and the terminal gets the keys) | TestDriver.swift |
| `shot` | `<name>` | a picture now, as `n-<name>.png` beside the run's own | TestDriver.swift |
| `dump` | `<name> [args]` | print to the log (table of dumps below) | TestDriver.swift |
| `size` | `<w> <h>` | resize the content (through the window, so the layout reacts) | TestDriver.swift |
| `call` | `<fn> <json array>` | a deck call through the window's connection; the answer is logged `ok <fn> …` / `err <fn> …` | TestDriver.swift |
| `feed` | `<bytes>` | into the selected pane's terminal as if its program wrote them; `\e` `\r` `\n` `\s` (`;`) `\t` `\\` | TestDriver.swift |
| `faketile` | `<field> <json>` | (M05) a field of the SELECTED tile, laid over every meta the window applies | TestDriver.swift |
| `fakeset` | `<key\|section.key> <json>` | (M05) a field of the meta itself, laid over every meta the window applies | TestDriver.swift |
| `addtile` | `<json with an id>` or `clear` | (M06) a made-up tile (replaces a real one with that id); put on top of every real meta as it arrives | TestDriver.swift |
| `fakesetting` | `<key> <json>` or `clear` | (M06) a made-up setting | TestDriver.swift |
| `fakeusage` | `<account> <json>` or `clear` | (M06) a made-up usage for an account | TestDriver.swift |
| `anim` | `freeze <ms>` \| `run` | (M06) stop the animation clock at that time (pictures are the same every run) / let it go on | TestDriver.swift |
| `idle` | `<minutes>` | (M07) as if nobody had used this machine for that long (the held paste's clock) | TestDriver.swift |
| `clip` | `<text>` \| `clear` \| (nothing) | (M07) what a paste reads (`\n` `\r` `\s` `\t` escapes); `clip clear` empties it and the test pasteboard a copy wrote (M03). (M03 has a `clip clear` case too; this core one is reached first) | TestDriver.swift |
| `clipfile` | `<path>\|<path>` | (M07) files "copied in Finder"; alone = none | TestDriver.swift |
| `paste` | — | Cmd+V's action, as the Edit menu sends it | TestDriver.swift |
| `event` | `<name> [json]` | (M07) a deck event as the core sends it (`DeckEvents.dispatch`) | TestDriver.swift |
| `shift` | `down` \| `up` | (M04) the two halves of a lone Shift tap | TestDriver.swift |
| `focus` | `chrome` \| `terminal` | (M04) who has the keyboard | TestDriver.swift |
| `dropover` / `dropat` | `<tile\|sel\|other> <x> <y>` | (M04) a tile dragged over / dropped on the terminal area (preview / commit) | TestDriver.swift |
| `dropend` | — | (M04) end the drop preview | TestDriver.swift |
| `close` | — | the window's own close (`performClose`); the run ends there, no final picture | TestDriver.swift |
| `down` / `drag` / `up` | `<x> <y>` | (M03) the left button held across steps (`leftMouseDown` / `Dragged` / `Up`); `up` alone = where the last one was | TestDriver.swift (M03) |
| `downzone` | `<kind> [id] [arg]` | (M03) `down` at the centre of a zone (a pane's body: `downzone pane sel`) | TestDriver.swift (M03) |
| `dragby` | `<dx> <dy>` | (M03) `drag` to the last point + (dx, dy); the pointer may leave the window | TestDriver.swift (M03) |
| `downcell` / `dragcell` / `upcell` / `dblcell` | `<row> <col>` | (M03) the same at the middle of a cell of the selected pane (from 0); `dblcell` = a double click; `upcell` alone = where the last one was | TestDriver.swift (M03) |
| `wheel` | `<lines>` | (M03) the selected pane's scrollback by `lines` (positive = back), through the pane, not through an `NSEvent` | TestDriver.swift (M03) |
| `m04mod` | `<shift\|rshift\|ctrl\|option\|cmd\|caps> down\|up` | (release 41) that modifier's flagsChanged as macOS sends it, the held set kept with `shift down\|up`'s; Caps Lock: down = on, up = off | ShiftTap.swift |
| `m04sticky` | `on\|off\|real` | (release 41) macOS's Sticky Keys as the Shift tap reads it (`real` = the system's preference) | ShiftTap.swift |
| `m04wheel` | — | (release 41) the event monitor's own handling of a wheel event (a run cannot post one a monitor sees) | ShiftTap.swift |
| `m04tapthen` | — | (release 41) a tap of Shift and at once a key (x) through the window: a key inside the quiet moment | ShiftTap.swift |
| `m08new` | `<zone id>` | click that new-session square (`agy` = the Gemini install the deck found; `codex` / `grok` = theirs) | Providers.swift |
| `m09set` | `<id> <value>` | a Settings control: `on`/`off` for a box, the item's value or title for a list, the text for a field | SettingsProviders.swift |
| `sscroll` | `[kind] <id>` | Settings scrolled so that control (an id as `m09set` takes it) is 120 points under the panel's top, as Windows' `sscroll`, for a `shot` below the fold (`sscroll end`: the panel's bottom, the version line); logs `sscroll <id> y=<n>`, or `NO SETTING: …` | SettingsProviders.swift |
| `m09save` | — | the Settings panel's Save button | SettingsProviders.swift |
| `m10prompt` | `<text>` | type into the open inline group-name prompt and commit | Groups.swift |
| `m10groupsmenu` | — | the groups button's menu (for the next `menu <row>`) | Groups.swift |
| `m11select` | `action\|sub <id or label prefix>` | a choice in the Send panel's two lists | SendMany.swift |
| `m11text` | `<the prompt>` | the Send panel's text | SendMany.swift |
| `m11pausebl` | — | the restart strip's "Pause these…" | SendMany.swift |
| `m12fake` | `externalSessions\|pastSessions <json array>` | stand in for the deck's answer to Elsewhere / Past | PullPanels.swift |
| `m12badges` | — | ask both counts now | PullPanels.swift |
| `m12pick` | `<row index>` | click that row of the open panel | PullPanels.swift |
| `m12yes` / `m12no` | — | the confirm's two buttons | PullPanels.swift |
| `m12filter` | `<text>` | type into Past's filter box | PullPanels.swift |
| `m13select` | `from\|to <account id or label prefix>` | a choice in the Move-all panel | MoveAll.swift |
| `m14confirm` | — | as the palette's "Restart deck now…" (6 s on the strip) | RestartStrip.swift |
| `m15pick` | `<tile id\|sel>` | start picking a connection from that tile | Connect.swift |
| `m15what` | `[text]` | answer "what for?" with the text | Connect.swift |
| `m15cancel` | — | cancel "what for?" | Connect.swift |
| `m15end` | — | end the picking mode | Connect.swift |
| `m16search` | `[text]` | open the search pane (if shut) and type that text; no text = clear | SearchPane.swift |
| `m16searchkey` | `enter\|esc\|clear` | the search field's own keys, and the x | SearchPane.swift |
| `m16pal` | `<text>` | type into the open palette's box | SearchPane.swift |
| `m17rule` | `<url>` | log what the cloud load rules say of an address | CloudPane.swift |
| `m17age` | `<tile> <seconds>` | wind a cloud pane's off-screen clock on | CloudPane.swift |
| `m17tick` | — | look at every cloud pane again now (the half-second timer's work) | CloudPane.swift |
| `m17focus` | `<tile>` | the page takes the keyboard, as a click in it would | CloudPane.swift |
| `m17reload` | `<tile>` | F5 / a tap on the name / the reload button | CloudPane.swift |
| `m17task` | `<text>` | the cloud dialog's task | CloudDialog.swift |
| `m17folder` | `<text>` | the cloud dialog's folder | CloudDialog.swift |
| `m18block` | `<ms>` | the main thread does nothing for that long (the stall logger's case) | LocalExtras.swift |
| `m18query` | — | the selected tile's pty "writes" a cursor-position query (`ESC[6n`) | LocalExtras.swift |
| `m18zoom` | — | the green button (the window's zoom) | LocalExtras.swift |
| `m21link` | `set <link>` \| `clear` | the in-memory link store | FirstRun.swift |
| `m21mode` | `local\|remote\|<other>` | the remembered mode (anything else clears it) | FirstRun.swift |
| `m21box` | — | open the first-run box | FirstRun.swift |
| `m21type` | `<text>` | type into the first-run box | FirstRun.swift |
| `m21ok` / `m21local` / `m21cancel` | — | the box's Connect / Use this PC / Cancel | FirstRun.swift |
| `m21paste` / `m21pastecancel` | `<link>` / — | answer the link sheet (a window that asks for a link) | FirstRun.swift |
| `ownrule` | `<row url> <url>` | log what the web tile's address rules say (`own rule row= url= ok= may= frame=`, printed by `dump m17`). A web tile's page needs `--web-base http://127.0.0.1:<port>`; its pane is in `dump m17`, its Settings rows in `dump m09` (`m09 own web …`, `m09 own program …`) | OwnTiles.swift |
| `mfx1sidebar` | `<width>` | the sidebar's width in points (the least is `Theme.sidebarMinWidth`) | FixupSteps.swift |

## Dumps

All 28. `dump` with a name no one takes fails with `BAD DUMP:`. Every `dump` first logs the line `dump <name>`.

| Dump | Prints | File |
|---|---|---|
| `zones` | one line per zone `zone <kind> <id\|-> <x> <y> <w> <h>  # arg=… label='…'`, then `zones: <n>` | TestDriver.swift |
| `state` | four `state …` lines: window title / content size / scale / key / visible; selected, zoomed, ready, window index, panel, ask open; first responder, last menu; tile count, grid, live sessions, home, state dir | TestDriver.swift |
| `tiles` | `tile <id> kind= account= status= asleep= exited= busy= [SELECTED] title='…'` per tile, then `tiles: <n>` | TestDriver.swift |
| `layout` | `layout grid=<r>x<c> empty= zoomed=`, `layout <id> cells=…`, `visible <id> frame=… term=<cols>x<rows>` | TestDriver.swift |
| `screen` | `screen <id> <cols>x<rows>`, then the selected pane's viewport, each row as `\|text` | TestDriver.swift |
| `calls` | `calls: <n>` and every deck call, input, resize and attach the window sent, plus the remote rules' notes (`click report`, `own layout kept (not sent)`, `paste: held`, `note …`, `input refused`; release 41: `refused <tile id, or -> : <the deck's words>` for a refused call) | TestDriver.swift |
| `face` | (M06) per tile `face <id>` + its kind, fill (the provider's tint), effort word, bar rows, link mark; then `face pieces: <names>` | TestDriver.swift |
| `anim` | (M06) `anim: on 0\|1 clock <ms> ms, timer 0\|1, views that move, ticks, age timer` and `anim timer 0\|1` | TestDriver.swift |
| `walk` | (M04) `walk=on\|off selected= zoomed= chromeKeys= emptySlot= leaving= leavingElsewhere= rail= title=` | TestDriver.swift |
| `pane` | (M03) `pane <id> <cols>x<rows> scrollback= offset= alt=0\|1 sync=0\|1 held=0\|1 pending=0\|1 selection=yes\|none`; `pending` = damage the renderer has not copied | TestDriver.swift (M03) |
| `selection` | (M03) `selection <id> active= empty= a=<x>,<line> b=<x>,<line> dragging= kept= held= text=[<escaped copy text>]` | TestDriver.swift (M03) |
| `clipboard` | (M03) `clipboard [<escaped text>]` of the **test pasteboard**: a driven run copies to a pasteboard of its own (`app.claude-deck.native.test`), never the runner's | TestDriver.swift (M03) |
| `cell <row> <col>` | (M03) `cell <r> <c> ch=U+XXXX block=0\|1 flags=0x.. size=<w>x<h> fg= bg=` (`block=1` = drawn as a shape) | TestDriver.swift (M03) |
| `block <hex> <w> <h>` | (M03) a block element's rectangles in a cell of w x h pixels: `block U+2588 8x17: x0,y0,x1,y1@alpha …` | TestDriver.swift (M03) |
| `shifttap` | (release 41) `shifttap sides= waiting= blocked=<-\|'why'> sticky=` | ShiftTap.swift |
| `m08` | Gemini squares: `m08 claudeAllowed=`, `m08 square provider= id= label= fill= hover= dim= zone=`, `m08 tile …` per Gemini tile, `m08 models …` | Providers.swift |
| `m09` | Settings (release 41 adds `m09 program <kind> found= path= looked= typedMissing=`, `m09 claude found= rows= shown=`, `m09 skills …`, `m09 prompts '<the prompts folder line>'`, `m09 fonts <n> reddit=0\|1`, `m09 check set-mac-login=`, `m09 rc <provider>:<id> '<the cell>' remote=` per saved account row; `m09 version '<the version line>'`, `m09 deckbuild '<getSettings deckBuild>'`, `m09 version-other-deck '…'` (the line beside a deck of another build); `m09 labels <provider>:<id>='…' name='<the row's name>'`; the new-line boxes are `m09 check set-nl-shift:<kind>` / `set-nl-bs:<kind>`; `m09set acct:last:<kw|dir|label>` = the row just added): `m09 flags …`, `m09 check <id>=`, `m09 select`, `m09 edit`, `m09 account <i> …`, `m09 toolhide`, rules, `m09 folds`, `m09 fonts <n>`; `m09 settings not open` when shut | SettingsProviders.swift |
| `m10` | groups: `groups grouped= meta= bars= rows= collapsed=`, `group-bar <name> count= collapsed= label= frame=`, `group-row <id> section= visible=`, `groups-button …`, `prompt none\|open …` | Groups.swift |
| `m11` | Send panel: `m11 panel=open action= sub= … canSend=`, `m11 send label= status= question=`, `m11 row <id> on= why= …`, `m11 acct <id> <label>`; `m11 panel=closed` | SendMany.swift |
| `m12` | Elsewhere / Past: `m12 badge elsewhere= past=`, `m12 panel=<past\|elsewhere> rows= total= confirm= …`, `m12 row <i> …`, `m12 tone <i> kind= fill= hover= hoverBorder= label=` (the row's agent colours, 2026-12-17), `m12 ask …`; `m12 panel=closed` | PullPanels.swift |
| `m13` | Move-all: `m13 panel=open from= to= advanced= continue= …`, `m13 text`, `m13 bars`, `m13 select from\|to options=`, `m13 row <id> on= …`; `m13 panel=closed` | MoveAll.swift |
| `m14` | restart strip and driver button: `m14 strip shown= armed= offer= settling= …`, `m14 buttons`, `m14 restartbtn`, `m14 clock`, `m14 drive …` lines | RestartStrip.swift |
| `m15` | connect: `m15 pick=on from= lit= hint=` / `pick=off`, `m15 sheet=open\|none`, `m15 tile <id> linkKind= links= candidates=` per tile | Connect.swift |
| `m16` | search and palette: `m16 search open= text= count= shown= total= tiles=`, `m16 search focus= selected=`, `m16 palette rows=<n>\|closed`, `m16 palette row <i> <section> \| <title>` | SearchPane.swift |
| `m17` | cloud panes: `m17 cloud panes= web= base= grace=`, `m17 closeAfter=<s>` (release 41: 900), `m17 pane <id> …`, `m17 log …`, and the dialog `m17 dialog open=0\|1 …` | CloudPane.swift |
| `m18` | local deck: `m18 options persist= usage= cloud= … driverClaim=`, `m18 side …`, `m18 window zoomed=`, `m18 stall running= thresholdMs= seen=` | LocalExtras.swift |
| `m18log` | the state folder's `deck.log`: `m18log exists=0\|1 lines=<n>` and the `[spawn]` / `[stall]` lines | LocalExtras.swift |
| `m21` | first run: `m21 <link status>` (never the link), `m21 mode:`, `start:`, `store:`, `this window:`, `switch:`, `box answer:`, `box: open\|none` (+ the box's zones `m21 zone <kind> <id> <label>`), `sheet:` | FirstRun.swift |
| `m22` | release 41, any AI: `m22 claudeFound= codexOption= grokOption=`, `m22 agyStatusCommand=<the command or ->`, `m22 asksTip '<the asks tile's tooltip>'`, `m22 line2 <id> '<line 2's words>'` (each Claude, cloud and shell tile), `m22 remote <id> can= own= account= next= refresh='…'` (each tile with meta remote), `m22 week <id> seen=1 used= label=` (a Grok tile's week read off its footer), `m22 shiftenter <kind> <hex>` (what Shift+Enter sends a tile of that kind now), `m22 agetip <id> '<the age's tooltip, lines joined by |>'`; `dump m23` = `m23 copy claude= agy= codex= grok=` (copy when the program does not; steps `m23clip` = another program copied, `m23copyset <kind> on|off`; the log's `program drag: …` and `ctrl+c not sent: just copied`), `m22 square provider= id= fill= hover= zone=` per new-session square, and per agent tile (Claude, cloud, Gemini, Codex, Grok) `m22 tile <id> kind= label= labelColour= busy= fill= selBorder= words='' wordsColour= effort='' showsTag= look=<tag\|edge\|tag+edge\|none>[,colour=#..][,still] edgeColour= bars= ctx=` and `m22 pane <id> word= colour=` | AgentTiles.swift |
| `mfx1` | the tool row: `toolrow settings= inside= order-ok= some-hidden= sidebar=<w> hidden=<keys>` and a `toolrow-zone <kind> <id> x= right=` line per tool | FixupSteps.swift |

## Zones: what each view reports

`zone <kind> <id> <x> <y> <w> <h>  # arg=… label='…'` — content coordinates, y down. Windows kind names where the thing
is the same (`windows/src/ui.hpp` `Hit`). `rzone`/`dzone`/`zone` find the first zone matching kind, id and arg. A zone with
no frame (no rectangle) cannot be clicked with the mouse; `zone` runs its `activate` if it has one.

64 kinds. Sidebar tools are `tool` zones; their ids are `palette-btn`, `settings-btn`, `drive-btn`, `groups-btn`,
`moveall-btn`, `restart-btn`, `search-btn`, `sendmany-btn`, `msgs-btn`, `bars-btn`, and the search pane's `search-input` and
`search-clear`.

| Kind | Reported by | id | arg / label |
|---|---|---|---|
| `tile` | `SidebarView` (tile list) | tile id | label = title; only rows in the visible part of the list |
| `tile-tip` | `TileHits` (the tile face) | tile id | arg = the part (age first), label = its tooltip |
| `tile-pin` | `TileStrip` | tile id | label = `Pin` / `Unpin` |
| `tile-action` | `TileStrip` | tile id | arg = the action (`reload`, `browser`, `retry`, `bring-here`, `resume`, `wake`, `sleep`, `special`, `refresh`, `open:<account>` …); label = the button's word |
| `tile-close` | `TileStrip` | tile id | the close / remove button |
| `confirm-yes`, `confirm-no` | `TileStrip` | tile id | the two buttons of a tile's confirm |
| `confirm-text` | `TileStrip` | tile id | label = the question |
| `group`, `divider` | `GroupBarView` (M10) | group name | the same bar under both words; label = `name  (n)`; a click folds it |
| `asks` | `SidebarView` | — | the asks tile, when shown |
| `new-tile` | `SidebarView` tool row | — | the `>_` button (New terminal) |
| `new-acct` | `SidebarView` account buttons | account id | one per account button; label = its tooltip |
| `new-agy` | `Providers` (M08) | `agy` | the Gemini square |
| `new-codex` / `new-grok` | `Providers` (release 41) | `codex` / `grok` | Codex's and Grok's squares (`m08new codex` clicks one) |
| `new-acct-window` | `TileStrip.newWindowZones` (M05) | account id | "New session in a new window" |
| `elsewhere`, `past` | `SidebarView` tool row | — | the two links |
| `tool` | `SidebarView` tool row, `SearchPaneView` | see the list above | label = what the button does |
| `restart-strip` | `RestartStripView` (M14) | — | label = the strip's title |
| `restart` | `RestartStripView` | `row` (arg = session id, label `Show this session`) or the button's action | label = the button |
| `pick-ok`, `pick-dim` | `Connect` (M15) | tile id | while picking: the tile that can / cannot be connected |
| `link-mark` | `Connect` | tile id | the link mark on a tile; label = its text, arg = its tooltip |
| `connect-what` | `Connect` | the tile it started from | arg = the other tile; present while "what for?" is open |
| `pane-name` | `TerminalAreaView` | tile id | the name band: click = redraw, double-click = zoom |
| `pane` | `TerminalAreaView` | tile id | the terminal body |
| `scrollbar` | `Scrollbar` (M03) | tile id | the pane's 14-point gutter, present only while the normal buffer has scrollback; a click puts the thumb there |
| `cloud-pane` | `CloudPanes` (M17) | tile id | arg = `card` or `web`; label = title |
| `cloud-hint` | `CloudPanes` | tile id | the pane's hint text |
| `cloud-link` | `CloudPanes` | tile id | "Open on claude.ai" on a card |
| `acct-menu` | `CloudAccountMenu` (M17) | account id | `rzone` right-clicks the account button; `zone` pops the menu directly |
| `panel` | the open panel | `palette`, `cloud`, `moveall`, `sendmany`, `past`, `elsewhere` | the box |
| `edit` | a panel or box | `palette` (the filter), `cdlg-task`, `cdlg-folder`, `past-filter`, `sm-text`, a Settings field key, `acct:<i>:kw` / `:dir` / `:label` / `:labels`, `deck-link` (first-run box, in `dump m21` only) | label = its text |
| `palette-row` | `PalettePanel` | row index | label = title, arg = section; activated by closure |
| `cdlg-go`, `cdlg-cancel` | cloud dialog (M17) | — | label `Start` / `Cancel` |
| `move-mode` | Move-all (M13) | `all` / `these` | arg = `on` if chosen |
| `move-select` | Move-all | `from` / `to` | label = the chosen account |
| `move-pick` | Move-all | tile id | arg = `on` / `off` |
| `move-continue` | Move-all | — | arg = `on` / `off` |
| `move-yes`, `move-no`, `move-go` | Move-all | — | label `Move them` / `Cancel` / `Go` |
| `pull-row` | Elsewhere / Past (M12) | row index | label = title, arg = the row's label |
| `pull-yes`, `pull-no` | Elsewhere / Past | row index | the row's confirm buttons |
| `sm-quick` | Send panel (M11) | quick id | label = its title |
| `sm-pick` | Send panel | tile id | arg = `on` / `off` or the reason it cannot be picked |
| `sm-select` | Send panel | `action` / `sub` | label = the chosen item |
| `sm-typed` | Send panel | — | the "typed" check box |
| `sm-yes`, `sm-no`, `sm-send` | Send panel | — | label `Yes` / `No` / the send button's text |
| `set-check` | Settings (M09) | the setting's id | label = `on` / `off` |
| `set-select` | Settings | the setting's id | label = the chosen item |
| `set-fold` | Settings | the fold's id | label = its title |
| `set-btn` | Settings | the button's id (`acct-why:<i>`, `rule-rm:<name>`, `<name>:<i>` …) | label = its title |
| `walk` | window (M04, `WalkAndFocus.swift`) | `on` | only while an F11 / F12 walk is on; no frame |
| `slot` | window (M04) | the cells, `4` or `2,3` | the selected empty slot of the grid |
| `drop-label` | window (M04) | the cells' key | the drop preview's zone label, only while `dropover` holds one |
| `rail` | window (M04) | — | the collapsed sidebar's strip; a click opens the sidebar again |
| `focus` | window (M04) | `chrome` \| `terminal` | always one: who has the keyboard; no frame |
| `menu-row` | last built menu | index path (`3`, `5.1`) | no frame; label = title, arg = parent submenu / `[disabled]`; present only after an `rclick` |
| `button` | first-run box (M21) | `link-connect`, `link-local`, `link-cancel` | listed by `dump m21` only; the box is its own window, not in `dump zones` |

## Key path

A key-down with Cmd goes first through `AppDelegate.monitorKey` — the body of the app's local key monitor,
which owns the deck's Cmd keys — and, if not consumed, to `NSWindow.sendEvent`, which gives it to the first responder
(the terminal area, or the palette's text box). Other keys go straight to `NSWindow.sendEvent`. `NSApp.sendEvent` is
deliberately not used (whether it runs local monitors for a hand-made event is unknown, and Cmd+Q / Cmd+W through the
menu bar would end the run). `text` checks that each character produced an `input` call; if the input system ignored
the synthetic event it hands the character to `insertText` and says so in the log.

## Pictures

`--shot-mode offscreen`: the AppKit views through `bitmapImageRepForCachingDisplay` + `cacheDisplay` with the Metal
view hidden, over the Metal view's frame rendered into an offscreen texture by the same pipeline
(`TerminalRenderer.testSnapshot`) and read back, over the window colour, composited at the Metal view's frame.
`screencapture`: `/usr/sbin/screencapture -x -l <window number>` (needs screen-recording permission on the runner).
`auto`: offscreen; if it throws or the terminal area is all black, screencapture; if that fails too, the offscreen
picture is kept. The log says which made the file (`shot <path> via=… terminal-black=…`). The ask pane's `WKWebView` is
not in an offscreen picture (screencapture shows it).

## ci-run.sh and CI_RUNS_ONLY

`mac/tools/ci-run.sh <built binary>` builds nothing; it takes the binary, runs it under the driver with a scratch
state folder and a fake home per run, and puts pictures and logs in `mac/test-out/` (`<name>.png`, `<name>.png.log.txt`,
`<name>.stdout.txt`, `summary.txt`; a crash report of this run is copied there too). It needs a logged-in screen.
It never stops at the first failure: one `ok` / `FAIL` line per run, then `---- summary: <n> ok, <n> FAIL`; exit 1 if
any failed (2 on a bad binary path). A run is `ok` when the process exited 0 within 60 s, the log ends
`DONE steps=<n> failed=0`, a picture exists, and the run's own check holds (`log:<text>` = the log contains it,
`screen:<line>` = the screen dump has that exact line).

Its own four runs: `launch` (dump zones / state / tiles / layout), `shell` (New terminal, `echo hello-from-mac`, dump
screen), `palette` (Cmd+Shift+P, dump zones), `menu` (a shell tile's menu, a second tile, Settings).
Then every `tools/ci-runs/*.sh` (18 files, one per package: `m03-terminal.sh` … `m18-local.sh`, `m21-firstrun.sh`,
`mfx1-toolrow.sh`; `README.md` says how to add one) is sourced in name order and calls the same `run <name> <check>
<driver args…>`. A package adds a file there and never edits `ci-run.sh`.

`CI_RUNS_ONLY="m08,m13"` (environment) runs only those packages' files: the match is the file name up to its first `-`
(`m08-gemini.sh` = `m08`, `mfx1-toolrow.sh` = `mfx1`). Empty or unset = all. The four own runs always run.

## The workflow (`.github/workflows/mac.yml`)

Runs only by hand (`workflow_dispatch`; a private repo's macOS minutes count 10x), 45-minute cap (the driven runs 25), every step
`continue-on-error` so one run shows every layer. Inputs:

| Input | Type, default | Meaning |
|---|---|---|
| `swift` | boolean, true | also run `swift build` in `mac/` |
| `app_only` | boolean, false | only the app: skip the core suites, the bridge test and the seams smoke; still `swift build`, first launch and the driven runs |
| `only` | string, empty | the driven runs: only these packages' files, e.g. `m08,m13`; passed to `ci-run.sh` as `CI_RUNS_ONLY` (empty = all) |

The driven step runs `bash mac/tools/ci-run.sh "$BIN"`, prints the tail of each log, and uploads `mac/test-out` as the
artifact `mac-test-out` (14 days).

## A remote window (M07)

`ClaudeDeck --remote <link> --do ...` is driven like a local run (the driver starts for a remote window too). The deck to be a desk of
is another process: `tools/ci-runs/m07-remote.sh` starts a scratch deck with `--serve <port>` (8811-8819), reads the link's token from
its `settings.json` (`phone.token`), runs the client against `http://127.0.0.1:<port>/?t=<token>`, and stops the deck. The remote
rules have nothing new to click (the held paste is answered with a key; the note is not a control).

## Not there yet

Checked by grep: none of these is a step word or dump of the Mac driver.

- Windows steps: `ozone`, `rozone`, `hozone`, `hzone`, `hmenu`, `pmenu`, `char`, `tri`, `mclick`, `mods`, `ws`, `trans`,
  `cloud`, `cdlg` (the Mac has `m17...` steps instead), `wm`, `crash`, `webscan`, `webmem`, `toast`, `ime`, `stamp`,
  `life`, `ask`, `win <n>`, `clipimg`, `now`, `setsaved`, `stall`, `toolhide`, `toolsw`.
- Windows dumps: `ozones`, `auditors`, `sidebar`, `ghost`, `drive`, `fonts`, `grid`, `mem`, `note`, `phone`, `presence`,
  `restart`, `settings`, `stall`, `tips`, `windows` (the Mac's `m09`, `m14`, `m18` ... cover parts of these).
- `--do-file` (a script from a file).
- Zones not reported: the special-prompt form and the sidebar's divider. The first-run box's zones are only in `dump m21`.
- Only the first window is driven. Calls are not blocked (a test deck has Claude off, so nothing can start a session).
  No pixel diff against a baseline.
