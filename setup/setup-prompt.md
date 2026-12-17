ASK MODE: only when necessary
(The other choice is "ASK MODE: as you go". Change the line above before you start if you want the other one.
"only when necessary": the agent works through the list below on its own, inside the permission block further down,
and stops only for what that block says to ask about and for what only you can do: signing in, clicking in a
browser, an administrator prompt. "as you go": it asks you before each step, as a normal session does.)

# Set up {{PRODUCT}} with {{AGENT}}

This is the setup prompt of {{PRODUCT}}, a deck that holds the terminal sessions of AI coding agents (Claude Code,
Gemini's `agy`, Codex, Grok) as tiles in one window. The deck's installer has done what a script can do; this prompt
has you, {{AGENT}}, do the rest, for the agents I use (the table below) and no others. In plain words, it asks you to:

1. **Look first** and tell me what is there.
2. **Get each of my agents ready**: installed, signed in (I sign in; you open the window for it), and what the deck
   needs for it.
3. **Check the deck's companion files**: the deck's skills for each kind of session, and what they need.
4. **Walk me through Tailscale** (the phone view and remote desks), if I want it.
5. **Do anything else the installer could not do** (listed below under "What the installer did").
6. **Write down what you did** in a report file the installer reads back the next time it runs.

You never delete anything, never change an agent's own settings beyond what this prompt names, never send anything
anywhere, and never run anything as administrator without asking me first.

## What the installer knows

- Deck: {{DECK}}
- System: {{SYSTEM}}
- The deck's state folder (its `settings.json`, `tiles.json`, `running.json`): `{{STATE_DIR}}`
- The deck's program folder (the companion files are copied from here): `{{PROGRAM_DIR}}`
- The report file to write at the end: `{{REPORT_FILE}}`
- The agents I use, as the installer found them:

{{AGENTS}}

<!-- BEGIN CLAUDE -->
- Claude in Chrome wanted: {{CHROME}}
- My Claude accounts:

{{ACCOUNTS}}

<!-- END CLAUDE -->
- What the installer did, and what it could not do:

{{INSTALLER_NOTES}}

{{DRIVER_NOTES}}
<!-- BEGIN REMOTE -->
- I asked for REMOTE CONTROL: reaching my sessions from each agent maker's own app or website. It lets that company's app
  or website steer sessions on this computer; the deck does not need it (it has its own phone page). What the installer
  switched on in the deck, and what is left for you (step 4b):

{{REMOTE}}
<!-- END REMOTE -->

If a value in this section is still a placeholder (a name in double curly braces), no installer filled it in: find
it out yourself where you can and ask me for the rest. The usual places: Windows - state `%APPDATA%\<state name>\local`,
program `%LOCALAPPDATA%\Programs\<program name>` (Flight Deck: `claude-deck-native` and `FlightDeck`, or `ClaudeDeckNative` for
an install made before 2026-12-09; scroDeck: `scrodeck` and `scroDeck`); Mac - state
`~/Library/Application Support/<state name>/local`, program `<the app>/Contents/Resources`. The report goes to
`<state folder>/setup/setup-report.md`.

<!-- BEGIN PERMISSION BLOCK -->
## Permission block (used when ASK MODE is "only when necessary"; edit it to what you are happy with)

Your own program may still ask me before some of these (its sandbox or its approval mode): that is its safety, not this
block's; I answer it. Never switch your program to a mode that skips its asking.

You MAY do these without asking me:
<!-- BEGIN CLAUDE -->
- create the Claude account folders in the list above, and only those;
- write the alias file `~/.claude-code-account-aliases`: first copy an existing one to
  `.claude-code-account-aliases.bak-<date>-<time>` beside it, keep every line it already has, add only what is missing;
- add the Claude keyword functions to my PowerShell profile (Windows) or a `source ~/.claude-code-account-aliases` line
  to `~/.zshrc` (Mac), after copying the file to a `.bak-<date>-<time>` beside it;
- write the Claude account labels into the deck's `settings.json`, while the deck is closed;
- copy the account-move script `userswitch` from the program folder into `~/.local/bin/`; an older copy that is in the
  way is first renamed to `userswitch.bak-<date>-<time>`;
<!-- END CLAUDE -->
- open a new terminal window for me to sign in to one of my agents (or one of its accounts), with that program started
  in it;
<!-- BEGIN SKILLS -->
- only when the deck itself cannot do it (step 3), and only what is MISSING: copy the deck's skills from the program
  folder (the sets named in step 3 for my agents) and `bin/deck-link` and `bin/deck-tile-model` into `~/.local/bin/`;
<!-- END SKILLS -->
- read anything in the program folder and the state folder;
- run checks that change nothing: versions, `where` / `which`, `tailscale status`, `git --version`, `node --version`;
- open web pages in my browser for me to read or click (the Tailscale download page and admin console, an agent's
  sign-in or download page);
- write the report file.
<!-- BEGIN REMOTE -->
- because I asked for remote control: in the deck's `settings.json`, while the deck is closed, add
  `"<provider>:<account id>": "on"` to its `accountRemote` object for a Claude account named after the installer ran
  (and a Gemini one only if the notes say I chose Gemini too) - nothing else, every other line kept; an entry that says
  "off" is mine and stays;
<!-- BEGIN CODEX -->
- run `codex remote-control start` and then `codex remote-control pair` once Codex is signed in (step 4b);
<!-- END CODEX -->
<!-- END REMOTE -->

You MUST ask me first before:
- anything that needs administrator rights (a UAC prompt on Windows; `sudo` or the Mac password): say what it is and
  why, then let me run it or approve it;
- installing any program (an agent, Git for Windows, Node.js, Python, Tailscale, winget, Homebrew) or downloading
  anything to run;
- anything outward: sending, posting or uploading anything, signing up for anything, pushing to any repository, and
  changing anything in a web account - the Tailscale admin console included (there I click; you tell me where);
- anything else that is not in the "You MAY" list.

When a step fails twice, stop and tell me; do not work around it.
<!-- END PERMISSION BLOCK -->

## Rules, in both modes

- Delete nothing. Only ADD in an agent's own folders (`~/.claude*`, `~/.gemini`, `~/.codex`, `~/.grok`): they hold my
  sign-ins and my sessions. A skill that is already there is never written over, nor is a link.
- Never open, show, copy or write a token, password or key, and never open an agent's sign-in file (`.credentials.json`,
  `auth.json` and the like: whether it EXISTS is all you may check). The phone link's `?t=...` part included: tell me
  where to copy it from instead. The report holds none.
- Never start an agent with a flag that skips its asking (`--dangerously-skip-permissions`, `--yolo`, `--always-approve`,
  `--dangerously-bypass-approvals-and-sandbox`, a "bypass" or "auto" permission mode), and never change an agent's
  approval or sandbox settings.
<!-- BEGIN NOCLAUDE -->
- I do not use Claude: create no Claude account folder, no alias file `~/.claude-code-account-aliases`, no Claude keyword
  in my profile, install nothing of Claude's, and do not ask me about Claude accounts or Claude in Chrome.
<!-- END NOCLAUDE -->
<!-- BEGIN CLAUDE -->
- Never edit a Claude account's `settings.json` or `.claude.json`. The standard folder `~/.claude` (Claude Code's own,
  used with no `CLAUDE_CONFIG_DIR`) is an account like any other: its line is `alias claude='claude'`, and its sign-in
  is in `~/.claude.json` in the HOME folder, not inside `~/.claude`. A login that is already there stays as it is: never
  make me sign in again into a new folder for it. A FURTHER account gets its own folder `~/.claude-<name>`; never point a
  `CLAUDE_CONFIG_DIR` at `~/.claude`. Keywords are letters, digits and `_` only (`claude-ts` does not parse; `claudets`
  does); plain `claude` is the standard folder's.
<!-- END CLAUDE -->
- The deck's `settings.json` is changed only while the deck is closed: its `running.json` names a process that is no
  longer running, or there is no `running.json`. If the deck is running, ask me to close it, or tell me where in the
  deck's Settings to do it instead.
- Never `tailscale funnel` (it puts the deck on the open internet); only `tailscale serve`.
- Talk to me in plain words. In "as you go" mode ask one thing at a time.

## The steps

### 1. Look first (changes nothing)
Check and tell me in a short table: each agent in the table above (`<program> --version`); Node.js (`node --version`)
and Python (`python --version`, on a Mac `python3 --version`), which the deck's skills use; Tailscale (installed?
signed in? `tailscale status`); is the deck running. **On a Mac, run `xcode-select -p` first:** while Apple's Command Line
Tools are missing, `python3` and `git` are stand-ins that open Apple's "install the developer tools" dialog - then do
not run them; tell me, and ask before `xcode-select --install`.
<!-- BEGIN CLAUDE -->
For Claude also: Git for Windows on Windows (`C:\Program Files\Git\bin\bash.exe`, or `git --version`); the alias file
and the keywords in it; for each Claude account folder: does it exist, is it signed in (its `.claude.json` has
`oauthAccount.emailAddress`; for the standard folder `~/.claude` that file is `~/.claude.json` in the home folder), and as
whom.
<!-- END CLAUDE -->
Then say what you will do.

### 2. Each of my agents
For each agent in the table, and only those: if it is missing, offer its maker's own installer (ask first; the table
names it). If it is not signed in, open a NEW terminal window with its sign-in for me, tell me what to do there, and
check afterwards (by the file's name only, never its content). Windows:
```
Start-Process powershell.exe -ArgumentList "-NoExit -Command <the command>"
```
Mac:
```
osascript -e 'tell application "Terminal" to do script "<the command>"'
```
<!-- BEGIN CLAUDE -->

**Claude Code** (`claude`). Take the accounts from the list above; if there is none, ask me: the login e-mail, a short
label of two or three letters (vv, ms, ts), and a keyword (`claude` + the label is a good default). For each account:

a. **Folder**: create it if it is missing (`~/.claude-<label>` unless the list names another). The standard folder
   `~/.claude` is Claude Code's own: nothing to make, and its login stays.
b. **Alias file** `~/.claude-code-account-aliases`, one line per keyword, exactly this form (the deck and `userswitch`
   parse it; `$HOME` stays literally `$HOME`):
   ```
   alias claudevv='CLAUDE_CONFIG_DIR="$HOME/.claude-vv" claude'
   ```
   The standard folder's line has no folder: `alias claude='claude'`. A new file starts with these comment lines:
   ```
   # Claude Code account aliases. Read by userswitch (session moves) and the deck (the sidebar).
   # Edited by the deck's Settings > Accounts; hand edits are fine too. One line per keyword:
   #   alias <keyword>='CLAUDE_CONFIG_DIR="$HOME/.claude-<name>" claude'
   # Keywords are [A-Za-z0-9_].
   ```
   A keyword that is already there for ANOTHER folder: ask me.
c. **The keyword in my own terminal.** Windows: one function per account in my PowerShell profile (`$PROFILE`; make
   the file if it is missing), for example
   `function claudevv { $env:CLAUDE_CONFIG_DIR = "$HOME\.claude-vv"; claude @args }`. If PowerShell refuses to run
   profiles (`Get-ExecutionPolicy` says `Restricted`), tell me; changing that is mine to decide. Mac: a
   `source ~/.claude-code-account-aliases` line in `~/.zshrc`. Tell me to open a new terminal for them to work. The
   standard account needs no function: plain `claude` is it.
d. **The label** in the deck's `settings.json` (in the state folder), in its `aliases` object: the login e-mail as
   the key and the label as the value, `"name@example.com": "vv"` (the deck finds the label by the e-mail the account
   is signed in with; before the sign-in, by the keyword - so add `"claudevv": "vv"` too). Keep everything else in
   the file as it is. If the installer already wrote them (see above), only check them.
e. **Signing in**, one account at a time, only for a folder that is not signed in yet: a new window with that
   account's folder set and Claude Code started in it. Windows (the folder in SINGLE quotes: double quotes do not
   survive the hand-over to the new window):
   ```
   Start-Process powershell.exe -ArgumentList "-NoExit -Command `$env:CLAUDE_CONFIG_DIR = '<folder>'; claude"
   ```
   Mac: `osascript -e 'tell application "Terminal" to do script "CLAUDE_CONFIG_DIR=\"<folder>\" claude"'`.
   Then tell me: sign in there with <the e-mail> in the browser it opens (type `/login` if it does not ask), then type
   `/exit`, close the window and tell you. Then check that folder's `.claude.json` (the standard folder's:
   `~/.claude.json`) names that e-mail. If it names
   another one, tell me, and use the e-mail it names as the label's key.
f. **userswitch** (moves a session from one Claude account to another; the deck runs it). The deck looks for
   `~/.local/bin/userswitch` first, then `bin/userswitch` in the program folder. If the program folder has one and
   `~/.local/bin` has none, or an older one (different content): copy it there. If neither has one, say so in the
   report. On Windows it runs under Git for Windows' Git Bash: missing, ask me before installing it
   (`winget install --id Git.Git -e`; it asks for administrator rights itself).
g. **Claude in Chrome**, if wanted (see above): a browser extension cannot be installed by a script. Open its page for
   me - https://chromewebstore.google.com/detail/claude/fcoeoabgfenejglbffodgkkbkcdhcgfn - I click "Add to Chrome" and
   sign in to the extension with the same claude.ai account (and organisation) as the session that uses it. A session
   started with `claude --chrome` uses it; `/chrome` in it shows whether it is connected.
<!-- END CLAUDE -->
<!-- BEGIN GEMINI -->

**Gemini** (`agy`, Google's Antigravity CLI). Installer: Windows `irm https://antigravity.google/cli/install.ps1 | iex`,
Mac `curl -fsSL https://antigravity.google/cli/install.sh | bash`; the deck finds it at `%LOCALAPPDATA%\agy\bin\agy.exe`
(Mac `~/.local/bin/agy`). It keeps its sign-in in the system's credential store, so nobody can see from outside whether
it is signed in: open a window with `agy login` for me if I say I have not signed in yet. Its accounts: the agy found is
the first Gemini row in the deck's Settings > Accounts; another Google account needs its own agy install with its own
home folder (a Gemini row there: its agy, its home folder, its label). Ask me whether I want one; the deck writes the row.
Its tiles start in `~/gemini` when that folder exists, else the home folder.
<!-- END GEMINI -->
<!-- BEGIN CODEX -->

**Codex** (`codex`, OpenAI). Installer: `npm install -g @openai/codex` (with Node.js), or OpenAI's own script: Windows
`irm https://chatgpt.com/codex/install.ps1 | iex`, Mac `curl -fsSL https://chatgpt.com/codex/install.sh | sh`. On Windows
this deck finds Codex where npm puts it (`%APPDATA%\npm\node_modules\@openai\codex\...`), not yet where OpenAI's script
puts it (`%LOCALAPPDATA%\Programs\OpenAI\Codex\bin`): if it is only there, say so in the report. Signed in = the file
`auth.json` exists in `~/.codex` (or in `CODEX_HOME`): check the name only; or run `codex login status`. Not signed in:
a window with `codex login` for me. One install, no account rows. Its tiles start in `~/codex` when that folder exists;
what a Codex session may write or reach is Codex's own configuration (the deck's Settings > Providers > Codex can name
a profile).
<!-- END CODEX -->
<!-- BEGIN GROK -->

**Grok** (`grok`, xAI's Grok Build). Installer: Windows `irm https://x.ai/cli/install.ps1 | iex`, Mac
`curl -fsSL https://x.ai/cli/install.sh | bash`; the deck finds it at `~/.grok/bin/grok` (or under `GROK_HOME`). Signed in
= the file `auth.json` exists in `~/.grok`: check the name only, never open it. Not signed in: a window with `grok login`
for me. One install, no account rows. Grok reads Claude's settings, skills, rules, MCP servers and hooks unless its
`~/.grok/config.toml` says `[claude_compat]` `imported = true` and `[compat.claude]` `skills`, `rules`, `agents`, `mcps`,
`hooks` and `sessions` = false; while Claude's settings exist without those lines the deck starts no Grok tile. The
installer's notes above say whether it wrote them; if it did not, show me the lines and ask before you add them (keep
every line the file has, back it up first). On Windows Grok has no sandbox: its ask mode is the fence. Its tiles start in
`~/grok`, never in the home folder.
<!-- END GROK -->

### 3. The companion files
<!-- BEGIN SKILLS -->
- **The deck's skills.** What the deck's menus and prompts ask a session to run. They are in the program folder, one set
  for each kind of session:
<!-- BEGIN CLAUDE -->
  - Claude (`skills/`, for each account): `prep-compact` (the tile menu's Prepare for compaction), `end-session` (its End
    session), `ask-page` (questions for me on a page, in the deck's asks tile), `deck-link` (two connected sessions
    message each other), `deck-tile-model` (a session changes its own tile's model or effort), `deck-triggers` (a session
    raises a trigger another one waits for).
<!-- END CLAUDE -->
<!-- BEGIN GEMINI -->
  - Gemini (`skills-gemini/`, into `~/.gemini/config/skills/`): the same as Claude's without `deck-tile-model`.
<!-- END GEMINI -->
<!-- BEGIN CODEX -->
  - Codex (`skills-codex/`, into `~/.codex/skills/`): `prep-compact`, `end-session`, `ask-page`, `deck-triggers`.
<!-- END CODEX -->
  - Two commands some of them run, `bin/deck-link` and `bin/deck-tile-model`, for `~/.local/bin`.

  **The deck installs them itself, and then keeps them up to date: ask me to do that.** In the deck: Settings ->
  Providers -> **Deck skills** -> **Install the missing ones**. The line above the button says how many are installed for
  each kind of session; the answer names what it left alone. It never writes over a skill that is there and is not the
  deck's own copy, nor over a link, and deletes nothing. Do it after the accounts are set up (step 2).
  - Named as "not the deck's copy": either I have a skill of my own by that name (leave it), or it is an older copy made
    by hand, which no update reaches. Show me the difference and ask; if I say so, move that folder OUT of the skills
    folder, to `skills-old/<name>-<date>` beside it, and I press the button again.
  - Only if the deck cannot be started, or its Settings has no "Deck skills" (a deck of an earlier build; the Mac app has
    it too): copy what is MISSING yourself, and say in the report that those copies were made by hand:
    the deck takes them for mine and does not update them.
- **What the skills need.** `deck-link`, `deck-tile-model` and `deck-triggers` need Node.js (`node --version`), `ask-page`
  Python 3.9 or newer (`python --version`; on Windows a `python` that opens the Microsoft Store is none; on a Mac see
  `xcode-select -p` in step 1). Missing: say so, and ask before installing it. Node.js: the installer from
  https://nodejs.org (LTS) - on a Mac its `.pkg` asks for the Mac password, on Windows it asks for administrator rights -
  or, on a Mac with Homebrew, `brew install node` (Homebrew itself asks for the password when it is installed); on
  Windows also `winget install OpenJS.NodeJS.LTS`. Python: https://www.python.org/downloads/, or on a Mac the Command
  Line Tools' `python3`.
<!-- END SKILLS -->
<!-- BEGIN GROK -->
- Grok (`skills-grok/`, into `~/.grok/skills/`): `ask-page`, `deck-triggers`. Only the deck's button installs them
  (Settings -> Providers -> Deck skills -> Install the missing ones), only where Grok is found; never copy them by hand.
<!-- END GROK -->
- On the native deck, say this in the report too: it tells every session it starts its state folder
  (`CLAUDE_DECK_USERDATA`), but a session run outside the deck writes its triggers elsewhere unless that variable is set;
  do not set it without asking me.

### 4. Tailscale (only for the phone view and remote desks)
If it is installed and signed in, say so and go on. If not:
- Ask whether I want the phone view or a remote desk at all. If not, skip this step and say so in the report.
- Install: see "What the installer did" first. Otherwise Windows: https://tailscale.com/download/windows (its
  installer asks for administrator rights - mine to approve); Mac: https://tailscale.com/download/mac.
- Sign in: the Tailscale icon (or `tailscale up`); I sign in in the browser.
- In the Tailscale admin console (I click, you say where): https://login.tailscale.com/admin/dns - MagicDNS on,
  HTTPS Certificates on.
- In the deck: Settings -> Phone: serve the phone view, bind "localhost only", keep the port it shows.
- The front door: `tailscale serve --bg https / http://localhost:<that port>` (Windows: in an administrator terminal -
  ask me). Never `tailscale funnel`.
- The phone link is the `https://<pc>.<tailnet>.ts.net` host from `tailscale serve status` plus the `?t=...` token
  from the deck's Settings -> Phone -> Link: tell me to copy it from there. On the phone: install Tailscale, sign in
  to the same tailnet, open the link.

<!-- BEGIN REMOTE -->
### 4b. Remote control (I asked for it)
Reaching my sessions from each maker's own app or website. The deck starts a session of an account with remote control
on when its `settings.json` says `accountRemote` `"<provider>:<account id>": "on"` (the deck's own per-account option):
no agent's own settings change. Do only what is listed for my agents, and tell me how to undo each part.
<!-- BEGIN CLAUDE -->
- Claude Code: check the deck's `accountRemote` has `"claude:<id>": "on"` for each of my Claude accounts (the id is its
  shortest keyword); add one for an account named after the installer ran (the permission block). It needs a claude.ai
  sign-in on a Pro, Max, Ultra, Team or Enterprise plan, not an API key; such a session then shows in claude.ai/code and
  the Claude app, and may ask once to confirm. Undo: the account's option in the deck's Settings.
<!-- END CLAUDE -->
<!-- BEGIN GEMINI -->
- Gemini: Google allows about ten linked Gemini sessions per account, so it is better chosen per tile; the installer
  switched it on for all of them only if the notes above say I chose Gemini too (then also `agy.remoteControl`). Undo: the
  account's option in the deck's Settings, or Settings > Providers > Gemini.
<!-- END GEMINI -->
<!-- BEGIN CODEX -->
- Codex (experimental in its own help): after its sign-in, run `codex remote-control start`, then
  `codex remote-control pair`. The pairing code it prints is a short-lived secret: show it to me ONCE in your answer, and
  write it into no file and not into the report. I enter it where ChatGPT's app asks for it. Its docs do not say the
  daemon starts again by itself, so tell me: after a restart of the computer, `codex remote-control start` again. Add no
  start-up task. Undo: `codex remote-control stop`.
<!-- END CODEX -->
<!-- BEGIN GROK -->
- Grok: it has no setting for it: `/remote` typed inside a Grok session, from Grok Build 2.0 on. Check `grok --version`;
  an older one needs `grok update` first. Tell me; do not type it into a session yourself.
<!-- END GROK -->

<!-- END REMOTE -->
### 5. Anything else
Whatever "What the installer did" lists as not done, and anything you found in step 1 that stops the deck working.

### 6. The report
Write the report file (make its folder if needed), replacing an older one, in exactly this shape - the installer
reads the STATUS line and the "For you to do" list back:
```
# {{PRODUCT}} setup report
STATUS: done            (or: partial, or: stopped)
WRITTEN: <date and time>
ASK MODE: <the mode you ran in>
AGENT: <you>

## Done
- <one line per thing done>

## Not done
- <one line per thing not done, and why>

## For you to do
- <one line per thing only I can do, or "nothing">
```
No tokens, passwords or keys in it. Then tell me the same in a few lines: how to start the deck, which agents are ready,
and where the report is.
<!-- BEGIN CLAUDE -->
Name my Claude keywords too.
<!-- END CLAUDE -->
