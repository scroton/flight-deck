# The tests

One row = one test. After each: `bash kit.sh note <id> <pass|fail|fixed|gap|skip> "<what was seen>"`. `gap` = known to be
missing (the row says so). Write what you saw, not what the row expects.

**How to look and act.** `bash kit.sh shot <name>` takes the window at 1x: a pixel of that picture is a point for `ui`
(title bar included). Read the picture, then `bash kit.sh ui click 300 420`. `shot <name> area` also shows menus and
sheets. `<name>.full.png` is the sharp one, for judging letters. `bash kit.sh ui ax` lists buttons by name with their
centres. After an action give it a second, then look again. What a terminal shows is in the picture; what was copied:
`bash kit.sh clip get`. `bash kit.sh ui` says why when it sends nothing (another app in front, no permission).

## A. The build

| Id | Do | Expect |
|---|---|---|
| A1 | `bash kit.sh build` | both builds end with "ok" |
| A2 | `bash kit.sh checks` (about 20 minutes, in the background; leave mouse and keys alone) | "---- summary: N ok, 0 FAIL" |
| A3 | `bash kit.sh app` | the app is made and its signature holds |

## B. A scratch deck under real keys and mouse (`bash kit.sh scratch start`, then `ui place auto`)

| Id | Do | Expect |
|---|---|---|
| B1 | look at the window | sidebar left, empty terminal area, a row of tool icons at the sidebar's foot; nothing cut off or overlapping |
| B2 | the `>_` button; `ui text echo Hello "World" #1`, `ui key enter` | a tile and a pane with a prompt; the typed line and its output, capitals and signs right |
| B3 | `.full` picture of that pane | letters sharp, upright, on one line, none cut; on a 2x screen no blur |
| B4 | `sleep 60`, enter, `ui key ctrl+c` | the prompt is back at once |
| B5 | `cat -v`, enter, `ui key opt+b`, enter, `ui key ctrl+c` | `^[b` (Option is Meta) |
| B6 | `seq 1 500`, enter; `ui scroll <x> <y> 5 10` over the pane, then back down; then drag the thin scrollbar at the pane's right | the numbers move with the wheel; the scrollbar's thumb follows, and can be dragged |
| B7 | on a line of words: click 2 (a word), click 3 (the line), then a `ui drag` across half a line; after each `ui key cmd+c` and `clip get` | exactly what was marked is on the clipboard |
| B8 | `clip set echo pasted-ok`, `ui key cmd+v`, enter | `pasted-ok` |
| B9 | `ls -la /usr/bin \| less`, scroll, `q`; then `vim`, `:q`, enter | both fill the pane and leave it clean |
| B10 | `printf '\xe2\x96\x93\xe2\x96\x92\xe2\x96\x91\xe2\x96\x88 \xe2\x94\x8c\xe2\x94\x80\xe2\x94\x90 \xf0\x9f\xa4\x96 ok\n'`, `.full` picture | shades differ from each other, box lines join, the robot is two cells wide and "ok" follows it |
| B11 | two more terminals; `ui chord opt 1 3`, select another tile, `ui chord opt 2 4` (keys pressed together) | two panes side by side |
| B12 | `ui drag` a tile from the sidebar onto a pane (hold 700), an `area` picture is not possible mid-drag: look after | the tile is in that pane |
| B13 | `ui key cmd+shift+]`, again, picture, then `ui key esc` | the walk marks other tiles; Esc goes back |
| B14 | click 2 on a pane's name; again | the pane fills the area; then the grid is back |
| B15 | `ui place 60 60 800 500`, then `ui place auto`; drag the sidebar's edge 80 points right | panes re-fit, no garbage left; the sidebar keeps the width |
| B16 | `ui key cmd+shift+p`, type `side`, look, `esc` | the palette filters as typed and closes |
| B17 | the gear; "Sidebar on the": right; Save; then back to left | the sidebar changes sides |
| B18 | right click on a tile (`area` picture): Rename to `kit-one`; Pin; New group... `kit-group` | the name, the pin and the group show in the sidebar |
| B19 | a new terminal, `exit`, enter | `[process exited with code 0]` |
| B20 | `bash kit.sh asks`, `ui place auto`; click the asks tile at the top of the sidebar; look; click it again | "1 waiting", then a pane with "a fake ask page"; the second click closes it. (Cmd+Shift+A opens the SELECTED session's questions only: here it says so in a note) |
| B21 | `ui key cmd+q` with a terminal open: Cancel; again: Quit | it asks, stays, then is gone (`bash kit.sh status`) |

## C. As the remote of another deck (both on this Mac, a throwaway link)

`bash kit.sh serve start`, make one terminal in it, then `bash kit.sh real forget`, `bash kit.sh real start`.

| Id | Do | Expect |
|---|---|---|
| C1 | the first-start box: `bash kit.sh serve copy-link`, `ui key cmd+v`, Connect | the app comes back as a remote window with that deck's tile. (A refusal of http by macOS is a real find: App Transport Security) |
| C2 | click the tile, type `echo from-remote`, enter; then `bash kit.sh target serve` and look | the same text in both windows |
| C3 | `bash kit.sh real token-check` | no token on a command line |
| C4 | quit the app (Cmd+Q), `real start` | it connects by itself, no box |
| C5 | `bash kit.sh serve stop`; look at the app; `serve start`; look again after 10 s | a banner says the deck is away; then it is connected again |
| C6 | the palette: "Use this PC (local preview)" | the app starts again as this Mac's own deck |

Then `bash kit.sh serve stop`. If C6 did not work: `bash kit.sh real forget`, `real start`, choose "Use this PC".

## D. The app as a person has it (its own window, no scratch)

| Id | Do | Expect |
|---|---|---|
| D1 | look at the window and the menu bar | the app's own name in the menu bar, its icon in the Dock |
| D2 | one terminal, then `ui key cmd+w`, `bash kit.sh status`, `bash kit.sh real start` | the process stayed; a new window comes with the terminal still in it |
| D3 | `bash kit.sh real second` | still one process |
| D4 | the palette: "Restart deck now..." and confirm | the app comes back by itself (a new process id) with its window |
| D5 | after D4 a new terminal: `echo $TERM`, `locale`, `clear`, then `echo café`, `ls \| less`, `q`. This app was opened as from the Finder, so it inherits nothing from this terminal | `xterm-256color`; no complaint from clear or less; the é comes back whole (a `C` locale that breaks it is a find) |

## E. A real Claude session (only with `account=yes`; keep it to about ten short messages)

Pictures of this part stay on this Mac (`results/private-shots`). Never open Past, Elsewhere or the account table: they
show the person's own work. If the sidebar has no account button, note E1 `fail`, and the rest `skip`.

| Id | Do | Expect |
|---|---|---|
| E1 | click an account's button | a tile starts Claude Code; a trust question is answered or asked once |
| E2 | `Reply with the single word ready.`, enter | the tile shows busy, then idle; "ready" in the pane; a title on the tile |
| E3 | type `a`, `ui key shift+enter`, `b` | two lines in the prompt, not sent. Then clear it (Ctrl+C once) |
| E4 | `Write the numbers 1 to 80, one per line.`, enter; scroll over the pane | the conversation scrolls, the prompt is not disturbed |
| E5 | `/clear`, enter; then `Reply with the single word again.` | the same tile goes on with the new conversation (`bash kit.sh log` names a follow, or the title changes) |
| E6 | the tile's menu: Sleep; then click the tile | it sleeps, then comes back with its conversation |
| E7 | send `Run sleep 20, then reply done.`, then at once `ui key cmd+h` (hides the app); wait 40 s; `bash kit.sh real start`, `bash kit.sh log` | macOS showed a notification when the turn ended. You cannot see one from here: `pass` only if the log says so, else `skip` |
| E8 | the palette: "Restart deck now..." | the session is back and resumed |
| E9 | close the tile from its menu | it asks, then the tile is gone |
| E10 | Settings, Sleep: 1 minute; a second session, select a terminal so it is off screen, wait 4 minutes | the session went to sleep by itself. Put the setting back to 30 |

## F. A longer run

| Id | Do | Expect |
|---|---|---|
| F1 | the app with one terminal running `while :; do date; sleep 1; done`: `bash kit.sh soak 20` (in the background) | it lives; memory at the end is close to the first reading; the processor stays low |
| F2 | `bash kit.sh crashes` | none since the start |

## Not in this run: they need a hand on a trackpad or other machines

The feel of trackpad scrolling, sleep with the lid closed and waking, an outside screen at 1x, another person's live
deck and a phone, Gemini tiles, live usage bars, low memory, input methods.
