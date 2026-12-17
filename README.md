# Flight Deck

*The program this repository builds is named scroDeck: `scroDeck.exe`, `scroDeck.app`, and its folders.*

**Already have an AI coding agent (Claude Code, Codex, Gemini's `agy` or Grok)? Paste this into it:**

> Install scroDeck for me and set it up. On Windows run this from any shell: `powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/scroton/flight-deck/main/install.ps1))) -Unattended -Agents YOU"`; on a Mac: `curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh -s -- --unattended --agents YOU`. Put in place of YOU the agent you are (claude, gemini, codex or grok), then a comma and any other of them I use. It asks nothing; at the end it prints the path of a setup prompt: read that file and do what it says, and ask me only what it tells you to ask.

**Or by hand, in one command** (a few questions; nothing needs administrator rights):

```powershell
irm https://raw.githubusercontent.com/scroton/flight-deck/main/install.ps1 | iex        # Windows PowerShell
```
```bash
curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh    # macOS Terminal
```

It takes the newest release, checks the zip's sha256 against the release's `SHA256SUMS` before unpacking anything,
installs for you alone, then asks which agents you use: each missing one is offered its maker's own installer, and one
of them does the rest of the setup (the sign-ins - yours to click - and the deck's skills). You never need Claude Code
if you use another agent. On a Mac the app goes to `~/Applications` (not the Finder sidebar's Applications): open it
there or with Spotlight.

Near the end the setup asks whether you also want to reach your sessions from the AI's own app or website (default no;
`-RemoteControl yes` / `--remote-control yes`). It lets that company's app or website steer sessions on this computer; the
deck does not need it, because it has its own phone page. A yes changes only the deck's own per-account setting (for
Gemini only with a second yes: Google allows about ten linked sessions per account); Codex's pairing and Grok's `/remote`
(Grok Build 2.0 on) are shown to you, not done behind your back.

**A vibe-coded deck for AI coding agents.** One window holds many terminal sessions - Claude Code, Codex, Gemini's
`agy`, Grok and plain shells - as tiles in a sidebar and panes in a grid: see which session is working and which one
waits for you; resume, arrange and group them; drive the same deck from a second PC or a phone. An agent's tiles are
offered when its program is installed.

> Flight Deck is an independent project. It is **not made by, endorsed by or affiliated with Anthropic, Google,
> OpenAI or xAI.** "Claude", "Claude Code", "Gemini", "Antigravity", "Codex" and "Grok" are their makers' names for
> their products. Flight Deck runs the programs you installed, under your own sign-in.

This repository is the **native** deck: a C++ core shared by a Win32 / Direct2D shell (Windows) and a Swift / AppKit
shell (macOS, new). Expect rough edges.

| Part | What | State |
|---|---|---|
| `core/` | the deck itself: the terminal engine (a port of xterm.js, tested cell by cell against headless xterm), session rules, layout, the phone / remote-desk server - pure C++17, no OS headers | tested on Windows and macOS |
| `windows/` | `scroDeck.exe`: the Windows shell (Win32, Direct2D, DirectWrite, ConPTY), local or remote mode | in daily use |
| `mac/` | the macOS shell (Swift, AppKit) over the same core | built, tested and driven by script in CI; new to real Macs: what is missing is in `mac/PARITY.md` |
| `renderer/`, `lib/layout.js` | the web pages the deck serves to a phone and to a browser desk | |
| `assets/` | the icon and the bundled console fonts (OFL) | |

## Needs

- **One AI coding agent or more**, installed and signed in: Claude Code (`claude`), Codex (`codex`), Gemini's
  Antigravity CLI (`agy`) or Grok Build (`grok`). The setup offers each one's own installer.
- Windows 10 / 11 (x64) for the Windows shell; the WebView2 runtime (part of Windows 11) for the ask and cloud panes.
- To build: the WinLibs MinGW-w64 g++ on Windows (`winget install BrechtSanders.WinLibs.POSIX.UCRT`); Xcode's clang
  and Swift on a Mac. Node.js only to fetch the two xterm.js files the served pages use (`npm install`).

## Build and test (Windows)

```
npm install                                         # @xterm/xterm + its fit and unicode11 addons: what the served pages load
powershell -File windows/build.ps1                  # -> windows/build/scroDeck.exe
powershell -File core/test/build.ps1                # the model: layout, hibernation, prompts, triggers
powershell -File core/test/vt/build.ps1             # the terminal engine against xterm.js's own grids
powershell -File core/test/proto/build.ps1          # the frame codec
powershell -File core/test/input/build.ps1          # keys and mouse
powershell -File core/test/session/build.ps1        # session rules
powershell -File core/test/deck/build.ps1           # the deck on fake seams: Windows paths, then --posix
powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/shell.ps1    # the exe itself, headless (--shot)
```

## Build (Mac)

The Command Line Tools are enough (macOS 13 or later):

```
npm install
cd mac && swift build -c release && tools/make-app.sh      # -> ~/Applications/scroDeck.app
tools/make-release.sh                                      # or: one app for Apple silicon and Intel, zipped
```

An app built on the Mac that uses it opens at once. One that was downloaded or copied from another Mac has to be allowed once in
System Settings, because it has no paid Apple signature: `mac/INSTALL.md`. The core suites run with clang++:
`.github/workflows/mac.yml` is the recipe, and started by hand with `release` it builds the zip.

## Using it

`scroDeck.exe --local` makes this PC's deck; with no argument the first run asks "this PC, or another deck's
link". Its state lives in `%APPDATA%\scrodeck\` and nowhere else (on a Mac `~/Library/Application Support/scrodeck`). `windows/README.md` is the long form.

**The first run** (`setup.ps1` in the install folder, or the app's `Contents/Resources/setup/open-setup-session.sh`;
the one command runs it): which agents you use, then one of them sets up the rest from `setup/setup-prompt.md`.

**Claude accounts** (Claude users only). The deck finds your Claude Code accounts from an alias file
(`~/.claude-code-account-aliases`, lines like `alias claudework="CLAUDE_CONFIG_DIR=~/.claude-work claude"`); with none,
your one default account. Give each account a short label in Settings.

**Gemini, Codex and Grok.** Settings, Providers: which programs the deck offers, their accounts and colours. What a Codex
session may write or reach is Codex's own configuration (name a profile there if you use one). Grok reads Claude Code's
settings unless its `~/.grok/config.toml` has `[claude_compat] imported = true` and `[compat.claude]` all false (the
setup writes them with your yes); on Windows Grok has no sandbox, so the deck starts it in ask mode.

**The words the deck types** (Pause, Resume, Prepare for compaction, ...) can be your own: the deck puts its texts in
`prompts/defaults` beside its state; copy one up a level and edit it. Settings, Providers, Deck skills installs the skills some
of them ask a session to run; a skill of your own is never touched.

**The remote desk and the phone** are off until you switch them on (Settings, Phone). They serve your terminals over
the network, guarded by a token in the link. Use them over **Tailscale only** (the default, "Listen on: Tailscale");
never expose the port to the internet and never put it behind `tailscale funnel`.

## Off by default, and why

| Setting | Default | What it does |
|---|---|---|
| Live usage bars (Settings, Usage) | **off** | reads your Claude Code sign-in to fetch your usage from Anthropic; **not an official API**. Off, the deck reads no token and the usage bars stay empty |
| Cloud session list (Settings, Usage) | **off** | reads your Claude Code sign-in to list your cloud sessions; **not an official API**. Off, the deck reads no token and lists none |
| Auditor auto-send | **off** | an auditor session writes prompts for its child sessions; each waits on the child's tile for your one-click Send. You delegate the writing and approve every prompt |
| Phone / remote-desk server | off | see above |

There is no "move every session to another account" in this build (nor its button on the browser desk or the phone), and the deck never types into a session on its
own after a usage-limit notice. One session can be moved to another of your accounts by hand, from its tile menu.

## Updates

The exe checks this repository's GitHub releases (palette: Check for updates). A release is taken only when its
`SHA256SUMS.asc` is signed by the key in `KEYS` (fingerprint `29B24E6B7B4292A358EF2530F9EB954F459F2B02`,
"scroDeck releases"), and the downloaded exe's SHA-256 is the one that list names. Check a download yourself:

```
gpg --import KEYS
gpg --verify SHA256SUMS.asc SHA256SUMS
sha256sum -c SHA256SUMS
```

## Contributing, security, licence

`CONTRIBUTING.md`, `SECURITY.md`. MIT (`LICENSE`); third-party parts keep their own licences, listed there.
