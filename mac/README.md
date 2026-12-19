# Flight Deck — the macOS shell (`mac/`)

The Swift shell of docs/NATIVE-PORT.md §2: **AppKit + Metal + CoreText on the SAME C++ core the Windows shell
runs** (`core/`: the deck itself, the terminal engine, the frame codec, the layout rules).

## State — read this first

**Since 2026-12-10 this shell compiles and RUNS on GitHub's macOS runners, driven by a test driver. Since
2026-12-17 it runs on a real Mac too, with a person at it** (M4, macOS 26.7.1, Command Line Tools without Xcode; scratch
decks only, no real session yet: `docs/work/active/2026-12-17-mac-bringup.md`). It was written on a Windows box. Feature-by-feature status is `PARITY.md`'s job, not this file's.

| Part | Language | State |
|---|---|---|
| `Sources/DeckCoreBridge` — a C ABI over the core | C++17 | **built and tested** on Windows with g++ (`Tests/build.ps1`, also `-Strict`: 256 checks, 0 failed) and on Apple clang in the workflow's `bridge` step |
| `Sources/DeckMacSeams/KeychainNames.hpp`, `MacMemory.hpp` — Keychain item names; the memory-pressure reading | C++17 | **tested on Windows** (`Tests/gen-keychain-names.js` vectors from the real `lib/platform.js`; `bridge_test.cpp`) |
| `Sources/DeckMacSeams/MacSeams.hpp` — the seam classes' declarations | C++17 | checked on Windows: all 8 satisfy `core/deck/seams.hpp` (a `-fsyntax-only` probe in `Tests/build.ps1`) |
| `Sources/DeckMacSeams/*.cpp`, `MacHttp.mm` — the macOS seams' bodies | C++ / Objective-C++ | **built and run on the runners** by `Tests/seams_smoke.cpp` (the workflow's `seams` step) |
| `Sources/ClaudeDeck/*.swift` — the app | Swift | **compiles** (`swift build`), **launches**, and is **driven by `--do` scripts** on the runners ("How it is tested"). Used by a person at a real Mac since 2026-12-17 (hand test part 2, scratch deck) |
| `Sources/ClaudeDeck/AskHostPage.swift` — the ask pane's host document (JavaScript) | JS in a Swift string | **tested on Windows** in headless Edge against fake ask pages (`Tests/askhost-test/run.ps1`; Blink, not WebKit). No driven run opens the ask pane's web view |
| `Package.swift`, the module maps | | work: `swift build` passes on the runners, symlinks followed |
| `tools/make-app.sh` | bash | **ran on a real Mac** 2026-12-17 (M4, macOS 26.7.1, Command Line Tools only): the app opens, `codesign --verify --deep --strict` OK |
| `tools/open-setup-session.sh` | bash | **UNRUN** on a Mac: no workflow step calls it |

Every line whose API shape was written from memory and was unsure carries `// VERIFY:` (`grep -rn VERIFY mac/Sources
mac/Package.swift`: 112 lines today). Most were written before any compiler saw the code. A mark that compiled is not
thereby right at runtime: check it when you meet it, then delete it.

2026-12-10: nineteen packages (feature packages M03-M21, the registries, the bridge adds, the test driver, fix-up 1)
were merged and brought up on the runners. `PARITY.md` has the rows.

## Architecture

```
 Swift            ClaudeDeck            AppDelegate ── DeckHost (local) ─┐        DeckWindowController (one per window)
 (AppKit, Metal)                         menu, Dock, quit, toasts        │          ├ SidebarView          AppKit views
                                                                         │          ├ TerminalAreaView     keys, IME, mouse
                                                                         │          │   └ TerminalRenderer Metal: atlas, quads
                                                                         │          └ DeckConnection ── local │ remote (wss)
 ───────────────────────────────────────────────────────────────────────┼──────────────────────┼─────────────────────────
 C ABI            DeckBridge.h          db_deck_*  db_conn_*  db_term_*  db_layout_*  db_key_*  db_mouse_*
 (C++17 inside)   DeckCoreBridge        DBDeck: core::Deck + core::Server, the pump, a frame queue per window
                  DeckMacSeams.h        dms_host_create → DBHost: every OS seam + the inbox
 ───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
 C++17, shared    core/deck  core/vt  core/proto  core/model  core/session        (Sources/DeckCore/core → ../../../core)
 with Windows     windows/src/mouse.hpp (pure; one file, by symlink)
```

- **Shared C++ (nothing of it is copied):** the deck (`core/deck`: tiles, the call table, clients and windows, meta,
  the driver rules, persistence, the phone / desk server down to the websocket frames), the terminal (`core/vt`),
  the frames (`core/proto`), the placement rules (`core/model/layout`).
- **C++ glue with a C face (`DeckCoreBridge`, ~1,000 lines):** what `windows/host/localdeck.cpp` +
  `windows/src/deckhost.hpp` are for the Windows shell, minus every HWND: options → `core::DeckOptions`, the pump,
  windows as clients, and plain-function access to the terminal, the layout, the key table and the mouse table.
- **C++ / Objective-C++ for the OS (`DeckMacSeams`):** POSIX and libproc in `.cpp`; ONE `.mm` file (URLSession).
- **Swift (`ClaudeDeck`, 16,054 lines in 50 files):** everything a person sees and touches. Feature packages plug in
  through `Registries.swift` and `DeckPanels.register`, each in its own file.

### Why a C façade, and not the core's headers through Swift's C++ interop

NATIVE-PORT.md says the Swift shell "imports the C++ core directly (Swift 5.9+ C++ interop)". The core's public
headers are `std::function` sinks, `nlohmann::json` values, abstract classes a shell must SUBCLASS (the seams),
templates and exceptions. To this session's knowledge (Swift 5.10 / 6.0 — **check the current interop status page
before relying on any of this**): a C++ class cannot be subclassed from Swift (the seams are abstract classes a
shell must implement), `std::function` parameters are not usable from Swift, class templates import only when
instantiated and named, and a C++ exception crossing into Swift ends the process. Importing `json.hpp` (25,000
lines of templates) into every Swift file is also a compile-time cost.

So the boundary is `Sources/DeckCoreBridge/include/DeckBridge.h`: opaque handles, plain structs, UTF-8 with
lengths, C function pointers with a context pointer, every constant a `#define` of one literal. It is valid C99
(checked by `Tests/build.ps1`), so **the Swift target does not need `-cxx-interoperability-mode` at all** — and
`Package.swift` leaves it off. That is a deliberate departure from the brief's wording, not from its intent: the
core is still linked in-process and called directly; nothing is serialised that the Windows shell does not also
serialise. To experiment with direct imports later, the one line is in `Package.swift`.

What crosses the boundary as JSON text: `meta`, call arguments and results, event payloads (a few KB every 2 s).
What does NOT: pty bytes (`DB_FRAME_DATA` hands Swift the core's own buffer), terminal cells (`db_term_read_line`
fills a `DBCell` array), layout geometry, keys, mouse reports.

### One connection type, two transports

`DeckConnection` is a window's link to a deck. LOCAL: a client of the in-process `DBDeck`; frames are direct calls.
REMOTE: the same frames as websocket text to `wss://<deck>/desk/ws?t=<token>` (`URLSessionWebSocketTask`). Both
build every outgoing frame with `core/proto/frames.hpp` (through `db_conn_*`) and receive one `DBFrame` per frame,
so the window code branches on `conn.isLocal` only where R8 forbids a remote something (terminal replies,
mouse and focus reports, 0x16 on an empty paste): 14 places in `DeckWindowController.swift`, 37 in all of the Swift. `Tests/bridge_test.cpp` runs the two ends against each other: a
remote connection of the bridge talking to the bridge's own server over an in-memory websocket.

### Threads

**The main thread owns the deck.** `DeckHost.pump()` runs on it: `db_deck_pump` drains the inbox into the core
(`onPtyData` / `onPtyExit`, `Server::onAccept` / `onBytes` / `onClosed`, finished HTTP), runs `Deck::tick` and
`Server::tick`, and delivers each window's frames. It is called on the inbox's wake and from one
`DispatchSourceTimer` re-armed to `db_deck_next_due_ms()` (never more than 2 s) — no 50 ms polling.

Other threads **only enqueue** (`db::Inbox`, a mutex and a deque, in `DeckBridgeHost.hpp`):

- one thread per live pty (`MacPty.cpp`): polls the master, pushes bytes, reaps the child, pushes the exit last;
- one thread for all sockets (`MacListener.cpp`);
- URLSession's delegate queue for a usage / cloud request (`MacHttp.mm`), when the owner has allowed polling;
- the Runner's thread for a run (`MacRunLog.cpp`: Gemini's `agy usage --json`, only while a Gemini tile runs);
- the deck's Worker (`MacWorker.cpp`, 2026-12-17): two threads for long jobs (a transcript, the Past listing, the deck's skills)
  and one for the short looks at small files (the sessions' status files, the Gemini / Codex / Grok tiles' files, the inboxes),
  each `done` handed back as an inbox task, so it runs on the main thread at the next pump. `db_deck_shutdown` destroys it
  after the deck's own shutdown (`MacHost::quiesce`: jobs not begun dropped, the threads joined, no `done` after): a long job
  under way holds the quit until it ends (the exit watchdog is the bound). The Swift needs nothing for it: `pump()` and `stop()`
  are as before, and a wake that lands after `stop()` finds no deck.

The inbox's wake callback is the one function called off the main thread; it does `DispatchQueue.main.async`.
Frames for a window are queued and delivered when the OUTERMOST bridge call returns, so a reply never re-enters a
window from inside its own send (the Windows shell posts them for the same reason; the test checks it).

### A window's views

`DeckWindowController` sets `window.contentView` to a plain root `NSView`. Inside it sits the `NSSplitView`
(sidebar | terminal area). Panels (the palette, Settings, Move every session ...) and the away note are added to the
ROOT view, around the split view, never to the split view: a subview of an `NSSplitView` becomes one more pane (the
second runner run showed an open palette squeezing the sidebar to 205 points). The split view keeps the sidebar's
width when the window resizes; the terminals take the rest.

### Chrome: AppKit, not Metal

The terminals are Metal (one `MTKView` per window, §7's rules below). The chrome — sidebar tiles, the pane name
bands and borders, menus, panels — is **AppKit views drawn from `renderer/style.css`'s numbers** (`Theme.swift`
holds every colour and size, each named for its CSS variable or rule). Reasons: AppKit gives text layout,
truncation, accessibility, text fields with IME, `NSMenu`, drag and drop and `WKWebView` hosting for free, and none
of it is the hot path; the Windows shell draws its chrome by hand because Win32 gives none of those. The cost is
that pixel parity with the Electron sidebar must be checked by eye (`PARITY.md`), where Windows has a pixel diff.

### The ask pane: the WebKit built into macOS (2026-11-23)

The ask pane (renderer/js/49-asks.js; the Windows shell's `windows/src/asks.hpp` over WebView2) is ONE `WKWebView`
over the terminal area: light (about 40-80 MB while open, the WebContent process going with the last web view), with
no function of the Windows pane dropped. `AskPane.swift` + `AskHostPage.swift`; the rows are in `PARITY.md`
("renderer/js/48-cloud.js, 49-asks.js").

- **The host document IS 49-asks.js's pane, as JavaScript** (`AskHostPage.swift`, served from memory): openAskPane,
  paintAskPane, the sections, the pages' bridge, Done / Copy all / Discard, the log view, guest read-only - the
  same functions, elements and css rules. Each ask page is the skill's own, in a sandboxed `<iframe>`. Where the
  Windows pane computes every text in C++ and its document decides nothing, here the logic stays in the language
  it was written in; Swift keeps only what is needed while no web view exists (`AskModel`: the asks tile, the
  marks, Cmd+Shift+A, Cmd+Shift+Enter on the every-session view, the tile menu, a clicked toast).
- **Swift <-> the document**: `window.deckIn(json)` one way, ONE `WKScriptMessageHandler` ("deck") the other, taken
  only from the MAIN frame at `deckask://pane` (a framed page reaches the deck only through the document's relay,
  which checks the frame, its page id and its opaque origin). The deck calls are the window's own connection
  (`askDraftGet`, `askDraft`, `askClear`, `askDone`, `askLogState`): drafts are the deck's, shared with the Electron
  deck, the phone and every window, local or remote alike.
- **What loads** (`AskSchemeHandler`): `deckask://pane/host` and `deckask://pane/ask/<id>.html`. LOCAL: the page
  FILE the meta names (only `ask_*.html`). REMOTE: the deck's `/ask/` route fetched by URLSession with the deck's
  cookie set on that request, so the token never enters the web view (the Windows pane sets it as an HttpOnly
  cookie in an InPrivate profile). Every page under the deck's sandbox CSP, in a sandboxed frame; the data store
  non-persistent. Anything else is cancelled; a link goes out (LOCAL: the deck's `askOpenLink`; a remote: http(s)
  in the default browser).
- **An older page's own Done** (a download): `WKDownload` saves `ask_<id>.answers.json` / `.txt` in the first of
  the ask feed's Done folders that exists (`db_deck_ask_downloads_json`), LOCAL only; anything else is cancelled.
- **Its life**: made when the pane opens (or the pointer rests 150 ms on the asks tile), closed 5 s after it closes,
  2 min after in a minimised window (made again when the window comes back), made again if its WebContent process
  dies. While it is open nothing typed reaches a terminal behind it; the deck's Cmd keys still work from inside a
  page (AppDelegate's local key monitor); Esc inside a page stays the page's.
- **Not run on a Mac yet.** It compiles (the workflow); the host document's JavaScript is run on Windows in headless
  Edge (`Tests/askhost-test`, Blink); the Swift around it - the scheme handler, the message handler, keys, links,
  downloads, the web view's life - is covered by no driven run (none opens the pane). To try it on a Mac: `swift run ClaudeDeck --test --state-dir
  /tmp/deck-scratch` with `ASK_PAGE_STATE_DIR` naming a scratch ask-page state, then Cmd+Shift+A or the asks tile.

### The renderer (docs/NATIVE-PORT.md §7)

| Rule | Where it is kept |
|---|---|
| Render only placed terminals | `TerminalRenderer.placements` holds only what the window's layout shows; a tile nobody shows has no `TerminalPane` in that window at all (`DeckWindowController.panes`), and is not attached |
| Damage tracking | `TerminalPane.dirty` (from `vt::Terminal::takeDamage`) → `TerminalRenderer.update()` rewrites only those rows' instances; a frame with no damage is never requested (`MTKView.isPaused`, `enableSetNeedsDisplay`) |
| Persistent atlas, instanced quads, one draw call | `GlyphAtlas` (one per process, shared by every window) rasterises a cell's text once with CoreText — in `update()`, **never in `draw(in:)`**; `draw(in:)` is one `drawPrimitives(instanceCount:)` over one buffer holding every pane's cells and cursors |
| `MTLResourceStorageModeShared` | the instance buffer and the atlas texture |

Not done: ligatures / shaping across cells (each cell is shaped alone, as xterm's DOM renderer does), curly and
dotted underlines (drawn as a plain line, `TerminalRenderer.swift`), the mirror's font shrink (nothing in the Swift
mentions it). The scrollbar is done: `Scrollbar.swift`, drawn by the AppKit chrome layer over the Metal view.
Block elements U+2580-259F are drawn as shapes (`BlockGlyphs.swift`), not from the font.

## Layout

Line counts are `wc -l` of the file as of 2026-12-10.

| Path | What | Lines |
|---|---|---|
| `Package.swift` | SwiftPM: `DeckCore` (C++, the repo's `core/`), `DeckCoreBridge`, `DeckMacSeams`, `ClaudeDeck` | 68 |
| `Sources/DeckCore/core` → `../../../core` | **a symlink**: the same sources the Windows shell compiles | — |
| `Sources/DeckCore/windows/src/mouse.hpp` → `windows/src/mouse.hpp` | **a symlink** to the one pure header shared from the Windows tree | — |
| `Sources/DeckCore/include/DeckCore.h` | the C target's one empty public header | 4 |
| `Sources/DeckCoreBridge/include/DeckBridge.h` | the C ABI (the Swift module is this header only) | 412 |
| `Sources/DeckCoreBridge/include/DeckBridgeHost.hpp` | `DBHost` + the inbox: what a seam library fills in (C++, not in the Swift module) | 77 |
| `Sources/DeckCoreBridge/include/module.modulemap` | the Swift module map for the header above | 7 |
| `Sources/DeckCoreBridge/DeckBridge.cpp` | the façade | 1010 |
| `Sources/DeckMacSeams/include/DeckMacSeams.h` | `dms_host_create`, the state folder, the instance lock, the exit watchdog, relaunch, the log path | 69 |
| `Sources/DeckMacSeams/include/module.modulemap` | the Swift module map for it | 6 |
| `Sources/DeckMacSeams/MacSeams.hpp` | the seam classes | 149 |
| `Sources/DeckMacSeams/PosixSeams.cpp` | Clock, Files (atomic replace by rename, `F_FULLFSYNC`), Random, Env (the login shell's environment), ProcessList (libproc; memory via `MacMemory.hpp`), Net (getifaddrs, `tailscale serve status`), the process helpers | 402 |
| `Sources/DeckMacSeams/MacMemory.hpp` | the pure half of the Mac memory-pressure reading (`kern.memorystatus_level`); tested on Windows | 20 |
| `Sources/DeckMacSeams/MacPty.cpp` | PtyHost: `forkpty`, node-pty's termios, `TIOCSWINSZ`, SIGHUP + SIGKILL to the group, exit after the last byte | 235 |
| `Sources/DeckMacSeams/MacListener.cpp` | Listener: BSD sockets, one poll thread | 163 |
| `Sources/DeckMacSeams/MacCredentials.cpp` | Credentials: `.credentials.json`, else the Keychain through `/usr/bin/security` exactly as `lib/platform.js` | 137 |
| `Sources/DeckMacSeams/KeychainNames.hpp` | which Keychain items hold an account's sign-in (pure; tested on Windows) | 67 |
| `Sources/DeckMacSeams/MacHttp.mm` | Http: URLSession | 63 |
| `Sources/DeckMacSeams/MacRunLog.cpp` | Runner (`posix_spawn`, a pipe, a worker thread per run, its own process group) and the file Log (1 MB, then `.1`) | 162 |
| `Sources/DeckMacSeams/MacHost.cpp` | all of the above as one `DBHost` | 56 |
| `Sources/ClaudeDeck/main.swift` | the entry point: an `NSApplication` with `AppDelegate`, no nib | 11 |
| `Sources/ClaudeDeck/AppDelegate.swift` | the process: modes, menu bar, windows, Cmd+W / Cmd+Q rules, toasts, Dock bounce, restart, the instance lock, the local key monitor | 324 |
| `Sources/ClaudeDeck/Edition.swift` | owner build or public build (`Edition.isPublic`); the public export replaces this file | 9 |
| `Sources/ClaudeDeck/DeckHost.swift` | the local deck and its pump; the shell's Notifier / Lifecycle callbacks | 174 |
| `Sources/ClaudeDeck/DeckConnection.swift` | local / remote connection; `GridLayout` | 300 |
| `Sources/ClaudeDeck/DeckModel.swift` | the meta as Swift values, read defensively | 142 |
| `Sources/ClaudeDeck/Theme.swift` | the look as numbers, from `renderer/style.css` | 46 |
| `Sources/ClaudeDeck/DeckWindowController.swift` | one window: root view, split view, selection, layout, chord, attach / shown / resize, meta, keys | 470 |
| `Sources/ClaudeDeck/Registries.swift` | the seven plug-in points of the feature packages: tile-menu sections, window-key chain, deck-event handlers, panel factories, the tile face's pieces, the tool row, typed readers over the raw meta; `Registries.bootstrap()` registers every built-in once | 641 |
| `Sources/ClaudeDeck/Panels.swift` | the panel structure (`DeckPanels.register`), the palette, `WebPanel` | 241 |
| `Sources/ClaudeDeck/PaletteExtras.swift` | the palette's added rows and word filter (M16) | 113 |
| `Sources/ClaudeDeck/SearchPane.swift` | the search pane over the tiles (M16) | 239 |
| `Sources/ClaudeDeck/TerminalPane.swift` | one terminal's view state; key code → the shared key table | 193 |
| `Sources/ClaudeDeck/TerminalRenderer.swift` | Metal: the atlas, the instances, the shader | 401 |
| `Sources/ClaudeDeck/TerminalAreaView.swift` | the `MTKView`, keys (`NSTextInputClient`), Option as Meta, mouse, wheel, copy / paste, drop target, pane chrome | 528 |
| `Sources/ClaudeDeck/TerminalSelection.swift` | selection, copy and scroll keys over the bridge's `db_term_selection_*` (M03) | 248 |
| `Sources/ClaudeDeck/Scrollbar.swift` | the pane's scrollbar (M03) | 104 |
| `Sources/ClaudeDeck/BlockGlyphs.swift` | block elements U+2580-259F drawn as shapes (M03) | 73 |
| `Sources/ClaudeDeck/ShiftTap.swift` | a lone Shift tap as a zoom key, over `db_shifttap_*` (M04) | 109 |
| `Sources/ClaudeDeck/WalkAndFocus.swift` | the F11 / F12 walk, zoom, selected empty slot, focus model, drop zone labels, collapsed rail, window title suffix (M04) | 771 |
| `Sources/ClaudeDeck/SidebarView.swift` | tiles, bars, tool row, rename, close confirm, drag source | 641 |
| `Sources/ClaudeDeck/TileStrip.swift` | the selected tile's action strip, confirm row, pin, browser menu, "New ... in a new window" (M05) | 463 |
| `Sources/ClaudeDeck/TileFacePieces.swift` | the tile's face: tint, marks, effort tag, usage bars, tooltips, the pane name's face (M06) | 570 |
| `Sources/ClaudeDeck/Animation.swift` | the one animation clock: pulses, rainbow hue, bar-width ease (M06) | 178 |
| `Sources/ClaudeDeck/RemoteDesk.swift` | rules of a remote desk: click reports, held paste, picture paste, local grid layout, drops (M07) | 324 |
| `Sources/ClaudeDeck/Providers.swift` | providers and their accounts handled one way: the new-session squares, Gemini helpers (M08) | 239 |
| `Sources/ClaudeDeck/GeminiTile.swift` | what is a Gemini (agy) tile's own: ask id, face words, menu rows, model list (M08) | 178 |
| `Sources/ClaudeDeck/ProgramDrag.swift` | release 41: the deck copies a drag the program took and did not copy (per kind, this Mac's own) | 99 |
| `Sources/ClaudeDeck/CodexAsk.swift` | release 41: Codex's open question as buttons on its tile (codexAnswer) | 137 |
| `Sources/ClaudeDeck/AppVersion.swift` | release 41: "Flight Deck 0.9.0, build <tag>" for Settings and About | 35 |
| `Sources/ClaudeDeck/AgentAccounts.swift` | release 41: Codex and Grok accounts (labels, the move's words), remote control per account and per tile, a Gemini or Grok square's right-click, the Codex note | 117 |
| `Sources/ClaudeDeck/Diverged.swift` | release 41: a move userswitch refused as DIVERGED, the amber strip and its three buttons | 121 |
| `Sources/ClaudeDeck/LoginItem.swift` | release 41: start the deck when I sign in (SMAppService.mainApp) | 23 |
| `Sources/ClaudeDeck/AgyStatusMode.swift` | release 41: `--agy-status`, the deck's own Gemini status bridge (run by agy before any window; the link with no blank) | 131 |
| `Sources/DeckMacSeams/MacPath.hpp` | release 41: the Mac's program folders after the deck's PATH (pure; tested on Windows) | 45 |
| `Sources/ClaudeDeck/AgentTiles.swift` | release 41 (2026-12-17): THE ONE TABLE of every agent's colours (`AgentTone`), and what a Codex or Grok tile has of its own: label, turn, line 2, Special prompt / Pause rows, palette rows, `dump m22` | 229 |
| `Sources/ClaudeDeck/Settings.swift` | the Settings panel, every section the deck's `getSettings` answers (M09) | 626 |
| `Sources/ClaudeDeck/SettingsProviders.swift` | one account table for every provider, Settings > Providers (M09) | 629 |
| `Sources/ClaudeDeck/SettingsRules.swift` | Settings > Accounts > "What each account sees": labels, why view, rules table (M09) | 189 |
| `Sources/ClaudeDeck/Groups.swift` | the grouped tile list, group bars and menus, the inline name prompt (M10) | 462 |
| `Sources/ClaudeDeck/Prompts.swift` | the tile menu's auditor rows and held-prompt words (M11) | 126 |
| `Sources/ClaudeDeck/SpecialPrompt.swift` | the Special prompt form (next turn, at a time, recurring, triggered) | 196 |
| `Sources/ClaudeDeck/Compaction.swift` | Prepare for compaction (4 variants) and End session: texts (the user's own over them, from the meta's `prompts`), order, one call per prompt (M11) | 141 |
| `Sources/ClaudeDeck/Pause.swift` | Pause / Resume / Pause until restart: words and calls | 97 |
| `Sources/ClaudeDeck/SendMany.swift` | the Send to several sessions panel (M11) | 499 |
| `Sources/ClaudeDeck/PullPanels.swift` | Elsewhere and Past: two lists in one panel over the sidebar (M12) | 484 |
| `Sources/ClaudeDeck/MoveAll.swift` | Move every session: one account's sessions opened as another (M13) | 443 |
| `Sources/ClaudeDeck/RestartStrip.swift` | Restart when quiet: the button, the strip, the clock in the tool row (M14) | 384 |
| `Sources/ClaudeDeck/Driver.swift` | who drives a session's size: the driver button, its words, the re-send on becoming driver (M14) | 165 |
| `Sources/ClaudeDeck/Connect.swift` | connected sessions: "Connect with...", picking mode, "what for?", palette rows (M15) | 285 |
| `Sources/ClaudeDeck/CloudDialog.swift` | "New cloud session": the dialog and its registration (M17) | 329 |
| `Sources/ClaudeDeck/CloudPane.swift` | a cloud tile's claude.ai page in a `WKWebView` over its terminal, one data store per account (M17) | 584 |
| `Sources/ClaudeDeck/LocalExtras.swift` | local-mode extras: real-run switches, stall logger, sidebar side, trust-prompt size re-send, maximised window (M18) | 302 |
| `Sources/ClaudeDeck/FirstRun.swift` | which deck this launch is on, the first-run box, the palette's deck-switching rows (M21) | 291 |
| `Sources/ClaudeDeck/LinkStore.swift` | where this Mac remembers a remote deck's link and the last deck used (M21) | 94 |
| `Sources/ClaudeDeck/AskPane.swift` | the ask pane: `AskModel`, the `WKWebView`'s life, the deck calls, links, downloads, `AskSchemeHandler` | 563 |
| `Sources/ClaudeDeck/AskHostPage.swift` | the ask pane's host document (49-asks.js's pane as JavaScript) | 575 |
| `Sources/ClaudeDeck/TestDriver.swift` | the test driver behind `--do` / `--shot`: steps run through the handlers a hand reaches, pictures, a log | 835 |
| `Sources/ClaudeDeck/FixupSteps.swift` | driver words for the tool row (`mfx1sidebar`, `dump mfx1`; fix-up 1) | 54 |
| `Tests/bridge_test.cpp`, `Tests/build.ps1` | the façade on fake seams, as a Mac configures it — **runs on Windows and in the workflow** | 808 + 73 |
| `Tests/gen-keychain-names.js`, `Tests/keychain-names.json` | vectors from the real `lib/platform.js` | 20 + 83 |
| `Tests/askhost-test/run.ps1`, `harness.js`, `fakepage.html` | the ask pane's host document in headless Edge against fake pages speaking the skill's host bridge — **runs on Windows** | 63 + 277 + 41 |
| `Tests/seams_smoke.cpp` | every real seam once (the Runner and the Log too), then the deck on them — **runs in the workflow** | 175 |
| `Tests/TESTDRIVER.md` | the driver's options, step words and dumps | 130 |
| `tools/ci-run.sh` | the driven runs: launch, shell, palette, menu, then `ci-runs/*.sh` | 113 |
| `tools/ci-runs/*.sh` | one file per package, 19 files, sourced in name order (named in "How it is tested") | — |
| `tools/make-app.sh` | wrap the build in `Flight Deck.app` (signed ad hoc: for the Mac that built it) | 65 |
| `tools/open-setup-session.sh` | the first-run setup session in Terminal (settings, then "set up the rest with Claude Code") — unrun | 262 |
| `PARITY.md` | the Windows parity rows, with this shell's status | 370 |
| `../.github/workflows/mac.yml` | the workflow (by hand only) | see "How it is tested" |

### Package M02: what the bridge gained

The Mac parity audit's bridge gaps B1-B5, closed in `DeckBridge.h` / `DeckMacSeams` and proved on Windows by `Tests/bridge_test.cpp`
(125 → 256 checks): **B1** the selection engine on `DBTerm` (`db_term_selection_*`: begin / drag / end, the rows to paint, the
tidy copy text, the selection following its text inside `db_term_feed`; `core/vt/selection.hpp`); **B2** `db_conn_click` (a remote's
click frame, gated as `sendClickReport`); **B3** `db_shifttap_*` (a lone Shift tap; replays every vector of
`core/test/input/shifttap-vectors.json`); **B4** `MacRunner` + `MacFileLog` (`MacRunLog.cpp`, wired in `MacHost.cpp`; a log needs
`DMSOptions.log_path`, e.g. `dms_default_log_path()`); **B5** `db_conn_layout` / `db_conn_leaving` return 0 and send nothing on a
remote. Two new `// VERIFY:` lines (`posix_spawn_file_actions_addchdir_np`, `POSIX_SPAWN_CLOEXEC_DEFAULT`) in `MacRunLog.cpp`.
Swift now uses B1 (`TerminalSelection.swift` drives `db_term_selection_*`; the old `db_term_text` is still in the
header), B2 (`DeckConnection.swift`) and B3 (`ShiftTap.swift`). `MacRunLog.cpp` and the new `seams_smoke.cpp` cases
have since built and run on the runners.

### How the core is pulled in — the same sources, never a copy

SwiftPM only builds files under the package root, and the package root is `mac/`. So `Sources/DeckCore/core` is a
git **symlink** (mode 120000) to `../../../core`, and `Sources/DeckCore/windows/src/mouse.hpp` one to the Windows
tree's pure mouse header. Every C++ target adds `headerSearchPath("../DeckCore")`, so `#include
"core/deck/deck.hpp"` and `#include "windows/src/mouse.hpp"` are spelled the same in a SwiftPM build and in
`Tests/build.ps1` (which passes `-I <repo root>`). On a Windows checkout with `core.symlinks=false` the two links
are small text files; nothing on Windows reads them.

SwiftPM DID follow the symlink on the runners (`swift build` passes), so the fallbacks below are not needed. **If it
ever will not** (`VERIFY` in `Package.swift`): the fallbacks, in order of preference —
(1) move `Package.swift` to the repo root with `path: "core"` / `path: "mac/Sources/…"`, nothing else changes;
(2) build the core + bridge + seams as one static library with the clang++ lines below and link it from a
`systemLibrary` / `binaryTarget`; (3) an Xcode project with the folders added by reference.

### Toolchain assumed

**Xcode 15.3 or later (Swift 5.10), macOS 13 deployment target, Apple Silicon first.** `swift-tools-version:5.9` is
the floor: mixed C++ / Objective-C++ targets with `cxxLanguageStandard: .cxx17` are settled there. Nothing needs
Swift 6 or strict concurrency (the app is main-thread code with completion handlers; no `async`). The shader is
compiled from source at launch (`makeLibrary(source:)`), so plain `swift build` works without Xcode's `.metal`
build step. `UNUserNotificationCenter` needs a bundle: `swift run` gives a deck without toasts;
`tools/make-app.sh` gives the real thing.

## How it is tested

Mac minutes cost 10x on a private repo, so the workflow runs **only when started by hand** (`workflow_dispatch`, 25
minute cap), never on a push. `.github/workflows/mac.yml`, job `build` on `macos-latest`. Every step is
`continue-on-error`, so one run shows every layer's state. In order: the core suites on Apple clang (model, vt,
proto, session, deck with the Windows fakes and again with `--posix`, input), the bridge test, `swift build`, the
seams smoke test, a 15 s first launch with two screenshots, then the driven runs.

Inputs: `swift` (also run `swift build`; default on), `app_only` (skip the core suites, the bridge test and the seams:
swift build, first launch, driven runs only), `only` (driven runs: only these packages' files, e.g. `m08,m13`; empty =
all). Pictures and logs are uploaded as the artifact `mac-test-out` (14 days).

**The driver.** `ClaudeDeck --do "<steps>" --shot <png>` (`Sources/ClaudeDeck/TestDriver.swift`; words, options and
dumps in `Tests/TESTDRIVER.md`) runs a script against the real window through the handlers a hand reaches, takes
pictures, writes `<png>.log.txt` ending `DONE steps=<n> failed=<n>`, and exits. Its step words are those of
`windows/src/script.hpp`.

**The runs.** `tools/ci-run.sh <binary>` gives each run its own scratch state folder and fake home, runs it, and checks
it: exit 0 within 60 s, `failed=0`, and the run's own check (`log:` text or a `screen:` line). Four runs are its own:
`launch`, `shell` (a shell tile echoes), `palette`, `menu`. The rest are `tools/ci-runs/*.sh`, one file per package,
sourced in name order, each calling the same `run`:

| File | Covers |
|---|---|
| `m03-terminal.sh` | scrollbar, drag-scroll, copy on select, alt-screen copy, Cmd+Up / Down, synchronized output, block glyphs |
| `m04-keys.sh` | the F11 / F12 walk, zoom, selected empty slot, Shift tap, drop label, collapsed rail, title suffix, key owner |
| `m05-strip.sh` | the selected tile's action strip |
| `m06-tileface.sh` | tint, effort tag, bars, link mark, animation timer |
| `m07-remote.sh` | remote-desk rules, against a scratch deck started with `--serve` on loopback |
| `m08-gemini.sh` | provider squares, Claude-off look, a Gemini tile's label, model menu, special prompt |
| `m09-settings.sh` | Providers, the account table, tile buttons, the rules table |
| `m10-groups.sh` | groups |
| `m11-prompts.sh` | Prepare for compaction, End session, Send to several |
| `m12-pull.sh` | Elsewhere and Past |
| `m13-moveall.sh` | Move every session |
| `m14-restart.sh` | the restart strip, the driver button, the clock |
| `m15-connect.sh` | Connect, picking mode |
| `m16-palette-search.sh` | the palette's added rows, the search pane |
| `m17-cloud.sh` | the cloud pane and the New cloud session dialog |
| `m18-local.sh` | local-mode extras |
| `m21-firstrun.sh` | first run and the remembered link |
| `m22-anyai.sh` | release 41, any AI: Codex and Grok squares, palette rows and tiles, `claudeFound`, the one colour table, their menu rows and refusals, Send to several, Elsewhere / Past colours, Settings > Providers, the per-level effort look |
| `mdbg-debugport.sh` | the debug port (`--debug [port]`, DebugPort.swift): what listens, /json/version, /json, /call, /do, the refusals; nothing listens without the option |
| `mimp-import.sh` | the one-time import from the Electron deck (`tools/import-from-electron.sh`): no app, two scratch folders |
| `mfx1-toolrow.sh` | the sidebar's tool row at narrow widths (fix-up 1) |

What this proves: the code runs and its handlers do what the scripts say. What it does not: real keyboards and input
methods, a human's eye on the pixels, a real Claude account, the Keychain, the `.app` bundle. The synthetic events go
through the app's own key monitor and window, not through the system's event queue. No run opens the ask pane.
Locally you can run the same driver on a Mac (`tools/ci-run.sh .build/debug/ClaudeDeck`).

## First-build checklist (for the first session with a Mac)

**Status, 2026-12-10: steps 1-5 were done on the GitHub runners (the workflow does each, see "How it is tested"), and
the driven runs went on from there. Steps 6-10 need a person at a Mac.** The order below still holds for a fresh
checkout: prove the core on clang first, then each layer upward — core tests → the bridge test → the seams smoke test
→ `swift build` → a window with one shell tile → remote mode. Do not start with `swift build`. Keep a list of what you
change; fix `// VERIFY:` marks as you meet them and delete the mark.

1. **The core alone, with Apple clang** — *done on the runners* (these mirror `core/test/*/build.ps1`; from the repo root):
   ```
   clang++ -std=c++17 -O2 core/model/layout.cpp core/model/hibernate.cpp core/model/prompts.cpp core/model/triggers.cpp core/test/run.cpp -o /tmp/deck-model && /tmp/deck-model
   clang++ -std=c++17 -O2 -Wall core/vt/terminal.cpp core/vt/buffer.cpp core/vt/parser.cpp core/vt/unicode.cpp core/test/vt/vt_test.cpp -o /tmp/deck-vt && /tmp/deck-vt core/test/fixtures/vt
   clang++ -std=c++17 -O1 -Wall core/test/proto/proto_test.cpp -o /tmp/deck-proto && /tmp/deck-proto core/test/fixtures
   clang++ -std=c++17 -O1 -Wall core/session/*.cpp core/test/session/session_test.cpp -o /tmp/deck-session && /tmp/deck-session core/test/fixtures/session
   clang++ -std=c++17 -O1 -Wall -Wextra core/deck/*.cpp core/session/*.cpp core/vt/*.cpp core/model/layout.cpp core/test/deck/*.cpp -o /tmp/deck-deck && /tmp/deck-deck core/test/fixtures/deck "$PWD"
   ```
   The workflow also runs the deck suite with `--posix`, the POSIX-path proof. Expected on Windows today: model all passed, vt 184/184 × 3, proto 51/51, deck 27,852 passed. **Expect on a Mac:**
   missing `#include`s that libstdc++ supplied transitively and libc++ does not (`<cstring>`, `<cstdio>`,
   `<algorithm>`, `<cmath>`) — add them in the core, they are harmless on Windows; warnings libc++ / clang add
   (`-Wunused-lambda-capture`, sign compares); and, in the deck test's `server` section only, failures where
   `fake::DiskFiles` opens the repo's pages with `\`-joined paths (the test's fixtures are Windows-shaped; the core
   under test is not at fault — the bridge test below is the POSIX-path proof).
2. **The bridge, with clang** — *done on the runners* (the test that passes on Windows today, unchanged):
   ```
   clang++ -std=c++17 -O1 -Wall -iquote . -I mac/Sources/DeckCoreBridge/include -I mac/Sources/DeckMacSeams \
     core/deck/*.cpp core/session/*.cpp core/vt/*.cpp core/model/layout.cpp \
     mac/Sources/DeckCoreBridge/DeckBridge.cpp mac/Sources/DeckMacSeams/MacWorker.cpp mac/Tests/bridge_test.cpp -o /tmp/deck-bridge && /tmp/deck-bridge mac/Tests
   ```
   → `272 passed, 0 failed` (the count on Windows; the workflow prints the tail). This is the deck configured as a Mac (`darwin`, `/` paths, `$SHELL -l`) on fakes.
3. **The seams, for real** — *done on the runners* (starts `/bin/sh`, `/bin/cat`, your login shell; binds 127.0.0.1:8811–8812; writes
   under `/tmp`; never Claude, never the Keychain):
   ```
   clang++ -std=c++17 -O1 -Wall -iquote . -I mac/Sources/DeckCoreBridge/include -I mac/Sources/DeckMacSeams -I mac/Sources/DeckMacSeams/include \
     core/deck/*.cpp core/session/*.cpp core/vt/*.cpp core/model/layout.cpp mac/Sources/DeckCoreBridge/DeckBridge.cpp \
     mac/Sources/DeckMacSeams/PosixSeams.cpp mac/Sources/DeckMacSeams/MacPty.cpp mac/Sources/DeckMacSeams/MacListener.cpp \
     mac/Sources/DeckMacSeams/MacCredentials.cpp mac/Sources/DeckMacSeams/MacHost.cpp mac/Sources/DeckMacSeams/MacWorker.cpp mac/Sources/DeckMacSeams/MacRunLog.cpp \
     -x objective-c++ -fobjc-arc mac/Sources/DeckMacSeams/MacHttp.mm -x c++ mac/Tests/seams_smoke.cpp \
     -framework Foundation -framework CoreFoundation -o /tmp/deck-seams && /tmp/deck-seams
   ```
   Fix one seam at a time, in the file's order: clock / random / env → files → processes → `runCapture` → the pty
   → the listener → the deck on all of them. The pty is where the time will go (see below).
4. **`cd mac && swift build`** — *done on the runners.* First the three C-family targets (`swift build --target DeckMacSeams`), then the
   app. This is where the symlink, the two `module.modulemap`s and every Swift `VERIFY` are met.
5. **A window** — *done on the runners: the first launch and the driven runs.* `swift run ClaudeDeck --test --state-dir /tmp/deck-scratch` — a scratch local deck: no Claude, no
   ask feed, loopback only, no login-shell probe. Expect, in order: a window with an empty sidebar; "New terminal"
   (`>_`) makes a tile; its pane shows a prompt; typing works; the window resizes the pty. Check the glyphs are
   the right way up and on their baseline (`GlyphAtlas.rasterise` has the one `VERIFY` that decides it).
6. **Input** — *needs a person* (the driven runs send synthetic keys and mouse events only). Arrows, Ctrl+C, Option+B (ESC b), a dead key (Option+E then E), an input method (marked text at the
   cursor), Cmd+C / Cmd+V, the wheel, a selection, `vim` (alternate screen), `htop` or `less` (mouse).
7. **Layout** — *needs a person* (`m04-keys` drives the chord and walk, not a hand's drag). Two terminals; Option+1+3 and Option+2+4 put them side by side; drag a tile onto a pane; drag one
   out of the window (a second window); Cmd+W on the last window, then the Dock icon (the sessions are still there).
8. **Remote mode** — *needs a person* (`m07-remote` covers the rules against a loopback deck). Against a scratch Electron or Windows deck: `swift run ClaudeDeck --remote 'http://127.0.0.1:<port>/?t=<token>'`.
9. **The bundle** — *needs a person; unrun:* `swift build -c release && tools/make-app.sh`, then toasts, the Dock bounce, a restart.
10. *Needs a person.* Only then, and only on the owner's word: `--allow-claude` with a real account; usage polling (the Keychain).

### What is most likely to break, in the order you will meet it

(Written before the first runs. The compile-time items, 1 and 3-7, have since been passed on the runners; 2, 8, 9
and 10 are runtime and only partly exercised.)

1. **libc++ vs libstdc++ in the core** (step 1): missing includes. Mechanical.
2. **`forkpty` details** (step 3): `<util.h>` vs `<pty.h>`; the child between `fork` and `exec` may only make
   async-signal-safe calls (the code builds argv / envp before the fork for that reason — keep it so); a grandchild
   holding the slave open delays EOF (the reader stops waiting two quiet polls after the child is reaped); exit
   code on death by signal (`VERIFY` against node-pty: the draft reports 0).
3. **SwiftPM and the symlinked `core`** (step 4), and `exclude:` paths under it. Fallbacks above.
4. **The hand-written module maps** — if SwiftPM insists on its own umbrella, move `DeckBridgeHost.hpp` /
   `MacSeams.hpp` out of `include/` into the target's root (they are found through the header search path anyway).
5. **C → Swift import shapes**: `const char* const*` parameters (`db_conn_shown`, `db_layout_prune`,
   `dms_relaunch` — the Swift builds `[UnsafePointer<CChar>?]` with `strdup`), optional function pointers in
   `DBShellCallbacks`, `OpaquePointer` for every handle (no type safety between a `DBDeck*` and a `DBConn*`:
   wrapping each in a Swift class, as `GridLayout` and `TerminalPane` already do, is the cure).
6. **`@convention(c)` closures**: every callback handed to C must capture nothing (they take `self` from the
   context pointer). The compiler says so when one does.
7. **AppKit overrides**: which methods are `override` (`selectAll(_:)`, the dragging-destination four) and which
   are plain `@objc` (`copy(_:)`, `paste(_:)`); `NSTextInputClient`'s exact signatures.
8. **Key routing for Cmd combinations**: the deck's Cmd keys are taken by a local event monitor
   (`AppDelegate.installKeyMonitor`) because they are deliberately not menu items; check none fires twice.
9. **Metal**: the instance struct's layout (40 bytes: `MemoryLayout<CellInstance>.stride` must equal the shader's
   packed struct — assert it), premultiplied alpha and row order out of the `CGContext`, `.shared` storage for a
   texture on an Intel Mac.
10. **`UNUserNotificationCenter` without a bundle** raises: guarded by `Bundle.main.bundleIdentifier != nil`.

### Open questions for the core's author (not answerable from here)

- **Windows opened after `Deck::start()`**: does the second `addWindow` still take the second saved entry (R7)?
  `AppDelegate` opens window 1, starts, then opens one window per further saved entry; `windows/src/app.cpp` reads
  the count itself before `start()`.
- **Cmd+W on the last window, then the Dock icon**: the new window is a fresh `addWindow`. Which saved entry and
  index does it take — the closed one's, or a new one? On a Mac this is the normal way to come back.
- **`ProcessList::commit`** (the memory guard) has no macOS reading in the draft. What does `main.js` feed
  `lib/hibernate.js` on a Mac today?
- **The adopting window in the sink**: while `addWindow` runs, the bridge sends frames for a client id it does not
  know yet to the window being added (as `deckhost.hpp` does). A meta for a REMOTE client raised inside that call
  would be misrouted. Returning the id before any frame is sent (or a `Deck::nextClientId()`) would close it.

## What the Windows shell and the core could change to make sharing easier

None of these was done (this branch touches `mac/**` only); each is a move, not a rewrite.

1. **The key table → one file both shells include.** `windows/src/keys.hpp` `keyToBytes` / `pasteBytes` are pure
   but keyed by `VK_*` and include `<windows.h>`. `db_key_bytes` / `db_paste_bytes` in `DeckBridge.cpp` are the same
   table keyed by a neutral `DB_KEY_*` (the bridge test checks every row). Move it to `core/input/keys.hpp` and
   have `keys.hpp` map `VK_*` → that enum; the window-key half already lives in `core/deck/platform.cpp`.
2. **`windows/src/mouse.hpp` → `core/input/mouse.hpp`.** It is already pure and already shared (by symlink); it
   only lives in the wrong folder.
3. **`buildDeckOptions` → the core.** `windows/host/localdeck.cpp buildDeckOptions` and `DeckBridge.cpp
   buildOptions` are the same function with `wstring` vs `const char*` inputs. One `core::buildDeckOptions(plain
   struct, Env&, Files&)` would make "every option the core grows is set in ONE place" true for both shells.
4. **The inbox + pump + windows-as-clients → shared.** `db::Inbox` and `DBDeck`'s pump / per-window frame queue
   are a platform-neutral rewrite of `Shared` + `DeckHost` in `windows/src/deckhost.hpp` (PostMessage replaced by
   a wake callback). The Windows shell could sit on `DeckBridgeHost.hpp` directly and drop its own copy.
5. **Selection text → the core.** `db_term_text` (trim, join wrapped lines) is terminal logic; `vt::Terminal`
   could own it so both shells copy the same text.
6. **`core/test/deck/fakes.hpp` path shape.** `fake::norm` forces `\`; a POSIX twin (as in `bridge_test.cpp`)
   would let the deck's 27,852 checks run in `darwin` mode too, which is the configuration the Mac ships.
