# Trying the Mac shell by hand

The Mac shell ran by hand on a real Mac for the first time on 2026-12-17 (docs/HANDOFF.md, entry 2026-12-17 03:36); before
that only on GitHub's macOS runners, driven by script (`Tests/TESTDRIVER.md`). This page is for a person at a real Mac with it. About 30 to 45 minutes. Nothing here touches your Claude
sessions until the last part, and that part says so.

## 0. What you need
- macOS 13 or later; Apple silicon or Intel.
- Apple's command line tools: `xcode-select --install` (full Xcode also works). `swift --version` must answer.
- This repository checked out on the Mac.
- Optional, only for the phone page and the remote desk: Node, then once in the repo root
  `npm install --no-save --no-package-lock --ignore-scripts @xterm/xterm@6.0.0 @xterm/addon-fit@0.11.0 @xterm/addon-unicode11@0.9.0`.

## 1. Build, and let the scripted checks run on YOUR screen (about 25 minutes)
```
cd mac
swift build 2>&1 | tail -20
bash tools/ci-run.sh .build/debug/ClaudeDeck
```
The second command opens and closes the app a few hundred times: each run is a scratch deck in a temp folder that
clicks, types and takes a picture. Leave the Mac alone while it runs (a click of yours lands in a test). It ends with
`---- summary: N ok, M FAIL`. Pictures and logs: `mac/test-out/`. On the runners every run passes; a FAIL here is a
find: keep the whole `mac/test-out/` folder.
macOS may ask to let the app control or record the screen (the picture fallback): either answer is fine.

## 2. A scratch deck by hand (15 minutes)
```
.build/debug/ClaudeDeck --test --state-dir /tmp/deck-scratch
```
A deck with no Claude sessions, no ask feed, loopback only. Note what is wrong, with a screenshot (Cmd+Shift+4, then
Space, then click the window).

| Try | Expect |
|---|---|
| The window | sidebar left, an empty terminal area, a row of tool icons at the bottom of the sidebar; every icon has a tooltip |
| `>_` (New terminal) | a tile, and a pane with your shell's prompt; the letters sit on their line, not upside down or cut |
| Type, arrows, Ctrl+C, Option+B | what Terminal.app would do with "Use Option as Meta key" on: Option+B goes back a word, Option+E then E types no accent |
| `ls -la /usr/bin` then scroll (trackpad, then the scrollbar on the pane's right) | smooth; the scrollbar thumb follows |
| Select with the mouse; double-click a word; triple-click a line; drag past the bottom edge | the selection follows, the pane scrolls while you hold; Cmd+C copies, Cmd+V pastes |
| `vim` or `less somefile`, then quit | the full-screen program draws and leaves cleanly |
| A second and third terminal; Option+1+3 and Option+2+4 (hold both digits, release) | two panes side by side |
| Drag a tile from the sidebar onto a pane | a preview frame while dragging; the tile lands there |
| Cmd+Shift+] and Cmd+Shift+[ | the walk steps through the tiles; Esc undoes |
| Double-click a pane's name | zoom; again to unzoom |
| Resize the window, then drag the sidebar's edge | the terminals re-fit; the sidebar keeps its width when the window grows |
| Cmd+Shift+P | the palette; type to filter, Enter runs, Esc closes |
| The gear (Settings) | the panel opens; change "Sidebar on the" to right, Save; the sidebar moves |
| Right-click a tile | Rename, Pin, groups, Fill the window, Close ...; "New group..." asks for a name |
| Cmd+W on the window, then the Dock icon | the window comes back with its tiles |
| Cmd+Q | it asks if sessions are live, then quits |

## 3. As a remote of a running deck (10 minutes)
On the deck you want to reach (Windows or Electron): Settings, the remote desk's link (a URL with a token).
```
.build/debug/ClaudeDeck --remote '<that link>'
```
| Try | Expect |
|---|---|
| The tiles of that deck appear | titles, account labels, usage bars, Gemini tiles tinted cool and Claude tiles warm |
| Click a session, type one harmless line | it reaches the session; the pane shows what the other screen shows |
| Paste something long (more than a few lines) | a note asks before it is sent (Enter sends, Esc drops) |
| Arrange two panes here | the layout stays on this Mac; the other screen does not change |
| Quit and start again with the same link | the layout you made is back |
The link is kept in the Keychain only if you answer the first-run question that way; `--remote` on the command line
stores nothing.

## 4. The real app, with your accounts (only when you want that)
```
swift build -c release && tools/make-app.sh
open ~/Applications
```
`make-app.sh` wraps the build as an app in `~/Applications` (signed ad hoc, not with a paid Apple certificate: the first time, Open Anyway in System Settings, Privacy &
Security, as mac/INSTALL.md says; right-click > Open no longer gets past it). Started
from there, on its own state folder (`~/Library/Application Support/<the deck's folder>`), it is a real deck: it
reads the account keyword file, offers a button per account, and a click STARTS A CLAUDE CODE SESSION on that account.
It also reads each account's sign-in from the Keychain for the usage bars (macOS asks once).
Do not run it beside another deck that manages the same sessions unless you mean to: the one-deck rule (a second deck with
live sessions blocks this one) has no Mac side yet (mac/PARITY.md, "One deck at a time": not started).

## What to bring back
- `mac/test-out/` from part 1 (the summary and any FAIL's picture + `.log.txt`).
- Screenshots and one line each for anything in parts 2-4 that was wrong, slow, ugly or missing.
- `deck.log` from the state folder you used (`/tmp/deck-scratch/deck.log` for part 2).
- For a crash: the newest `~/Library/Logs/DiagnosticReports/ClaudeDeck*.ips`.
