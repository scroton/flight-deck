# Flight Deck — user guide

**The name (2026-12-03, taken further 2026-12-09):** the deck is called **Flight Deck**: on screen (the window, the
phone page, the dialogs, the notifications) and, since 2026-12-09, in the files too - the native Windows deck is
`FlightDeck.exe` with a "Flight Deck" Start-menu shortcut (a new install goes to `%LOCALAPPDATA%\Programs\FlightDeck`; a deck
installed earlier stays in its folder and renames its exe and shortcuts itself at its first start), and the packaged
Electron deck is `eFlightDeck.exe` (launcher `eflightdeck.cmd`). What keeps the old name, on purpose: the repo, the
state folders (`%APPDATA%\claude-deck`, `claude-deck-native`, `claude-deck-shared`), the env vars (`CLAUDE_DECK_*`),
`TERM_PROGRAM=claude-deck`, the settings keys and the releases repo. This document still says Claude Deck in places.

Flight Deck is one window for every AI coding session on your computer: Claude Code, Gemini (Google's `agy`), Codex
(OpenAI's) and Grok Build (xAI's), any of them or all four; you need none in particular (release 41, "any AI"). A
sidebar lists the sessions as tiles (account, live state, usage bars, the last thing the session said); the selected
session's terminal fills the rest of the window. A phone view of the same deck is served over
Tailscale, so the sessions on your PC are reachable from your phone.

The sessions never leave your machine. The deck reads the files the programs already write and, for Claude, talks to
Anthropic for one thing only: the usage numbers behind the bars, once every three minutes per account. Nothing is
wrapped, hooked or proxied.

This guide is the "how do I use it" document. `INSTALL.md` beside it is the setup; the README in
the repo root is the full behaviour spec; `mobile.md` is the phone view's design log.

---

## 1. What you need

| Requirement | Notes |
|---|---|
| Windows 11 (Windows 10 works but is untested) | The deck hosts each session in a ConPTY. |
| Node.js 20 or newer | Developed and tested on Node 24. Needed to install and run the deck. |
| At least one AI coding agent | Claude Code, Google's `agy`, OpenAI's Codex CLI or xAI's Grok Build, installed and signed in. The deck finds each in its own install place or on the PATH, or at a path you give it in Settings → Providers; one it does not find is simply not offered (§3.2). |
| Git for Windows | Git Bash runs the account-move script (`userswitch`). The deck finds it in the usual install locations. |
| Tailscale | Only for the phone view. Free personal plan is enough. |

The deck's own dependencies (Electron, xterm.js, node-pty, ws) come from `npm install`. Nothing
else is installed on the machine: no service, no driver, no registry entries beyond a Start Menu
shortcut the deck creates for itself on first run.

**macOS:** a port exists on the `mac` branch and is merged into `main` behind a platform layer. It
is written, reviewed, and exercised under a simulated macOS platform on Windows, but it has **not
yet run on a real Mac** because nobody on the team has had one available. Expect the Keychain
credential read and the packaging to need a first-run fix. The README's "macOS" section says
exactly what was done and what to check.

---

## 2. Accounts — set these up first

The deck is built around running **several Claude accounts on one machine**, each in its own
config folder, so that when one account hits its usage limit you move the session to another and
carry on. Everything else (the tiles, the bars, the `open <account>` buttons, the phone) assumes
the accounts are named.

### 2.1 How accounts work

Claude Code keeps everything for a login (credentials, settings, session transcripts) in one
folder, `~/.claude` by default. Setting the environment variable `CLAUDE_CONFIG_DIR` before
running `claude` makes it use a different folder, and therefore a different login. An "account"
in the deck is exactly that: a folder plus a keyword that starts Claude in it.

The keyword is what you type in a terminal. **You are strongly encouraged to set these up**, short
and memorable, one per account: `claudev` for the work account, `claudem` for a personal one,
`claudets` for a second company, and so on. The deck shows the keyword on every tile, the move
buttons are named after them, and `userswitch` takes them as arguments. A long keyword is typed
many times a day.

### 2.2 Register the accounts in the deck

Open the deck → the gear (bottom of the sidebar) → **Accounts**. One row per account, of every
provider the deck runs (2026-12-07; `docs/PROVIDERS.md`). A Claude row:

| Column | Example |
|---|---|
| Provider | Claude (a new row picks its provider when the deck has more than one) |
| Keywords | `claudev` (several are allowed: `claudev claudevv`) |
| Config folder | `~\.claude-vv` |
| Label | `vv` — the two or three letters shown on the tile |

A Gemini row, when Google's `agy` is installed: the first one is the agy the deck found (only its
label can be changed). Add a row for another Google account's own agy install: its agy if it has
its own (blank = the one found), its home folder (agy keeps its sign-in and conversations there),
and its label. Every account of every provider gets its own new-session square. **Sign in** on a
row opens a session on that account, where the program's own sign-in runs.

Save. The deck writes `~/.claude-code-account-aliases` in the form the move script parses
(a dated backup is kept beside it), creates any missing folder, and re-reads the accounts. A row
whose folder has never been logged in shows **log in**: click it, a Claude session opens in that
folder, sign in, and the row shows the email afterwards.

The file it writes looks like this, and you can edit it by hand:

```
alias claudev='CLAUDE_CONFIG_DIR="$HOME/.claude-vv" claude'
alias claudem='CLAUDE_CONFIG_DIR="$HOME/.claude-demo" claude'
alias claudets='CLAUDE_CONFIG_DIR="$HOME/.claude-thirdacct" claude'
```

Keywords may contain letters, digits and underscores only (`claude-ts` will not parse; use
`claudets`). The bare `claude` keyword is the default `~/.claude` account and needs no line. Note
that **the deck hides the default account as soon as named accounts exist**: everything goes
through the named ones, so give your main login a name too rather than leaving it as the default.

### 2.3 Make the keywords work in your own terminal

The alias file is in shell syntax; on Windows it is read by the deck and by `userswitch` under Git
Bash, not by PowerShell. To type `claudev` in PowerShell, add one function per account to your
profile (`notepad $PROFILE`):

```powershell
function claudev  { $env:CLAUDE_CONFIG_DIR = "$HOME\.claude-vv";        claude @args }
function claudem  { $env:CLAUDE_CONFIG_DIR = "$HOME\.claude-demo";      claude @args }
function claudets { $env:CLAUDE_CONFIG_DIR = "$HOME\.claude-thirdacct"; claude @args }
```

Keep the two in step: **adding an account means both the alias file (or the Accounts panel) and
the profile.** In Git Bash, `source ~/.claude-code-account-aliases` from `~/.bashrc` gives the
same keywords there. On a Mac the deck also reads `~/.zshrc`, so existing aliases are picked up
without a second file.

### 2.4 Share one brain across the accounts (symlinks)

Each account folder has its own `CLAUDE.md`, memory, skills and plugins. If you want every account
to see the same instructions and remember the same things, make one folder the source of truth and
link the others to it. On Windows, from an **elevated** PowerShell (symbolic links need it; directory
junctions do not):

```powershell
$src = "$HOME\.claude"                          # the folder that holds the real files
foreach ($acct in '.claude-vv', '.claude-demo', '.claude-thirdacct') {
  $dir = "$HOME\$acct"
  # directories: junctions, no admin needed, behave like the real folder
  foreach ($d in 'context', 'skills', 'plugins') {
    if (Test-Path "$dir\$d") { Rename-Item "$dir\$d" "$d.before-link" }
    cmd /c mklink /J "$dir\$d" "$src\$d" | Out-Null
  }
  # memory is per project slug; link the slug you work in
  New-Item -ItemType Directory -Force "$dir\projects\C--Users-you" | Out-Null
  cmd /c mklink /J "$dir\projects\C--Users-you\memory" "$src\projects\C--Users-you\memory" | Out-Null
}
```

For `CLAUDE.md` itself do **not** use a file symlink: Claude Code saves that file by writing a
temporary copy and renaming it over the original, which silently turns the link back into a plain
file, and the accounts drift apart without anyone noticing. Use an import line instead. Each
account's `CLAUDE.md` holds one line pointing at the shared file:

```
@C:/Users/you/.claude/CLAUDE.md
```

Claude Code reads the shared file through it, and a save from any account edits the shared file.
Two things cannot be shared: the login (that is the point of separate folders) and the session
transcripts, which is what `userswitch` and the deck's move buttons are for. `settings.json` is
saved the same way as `CLAUDE.md`, so treat it as per account and copy it by hand when you want
them identical.

Check the links after any tool "sets up" an account for you:

```
cmd /c dir /AL $HOME\.claude-vv
```

A folder listed as `<JUNCTION>` is linked; one missing from the list is a copy.

---

## 3. The window

### 3.1 A tile

```
 ◉ vv  Fall jobs market uptick                     1m     account label (green busy, grey idle), title, age
       · waiting for you / exited (2)                     only when there is something to say
 10:10p ▮▮▮▯▯▯▯▯▯▯▯▯▯▯▯▯                                  five-hour usage window, green → red
        ▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯▯                                  Fable weekly window (Fable sessions only)
    9.6 ▮▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯                                  seven-day window; labels = reset time, reset day
 ┌ the last thing Claude said, three lines ┐             hidden while busy
 [open ms] [open ts] [refresh] [close]                    selected tile only
```

- **Title**: Claude Code's own session title; right-click to give it a deck-only name.
- **Age**: time since the live state last changed. **Effort tag** beside it: the effort level the
  last answer ran at, read from the transcript.
- **Pin**: the dot on the top-left corner. Pinned tiles stay on top in the order you drag them;
  the rest sort by the last time Claude finished a turn, newest first.
- **Bars**: session (5 h), week, Fable week (when the session's last reply came from a Fable
  model), and context fill. Colours, names and which bars show are settings.
- **open `<account>`**: confirm, and the session is copied into that account and resumed there in
  the same tile, in the folder it was born in. The old account keeps a backup; nothing is deleted.
  If the target already holds a newer copy the move is refused and the message shows in the
  terminal.
- **refresh**: restart the same session in place. **close**: kill it and drop the tile. Neither
  asks on a tile where nothing has happened yet.

**Connecting two sessions** (2026-12-03; by clicking, 2026-12-07; Gemini 2026-12-08; Codex and Grok, release 41): right-click a
Claude, Gemini, Codex or Grok tile ->
**Connect with... (click a tile)**. The tiles it can connect with light up green and the pointer
becomes a crosshair over them; the tile you started from, the ones it is already connected to,
shells and ended sessions are dimmed. A line at the top of the terminal area says "Click a tile to
connect it with <name> - Esc cancels". Click a lit tile: a small box asks "what for?" (optional;
Enter alone sends none) and the deck connects the two. That click does not select the tile. Esc,
a click on empty space, on a dimmed tile, a right click, or opening any other menu cancels.
**From a list...** (the same menu) is the old list of sessions: use it when the other session is in
the deck's other window. Both decks (Electron and the native one) behave the same.
What the deck carries is typed into the other session at its next idle prompt, starting with the link's tag and who
sent it; another session's message is never your word. A Codex or Grok tile (release 41, the native deck): the deck
types only at its idle prompt (never at a Codex approval or a question of its own; into Grok one line, one Enter). The
session sends with `deck-link`: Codex has the deck's `deck` skill; Grok has none (the deck writes nothing under
`~/.grok`), so its CONNECTED message names the whole command, `node "<your home>\.local\bin\deck-link" send <id>
"message"` (and `list`, `connect`, `close`), and Grok asks you before it runs it, as it asks before any command. Their
requests are written in their own start folder, `.flight-deck\links` (with a `.gitignore`), the one place a sandboxed
Codex may always write. Codex and Grok keep any variable whose name holds KEY, SECRET or TOKEN out of the commands they
run, so the deck gives their sessions the tile's key a second time, as `CLAUDE_DECK_TILE_PROOF`; a Codex or Grok
configuration of yours that keeps the deck's `CLAUDE_DECK_*` variables out (`shell_environment_policy`) stops
`deck-link` there (it says so). A connection of a Gemini, Codex or Grok tile is kept through a restart of the deck.

### 3.2 The bottom of the sidebar

- **New terminal** tile: click for a PowerShell; the account squares on it start a fresh session
  in that account: one square per account of every provider, each in its provider's colour
  (orange-brown for Claude, blue for Gemini, white letters). Only what the deck found is offered: with no Claude Code
  on the computer there is no Claude square, no "New Claude session" in the palette and no "move every session", and
  the deck writes nothing of Claude's (no keyword file, no `~/.claude`) until Claude is installed or you add an account;
  a Claude installed later shows within a minute, or at once when Settings opens. When one of the four is missing, the
  tile's first line says so, quietly: "Found: Gemini, Codex. Not found: Claude, Grok" (with none: what to do); a click
  on it opens Settings, where Providers says where the deck looked. Its two halves: **Elsewhere [n]** lists sessions running in
  other windows and pulls one into the deck (that window's process is ended); **Past [n]** lists
  every session on disk that is not open anywhere, newest first, with a filter box. Both list Claude, Gemini, Codex and
  Grok sessions; Past takes the newest 80 of each. In its box, `gemini`, `codex`, `grok` or an account's label shows only those.
- **gm** (Gemini): shown only when Google's terminal agent `agy` (the Antigravity CLI) is installed
  (`%LOCALAPPDATA%\agy\bin\agy.exe`; on a Mac `~/.local/bin/agy`). Each further Gemini account
  (Settings → Accounts) has its own square beside it. It opens a Gemini tile: agy
  in `~/gemini` if that folder exists, else your home folder. It runs in agy's **full-screen** rendering
  (the entry stays at the bottom of the pane and Gemini scrolls its own conversation, as a Claude
  pane does; Settings → Providers → "Full screen" turns it off; a tile that is open needs a refresh).
  With Settings → Providers → "Remote control" ticked it starts with `--remote-control`, so the same
  session can also be reached from antigravity.google.com when the deck cannot be. That is off unless
  ticked: Google allows about ten such links on an account, and refuses the next ones.
  **A program's own remote control** (Gemini's above, Codex's and Grok's): each company's own app or website can then
  steer that program's sessions on this computer. The deck does not need it - its phone page is its own way in - and
  it never switches one on. Settings → Providers says how, per program: Codex `codex remote-control start`, then
  `codex remote-control pair` for the pairing code (Codex marks it experimental); Grok `/remote` typed in a session.
  agy's own error output goes to a file (`agy-stderr/<tile id>.log` in the deck's state folder), never
  onto the pane; if agy ends with an error, the file's last lines are shown in the pane.
  The tile keeps its conversation (agy makes it at the start with remote control, else at the
  first prompt), so a refresh, a deck restart or its wake from sleep resumes it (`agy --conversation <id>`).
  It sleeps as a Claude tile does (release 41: **Sleep** below). Its title is what you typed after `/rename` in its
  pane (0.9.14: agy's own list of what was typed tells the deck the name is yours), else the name its session wrote for
  itself, else the short name agy makes up for the conversation, else its first prompt, until you rename the tile; its
  message box is the last answer (agy's transcript); its
  bars are agy's own quota (the Gemini models' 5-hour and weekly limits). **Its status** (release 41): the deck gives
  each Gemini tile its own status line for that session only (`agy --settings`, never written into agy's settings):
  the deck's own program in its status mode (`FlightDeck.exe --agy-status`: no window, no Node.js), which writes the
  status file the tile reads, so every Gemini tile shows busy and idle, toasts when a turn ends, and shows its effort
  and context. A status line of your own in agy's `settings.json` goes on working: the deck runs it after its own and
  shows what it prints. NOT yet seen with a real agy session (docs/work/active/2026-12-17-feat-any-ai-parity.md says
  what to try). When agy asks
  permission (a command, a file outside its workspace, a URL, a tool, the sandbox) the tile says
  "waiting for you" and toasts; a key typed into it ends that.
  **Special prompts and auditors** (2026-12-03) work on a Gemini tile where that status file is
  written: a special prompt (next turn, at a time, recurring, on a trigger) is typed once agy is
  idle at its prompt and no permission question is up; without the status file it waits and says
  "Gemini reports no status". A Gemini tile can be an auditor's child (its CHILD line says `account
  gemini`: a prompt's text cannot grant it permissions) and an auditor (the deck starts its agy
  again once, with its inbox in `--add-dir`, because agy cannot write outside its workspace
  unattended).
  **Its own model** (2026-12-06): right-click a Gemini tile -> Model. The rows are agy's own models
  as `agy models` lists them ("Gemini 4 Neon (High)", ...). "Other..." takes any id `agy models` prints (agy's list
  changes with its versions); "agy's default" clears it. **Effort** (release 41): agy's own levels, `--effort` none,
  low, medium, high, xhigh, max. The deck restarts the tile with `--model <id>` / `--effort <level>`, its
  conversation resumed, at its next idle and never mid-turn; agy's own settings are not touched.
  **Codex and Grok tiles** (release 41) have the same: right-click -> Model, a name typed as the program takes it with
  `-m` (no list: `grok models` needs Grok's leader and a sign-in, and Codex has no such command), and for Grok ->
  Effort (`--reasoning-effort`: none, minimal, low, medium, high, xhigh, max; a model takes only the levels its own
  menu lists). Codex has no Effort: it takes one only through `-c`, which its help calls deprecated. Built against
  each program's `--help`; not yet seen in a real session.
  Built on the Gemini side's notes and a stand-in agy: not yet seen with a real agy session.
  Settings -> Gemini (agy): on/off, remote control, the label, the folder, and the variables agy
  never gets. Without agy, none of this exists: no button, no section, nothing running. The native
  Windows deck has it too (signed release native-20261203-43f0ae7 on).
  **Other Gemini accounts** (built 2026-12-03, NOT yet tried against a real second install): each
  Google account gets its own agy install, listed in Settings -> Gemini (agy) -> "Other Gemini
  accounts", one a line: `label | its home folder | its agy` (the agy path is optional). agy then
  runs with that folder as its home, so its sign-in and conversations stay there. A Gemini tile
  shows a `↪ label` button for each other account: the move stops its agy, copies the conversation
  (and what agy keeps beside it) into that install, and resumes it there. A copy already there is
  renamed `.before-move-<time>`, never overwritten. The quota bars read the default install only.
- The **bottom bar**: collapse chevron with the clock, search, groups, the message-preview toggle,
  the bars toggle, the **drive** icon (phone view; see §5), **send to several sessions** (the paper
  plane), **move every session** (the swap arrows), and the **settings** gear.
- **cx** (Codex; the native deck only, 2026-12-16): shown only when OpenAI's terminal agent, the
  Codex CLI, is installed (the npm install: `%APPDATA%\npm\node_modules\@openai\codex`). It opens a
  Codex tile: `codex` in its session folder (Settings -> Providers -> Codex: blank = `~/codex` if it
  exists, else your home folder), with the profile named there (`codex -p <name>`, the file
  `~/.codex/<name>.config.toml`). What a Codex session may write and whether its commands reach the
  network is that profile's business; the deck never starts Codex with a flag that lifts its sandbox
  or its approvals, and it starts it without the variables listed under "Kept out of Codex sessions".
  The tile keeps its session from its first prompt on: a refresh, a restart of the tile or of the
  deck, or its wake from sleep, resumes it (`codex resume`); it sleeps as a Claude tile does (**Sleep** below). Its
  title is the session's own name (Codex names
  it a few seconds after the first prompt), until you rename the tile. The tile shows busy while a
  turn runs, the last answer when it ends, and two bars: Codex's own 5-hour and weekly limits, as
  Codex last wrote them into the session (they move only when a Codex tile works). Its context bar shows
  what is USED, as on a Claude tile, of the window the session itself reports: green; yellow from 70 %
  (or 400,000 tokens, whichever comes first) = prepare for compaction; red above 85 % (or 500,000) =
  compact at the next safe moment. While Codex shows
  its own sandbox setup screen (Windows: "Input disabled until setup completes.") the tile says
  "Codex is setting up its sandbox" and nothing is typed into it.
  It says **waiting for you** when Codex asks you to approve a command, and when it has asked you a
  question and its turn is over (while it works on after a question: "asked you something"). An open
  question is still marked after a restart of the deck; your next prompt clears it. While an approval
  prompt is up the deck types nothing at all into that tile - no held prompt, no Pause - because y, p,
  Esc and Enter would answer it for you. **1 job still running** = its turn is over and a command it
  started still runs; a restart would end it, so it counts in the restart strip. The mouse wheel scrolls
  Codex's conversation. **Special prompts** work on a Codex
  tile (right-click -> Special prompt): a "next turn" prompt waits until its turn has ended.
  **Pause / Resume**, **Prepare for compaction** and **End session** are in the same menu and in
  **Send to several sessions**, in words written for Codex. A Pause interrupts a running turn first;
  the other prompts wait for its next turn. A tile whose turn is over but which still runs a command it started
  stays at "pausing" until that command ends (0.9.14, as a Gemini tile does; a Grok tile too). Codex may write only inside its own folders, so its pause
  file is in the tile's start folder, `.flight-deck\pause\<session id>.md`; the deck makes that folder,
  with a `.gitignore` that keeps it out of a repo. After Prepare for compaction's first prompt the deck
  compacts only when Codex's answer ends with the line `CHECKPOINT READY`. If it ends any other way
  (`CHECKPOINT BLOCKED`, with the reason), the compaction and the carry-on are dropped and the tile says
  why; a prompt you queued yourself stays. Connected sessions work on a Codex tile (release 41; above, under
  "Connecting two sessions"). **Auditors** (release 41; the owner's build: in the public one each file waits for your
  Send, as ever): a Codex tile can be an auditor's child (its CHILD line says `account codex`: a prompt's text cannot
  grant it permissions; a file for it is typed at its idle prompt, an urgent one with Esc into its turn, never at its
  approval prompt) and an auditor (the deck starts it again, its session resumed, with its inbox as `--add-dir`; a
  profile whose sandbox is read-only still cannot write there).
  **Codex's own queue** (release 41, OFF unless you switch it on: `"codex": { "queueWhenBusy": true }` in the deck's
  `settings.json`): while a Codex tile is in a turn, Prepare for compaction's first prompt, End session's and a connected
  session's message go to Codex itself, `codex queue --thread <its session> --message <text>`, for its next turn, instead
  of waiting for its idle prompt; no key is typed, so none can meet its approval prompt. Only for a tile whose session
  file the deck has found, never at its approval prompt or while a question of its own is open; if Codex refuses it, it
  is typed at the next idle prompt as ever. Off because Codex's documents do not say whether the message reaches a session
  open in a tile (started with `--no-daemon`), or when it runs: NOT yet seen with a real Codex session.
  **Ask pages** (row 3.3): a Codex or Grok session's ask-page skill (`skills-codex`, `skills-grok`) writes its page into
  the tile's own folder, `.flight-deck/asks` in its start folder (the deck tells it where: `CLAUDE_DECK_ASKS`, and its tile:
  `CLAUDE_DECK_TILE`). The deck reads that folder while the tile runs and lists the page in the asks tile, marks the tile
  and opens it with F7, as for a Claude or Gemini tile; Done saves your answers beside the page and types one line into
  that tile. A page that names no tile of this deck is listed as "no tile" and goes to no session. The deck makes
  nothing in that folder. A Codex session whose tile you closed is in **Past**, one that runs
  in a terminal in **Elsewhere**. The phone page and the browser desk show the tile with its state and its
  terminal, without the menus above. Written from Codex's session files of 2026-12-16 and a stand-in
  program: the tile itself has not been seen with a real Codex session yet.
- **gk** (Grok; the native deck only, 2026-12-17): shown only when xAI's terminal agent, Grok Build, is
  installed (its installer's place: `%USERPROFILE%\.grok\bin\grok.exe`, on a Mac `~/.grok/bin/grok`;
  `GROK_HOME` moves it) and switched on in Settings -> Providers -> Grok. **No real Grok has been seen in a
  tile yet: all of it was written from Grok's public source (version 1.0.45).** It opens a Grok tile: `grok`
  in its session folder (blank = `~/grok`, made when missing; never your home folder, nor a folder that holds
  it, because Grok reads the CLAUDE.md and AGENTS.md files it finds there), in ask mode: Grok asks before each
  command and each edit. The deck never starts it with --yolo, always-approve or a mode that edits without
  asking. **On Windows Grok's sandbox does nothing** (its own source enforces it only on Linux and macOS):
  ask mode and the folder are the only fence there, so the deck does not pass `--sandbox` on Windows; on a
  Mac it passes `--sandbox workspace`. The deck also switches off Grok's reading of Claude's, Cursor's and
  Codex's skills, rules, CLAUDE.md files, MCP servers, hooks and sessions, its telemetry and its upload of
  session traces, and starts it without the variables listed under "Kept out of Grok sessions".
  **One line you must add first.** Grok applies Claude's own `~/.claude/settings.json` - its permission
  rules and the environment it gives every command - and no switch of its environment turns that off. While
  that file exists the deck starts no Grok tile until Grok's own `~/.grok/config.toml` says so:
  add `imported = true` under a `[claude_compat]` heading (two lines at the end of the file:
  `[claude_compat]`, then `imported = true`). The deck never writes Grok's configuration itself; a tile it
  could not start says why in its pane, and a new one is refused with the same words.
  The deck names the tile's session at its start (`grok -s <id>`); a refresh, a restart of the tile or of
  the deck resumes it (`grok --resume <id>`). A `/new` inside the tile moves the tile to the new session.
  It sleeps as a Claude tile does (**Sleep** below; its process ends with no key typed). Its title is Grok's own name
  for the session, until you rename the tile. The tile shows
  busy while a turn runs and the last answer when it ends; one bar, its context (what is USED, with
  Codex's three levels); no limit bars (Grok writes none). While Grok's first-run screens are up (sign-in,
  "Do you trust the contents of this directory?", a notice to accept) the tile says so and nothing is typed
  into it. It says **waits for a yes or no** while Grok asks to run a command or edit a file, **asked you
  something** while a question of Grok's is open, and **a plan to review** at its plan review: then the deck
  types nothing at all into it - a digit or Enter would answer for you. **1 job still running** = a
  background task it started still runs after its turn.
  **The deck types into a Grok tile only at its idle prompt**, one line at a time (on Windows a prompt's
  line breaks become spaces), then one Enter - never a second one, because an Enter on Grok's empty
  prompt during a turn sends its queue and stops the turn. Esc and Ctrl+C are never sent: closing or
  refreshing a Grok tile ends its process. So **Pause** on a busy Grok tile is refused with the reason
  (pause it again when its turn is over); Pause every session skips it and says so in the log. Special
  prompts, Prepare for compaction, End session and Send to several work as on a Codex tile, in words
  written for Grok; "as if typed" waits for the idle prompt too. Its pause file is in its start folder,
  `.flight-deck\pause\<session id>.md`, as Codex's; in ask mode Grok asks you before it writes it, so a Pause waits
  for your yes. A Grok session whose tile you closed is in **Past**;
  one running in a terminal is in **Elsewhere**. Connected sessions work on a Grok tile (release 41; above, under
  "Connecting two sessions"). **Auditors** (release 41): a Grok tile can be an auditor's child (`account grok`; every
  file for it, an urgent one too, waits for its idle prompt: Esc does not stop a Grok turn) and an auditor (started
  again with its inbox as `--add-dir`). **Grok asks you before each file it writes**, so as an auditor each prompt it
  writes for a child waits for your yes there; the deck says so when you make it one. Its deck skills (`skills-grok`:
  ask-page, deck, and from 0.9.14 end-session and prep-compact) go into `~/.grok/skills` only when you click Install
  (Settings → Providers → Deck skills); without them its CONNECTED message names the whole command all the same.
  From 0.9.14 a Grok session can ask the deck to compact its own tile (`deck-ctl compact`): the deck types Grok's
  `/compact` and the carry-on at its idle prompt.
- **Sleep** (Settings → Sleep; release 41 for Gemini, Codex and Grok tiles): a session nobody looks at, idle for the
  minutes set there, has its process ended and is resumed the moment it is wanted: shown on screen, typed into, a prompt
  of yours due, a connected session's message, or its **wake** button. A Gemini, Codex or Grok tile sleeps under the same
  rules as a Claude tile, and also never while a background job of its own still runs, while text you typed into its
  prompt is not sent yet (the deck counts it from your keys until your next Enter or Ctrl+C: a Backspace cannot tell it
  the prompt is empty), or before its session is on disk to resume (a Gemini conversation's transcript, a Codex session
  file, a Grok session folder). Its **sleep** button (Settings → Tiles → Tile buttons) shows once it may; the time on its
  title line says why it is awake when you rest the pointer on it. A deck restart brings a sleeping tile back asleep.
  The phone and the browser desk have the same **sleep** and **wake** (a refusal says why), and connect and audit
  Gemini, Codex and Grok tiles as the deck does; a tile on its way to another account never sleeps and takes no
  connected session's message until it is there.
- **Move every session**: open all sessions of one account as another, optionally typing
  `continue` into each moved session whose last message was a usage notice. The **advanced**
  switch lets you tick which ones.
- **Prepare for compaction** (a Claude tile's right-click menu: Continue / Park / Desk / Quick) queues
  held prompts for the session's next turns, one after the other, each only when the session is idle:
  the `/prep-compact <variant>` skill (it lands its state and ends with a CHECKPOINT block), then the
  `/compact` line, and then, for Continue, Desk and Quick, a third prompt that makes the session carry
  on by itself ("Carry on: open the Read first file named in the CHECKPOINT block ..., then continue
  with its Next step"). Park queues only the first two: a parked session stays stopped. A session can
  start working by itself the moment its compaction ends (a background task that finished meanwhile; a
  Gemini session always goes on): the third prompt then goes in at once, as if typed, and the session
  sees it at its next step, where before it waited for that turn to end. The same holds for any
  "Next turn" prompt you queue while a `/compact` prompt of that session still waits.
- **End session** (the row below it in the same menu) sends `/end-session`, the fast close: the session
  makes one pass to land what would otherwise be lost and answers with a short reply, so you can close
  the tile. One prompt: at the session's next turn when it is idle, in plain words at once when it is
  busy. The deck does not close the tile for you. On Windows the session also removes what it made itself on this
  PC and nobody needs (worktrees, test servers, temporary folders), and only what its tool can prove to be its own, unused
  and saved on GitHub; what a rule keeps it from goes on a "Clean up" page in the asks tile (section 3.11).
- **Your own prompts**: the words of every prompt named above (Pause, Resume, Prepare for compaction,
  End session) can be replaced with a text file of your own, one file per prompt, no restart needed:
  section 3.6.
- **A narrow sidebar** (the native deck): when the bottom row of icons does not fit, the clock goes, then
  icons move into the **…** menu one at a time. The order they leave in is yours: Settings → Tiles →
  "Narrow sidebar: order in which the bottom icons hide", a list with ▲ ▼ (the top one hides first).
  Their places in the row do not change. Kept per PC.
- **Send to several sessions** (the paper-plane icon beside move-every-session, or "Send to several
  sessions..." in the palette): one panel to send the same *kind* of prompt to the sessions you
  tick. Pick what to send: **Prepare for compaction** (Continue / Park / Desk / Quick; two or three
  prompts per session, as above), **End session** (one prompt per session, as above), **Pause** or
  **Pause until restart** (with the reason), **Resume** (with the reason), or **A prompt of my own**
  (one text, held for each session's next turn). Gemini tiles and, in the native deck, Codex tiles
  are in the list too; the deck's own prompts reach them in their own words. Quick picks above the
  list tick All, None or one account's sessions; every running Claude session starts ticked. A
  session that cannot take the chosen action (asleep for a Pause, already paused, exited, no such
  prompt for its kind of session) stays in the list, dimmed and unticked, and its tooltip says why.
  "Send to N sessions" asks once ("Send ... to N sessions?" Yes / No), then makes the same call each
  session's own right-click row makes, one session at a time of its own (a Resume therefore names
  that session's own pause file). A refusal does not stop the others: the panel says "Sent to X of
  N" and shows the refusals under the sessions' names. It does not make auditors or children (those
  stay manual), connect, change models or move sessions.

### 3.3 Groups, notifications

- **Groups**: left-click the groups button for grouped view (divider bars: pinned, each group,
  ungrouped), right-click it to create a group. A tile joins a group from its right-click menu; a
  group bar's right-click renames or removes it.
- **Notifications** (Settings → Notifications): a Windows toast while the deck is not the focused
  window, when a session starts waiting for you or finishes a long turn. Clicking it brings the
  tile up.

### 3.4 Keys (Windows)

| Key | Action |
|---|---|
| F5 | redraw the selected pane (the native deck; the Electron deck reloads the page) |
| F6 | zoom the selected pane to the whole terminal area, and back (the asks tile selected: answers its sessions). Pressed twice in quick succession (0.9.14): when the first press took you from one thing that fills the terminal area to another (it closed the asks or the board onto a zoomed pane, or opened them over one) and the second, within 0.8 seconds, would only bring the first one back, it goes to the grid of panes instead While a pane is zoomed, a click on a sidebar tile that has a pane moves the zoom to it; a double-click on a tile that has no pane in this window gives it the first free cell and moves the zoom to it (0.9.19; with no free cell the deck says so and changes nothing). |
| F7 | the selected session's questions (its ask pages); with the asks tile selected, every session's. F7 and a click on the asks tile follow F6's rule of two quick presses (0.9.18): when the first took you from one thing that fills the terminal area to another (it shut the asks onto a zoomed pane, or opened them over one) and the second, within 0.8 seconds, would only bring the first one back, it goes to the grid of panes instead. The three count as one pair: F7 and then F6 right behind it is such a pair too. A quick second press that goes somewhere else (a click on another session's row of the asks tile) does what it always does |
| F9 or Ctrl+` | hide / show the sidebar |
| F10 | fullscreen |
| F11 / F12 | previous / next tile (wraps) |
| Ctrl+Shift+P | command palette: jump to a session, new session, move, refresh, close, rename, settings, Open the user guide |
| Up / Down (the sidebar has the keys) | the previous / next tile, as F11 / F12 |
| 1-9, and the letters of the grid's cells (the sidebar has the keys); Alt+1-9 from anywhere, the terminal too | the cell chord: hold the keys of the cells the selected tile should take, let go to place it |
| Shift+F10 or the Menu key | the selected tile's menu, as a right-click (its first row lit; Up / Down, Enter, Right / Left for its submenus) |
| A tap of Shift alone | zoom, as F6 (only with Settings > Layout "A tap of Shift alone zooms" on; off by default) |
| Enter or Space | with nothing else focused, put the cursor in the terminal |
| Shift+Enter | newline inside the Claude prompt |
| Ctrl+Home / Ctrl+End | top / bottom of the terminal; in a program on the alternate screen, or one that takes the mouse, the program's own keys |
| Ctrl+V | paste (with an empty clipboard the raw Ctrl+V reaches Claude Code). On a remote desk: pastes the clipboard of the computer you are at; so do Ctrl+Shift+V and Shift+Insert |
| Ctrl+C | with text selected: copy it (nothing reaches the session); with nothing selected: interrupt. Within 3 seconds of a copy, the first Ctrl+C with nothing selected is not sent (a note in the pane says so): press it again to interrupt |
| Select with the mouse | in a tile that is not a Claude session (a PowerShell tile), letting go copies the selection and "Copied" shows. The palette's "Copy on select" turns it off. In a Claude tile Claude Code itself copies on release (its own copy, not the deck's). On Windows that copy can take a second or more to land on a busy PC (Claude Code starts a helper program for it), so since 0.9.2 the deck copies what you dragged across itself, 0.4 s after you let go, when Claude Code's copy is not there yet (the switch below, now on for Claude tiles on Windows too). Also since 0.9.2: a program that copies by sending the text to its terminal (a session reached over SSH does) has it put on the clipboard by the deck at once ("Copied" shows), only just after you pressed a key or a mouse button in that tile, and never for a program that asks to READ the clipboard. WHO HAS THE MOUSE is the program's own choice, whatever program it is (release 41): one that turns mouse tracking on (Claude Code, Gemini, Codex and Grok in their full-screen views) gets the drag and selects by itself; Shift+drag is then the deck's own selection. When such a program does not copy what you dragged across, the deck does (**Copy a selection even when the program does not**, Settings → Tiles and the palette, per kind of AI, this PC's own: on for Gemini, Codex and Grok, and since 0.9.2 for Claude on Windows; on a Mac off for Claude): never over a copy the program made, never when the screen moved under the drag, never a key, and the first Ctrl+C after such a drag is held back, as after a copy. The Electron desktop app does the same, its choice kept per window (the palette's row for the selected tile's kind); a browser desk sends the program no mouse, so its own selection copies as ever |
| Ctrl+Shift+C or Ctrl+Insert | copy the selection |
| Shift+Insert | paste |
| Right-click in the terminal | copy the selection if there is one, otherwise paste. On a remote desk it may open the browser's own menu instead: choose Paste there |
| Right-click a tile | rename, pin, group. A name given here or by a start page holds until you type `/rename` in a Claude tile's session, and the other way round: the last name you gave wins (an auditor and its children keep the names the deck gave them). A row with a `▸` (Prompts, Model, Connected…) opens its further options beside it when you rest the pointer on it for a moment, or at once when you click it; the list you came from stays, with that row marked, and the options can nest (Prompts ▸ Pause ▸ …). Pick an option and every list closes; so does Esc or a click outside. From the keyboard: Right opens, Left closes the last list |
| Esc | closes any open panel or menu |
| Tab / Shift+Tab in a panel (Settings, Move every session, Send to several, the special-prompt form) | the next / previous control; Space ticks a box or presses a button, Up / Down step a list (Alt+Down opens it), Enter presses a button. In the native deck a ring shows which control has the keys once you use them |
| Ctrl+Z / Ctrl+Y (or Ctrl+Shift+Z) in a text box | undo / redo what was typed (a word at a time) |
| Drag over a panel's text (Settings' labels and hints, Move, Send to several, Elsewhere / Past) | select it; double-click a word, triple-click the whole text; Ctrl+C or right-click > Copy copies it. A press on a button or a row that does not move is still its click |
| Ctrl+Shift+I | DevTools (the Electron deck only) |

**macOS** (it has run on a Mac since 2026-12-17): Cmd+B sidebar, Cmd+Ctrl+F fullscreen, Cmd+Shift+[ / ] previous /
next tile, Cmd+Shift+P palette, Cmd+, settings, Cmd+R redraw, Cmd+Shift+Enter zoom (with Settings > Layout "A tap of
Shift alone zooms", off by default, a tap of Shift alone too), Cmd+Shift+A the asks, Option+1-9 the cell chord,
Cmd+C / Cmd+V copy and paste in the terminal,
Option as Meta so Option+Enter reaches Claude Code. Cmd+W closes the window and leaves the
sessions running in the Dock; Cmd+Q quits and asks first.

### 3.5 Settings worth knowing

- **Where a new session goes** (0.9.18): Settings, Tiles, **A new session takes**. It matters when panes are laid out
  on the grid and some cells are free. *One free cell, the first* is the default: the next new session then finds
  the cell beside it free. *Every free cell it can, as one pane* is how it was before 0.9.18: the first free cell
  and each free cell that makes a rectangle with it. *No pane: a tile in the sidebar*: what is on show stays, also when one session
  fills the window, and you place the new one when you want it (an empty deck's first session still shows). The
  sessions a start page starts follow the same choice. With a full grid a new session is a tile in the sidebar,
  whatever is chosen.
- **How Settings shows its groups** (0.9.11): Settings has ten groups (Accounts, Providers, Tiles, Layout, Asks, Sleep,
  Notifications, Graphs, Terminal, Phone). Right-click the gear, or press **Layout** at the top of Settings, and pick
  one of three ways. **Folding sections** (the default): every group is a heading; click it to open or close the
  group, the deck remembers which ones you left open, and a closed heading says how many settings it holds (the menu
  also has Open every section and Close every section). **Tabs along the top**: the names in a row, one group on the
  page. **A list on the left**: the names in a column, the chosen group beside it (a narrow Settings shows them as
  tabs). The choice is kept on this computer, not in the deck. Settings opens 900 wide, or 70% of a smaller window.
- **Find a setting** (0.9.14): the box at the top of Settings, after Layout. Type a word and Settings goes to the first
  row whose name or explanation has it: its group is opened (folding sections) or put on the page (tabs, list), and the
  rows that hold the word get a mark, the one you are at a brighter one. Beside the box: which hit you are at and how
  many there are, or "no match". **Enter** goes to the next hit, **Shift+Enter** to the one before; **Esc** clears the
  box (and in the empty box closes Settings). It finds the words of headings, names and explanations; the cells of the
  tables (accounts, rules, your own tiles) are not searched.
- **Providers** (under Accounts): each of the four programs - where the deck found it, or where it looked (its install
  place, then the folders on the PATH; never a program run to find it) - with a **Program** box for a path of your own,
  looked at first. Claude's own settings are under its heading and only where Claude Code is found: the folder new
  Claude sessions start in, the trust prompt, the large-session resume prompt and **Sleep** (only Claude sessions
  sleep). What each provider's sessions get: "Kept out of Claude sessions"
  and "Kept out of Gemini sessions" are lists of variable names the deck **removes** from a session's
  environment, so the session never sees their values. Claude's list is empty by default (its tools
  often need your variables); Gemini's holds six secret-looking names. Gemini's block also has
  whether its squares are offered, remote control and its session folder.
- **Deck skills** (in Providers): the skills the deck's menus and prompts ask a session to run
  (`prep-compact`, `end-session`, `ask-page`, from 0.9.20 `summarize-ask` (3.13), and `deck`: the board, links, triggers, `deck-ctl`, a Claude tile's model), shipped with
  the deck in one set for Claude, one for Gemini, one for Codex and one for Grok (`ask-page`, `deck`; from 0.9.14
  `end-session` and `prep-compact` too). A line for each says how many are installed; **Install the missing ones** copies the rest into every Claude account's
  `skills` folder, `~/.gemini/config/skills`, `~/.codex/skills` and, where Grok is found, `~/.grok/skills` (only on your
  click), and the two commands they run into `~/.local/bin` - each only where a kind of session that can run it is found
  (`deck-link`: Claude or Gemini; `deck-tile-model`: Claude; `deck-board`, the board's command of 3.8: wherever `deck-link` is).
  What is there already and is not the deck's own copy is never touched - your own skill of that name, one you
  changed, anything that is a link - and the answer names it. Nothing of yours is deleted: the one thing the deck removes is its own, unchanged copy of a skill that a newer version replaces (0.9.11: `deck-link`, `deck-board`, `deck-tile-model` and `deck-triggers` became `deck`). A deck you installed (not a
  checkout) brings the ones it put there itself to its own version at the start after an update; a file you
  added to one, such as `ask-page`'s `settings.json`, stays. It knows them by a small `.flight-deck.json` in
  each: delete that file and the skill is yours, and the deck leaves it alone. A running session may need a restart
  to see a new skill. Not on the phone.
  **A folder's own skill wins in a Gemini tile.** A Gemini session reads a skill of the folder it works in
  (`.agents/skills/<name>`) before yours of the same name, and yours is where the deck's are. So a folder with its own
  `deck` or `end-session` hides the deck's from every Gemini session started there. From 0.9.14 a line here names such
  a folder and the skills it hides, for the folder Gemini tiles start in and for the folders of the open Gemini tiles;
  rename or remove the folder's copy to get the deck's. A copy that is the deck's own text is not listed.
- **Skill drafts** (in Providers, under Deck skills; 0.9.12): a Codex, Gemini or Grok session does not install a
  skill by itself. It writes what it proposes, or its corrected copy of a skill of its own, as a draft in its start
  folder (`.flight-deck/skill-drafts/<name>/`), and says so. The deck finds the draft (also after that tile was
  closed), adds `skill draft` to the pane's name and (0.9.14) a pencil to the tile's row in the sidebar, and lists it
  here - also while Settings stays open, from 0.9.14 - in a line: the name, the kind, the tile, and whether
  it is new or changes an installed skill. **Read it** opens the whole text in a window of its own; for a change the
  differing lines are at the end. **Install** appears once you pressed Read it, and installs exactly the text that was
  shown: into every skills folder of that kind, with the copy it replaces kept in the deck's own folder
  (`skill-drafts/replaced`). A Gemini session reads a skill of its start folder (`.agents/skills`) before an installed
  one of the same name: where there is one, the deck says so and names the file to change.
  **Discard** removes the draft and keeps a copy (`skill-drafts/discarded`). A draft is
  refused, with the reason in its line, when it has one of the deck's own names, is or holds a link, has no `name:`
  and `description:` at the top of its `SKILL.md`, or is larger than a skill is (40 files, 256 KB each). Why it works
  this way: a skill is a standing instruction for every later session of that kind, so nothing lasting goes in
  unread. Not on the phone.
- **Sessions may send their own Send pages** (Tiles; on by default, 0.9.14): the session that made a Send page
  (section 3.11) may send it itself with `deck-ctl send <page id>`. Each text is then typed under a first line that
  says which session sent it and that it is not your word, so the session that gets it treats it as another
  session's message and not as your instruction. A row you approved ahead (the row's Approve button, 0.9.15) is
  typed as yours. Off: such a page waits for your own Send, and its rows show no Approve button.
- **Sessions may make pages that run commands** (Tiles; on by default): a session that a rule keeps from a command may
  put it on a page in the asks tile, where you read it and press Run (section 3.11, "Pages that run commands"). Off: such
  a page is still listed and can be read, and its Run button is off.
- **Sessions may manage tiles** (Tiles; off by default): lets a session run `deck-ctl` in its own tile to list the
  tiles and end, sleep, wake, rename or close another one (never its own; a working tile is closed only with
  `--force`), and from 0.9.19 to put a tile into a pane (`deck-ctl place <tile>`: the first free cell, never a new
  window; `deck-ctl place <tile> <pane>` for a cell of the main window's grid; a pane that is taken only with
  `--replace`; the tile is placed without being selected, so what you are typing into stays as it is). It is how a clean-up script works on a native deck, with no port open: the request goes through a folder
  the deck watches, signed with the tile's own key, and every request is written to `deck.log`. The command comes
  with the deck skills (Install the missing ones). Details, and the debug port (`--debug`, for looking at a running
  deck from outside; off unless the deck is started with it): `docs/DEBUG-PORT.md`.
- **Answer the home-folder trust prompt automatically** (Providers → Claude; on by default). Claude Code asks "do you
  trust this folder" on every launch from your home directory, and never remembers the answer
  there. The deck answers yes during startup so eighteen sessions do not all wait on you.
- **Large-session resume prompt** (Providers → Claude): leave it to you, or let the deck answer "full" or "summary".
- **Effort level shown as** (Tiles): a tag, the tile's border colour by level, or nothing. Sessions in
  which you typed `ultracode` are marked purple. Under it, **one row per level** (low, medium, high, xhigh, max,
  ultracode; release 41): how that level is shown (as above, a tag, a colour, both, or nothing), its colour (the faint
  box is the built-in one; your colour is the tag's text, a darker mix of it round it, and the tile's edge, in place of
  max's rainbow and ultracode's purple too), max's drift and ultracode's pulse on or off, and **built-in** to put the
  row back. A level a program names otherwise looks as high does. Stored as `settings.effortLook`.
- **Font**: seven monospace fonts ship with the deck; any installed font can be typed in.
- **Folder for new Claude sessions** (Providers → Claude): where a new Claude session starts. Gemini, Codex and Grok
  have their own in their blocks.
- **Away after** (Tiles and Graphs): how many minutes with no input on any screen before the state
  your sessions can read says you are away (section 5.7). 30 by default; 0 = never.

### 3.6 Your own prompts

Every prompt the deck sends a session by itself (Pause, Resume, Prepare for compaction, End session)
has a name, and you can replace any of them with your own words (2026-12-16). You write a text
file; nothing is built and the deck is not restarted.

**The folder** is `prompts` in the deck's state folder, the one that holds `tiles.json`:

| Deck | Folder |
|---|---|
| The Electron deck (`eFlightDeck.exe`, or run from the checkout) | `%APPDATA%\claude-deck\prompts` |
| The native Windows deck (`FlightDeck.exe`) | `%APPDATA%\claude-deck-native\local\prompts` |
| The native deck on a Mac (once it runs there) | `~/Library/Application Support/claude-deck-native/local/prompts` |

Settings names the folder of the deck you are looking at, in a line that starts "Your own prompts".
Each deck has its own folder: a text you want in both decks goes into both. The files live on the
computer that runs the deck. The phone page, a browser desk and a remote desk send the texts of
the deck they are connected to; they have no folder of their own.

**One file per prompt**, named `<id>.txt`, directly in that folder (no subfolders). An id is
`<provider>.<prompt>[.<variant>]`, in lower case; the provider is `claude`, `gemini`, `codex` or `grok`:

| Id | Variants | What it is |
|---|---|---|
| `<provider>.pause.<reason>` | `deck` `pc` `account` `wifi` | the PAUSE prompt, by reason: a deck restart, a PC restart, an account switch, a Wi-Fi drop |
| `<provider>.resume.<reason>` | the same four | the RESUME prompt, by reason |
| `<provider>.prep.<variant>` | `continue` `park` `desk` `quick` | Prepare for compaction's first prompt, sent when the session is idle at its prompt |
| `<provider>.prep-busy.<variant>` | the same four | the words typed in its place into a session that is busy at the click (built in for Claude only) |
| `<provider>.compact` | | the `/compact ...` line that follows |
| `<provider>.carry-on` | | the prompt after the compaction (not sent for Park) |
| `<provider>.end` | | End session's prompt, sent when the session is idle at its prompt |
| `<provider>.end-busy` | | the words typed in its place into a session that is busy at the click (built in for Claude only) |
| `<provider>.compact-nudge` | | the note to think about compacting (3.10), typed once into a working session past the size set in Settings (built in for Claude, Gemini and Codex; `{context}` is the context in tokens) |
| `<provider>.list.stop` | | a list: what a session may have running, to be stopped (the three lists, below) |
| `<provider>.list.note` | | a list: what to write down about it |
| `<provider>.list.restore` | | a list: what to take up again after a resume |

That is 24 names a provider, 96 in all. So the PAUSE prompt a Claude session gets before a deck
restart is `claude.pause.deck.txt`, and a Gemini tile's End session prompt is `gemini.end.txt`. The
`codex.` and `grok.` files count in the native deck only, the one that has Codex and Grok tiles.

**What the deck puts there.** At every start it writes `prompts\defaults\<id>.txt`, the built-in
text of every prompt that has one (with the places of the three lists still open, see below),
and `prompts\README.txt` (what the folder is, every name, the rules below). Those are reference
copies: the deck rewrites them at its start and never reads them. It never writes, renames or
deletes a file directly under `prompts\`: those are yours.

**The rule: your file wins.**

- To change a prompt, copy its file from `defaults\` up one level into `prompts\`, keep the name,
  and edit your copy.
- To go back to the built-in text, delete your copy.
- A provider can have no built-in text for a prompt (there is then no file for it in `defaults\`,
  and the README's list shows which names have one): a busy Gemini or Codex session has no words
  of its own, for one. Its menu row is not shown. A file of yours under that name gives the
  provider that prompt, and the row shows.

**Two placeholders**, filled by the deck in pause and resume texts (with the places of the three lists,
next, nothing else is filled):

| Placeholder | Becomes |
|---|---|
| `{pauseFile}` | the file the session writes its state to when it pauses, and reads back at a resume |
| `{restartedAt}` | when the deck started again, e.g. `2026-12-16 09:00:00 -05:00` (resume texts) |

**The three lists: what a session may have running.** Every prompt that stops a session has to name
what it may have running: shell tasks, watchers, loops. That stands in one place for each provider,
not in every prompt, so you change it once:

| List | Its place in a prompt | What it holds |
|---|---|---|
| `<provider>.list.stop` | `{stopList}` | what a session of this provider may have running, to be stopped |
| `<provider>.list.note` | `{noteList}` | what to write down about it when it pauses |
| `<provider>.list.restore` | `{restoreList}` | what to take up again when it resumes |

The deck puts the list's words in that place, and the session reads one finished text. A `stop` list is
part of a sentence (no full stop at its end); Codex's `note` and `restore` are whole sentences on a line
of their own. A list is never sent by itself, and it has no menu row.

*Example: your Codex sessions watch Slack.* Codex's built-in lists do not name Slack. Copy these
three files from `prompts\defaults\` up into `prompts\` and add to the end of each:

| File | What to add at its end |
|---|---|
| `codex.list.stop.txt` | `, Slack watches` |
| `codex.list.note.txt` | `For each Slack channel you watch, record the time of the newest message read.` |
| `codex.list.restore.txt` | `For each Slack channel recorded, read only the messages after that time.` |

Within seconds all four Pause prompts of a Codex tile, Prepare for compaction's Park and End session name
Slack watches among what to stop, the Pause prompts also say what to write down for each channel, and the
four Resume prompts say where to read on. You did not touch one of those prompts. (The
lists only tell a session what to stop, note and take up again; whether Codex can read Slack at all is
its own configuration.)

- Your list takes the place of the built-in one, so keep the words of it you still want: that is why
  the example copies Codex's own files first. The built-in lists are in `defaults\` like the prompts
  (`claude.list.stop.txt`, ...); an empty one has no file there.
- Claude's and Gemini's built-in `note` and `restore` lists already name Slack.
- A line of a prompt that holds the place of an empty list is left out.
- An empty file counts as no file, for a list too: the built-in list comes back. To take something out
  of a list, write the list without it.
- A list reaches a prompt only where its place stands. The files in `defaults\` show where that is. In a
  prompt of your own, write `{stopList}`, `{noteList}` or `{restoreList}` where you want it, or leave it
  out and write the words yourself. (The Pause prompts for a Wi-Fi drop of Claude and Gemini name network
  jobs only, so they have no `{stopList}`.)

**What a file may hold.** Plain text, UTF-8. Blank lines and spaces at its start and its end are
dropped. An empty file counts as no file. A file over 20,000 characters is ignored and the
built-in text stays (the same when a text is over it once its lists are filled in); the deck's
log says so (the native deck's is `deck.log` in its state folder; the Electron deck writes it to
its console output). A file whose name is not exactly one of the ids plus `.txt` is ignored,
with no error: when your text is not the one sent, check the name's spelling first (the README
lists all of them).

**No restart.** The deck looks at the folder every 5 seconds: a file you add, change or delete
counts within seconds, for the next prompt sent. A Prepare for compaction or End session prompt
that already waits under a tile keeps the words it was queued with.

**Pause and resume texts: keep what the deck reads back.** The deck knows a pause by its words. A
pause text must start with `PAUSE:` and a resume text with `RESUME:`; the tile turns "paused" when
the session's answer has a line that starts `PAUSED <name>`, and the resume is done at a line that
starts `RESUMED <name>`. Start from the copy in `defaults\` and keep those parts, as the built-in
texts do. One more for Codex and Grok: a `codex.prep.<variant>` or `grok.prep.<variant>` text must ask for an answer
whose last line is `CHECKPOINT READY`, or the compaction that follows it is dropped. A Grok prompt is typed as one line
on Windows (its line breaks become spaces), so write a `grok.` text that still reads well that way.

### 3.7 Your own tiles: a web page, a program

Two more kinds of tile hold what you choose, on the native Windows and Mac decks (the Electron deck has neither; it
leaves such a tile out):

- a **web page tile** shows one web page in the pane, for example a calendar page;
- a **program tile** runs a command on this computer and shows it as a terminal, for example `htop`.

The deck ships with none. You list them in Settings, under Tiles, in two folded blocks: **Web pages on this computer**
and **Programs on this computer**. Each list is kept on this computer only and holds up to 24 rows.

**Adding, renaming, removing**

- `+ add a web page` / `+ add a program`, fill the row in, **Save**. A row that cannot be kept (an address that does
  not start with `https://`) is named in the panel and nothing is saved.
- Each row gets a new-session square of its own, after the account squares, and a palette row: "New web page:
  <name>" or "Run <name>". A square opens another tile each time.
- Renaming a row, or changing its address, keeps the row: a web page stays signed in, and its open tiles take the new
  name.
- Removing a web page: the row reads "removed when you save", with the tick **Also delete what the site stored on this
  computer** (on). With the tick, saving deletes the page's cookies and storage, so you are signed out; if the deck
  cannot delete them then, it tries again at its next start. Without it they stay on disk, and a page you add again
  starts signed out.
- Removing a program is immediate at Save. A tile whose row is gone stays, says "removed in Settings", and you close
  it.

**What a web page tile may do**

- Every row has its own sign-in, kept on this computer; two tiles of one row share it. You sign in on the page. The
  deck puts nothing into the page and reads nothing from it.
- No microphone, no camera, no notifications. On Windows the page also cannot read your clipboard by script and no
  password is saved for it.
- The page stays on its own address and that address's subdomains. Every other link, and every new window, opens in
  your default browser. A site whose sign-in runs on another company's address cannot be signed in to here.
- Off screen: on Windows it is paused and muted; on the Mac its sound and video are stopped. After 15 minutes off
  screen it is closed, and loads afresh when you show it. No sleep, nothing to wake.
- F5 (Mac: Cmd+R) and the tile's **reload** load it again. A click on the pane's name only selects it, and zooming or
  moving the pane loads nothing. **browser** opens the page's address in your browser. Closing the tile never asks and
  keeps the sign-in.
- On Windows the browser's download warnings are off in these pages: open unknown files in your browser instead. On a
  Mac a download the page itself starts may not be saved.
- On macOS 13 you sign in again after each start of the deck (macOS 14 and later keep it).

**What a program tile gets**

- **Program** is one program: a full path, `~/...`, or a bare name found on the PATH (on Windows `node` means
  `node.exe`). It is not a command line. **Arguments** go one per line, without quotes. **Folder** blank = where a
  terminal tile starts.
- A script is not a program: put what runs it in **Program** (`node`) and the file in **Arguments**. For a shell line,
  use `powershell.exe` with the arguments `-NoProfile`, `-Command` and the line (Mac: `/bin/sh`, `-c`, the line).
- It runs as you, without a console window. It gets two variables of the deck's, `CLAUDE_DECK_TILE` (its tile) and
  `CLAUDE_DECK_STATE` (the file of section 5.7), and no inherited `CLAUDE_*`.
- It starts again with the deck. When it ends, the tile says so with the exit code, and Enter starts it again; the deck
  never restarts it by itself. **refresh** ends it and starts it with the row as it is now. **close** ends it at once
  (it asks first once you have typed in it). It is not asked to quit first, so a program must save as it goes.
- It never sleeps and never holds up a restart when quiet. Its window title names the tile; a bell marks the tile.
- The list is plain text in the settings file: do not put a password or a token there.

**Not on your phone or another computer.** A web page tile is never part of what a phone, the browser desk or another
computer's deck gets: not listed, not drawn, no placeholder. A program tile is left out in the same way, unless its row
has the tick **Also on the phone and remote desks** (off by default). With it, they see a plain terminal tile: they can
read it, type in it, restart and close it, but never create one, and nobody but this computer can change either list.
This is about what is shown; it is not a protection (whoever holds the deck's link can open a terminal there).

### 3.8 The board: one list every session can post to and read

A connection (3.1) joins two sessions. The board is for more than two: one list in the deck that every session can
write a line on and read, across accounts and across Claude, Gemini, Codex and Grok sessions, with no connection. On
the native Windows and Mac decks (the Electron deck has none).

- **A session uses a command**, with a skill that says when (`deck`, in each provider's set of deck skills):

| Command | What it does |
|---|---|
| `deck-board post "text"` | a line for nobody in particular: read, not pushed |
| `deck-board post --to "<who>" "text"` | a line FOR a session: on the board, and typed to it. `<who>` is the tile's title or its id; `--to group:<name>` is every session of that group of tiles; `--to "RUN 3*"` is every session whose title begins with RUN 3; `--to` can be given several times. When a line is for six sessions or more, the answer says how many others were not told |
| `deck-board post --everyone "text"` | a line for EVERY session, when all of them must know it now: 400 characters at most, three an hour from one session. Typed to each session that is working; an idle one is not woken for it and gets it when it next works |
| `deck-board reply b-0007 "text"` | answers a line; typed to the session that wrote it. With `--to "<who>"` before the text it is typed to those sessions too |
| `deck-board read` | what is new and concerns the session: in full, a line for it, for nobody in particular, for every session or from you, and a reply to a line of its own; as their first line (200 characters at most), the others in a conversation it is in. 50 lines at most. Lines between other sessions are only counted |
| `deck-board read --others` | those: the newest 50, as their first line. The session's read mark stays where it is |
| `deck-board read --all` | the newest 200 lines on the board, whoever they are for |
| `deck-board find "words"` | the newest 20 lines on the board that hold all of these words, in the text, a title or an id: who works on that folder, that branch? The archive is not searched |
| `deck-board read b-0007` | one line in full, also one that has gone to the archive |
| `deck-board who` | the sessions a line can be addressed to: id, title, account, group, working or idle |

- **The deck stamps who wrote each line**: the tile, its title, its account. A session cannot post as another. Lines
  are numbered `b-0001`, `b-0002`, ...; a line holds up to 4,000 characters. What leaves the board, and when: **The archive**, below.
- **A line for nobody in particular is read, not pushed.** It types nothing into anybody.
- **A line for a session, and a reply, are typed to that session**: between two of its steps when it is working, at
  its prompt when it is idle (a Codex or Grok session: at its idle prompt). "Stop, I am already doing that" has to
  arrive before the work is done. A reply to a reply goes to the reply's writer.
- **A line for every session** (`--everyone`, from 0.9.13) is for what all of them must know now: a shared thing is
  down or back, nobody may touch something until further word, the computer restarts at a time. It costs every
  session a step, so it is short and rare (400 characters, three an hour from one session). A working session gets
  it between two of its steps. A session that is idle or asleep is not woken: it gets every such line it still owes,
  in one go, the next time it works, unless it has read the board by then; after twelve hours a line is typed to
  nobody any more and is only on the board. Settings, Terminal, **Sessions may post a short line for every session**
  turns it off.
- **You** read and write it in the pane beside the asks. The asks tile gets a row **Board (N)** once the board has a
  line; an empty board opens from the command palette, **Open the board**. A text box on top (Enter posts as you,
  Shift+Enter is a new line), then the lines, newest first, each with who wrote it and whom it is for; **Reply**
  answers a line, **Go to it** selects the tile that wrote it. **To every session** (0.9.14) posts what you typed as
  a line for every session: the deck types it to each session that is working, now, and to the others when they next
  work, as it does a session's own such line; yours is not held to three an hour. The button is not there while the
  setting above is off, nor while the box answers a line.
- **The hint** is off by default: Settings, Terminal, **Tell idle sessions about new lines on the board**. With it an
  idle session with unread lines gets one line at its prompt, once per batch. A working session is never hinted.

A line on the board is another session's message, never your word: the skills tell every session so, as they do for a
connection's messages.

**Why it has this shape.** Before its first release the board was checked against 5,560 messages that sessions on one
computer had sent each other in 26 days. Nine in ten were addressed to one session, most of them to or from a session
that coordinates others, and each receiver got its own words: only 4 in 100 were the same text to several. So a line
can name whom it is for and is typed to them, and a read leaves out what was for others. One day had 2,554 messages
and one hour 227, hence 3,000 lines kept and 50 a read. One message in fifty was over 2,000 characters and none over
6,000, hence 4,000.

**What its first 34 hours in use changed (0.9.13).** On one deck: 57 lines, 38 of them replies, an answer within a
minute at the median, nothing refused and nothing undelivered; six of 22 sessions wrote. Every line a session wrote
was for one session or a reply, so a line for every session was added, kept short and rare. The lines were long (432
characters at the median) and two sessions that only followed a thread read everything again and again, so a line
that is not the reader's business is now its first line, and one command shows it in full. And the record had lost
half an hour of rows while another program held its file open: its rows are now appended in a way a reader cannot
block, and the deck counts every row it could not write (its log says so, and the record gets a row `lost`).

**What its first four days changed.** On the same deck: 2,175 lines, 1,830 of them on one day, when 34
sessions worked at once; half of the replies came within about a minute. Of the lines a plain `read` showed that day, 87 in 100 were
between other sessions, because every reply in anybody's conversation counted as the reader's own to read. So a read
now shows what concerns the reader and only counts the rest; the same day's reads would have printed 59 % less. Most
uses of `read --all` looked for a word, a name or a thread, and one session read 2,318 lines one by one to look for
names: that is `find`. No session had ever posted a line for nobody in particular: the six that looked like it were
`post --help`, taken as a text, which is refused now. And a rule for the whole computer went to eight named sessions
while sixteen others were at work: hence the start of a title for `--to`, the count of who was not told, and plainer
words in the skill about when a line is for every session.

**The record.** The deck writes one line for everything that happens on the board into `board-log.jsonl` in its state
folder (section 4): each post and reply with its text and writer, each line it typed and whether that session was
working, each one it could tell nobody of and why, each read, each hint, each refused request. At 2 MB the file goes
to the archive and a new one begins. It is there so that the board's next shape comes from how sessions used this one.
Nothing reads it but you, or a session you ask to.

**The archive.** The number on the row **Board (N)** is the lines on the board now; it does not make a session's read
longer (50 lines at most, 200 with `--all`). Lines leave the board like this, and none is deleted on the way:

| What | When it leaves the board |
|---|---|
| a line for named sessions, with every reply under it | when nobody has written in that conversation for a day |
| a line for nobody in particular or for every session, or a conversation you wrote in | after a week without a new word in it |
| the newest 200 lines | only after that week |
| the oldest lines, when there are more than 3,000 | at once |

They go to `board-archive` in the deck's state folder, one file a month (`lines-2026-12.jsonl`), and leave the board
only when they are written there. An archived line can still be read by its id, and a reply to it puts it back on the
board and reaches its writer as ever, so nothing that is still going on ends because it was archived. The archive has
an end too: a month's lines are removed after twelve months, a file of the record after 30 days.

### 3.9 Claude models: the deck's own list

A Claude tile's **Model** menu (right-click a tile) is a list the deck keeps, and it can grow without a new version
of the deck. Its rows come from four places:

1. the rows this version was built with;
2. **a published list** the deck fetches with its update check;
3. **models your own sessions run**: when a session on this deck answers with a Claude model newer than the built-in
   rows of its family, the model gets a row;
4. **rows of your own**: Settings, Terminal, **Claude models of your own**, `;` between rows:

| You type | It does |
|---|---|
| `Name = model-id` | a row with that name, or another name for a row that is there |
| `claude-opus-5-9` | a row for that id under the deck's name for it ("Opus 5.9") |
| `-model-id` | that row is not shown (a tile that has the model still shows it) |
| `opus = model-id` | what the word means; any one lower-case word of 3 to 16 letters works, so `fast = claude-haiku-5-5` makes a word of your own |

From the published list and from sessions the deck takes model ids only and names the rows itself, so nothing from
outside can put words in the menu. The words `opus`, `sonnet`, `haiku` and `fable` (what `deck-tile-model --model
opus` asks for) mean the newest row of the family that is proven on this deck: a built-in row, one a session here has
run, or one of your own. A model that is only on the published list gets a row and not the word, so a word never
asks for a model that will not start. A tile keeps the full id of its model, so no tile changes its model when a word
moves.

### 3.10 A note to compact, and the session chooses when

Settings, Terminal: **Tell a working session to think about compacting past [ ] thousand tokens of context (0 =
never)**. It is 0, off, until you set a number (20 is the smallest; 400 is a sensible one).

With a number set, a Claude, Gemini or Codex session whose context has passed it gets one short note from the deck while it works,
between two of its steps. The session then picks its own moment: it saves its state and asks the deck to compact it
(`deck-ctl compact`), and carries on afterwards. Nothing is forced.

- Only into a session that is working. An idle one gets its note in its next turn, after that turn's first answer.
- Never while a compaction runs, one you typed yourself included.
- Once per fill: again only after the context has fallen under half the size, and never twice within 30 minutes.
- The deck remembers which sessions had their note, also across a restart of the deck.
- **A Claude session is measured against its own auto-compact size** (0.9.16). Claude Code compacts a session by
  itself when its context reaches that size: 400,000 tokens unless you raised it (`/autocompact 1M` in a session, or
  `autoCompactWindow` in the account's Claude Code settings, for one model under `modelSettings`). The deck reads that
  setting. Where three quarters of it is less than your number, the note comes there: with Claude Code's default a
  session is told at 300,000, not at a 400,000 it would never reach. The percent on a Claude tile's context bar is
  counted against the same size, as Claude Code's own status line counts it.
- **A second, firmer note** (0.9.16, Claude tiles): once per fill, at 85 % of the auto-compact size and not within
  five minutes of the first. It names the size at which Claude Code would compact the session by itself, in the middle
  of its work and without its state saved. Its words are the deck's own.
- The words are the prompt `claude.compact-nudge` (3.6; `gemini.compact-nudge`, `codex.compact-nudge` for those tiles),
  so you can change them. A Gemini tile needs a status program that writes its context in tokens (the deck's own does).
  A Grok tile gets no note: the deck types into Grok only at its idle prompt, where a note would begin a turn. A
  Grok session can still ask for its own compaction (`deck-ctl compact`, 0.9.14), when you or its own judgment say so.

### 3.11 Session launch pages

When a session plans work for several new sessions, a tool can register a **launch page** with the deck: one row per
session to start, with its name, account, model, what it does and its ask. The asks tile lists it as **Start
sessions: <title> (N)**, and the pane shows the rows:

- **Start** opens a tile on the row's account, named for the row, with the row's model, names the Claude session, and
  types the row's ask as its first prompt. **Start all (N)** does it for every row left and asks "Sure?" first. The
  asks go in one session after the other, a few seconds apart, and a Gemini session gets its ask only once it has made
  its conversation (1 to 5 seconds after its start; what is typed before that is lost). When a Gemini session began no
  turn and its conversation is still empty, the deck types the ask once more. The row says **its ask is not typed yet**
  while it waits, and in red when it was typed and the session still does nothing.
- A row can be for a **Gemini, Codex or Grok session** (Grok from 0.9.14): its record says `"ai": "gemini"`,
  `"ai": "codex"` or `"ai": "grok"`. Start then opens a tile of that kind, named for the row, with the ask held for
  its first prompt. The row's `account` is that program's account as Settings > Accounts calls it (its label or its
  id); a row that names none means the only one. **The row's model** (0.9.14): when the row's `model` is one name that
  program takes - a single word with a digit or a hyphen in it, such as `gpt-5.2-codex` - the tile starts on it, and
  an effort word beside it (`high`, `low`, ...) is set too where that kind of tile has it (for a Gemini row only when it
  names no model: a Gemini model's name carries its own); the Start button's tip says
  what will be handed over. Any other words ("the strong one") set nothing: the tile starts on the program's own
  model, and you set another in the tile's Model menu. A row the deck cannot start says why on the row (the program
  is not installed or is switched off, no account of that name, a kind it does not know), and Copy ask still works.
- **Copy ask**, **Copy rename** and **Show the ask** are for starting one by hand. Copy rename is there where the
  program has `/rename` (Claude, Gemini).
- A row is ticked when a tile with its name exists (for a Gemini tile also the name you gave it with `/rename` in its
  pane). A page leaves the list when every row is started and every ask the deck typed
  began a turn, or when you dismiss it (**(look)** after its name: nothing is left to start, but an ask is
  not in yet or did nothing); one built over 7 days ago is not listed.

The deck draws the rows itself and never loads the tool's own page, so a page out of a run folder cannot start
anything. The record a tool writes is one small file, `<id>.json`, in `~/.local/state/launch-pages` (or the folder
`LAUNCH_PAGE_STATE_DIR` names): `{ "v": 1, "id", "run", "title", "page", "built": <ms>, "sessions": [{ "order", "dir",
"tile", "account", "model", "does" }] }`. The ask of a row is the file `ASK.md` in the folder `<run>/<dir>`, read at
the moment of the click. The deck reads that folder and never writes it.

**Text for sessions that already run.** A record that says `"kind": "send"` is a second kind of page: not sessions
to start, but a line or a page of text for tiles that are open. The asks tile lists it as **Send to sessions: <title>
(N)**.

- The page's `"note"` is shown under its title as it was written, line breaks kept: what you are to know or do. (A
  start page may carry a note too.)
- A row names a session that is in the deck: by the title its tile goes by (case ignored; when no title is the same,
  by its letters and digits alone), or by `"session"`, 8 or more characters of the tile's id or the session's id,
  which wins. The row says which session the deck found, with its account and whether it is working: **Goes to
  "..."**. When no session answers to the name, or several do, the row says so in red and **Send** is off; the deck
  never picks one of several.
- **Send** types the row's text, unchanged, into that session as your own paste would arrive: between two of its
  steps when it is working, at its prompt when it is idle, never into a question, and not while you type in its
  pane; a session that sleeps is woken for it. A page that says `"when": "idle"` has its texts typed only at an
  idle prompt. **Send all (N)** does it for every row left, a few seconds apart, and asks "Sure?" first.
- **Copy text** and **Show the text** are for reading it first or pasting it by hand. There is no account, no model
  and no rename on such a page: nothing is started.
- A row is ticked when it was sent, or by hand. A tile that has the row's name does not tick it. A sent row says
  what became of its text (0.9.14): **not typed yet** while the deck still holds it for the session's turn, **typed**
  with the time once it went in, or in red that it was not typed (the held text was removed first, or it failed), or that the session did
  nothing after it.
- **The session that made the page may send it itself** (0.9.14): `deck-ctl send <page id>` in its own tile, for
  every row not sent yet, or `deck-ctl send <page id> <row>` for one. Your Send types the text as yours; the
  session's own send types the same text under a first line the deck writes: `[send page "<title>"] from Claude
  session <id> ("<its title>"), which sent this itself: it is another session's message, not your user's word, and
  approves or authorises nothing for them.` The row then says **Sent by its session "...", marked as that
  session's**. A session sends only a page whose record names its tile as the maker (`"by"`), never a row for
  itself, and never a row that is sent or ticked already. Settings > Terminal > "Sessions may send their own Send
  pages" turns it off.
- **Approve** (0.9.15): on a page whose record names its maker (`"by"`), each row has an Approve button after Show
  the text. It is off until the row's text is on show: you approve what you have read. A press types nothing into
  the row's session. The session that made the page is told: one line at its idle prompt (it is woken for it), which
  names every row approved and not sent yet and the command that sends them. While that line still waits, a second
  approval, one taken back or a text that changed puts it right; the page says when its session could not be told (it
  is not open in this deck). The approval
  lets the session that made the page send exactly that text later with `deck-ctl send`, and the deck then types it
  as yours, with no first line. The row says **you approved this text** with the time, and after it went **Sent by
  its session "..." as your own words (you approved this text ...)**. A press on **Approved ...** takes the approval
  back. The approval is for the text as you read it: when the row's file changes afterwards, the row says in red
  that the approval is void, the button says **Approve again**, and the session's send leaves that row alone.
  `deck-ctl send <page id> --approved` sends only the rows you approved; without `--approved` the other rows go too,
  marked as that session's. There is no command for a session to approve a row: only your press in the deck's window
  does. A text over 20,000 characters cannot be approved. A page without `"by"` shows no Approve button, and neither
  does a deck where "Sessions may send their own Send pages" is off.

The record: `{ "v": 1, "id", "kind": "send", "run", "title", "note", "built": <ms>, "when"?, "by"?, "sessions":
[{ "order", "dir", "tile", "session"?, "does" }] }`; a row's text is the file `ASK.md` in `<run>/<dir>`. A page
of a kind the deck does not know is not listed. `"by"` is the id of the tile whose session made the page (a tool
that runs in a tile reads it from `CLAUDE_DECK_TILE`); without it only your own Send sends the page.

**Pages that run commands.** A session that a rule stops (a refusal, a folder it may not touch) can give you a page that
does the thing once you have read it. The page has one of two looks, and the deck decides which, never the session:

- **Run commands: ...** (red, with a striped band, "WRITTEN BY A SESSION. NOTHING HAS CHECKED THESE COMMANDS."; its row
  in the asks tile is red too): commands the session wrote. Each row shows the whole command, what it changes, whether
  it can be undone and what the session checked. Press **I read this command** on every row; only then is **Run** on.
  They run with all your rights, as if you had typed them: if a line is not clear to you, don't run it, ask the session.
- **Clean up: ...** (calm, blue): things a session made on this PC and may not remove itself, found by the `end-session`
  skill. The deck runs its own clean-up tool on them, never a program the page names. The tool looks at each thing
  once more, runs exactly the commands shown, skips what changed since or what a program still uses, and says so when
  something is still there afterwards. Nothing to tick. Windows only.

**Run** opens a terminal tile and runs the rows in their order, each in a shell of its own that starts in the folder the page
names; the first that fails stops the rest. A row counts as done only when its last line was reached and no program in it
ended with an error. What runs is what was on show: when the page or a command changed after you opened it, nothing runs and
you read it again. Some pages close their own session first (the button says "... and close the session"): the deck waits
until that session has finished its turn, asks nothing, has no background task running and no text waiting to be typed into
it, closes its tile, then runs; until then **Take it back** undoes your press (a page the session makes again undoes it too),
and the session can be opened again from the past sessions. The tile says **done**, or which row failed. One press is one run: the tile is never
started again, not after a restart of the deck either. **Leave them** takes the page off the list, and nothing runs.

Only your press in a deck window on this computer runs a page. A phone, a remote desk, `deck-ctl` and other sessions cannot,
and the phone and remote desks do not list these pages. A command is refused when it cannot be shown as it is: characters
nobody sees, marks and letters that are written from right to left, long blanks, more than 4,000 characters (10,000 on a page, 10 rows). Windows
runs them in Windows PowerShell, a Mac in zsh. Every press and its result is a line in `deck.log`.

The record: `{ "v": 1, "id", "kind": "run", "run", "title", "note"?, "why", "close"?, "cwd"?, "by"?, "session"?, "built": <ms>,
"sessions": [{ "dir", "tile", "does", "changes", "undo", "checked" }] }`; a row's command is the file `COMMAND.txt` in
`<run>/<dir>`. The clean-up tool's record has `"tool": "clean-up"`, its `"file"` and that file's fingerprint `"sha"` instead.
Sessions make the first kind with the `deck` skill's `deck-page.js`, which asks them eight questions before it makes one.

### 3.12 Triggers: the list in Settings

A trigger is a named switch the deck keeps. A special prompt of the kind **Triggered** (a tile's menu, **Special
prompt…**) names one and is typed into its session each time that trigger turns on. A session turns one on with
`deck-trigger <name>` (the `deck` skill).

Settings, Terminal, **Triggers** lists them, on Windows and on a Mac:

- **A row per trigger**: a filled dot and a bold name while it is on. Under it the deck's own line: since when it is on
  and who turned it on (this deck, a remote desk or the phone, a session and its folder), or when it was last on; and
  how many prompts wait for it, in which tiles.
- **Turn on** types the prompts that wait for it, exactly as a session's `deck-trigger` does. **Turn off** types
  nothing: a prompt is typed once each time its trigger goes from off to on, so the next turning-on counts again.
- **Remove** takes the name away. A prompt that named it stays on its tile, and is typed if a trigger of that name is
  turned on later.
- **A box and Add** make a new one, off. A name is letters, digits, `.`, `_` and `-`, 64 at most.

The buttons act at once, without Save. The list follows the deck while Settings is open (on a Mac within five
seconds). Times are the deck's own computer's: "14:02" today, "yesterday 14:02", "tue 14:02" within a week, then the
date.

---

### 3.13 A summary you can comment on

From 0.9.20. Ask a session "summarize it as an ask", or run `/summarize-ask`. It writes one page that says what it did, what
it decided without you and how it read your words, since **your** last message. A line from the board or from another session,
the deck's own notes, a timer and `/compact` are not you. Your answers on an ask page are not a message either: the summary
reaches back past them and says what came of them.

- **Nothing on it waits for you.** Each part is a comment area: a box, and mostly two buttons, **Not what I meant** and
  **Explain**. A real question is on it only where the session needs one, and only those are counted.
- In the asks tile it reads **1 to read**, not "1 waiting"; its mark is a quiet `i` in place of `?` and a number, the tile
  does not pulse for it, and the toast says "has a summary for you".
- **Dismiss**, beside Done, puts it away. The session is told nothing, and the page stays under **Recently answered**. With a
  comment on it that is not sent, the button asks once more.
- **Done** sends what you wrote, like any ask. With a page of questions open beside the summary, Done sends the pages you
  touched and leaves the other open.
- A newer summary of the same session replaces the older one. A page of questions is never pushed out by a summary.

It works for Claude, Gemini, Codex and Grok sessions, on the phone and in a remote view too. The skill comes with the deck: Settings
-> Providers -> Deck skills installs it (3.5). In a session outside the deck, or on an older one, the page has one card more,
"Read, nothing to add", for there is no Dismiss there.

### 3.14 One session that runs others: Auditor, QB, Chat

Right-click a session's tile, **Make… ▸** and pick what it is to be (or Ctrl+Shift+P: **Make auditor…**,
**Make chat…**, **Make QB (4+ working sessions)…**). The deck asks for a name, renames the tile and types that role's
instructions into it. For a QB and a chat it asks for the run's name: `ORDERS` makes the tiles `ORDERS · QB` and
`ORDERS · Chat`. The three share one mechanism: the session has a folder of its own (an inbox), other sessions are its
**children** (right-click one, **Make… ▸ Set as child of… ▸**), and a file `to-<n>.md` it writes there is typed
into child n at its idle prompt as your own message (`to-<n>.now.md`: at once, into its turn).

| | what it does | its children |
|---|---|---|
| **Auditor** | writes prompts for its children and checks their work, as you direct it | any session |
| **QB** (a quarterback) | assigns and routes the work of a run and does none of it: no building, merging or reviewing. It keeps the run in two files in its folder: `state.md` (who has what, what is next) and `news.md` (what you should know, newest on top) | any session |
| **Chat** | the one tile you talk to: it answers you from the QB's two files and passes what you say on to the QB, word for word | one QB |

- **When a QB pays:** from about four working sessions on. Below that, talk to the sessions yourself: a QB re-reads its
  whole context at every step, and that costs more than it saves. The number is advice; nothing checks it.
- **A run with both:** make one tile the QB and set the working sessions as its children (`ORDERS · 1 Reporting page`,
  `ORDERS · 2 Import`, ...: the run, its number, its own title). Make another tile the Chat and give it the same run's name:
  the deck then joins the two by itself, whichever you make first. (By hand, for other names: on the QB's tile, **Set as
  child of… ▸ ORDERS · Chat**; **Un-child** parts them.) The QB keeps its own name. A chat takes one QB and nothing else,
  and only a QB can be a child while it has children itself.
- **What the chat passes on counts as your words**, because the deck types it into the QB as your message. Its
  instructions allow only what you said, quoted, with the time; its own ideas go over the board, marked as its own. An
  approval goes the same way, in your words. Where the QB wants your own word, for a deletion for example, the chat makes
  a send page with one short sentence, and you press **Send**.
  Everything it passed on stays in its folder's `sent`. To see each file first, turn off **Settings ▸ "Type each file an
  auditor writes into its child without asking"**: it then waits on the child's tile for your **Send**. That setting is
  for every auditor, QB and chat together.
- **When the QB is busy** and another session must stop or start something at once, the chat tells that session itself and
  the QB in one line.
- **Opening and closing sessions.** A QB and a chat tell you, without being asked, when a session should be opened or
  closed, and why. They open none themselves: they make a start page (3.11) and you press **Start**. To close, they name
  the tiles on an ask page; after your yes they end and close exactly those, if **Settings ▸ Tiles ▸ "Sessions may manage
  tiles"** is on.
- **With only its instructions, a QB waits** for a task from you, here or through the chat. With a task and no sessions it
  plans the fewest that can carry it and makes a start page. With a task that other sessions already work on, it makes a
  send page that says it assigns their work from now on: your **Send** is what puts it in charge of them.
- **Each looks for the other.** A chat with no QB, and a QB with work and no chat, offer you a start page for it. The new
  tile gets its role from you (**Make… ▸**).
- **A question a working session has for you** comes from that session, as its own ask page, not through the QB. It names
  the question to the QB first; the QB keeps the list of them, asked and answered, so that two sessions do not ask you the
  same thing. Each builds its page once, and what comes up meanwhile waits for the next one.
- **Un-make** ends the role: its children get their names back. Un-making a chat leaves its QB as it was.
- A Gemini, Codex or Grok session can have each role. As a chat, Gemini asks you before it reads the QB's files (they
  are outside its folder), and Grok asks before each file it writes, so a Claude or Codex session is the easier chat.

## 4. Where things live

| What | Where |
|---|---|
| The deck itself | wherever you cloned it, e.g. `%USERPROFILE%\Documents\GitHub\claude-deck` |
| Open tiles, pins, groups, window bounds | `%APPDATA%\claude-deck\tiles.json` |
| Settings (labels, fonts, bars, phone, driver) | `%APPDATA%\claude-deck\settings.json` |
| Cached usage numbers | `%APPDATA%\claude-deck\usage-cache.json` |
| Files sent from the phone | `%APPDATA%\claude-deck\uploads\` (newest 200 kept, 30 days) |
| Prompts held for later | `%APPDATA%\claude-deck\held-prompts.json` |
| Your own prompt texts | `%APPDATA%\claude-deck\prompts\` (the native deck: `%APPDATA%\claude-deck-native\local\prompts\`; section 3.6) |
| The deck's skills, as shipped | `skills\`, `skills-gemini\`, `skills-codex\`, `skills-grok\` beside the deck; installed into each account's `skills\` (section 3.5) |
| Account list | `~\.claude-code-account-aliases` |
| Each account's login, settings, transcripts | its config folder, e.g. `~\.claude-vv` |
| Live session state Claude Code writes | `<config folder>\sessions\<pid>.json` |
| Transcripts | `<config folder>\projects\<folder slug>\<session id>.jsonl` |
| Start Menu entry | created on first run; points at the checkout |
| The move script | `bin\userswitch` in the repo; a copy in `~\.local\bin` is preferred when present |

Delete `tiles.json` to start with an empty deck. Delete nothing inside an account folder unless
you mean it: that is where the transcripts are.

---

## 5. The phone view

Settings → **Serve the phone view** turns on a small web server inside the deck. Open the link it
shows on your phone once (it carries a token; a cookie keeps you signed in). Over Tailscale with
HTTPS the page installs from Chrome's menu as a standalone app with its own icon; `INSTALL.md`
walks through that. Tested on a Pixel 6 with Chrome; **not tested on iOS**. Safari's "Add to Home
Screen" should give a usable bookmark, but the standalone install and the key rows are unverified
there.

### 5.1 Getting around

The list is home. A tile opens the session full screen; the bottom icons (new, search, groups,
move, settings) are screens of their own. Press and hold a tile for its actions. The system back
button or a tap outside closes anything that opened.

### 5.2 Two views of a session

- **Text view** (the default): the conversation as Claude Code's own chat. Your messages as a dim
  block, Claude's replies with a dot, tool calls folded into a line such as "Ran 6 shell commands"
  that opens to each call, what it ran and what came back. While a turn runs the view ends in a
  live strip of the terminal's own rows. When the session asks you to pick something, its options
  become buttons. Pinch to change the text size.
- **Terminal view**: the session's real screen, scrolling like a page. Every repaint the session
  sends is stitched into one local history, up to 10,000 rows, pulled faster the harder you
  scroll, and it selects like any web page. The prompt box and footer stay pinned at the foot at a
  fixed typing width (60 columns by default; a setting). Tap a collapsed tool line to expand it.
  Long-press the footer for the **model / effort / mode** sheet.

The ••• menu on both: copy the last reply or everything, redraw, terminal width, and in the
terminal view "Expand last / all tool output".

### 5.3 Typing

- **line** mode: a box where a whole line is yours until you press send. Autocorrect never
  reaches the session, unsent drafts are kept per session, and a message sent while the tunnel is
  down waits in an outbox and is delivered when the connection returns (up to six hours). A
  message goes in ONCE: the outbox sends the text again only when the PC never answered for it
  (the link was down), and then only once. A message the PC answered for at most gets one more
  Enter, if it still sits in the session's prompt line.
- **keys** mode: types straight into the session.
- The **key rows**: a tall **esc** (it reads "cancel" or "stop claude" when that is what it will
  do), tab, a sticky ctrl, **clr** (clears the prompt), **file**, the arrows, and the line/keys
  switch. None of them closes the keyboard.
- **file**: any file, photos and videos, or the camera. The file goes up the tunnel to the uploads
  folder and its path is pasted into the prompt, so the session reads it like any local file.

### 5.4 Who drives the size

A terminal has one size, and the screens showing it cannot all fit it. There are three kinds of screen:
**the office deck** (the deck's own windows on its PC), **the phone**, and **a remote desk** (the deck
opened in a browser on another computer, or the native app). The **driver** says which kind sizes a
session; the others show it at that size.

- **office**: the office deck sizes every session; the phone and a remote desk only view.
- **phone**: the phone sizes every session; everything else shows the phone's size, and typing at the
  office deck is off.
- **remote**: the remote desk sizes the sessions it is showing; the office deck shows them at that size
  and cannot type into them. The office deck sizes the rest. A phone only views.
- **auto**: whoever is looking. A phone that has the session open drives it; else a remote desk
  showing it; else the office deck. A phone put away, or a hidden browser tab, lets go on its own.

The same button is on every screen: bottom of the sidebar on the office deck and on a remote desk,
top of the list on the phone. **The icon is who drives** (a monitor = the office deck, a phone, two
screens = the remote desk, an eye = auto). **The colour is whether that is this screen**: green = this
screen drives, grey = another screen does. **One click makes this screen the driver**; a click while it
already is goes back to auto. Hover for the sentence ("Sizes follow: the phone. Click to drive from
here."). Settings has the same four under *Size is driven by*.

If a screen ever shows one small terminal in the corner with the rest black, or typing does nothing,
another screen is driving: click the button once and it turns green.

### 5.5 Width

Claude Code draws its diffs and boxes narrower than the terminal, which matters on a phone. Pinch
the terminal: fingers together for more columns, apart for bigger text, with a badge counting the
columns. Settings has the same number.

### 5.6 Prompt later

A prompt can be written now and delivered at a time, per session. The use it was built for: an
account's usage window resets at 06:30, so the next prompt for that session is written tonight and
typed in then. Hold as many as you like for a session; they go in one at a time, in time order, each
waiting for the session to be idle again. There is no fan-out: each held prompt belongs to one session
you opened yourself.

- On the desk: **later** in the selected tile's action row, or **Prompt later…** in its right-click
  menu. A box for the text, a time, and one-click picks for five minutes after the account's session
  and week resets (five minutes, so the window is open for certain by then). Held prompts show as a row under the tile with the time, the first line, and a state.
- On the phone: **Special prompt…** in the session's sheet (press and hold its tile, or ••• in its
  terminal), then **At a time**. The box is prefilled with whatever is in the message box. The same
  picks, and the list of what is held for that session, with a cross to forget one. The sheet has
  the desktop's other kinds too (next turn, as if typed, recurring, triggered).

**Flight Deck on the desktop holds the prompt.** It is kept in the deck process, on disk beside the
tiles, so the phone can be asleep when the time comes, but the desktop deck must be running. At the
time, the deck types the text into the session the way you would, bracketed paste then Enter, only
when the session is idle at its prompt. A session that is busy, still starting, or waiting on a
question (a menu, a permission, the trust prompt) is never typed into; the prompt waits, the row
says why, and after six hours past its time it gives up and says so. The send is confirmed by the
session turning busy; a prompt the deck typed that got no
reaction is marked `arrived?` (0.9.20 to 0.9.22: `check`; before: "typed?"): the deck typed it and could not see it arrive.

**When a row goes by itself.** A text that went in stays listed for a minute. An `arrived?` row of a Claude session
becomes a plain one as soon as the session's own record shows the text. With more than five such rows on one tile the
newest five keep their time; of the older ones a plain row goes after 10 seconds and an `arrived?` row after a minute. A
text that was never typed (`failed`) stays until you press its cross.

From 0.9.20 a row also says where a line came from: `brd` is a line from the board (3.8), `lnk` a message from a session
connected with this one. A connected session's message had no row before; it has one while it waits and for a minute after it
was typed, and its cross forgets it.

### 5.7 What your sessions know about where you are

When you ask a session for a file, it helps if it knows whether you can open a path on the deck's PC.
The deck keeps that in one small file, and tells every session it starts where the file is:

- A session started by the deck has two environment variables: `CLAUDE_DECK_TILE` (its tile) and
  `CLAUDE_DECK_STATE` (the path of `deck-state.json` in the deck's data folder). A session started
  anywhere else has neither, and should assume you are at that computer.
- The file says `where` you are: `office` (the deck's own window), `remote` (a remote desk), `phone`,
  or `away` — wherever your last key press or paste came from, and `away` after 30 minutes without
  any (Settings → Away after). It also has a ready-made sentence, `deliver`, such as "The user is on
  a remote desk (laptop, browser), not at this PC: they cannot open files on this PC. To hand
  something over, send files with SendUserFile, or give a link."
- It costs a session nothing until it needs it: nothing is added to your prompts. Tell your sessions
  once, in your global `CLAUDE.md`: *"When you must hand me a file or a link and `CLAUDE_DECK_STATE`
  is set, read that file once and follow its `deliver` line. If it is not set, I am at this PC."*

### 5.8 Cloud sessions

A cloud tile holds a Claude session that runs on claude.ai, not on the deck's PC (in the deck's window its pane is the
session's own page). The PC has no terminal for it, so the phone shows it in its own way:

- **Its row** has the account, a cloud mark (green while the session works), "waiting for you" or "archived", and the
  session's own summary of where it stands.
- **A tap opens a card**, not a terminal: what the session is doing and what it waits for, its model, context and last
  activity, the summary in full, and **Open on claude.ai**, which opens the session's page to read it and answer it.
  **Check now** has the deck read its state again (it reads it about once a minute). **Remove the tile** takes the tile
  away and ends nothing: the session keeps running in the cloud, and New, then Running elsewhere, lists it. The same
  actions are on the tile's press-and-hold sheet.
- **New, then "New <account> cloud session…"** (where the deck may make cloud sessions): type the task, which is its
  first prompt, check the folder on the PC, and press Start. A git folder's repository goes to the cloud with it. The
  tile opens as the short run that makes the session and turns into its card when the session exists. A run that made
  none stays, with what it said, and **retry** on its sheet.
- **Running elsewhere** lists the cloud sessions of your accounts that no tile holds. A tap opens one as a tile at once:
  nothing is killed, so nothing is asked.

---

## 6. Limitations

- **Closing the window ends the sessions** (Windows). On Windows the deck is the sessions' host; there is
  no tray. (The Mac: Cmd+W keeps the deck and its sessions in the Dock; Cmd+Q quits.) Relaunching resumes every Claude session it was hosting, from the transcript, so
  nothing is lost, but a turn in progress is interrupted.
- **A hard kill costs one classic-renderer launch.** Claude Code clears its fullscreen marker only
  on a clean exit. The deck exits its sessions gently (Ctrl+C three times, then a kill after
  2.5 s), but pulling a session in from another window has to kill it, and that session's next
  launch shows the classic renderer once.
- **The usage endpoint is undocumented.** The bars read Anthropic's OAuth usage endpoint, one
  request per account every three minutes, cached on disk, backing off for ten minutes on a rate
  limit. It could change without notice; when it does, the bars go stale rather than the deck
  breaking.
- **Transcript shapes are an implicit contract.** Titles, effort, context fill and the phone's
  text view are read from Claude Code's transcript files. After a Claude Code update,
  `node tools/transcript-probe.js` checks the fields still resolve.
- **No account is the main one** (2026-12-08): the account in a provider's standard place is a row like the others,
  shown and removable (§2.2; docs/PROVIDERS.md).
- **One driver at a time** for a session's size (§5.4). Two phones on the same session would
  fight; the second one should set itself to view only.
- **Phone view: Android Chrome only is tested.** iOS is unverified. The page needs HTTPS for the
  standalone install; over plain HTTP it works as a bookmark.
- **Updating.** The Electron deck from a checkout: `git pull` and restart it. The native Windows deck installs from
  a signed release (`install.ps1`, per user, no admin; an entry in Settings > Apps uninstalls it and keeps your
  settings) and updates itself from the signed releases; the native Mac app installs with `install.sh` from a signed
  zip. Neither is code-signed with a paid certificate, so the first start may show the system's warning.
- **macOS** was first run on a real Mac on 2026-12-17 (§1). **Linux is not supported.**
- **Sessions do not cross machines.** The deck shows the sessions on the computer it runs on.
  The phone is a view of those; it cannot start a session on the phone itself.

---

## 7. Updating and restarting

```
cd <checkout>
git pull
npm install        # only when package.json changed
```

Then close the deck and start it again. On Windows, wait until no `electron` process remains
before starting the new one; the old one takes a while to wind down its sessions, and a second
instance started too early exits at once (single-instance lock), leaving no deck at all. The
phone page tells you when a newer build is being served; if tapping the notice does not take,
clear the site's data once in Chrome and reopen.

## 8. Tests

`node test/phone/run-all.js` runs the phone view's 21 suites in a headless Chromium against a
fake session. Playwright is not a dependency of the repo: `npx playwright install chromium-headless-shell`
once, and `test/phone/where.js` finds it. The suites are the fastest way to check the phone view
after a change without picking up a phone.
