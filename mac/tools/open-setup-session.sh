#!/usr/bin/env bash
# mac/tools/open-setup-session.sh - the Mac's first run of Flight Deck: which AI coding agents you use, each one made
# ready as far as a script can, then "set up the rest" by the agent you pick, in Terminal. The same shape as
# windows/package/setup.ps1. NO admin: nothing here asks for a password; a step of the session that needs one asks you.
# Its plain-bash part runs under Git Bash in windows/test/setup-any-ai.ps1 and windows/package/test-package.ps1
# (--dry-run, a temp HOME); every osascript dialog and the Terminal hand-over need a real Mac. bash 3.2 (macOS) only:
# no associative arrays, no ${x,,}.
#
#   "~/Applications/Flight Deck.app/Contents/Resources/setup/open-setup-session.sh" [--dry-run | --unattended]
#   (make-app.sh puts it there, with setup-prompt.md beside it; install.sh runs it; from a checkout: mac/tools/)
#
#   1. WHICH AGENTS: claude (Claude Code), gemini (agy, Google's Antigravity CLI), codex (Codex), grok (Grok Build),
#      each with where it was found (where the deck looks: core/deck/platform.cpp) and whether it is signed in (a file's
#      NAME only, never its content). Only the ones chosen are touched from here on.
#   2. CLAUDE'S ACCOUNTS, only for a Claude Code user and only when the state folder has no settings.json: the ones in
#      ~/.claude-code-account-aliases are offered (label guessed from the folder, ~/.claude-ms -> ms; e-mail from the
#      folder's .claude.json), else asked for in dialogs. Written as settings.json { "aliases": { ... } }. Without Claude
#      Code: settings.json { "accountsSeeded": true }, so the deck does not write Claude's alias file. Not while the deck
#      runs (its running.json names a live process).
#   3. EACH AGENT CHOSEN: missing = its maker's own installer, shown, then run here on a yes (per user, no admin); Grok:
#      [claude_compat] imported = true and [compat.claude] all false in its config.toml, once, with a yes, every line kept.
#   3b. (optional, default NO, unattended = no) your sessions from the makers' own apps or websites: a yes writes only the
#      deck's own settings.json (accountRemote, agy.remoteControl), while it is closed; no agent's own settings change.
#   4. which agent runs the rest; Claude in Chrome (only when that is Claude Code); the ask mode.
#   5. the prompt, filled in: <state>/setup/setup-prompt.md (the session writes <state>/setup/setup-report.md).
#   6. the agent's own command line in an editable dialog, then Terminal opens and runs it (osascript `do script`:
#      Terminal is the one window meant to be seen - it is your session). Or "paste": the file's path and the line to
#      paste into a session you open yourself (an agent that ran this reads it itself).
# Answers without dialogs (a test, or an unattended run): SETUP_AGENTS="claude,codex"|none  SETUP_DRIVER=<agent>
#   SETUP_INSTALL_CLAUDE|_GEMINI|_CODEX|_GROK=yes|no  SETUP_GROK_CONFIG=yes|no  SETUP_USE_FOUND=yes|no
#   SETUP_REMOTE_CONTROL=yes|no  SETUP_REMOTE_CONTROL_GEMINI=yes|no (both default no)
#   SETUP_ACCOUNTS="e-mail|label;..."  SETUP_CHROME=yes|no  SETUP_ASK_MODE=necessary|as-you-go  SETUP_SESSION=terminal|paste|later
#   SETUP_COMMAND=<command line>  SETUP_CLAUDE|SETUP_AGY|SETUP_CODEX|SETUP_GROK=<path>|none (where that agent is).
# --dry-run: nothing is opened, installed or started; every unanswered question takes its default; the files are written
# into a temp folder of its own (STATE_DIR names another) and the plan printed; Grok's config.toml is not changed (what it
# would become goes beside the prompt). --dry-run --unattended: a preview of the unattended run. --unattended: every unanswered question takes its default, no dialog, no Terminal ("paste"),
# installs run. STATE_DIR / PROGRAM_DIR override the folders (default ~/Library/Application Support/claude-deck-native/local
# and the folder above this script).
set -euo pipefail
DRY=0; UNATT=0
for a in "$@"; do case "$a" in --dry-run) DRY=1;; --unattended) UNATT=1;; esac; done   # (both: a preview of the unattended run)
if [ "$(uname -s)" != Darwin ] && [ "$DRY" = 0 ]; then echo "open-setup-session: macOS only (or --dry-run)" >&2; exit 1; fi
QUIET=0; [ "$DRY" = 1 ] || [ "$UNATT" = 1 ] && QUIET=1            # no dialogs: every question takes its default
PRODUCT='Flight Deck'
CHROME_URL='https://chromewebstore.google.com/detail/claude/fcoeoabgfenejglbffodgkkbkcdhcgfn'
HERE="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$HERE/setup-prompt.md"
[ -f "$TEMPLATE" ] || TEMPLATE="$HERE/../../setup/setup-prompt.md"        # run from a checkout (mac/tools)
[ -f "$TEMPLATE" ] || { echo "open-setup-session: no setup-prompt.md beside it" >&2; exit 1; }
STATE="${STATE_DIR:-$HOME/Library/Application Support/claude-deck-native/local}"
if [ "$DRY" = 1 ] && [ -z "${STATE_DIR:-}" ]; then      # a dry run writes only into a folder of its own
  REAL_STATE="$STATE"; STATE="$(mktemp -d "${TMPDIR:-/tmp}/deck-setup-dry.XXXXXX")"
  echo "(dry run: the files go to $STATE, not to $REAL_STATE; Grok's config.toml is not changed: its result goes beside them)"
fi
PROGRAM="${PROGRAM_DIR:-$(cd "$HERE/.." && pwd)}"
SETUP="$STATE/setup"; REPORT="$SETUP/setup-report.md"; PROMPT="$SETUP/setup-prompt.md"
SETTINGS="$STATE/settings.json"
GROK_DIR="${GROK_HOME:-$HOME/.grok}"; CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
mkdir -p "$SETUP"
NOTES=""
note() { NOTES="$NOTES- $1
"; }
say() { printf '%s\n' "$*"; }

# ---- dialogs (osascript), or the SETUP_* answer, or (--dry-run / --unattended) the default
dialog_text() {   # question default -> the text typed ("" on Cancel)
  osascript - "$1" "$2" <<'AS' 2>/dev/null || true
on run argv
  set r to display dialog (item 1 of argv) default answer (item 2 of argv) with title "Flight Deck setup"
  return text returned of r
end run
AS
}
dialog_buttons() { # question button... (at most 3; the last is the default) -> the button clicked
  osascript - "$@" <<'AS' 2>/dev/null || true
on run argv
  set bs to items 2 thru -1 of argv
  set r to display dialog (item 1 of argv) buttons bs default button (count of bs) with title "Flight Deck setup"
  return button returned of r
end run
AS
}
dialog_list() {    # question default-items(comma) item... -> the items chosen, comma-separated ("" on Cancel)
  osascript - "$@" <<'AS' 2>/dev/null || true
on run argv
  set AppleScript's text item delimiters to ","
  set defs to text items of (item 2 of argv)
  set r to choose from list (items 3 thru -1 of argv) with prompt (item 1 of argv) default items defs with multiple selections allowed and empty selection allowed
  if r is false then return ""
  return r as text
end run
AS
}
answer() {        # given default question button-for-each-choice... ; choices map in order: "value=Button"
  local given="$1" def="$2" q="$3"; shift 3
  if [ -n "$given" ]; then printf '%s' "$given"; return; fi
  if [ "$QUIET" = 1 ]; then printf '%s' "$def"; return; fi
  local buttons=() pair
  for pair in "$@"; do buttons+=("${pair#*=}"); done
  local hit; hit="$(dialog_buttons "$q" "${buttons[@]}")"
  for pair in "$@"; do [ "${pair#*=}" = "$hit" ] && { printf '%s' "${pair%%=*}"; return; }; done
  printf '%s' "$def"
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
RE_LABEL='^[A-Za-z0-9]{1,8}$'
RE_KEYWORD='^[A-Za-z0-9_]+$'
RE_EMAIL='^[^[:space:]"\\|]+@[^[:space:]"\\|]+$'

# ---- the four agents
AGENT_IDS="claude gemini codex grok"
a_name() { case "$1" in claude) echo 'Claude Code';; gemini) echo 'Gemini';; codex) echo 'Codex';; grok) echo 'Grok';; esac; }
a_maker() { case "$1" in claude) echo 'Anthropic';; gemini) echo 'Google';; codex) echo 'OpenAI';; grok) echo 'xAI';; esac; }
a_prog() { case "$1" in gemini) echo 'agy';; *) echo "$1";; esac; }
a_login() { case "$1" in claude) echo 'claude';; *) echo "$(a_prog "$1") login";; esac; }
a_installer() { case "$1" in
  claude) echo 'curl -fsSL https://claude.ai/install.sh | bash';;
  gemini) echo 'curl -fsSL https://antigravity.google/cli/install.sh | bash';;
  codex) echo 'curl -fsSL https://chatgpt.com/codex/install.sh | sh';;
  grok) echo 'curl -fsSL https://x.ai/cli/install.sh | bash';; esac; }
a_id() {          # a name as typed -> its id ("" = not one of the four)
  case "$(lower "$1")" in claude|claudecode|anthropic) echo claude;; gemini|agy|antigravity|google) echo gemini;;
    codex|openai) echo codex;; grok|grokbuild|xai) echo grok;; *) echo '';; esac; }
a_given() { case "$1" in claude) echo "${SETUP_CLAUDE:-}";; gemini) echo "${SETUP_AGY:-}";; codex) echo "${SETUP_CODEX:-}";; grok) echo "${SETUP_GROK:-}";; esac; }
a_install_answer() { case "$1" in claude) echo "${SETUP_INSTALL_CLAUDE:-}";; gemini) echo "${SETUP_INSTALL_GEMINI:-}";; codex) echo "${SETUP_INSTALL_CODEX:-}";; grok) echo "${SETUP_INSTALL_GROK:-}";; esac; }
find_agent() {    # id -> the path found ("" = not found); where the deck looks first
  local g; g="$(a_given "$1")"
  if [ -n "$g" ]; then [ "$g" != none ] && [ -e "$g" ] && printf '%s' "$g"; return 0; fi
  local p
  case "$1" in
    claude) for p in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude "$HOME/.npm-global/bin/claude"; do [ -x "$p" ] && { printf '%s' "$p"; return 0; }; done;;
    gemini) p="$HOME/.local/bin/agy"; [ -x "$p" ] && { printf '%s' "$p"; return 0; };;
    codex) for p in "$HOME/.local/bin/codex" /opt/homebrew/bin/codex /usr/local/bin/codex; do [ -x "$p" ] && { printf '%s' "$p"; return 0; }; done;;
    grok) p="$GROK_DIR/bin/grok"; [ -x "$p" ] && { printf '%s' "$p"; return 0; };;
  esac
  command -v "$(a_prog "$1")" 2>/dev/null || true
}
email_of() {      # a Claude account folder's signed-in e-mail. The standard folder's state file is ~/.claude.json in the
                  # HOME folder (Claude Code keeps it there while CLAUDE_CONFIG_DIR is unset); a named folder's is inside it
  local f="$1/.claude.json"; [ "$1" = "$HOME/.claude" ] && f="$HOME/.claude.json"
  grep -o '"emailAddress"[[:space:]]*:[[:space:]]*"[^"]*"' "$f" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)"$/\1/' || true
}
signed_in() {     # id -> what is known; by file NAMES only, never a credential's content
  case "$1" in
    claude) local m="" d e
      for d in "$HOME/.claude" $(sed -n 's/.*CLAUDE_CONFIG_DIR="\([^"]*\)".*/\1/p' "$HOME/.claude-code-account-aliases" 2>/dev/null | sed "s#^\\\$HOME#$HOME#; s#^~#$HOME#"); do
        e="$(email_of "$d")"
        [ -n "$e" ] && case ",$m," in *",$e,"*) ;; *) m="$m${m:+, }$e";; esac
      done
      if [ -n "$m" ]; then echo "yes: $m"; else echo 'not yet'; fi;;
    gemini) echo 'cannot tell (agy keeps it in the system'"'"'s credential store): it asks at its first start';;
    codex) if [ -e "$CODEX_DIR/auth.json" ]; then echo 'yes (its auth.json is there)'; else echo 'not yet (or kept in the Keychain)'; fi;;
    grok) if [ -e "$GROK_DIR/auth.json" ]; then echo 'yes (its auth.json is there)'; elif [ -n "${XAI_API_KEY:-}" ]; then echo 'yes (an API key in XAI_API_KEY)'; else echo 'not yet'; fi;;
  esac
}

say "$PRODUCT - setup"
say "  state folder  $STATE"
if [ -f "$REPORT" ]; then
  st="$(sed -n 's/^STATUS:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$REPORT" | head -1)"
  say "  an earlier setup session reported: STATUS ${st:-(none)}  ($REPORT)"
  awk '/^## For you to do/{on=1;next} /^## /{on=0} on && NF {print "    " $0}' "$REPORT"
fi

# ---- 0. an Electron deck on this Mac: its tiles and settings can come over ONCE (0.9.2; import-from-electron.sh). Asked
#         before anything is written into this deck's folder, because the import never replaces a file that is there.
#         Only when that deck has tiles and this one has neither tiles nor settings. SETUP_IMPORT=yes|no answers it;
#         unattended and in a preview the answer is no. (bash 3.2: the question is a variable, no apostrophe in "$( ... )".)
ELECTRON_STATE="${SETUP_ELECTRON_STATE:-$HOME/Library/Application Support/claude-deck}"
IMPORT_SH="$HERE/../bin/import-from-electron.sh"
[ -f "$IMPORT_SH" ] || IMPORT_SH="$HERE/import-from-electron.sh"          # run from a checkout (mac/tools)
IMPORT_TO="${REAL_STATE:-$STATE}"                                          # (a dry run writes elsewhere; the command names the real folder)
if [ -f "$ELECTRON_STATE/tiles.json" ] && [ ! -f "$IMPORT_TO/tiles.json" ] && [ ! -f "$IMPORT_TO/settings.json" ] && [ -f "$IMPORT_SH" ]; then
  say ""; say "0. An Electron deck has tiles and settings on this Mac: $ELECTRON_STATE"
  say "  yes = stop here and bring them over first (a copy: nothing is changed in that folder)"
  say "  no  = start this deck fresh"
  IMPORT_Q='An Electron deck has tiles and settings on this Mac. Bring them over to this deck first? It is a copy: the Electron deck keeps its own.'
  IMPORT_HOW="$(answer "${SETUP_IMPORT:-}" no "$IMPORT_Q" "yes=Bring them over" "no=Start fresh")"
  if [ "$IMPORT_HOW" = yes ]; then
    say ""; say "import first: quit BOTH decks (wait until the Electron deck is gone from the Dock), then in Terminal:"
    say "  \"$IMPORT_SH\" --source \"$ELECTRON_STATE\" --destination \"$IMPORT_TO\" --dry-run"
    say "  (a preview; without --dry-run it copies. mac/INSTALL.md has the rules.) Then run this setup again:"
    say "  \"$HERE/open-setup-session.sh\""
    say "setup: stopped for the import (nothing was set up)"
    exit 0
  fi
  say "  import -> no: this deck starts fresh"
fi

# ---- 1. which agents
say ""; say "1. Which AI coding agents do you use? The deck runs each one in tiles of its own."
FOUND_LIST=""; LIST_TEXT=""
for id in $AGENT_IDS; do
  p="$(find_agent "$id")"
  eval "FOUND_$id=\"\$p\""
  if [ -n "$p" ]; then where="found  $p"; else where="not found"; fi
  line="$id  $(a_name "$id") ($(a_maker "$id"): $(a_prog "$id"))  $where"
  say "  $line"; LIST_TEXT="$LIST_TEXT$line
"
  if [ -n "$p" ]; then FOUND_LIST="$FOUND_LIST${FOUND_LIST:+,}$id"; say "      signed in: $(signed_in "$id")"; fi
done
DEF="$FOUND_LIST"
CLAUDE_ASKED="${SETUP_ACCOUNTS:-}${SETUP_USE_FOUND:-}"; [ "${SETUP_CHROME:-}" = yes ] && CLAUDE_ASKED=1; [ "${SETUP_INSTALL_CLAUDE:-}" = yes ] && CLAUDE_ASKED=1
if [ -n "$CLAUDE_ASKED" ]; then case ",$DEF," in *,claude,*) ;; *) DEF="claude${DEF:+,}$DEF";; esac; fi
[ -n "$DEF" ] || DEF=claude
ANS="${SETUP_AGENTS:-}"
if [ -z "$ANS" ]; then
  if [ "$QUIET" = 1 ]; then ANS="$DEF"; say "  agents -> $DEF (default)"
  else
    ANS="$(dialog_list "Which AI coding agents do you use? (found: ${FOUND_LIST:-none})" "$DEF" claude gemini codex grok)"
    [ -n "$ANS" ] || ANS=none
  fi
fi
CHOSEN=""
if [ "$(lower "$ANS")" != none ]; then
  for w in $(printf '%s' "$ANS" | tr ',;' '  '); do
    id="$(a_id "$w")"
    [ -n "$id" ] || { say "  not an agent the deck runs: $w (claude, gemini, codex, grok)"; exit 2; }
    case " $CHOSEN " in *" $id "*) ;; *) CHOSEN="$CHOSEN${CHOSEN:+ }$id";; esac
  done
fi
uses() { case " $CHOSEN " in *" $1 "*) return 0;; esac; return 1; }
if [ -n "$CHOSEN" ]; then say "  you use: $CHOSEN"; else say "  no agent: the deck still runs plain terminals."; note "No agent was chosen in the installer: ask me which ones I use."; fi

# ---- 2. Claude's accounts (only for a Claude Code user)
ROWS=""; KEYS=","; LABELS=""; LABELLED=0
add_label() { case "$KEYS" in *",$1,"*) return;; esac; KEYS="$KEYS$1,"; LABELS="$LABELS${LABELS:+, }\"$1\": \"$2\""; }
KWLIST=""
add_account() {   # e-mail label folder keyword
  ROWS="$ROWS| $2 | $4 | $3 | ${1:-(ask me)} |
"
  [ -n "$1" ] && add_label "$1" "$2"
  add_label "$4" "$2"
  LABELLED=$((LABELLED + 1)); KWLIST="$KWLIST${KWLIST:+,}$4"
}
deck_runs() {
  [ -f "$STATE/running.json" ] || return 1
  local pid; pid="$(sed -n 's/.*"pid"[[:space:]]*:[[:space:]]*\([0-9]\{1,\}\).*/\1/p' "$STATE/running.json" | head -1)"
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
if ! uses claude; then
  if [ ! -f "$SETTINGS" ] && ! deck_runs; then
    printf '{\n  "accountsSeeded": true\n}\n' > "$SETTINGS.writing" && mv "$SETTINGS.writing" "$SETTINGS"
    say ""; say "2. No Claude Code: nothing of Claude's is set up (the deck is told not to make Claude's alias file: $SETTINGS)."
  fi
elif [ -f "$SETTINGS" ]; then
  say ""; say "2. Claude accounts: the deck has settings already ($SETTINGS) - left as they are."
  note "The deck had settings already ($SETTINGS): the installer changed no account label. Check them (Claude Code, d)."
else
  say ""; say "2. Claude accounts: the deck has no settings yet. Your Claude accounts and their short labels come first."
  FOUND=()          # "keyword|folder|e-mail|label", one per folder, its shortest keyword
  ALIASES="$HOME/.claude-code-account-aliases"
  if [ -f "$ALIASES" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      kw="$(printf '%s' "$line" | sed -n 's/^[[:space:]]*alias[[:space:]]\{1,\}\([A-Za-z0-9_]\{1,\}\)=.*/\1/p')"
      dir="$(printf '%s' "$line" | sed -n 's/.*CLAUDE_CONFIG_DIR="\([^"]*\)".*/\1/p')"
      [ -n "$kw" ] || continue
      [ -n "$dir" ] || dir="$HOME/.claude"          # no CLAUDE_CONFIG_DIR: the standard folder, an account like any other
      case "$dir" in '$HOME'*) dir="$HOME${dir#\$HOME}";; '~'*) dir="$HOME${dir#\~}";; esac
      i=0; dup=-1
      for f in ${FOUND[@]+"${FOUND[@]}"}; do
        fdir="${f#*|}"; fdir="${fdir%%|*}"; [ "$fdir" = "$dir" ] && dup=$i; i=$((i + 1))
      done
      if [ "$dup" -ge 0 ]; then
        old="${FOUND[$dup]%%|*}"; [ "${#kw}" -lt "${#old}" ] && FOUND[$dup]="$kw|${FOUND[$dup]#*|}"
        continue
      fi
      email="$(email_of "$dir")"
      [[ "$email" =~ $RE_EMAIL ]] || email=""
      label="$(basename "$dir")"; label="${label#.claude-}"; label="${label#.claude}"
      [ "$dir" = "$HOME/.claude" ] && label=cc
      [[ "$label" =~ $RE_LABEL ]] || label="${kw#claude}"
      [[ "$label" =~ $RE_LABEL ]] || label=""
      FOUND+=("$kw|$dir|$email|$label")
    done < "$ALIASES"
  else
    # no alias file: a standard login that is there is the one account, and stays (alias claude='claude'; no new sign-in)
    email="$(email_of "$HOME/.claude")"; [[ "$email" =~ $RE_EMAIL ]] || email=""
    if [ -n "$email" ] || [ -d "$HOME/.claude" ]; then FOUND+=("claude|$HOME/.claude|$email|cc"); fi
  fi
  use=no
  if [ "${#FOUND[@]}" -gt 0 ]; then
    list=""
    for f in "${FOUND[@]}"; do IFS='|' read -r kw dir email label <<<"$f"; list="$list${label:-?}  $kw  $dir  ${email:-(not signed in yet)}
"; done
    say "  Found on this Mac:"; printf '%s' "$list" | sed 's/^/  /'
    use="$(answer "${SETUP_USE_FOUND:-}" yes "Use these Claude accounts?
$list" "no=Type them in" "yes=Use these")"
  fi
  if [ "$use" = yes ]; then
    for f in "${FOUND[@]}"; do
      IFS='|' read -r kw dir email label <<<"$f"
      if [ -z "$label" ]; then say "  $kw: no usable label - left out (the session can add it)"; continue; fi
      add_account "$email" "$label" "$dir" "$kw"
    done
  fi
  typed="${SETUP_ACCOUNTS:-}"
  if [ -z "$typed" ] && [ "$QUIET" = 0 ] && [ -z "${SETUP_USE_FOUND:-}" ]; then
    while :; do
      QT="A Claude account's login e-mail (leave it empty when there are no more):"; e="$(dialog_text "$QT" "")"
      [ -n "$e" ] || break
      l="$(dialog_text "A short label for $e - two or three letters shown on the tiles (vv, ms, ts):" "")"
      typed="$typed${typed:+;}$e|$l"
    done
  fi
  if [ -n "$typed" ]; then
    IFS=';' read -r -a specs <<<"$typed"
    for spec in "${specs[@]}"; do
      IFS='|' read -r e l <<<"$spec"
      e="$(lower "$e")"; lc="$(lower "$l")"
      if ! [[ "$l" =~ $RE_LABEL ]] || { [ -n "$e" ] && ! [[ "$e" =~ $RE_EMAIL ]]; }; then say "  not added: '$spec' (a label is 1-8 letters or digits; an e-mail has no spaces or quotes)"; [ "$QUIET" = 1 ] && exit 2; continue; fi
      case "$KEYS" in *",claude$lc,"*) say "  not added: '$spec' (the keyword claude$lc is taken)"; [ "$QUIET" = 1 ] && exit 2; continue;; esac
      add_account "$e" "$l" "$HOME/.claude-$lc" "claude$lc"
    done
  fi
  if [ "$LABELLED" = 0 ]; then
    say "  No accounts named: the setup session will ask for them."
    note "No Claude accounts were named in the installer: ask me for them (Claude Code, step 2)."
  elif deck_runs; then
    say "  The deck is running: its settings were NOT written (it would write its own over them)."
    note "The deck was running, so the installer did NOT write the account labels: do Claude Code d once it is closed."
  else
    printf '{\n  "aliases": { %s }\n}\n' "$LABELS" > "$SETTINGS.writing" && mv "$SETTINGS.writing" "$SETTINGS"
    say "  wrote the labels to $SETTINGS"
    note "The installer wrote the account labels to $SETTINGS (\`aliases\`: e-mail and keyword -> label). Check them (Claude Code, d); do not write them again."
  fi
fi
uses claude && note "The installer did NOT create Claude account folders, write the alias file or ~/.zshrc, or sign in to any account (a script cannot sign in for you)."
note "The installer did NOT check the companion files (the deck's skills, Node.js, Python) or Tailscale: steps 3 and 4. On a Mac there is no administrator terminal: a step that needs the password asks for it."

# ---- Grok's config.toml: [claude_compat] imported = true and [compat.claude] all false. Every line already there is
# kept; a key there with another value, or the same settings written another way, leaves the file alone. Prints one
# status line: written <what> | already | conflict <lines> | other-form <lines>
grok_compat() {
  local f="$1" crlf=0 tmp
  mkdir -p "$(dirname "$f")"
  [ -f "$f" ] && [ -n "$(tr -cd '\r' < "$f" | head -c 1)" ] && crlf=1      # (tr: Git Bash's grep and awk drop the CRs)
  tmp="$f.writing"
  local stamp="# $PRODUCT setup, $(date +%Y-%m-%d): Grok does not read Claude Code's settings, skills, rules, MCP servers or hooks"
  if [ ! -s "$f" ]; then
    printf '%s\n[claude_compat]\nimported = true\n\n[compat.claude]\nskills = false\nrules = false\nagents = false\nmcps = false\nhooks = false\nsessions = false\n' "$stamp" > "$tmp"
    mv "$tmp" "$f"; echo "written [claude_compat] imported = true; [compat.claude] skills, rules, agents, mcps, hooks, sessions = false"; return 0
  fi
  local status
  status="$(awk -v CRLF="$crlf" -v STAMP="$stamp" -v OUT="$tmp" '
    function norm(s) { gsub(/[ \t"\047]/, "", s); return s }
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function emit(s) { print s (CRLF ? "\r" : "") > OUT }
    BEGIN { T[1] = "claude_compat"; T[2] = "compat.claude"; K["claude_compat"] = "imported"; V["claude_compat", "imported"] = "true"
      K["compat.claude"] = "skills rules agents mcps hooks sessions"; n = split(K["compat.claude"], ks, " "); for (i = 1; i <= n; i++) V["compat.claude", ks[i]] = "false" }
    FNR == NR {
      l = $0; sub(/\r$/, "", l); if (FNR == 1) sub(/^\357\273\277/, "", l)
      LAST = l
      if (l ~ /^[ \t]*\[\[/) { t = "[[]]"; next }
      if (l ~ /^[ \t]*\[.*\][ \t]*(#.*)?$/) { h = l; sub(/^[ \t]*\[/, "", h); sub(/\][ \t]*(#.*)?$/, "", h); t = norm(h); if (!(t in HEAD)) HEAD[t] = FNR
        if (t ~ /^(claude_compat|compat\.claude)\./) ODD = ODD (ODD ? "; " : "") trim(l); next }
      if (match(l, /^[ \t]*[A-Za-z0-9_.\-"\047 ]+=/)) {
        k = norm(substr(l, 1, RLENGTH - 1)); v = substr(l, RLENGTH + 1); sub(/[ \t]+#.*$/, "", v); v = trim(v)
        full = (t == "" ? k : t "." k)
        if ((t in K) && k !~ /\./) { HAVE[t, k] = v; next }
        if (full ~ /^(claude_compat|compat\.claude)(\.|$)/ || (t == "" && k == "compat") || (t == "compat" && k ~ /^claude(\.|$)/)) ODD = ODD (ODD ? "; " : "") trim(l)
      }
      next
    }
    FNR == 1 {
      if (ODD != "") { print "other-form " ODD; SKIP = 1; exit }
      for (i = 1; i <= 2; i++) { t = T[i]; n = split(K[t], ks, " ")
        for (j = 1; j <= n; j++) { k = ks[j]
          if ((t, k) in HAVE) { if (HAVE[t, k] != V[t, k]) CONF = CONF (CONF ? "; " : "") "[" t "] " k " = " HAVE[t, k] }
          else { MISS[t] = MISS[t] (MISS[t] ? " " : "") k; ANY = 1 } } }
      if (CONF != "") { print "conflict " CONF; SKIP = 1; exit }
      if (!ANY) { print "already"; SKIP = 1; exit }
    }
    { l2 = $0; sub(/\r$/, "", l2); emit(l2)
      for (i = 1; i <= 2; i++) { t = T[i]; if ((t in HEAD) && HEAD[t] == FNR && MISS[t] != "") { n = split(MISS[t], ks, " "); for (j = 1; j <= n; j++) emit(ks[j] " = " V[t, ks[j]]) } } }
    END {
      if (SKIP) exit
      first = 1
      for (i = 1; i <= 2; i++) { t = T[i]; if ((t in HEAD) || MISS[t] == "") continue
        if (first) { if (LAST ~ /[^ \t]/) emit(""); emit(STAMP); first = 0 } else emit("")
        emit("[" t "]"); n = split(MISS[t], ks, " "); for (j = 1; j <= n; j++) emit(ks[j] " = " V[t, ks[j]]) }
      w = ""; for (i = 1; i <= 2; i++) { t = T[i]; if (MISS[t] != "") w = w (w ? "; " : "") "[" t "] " MISS[t] }
      print "written " w
    }' "$f" "$f")"
  case "$status" in
    written*) cp "$f" "$f.bak-$(date +%Y%m%d-%H%M%S)"; mv "$tmp" "$f";;
    *) rm -f "$tmp";;
  esac
  echo "$status"
}

# ---- 3. each agent chosen: installed, signed in, Grok's config
INSTALLED_NOW=0; READY=""; AGENTS_ROWS=""
[ -n "$CHOSEN" ] && { say ""; say "3. Your agents"; }
for id in $CHOSEN; do
  eval "p=\"\$FOUND_$id\""
  inst="$(a_installer "$id")"; state=""
  if [ -n "$p" ]; then say "  $(a_name "$id"): $p"; READY="$READY $id"; state="$p"
  else
    say "  $(a_name "$id") is not installed (or not where the deck looks). Its maker's installer, per user, no admin:"
    say "    $inst"
    QT="$(a_name "$id") is not installed. Install it now with its maker's own installer?
$inst"
    yes="$(answer "$(a_install_answer "$id")" yes "$QT" "no=No" "yes=Install")"
    if [ "$yes" = yes ]; then
      if [ "$DRY" = 1 ]; then say "  would run: $inst"; READY="$READY $id"; state="to be installed: $inst"; note "$(a_name "$id"): the installer would have installed it (a test run): check it."
      else
        CODEX_NON_INTERACTIVE=1 /bin/bash -c "$inst" </dev/null || true
        INSTALLED_NOW=1; export PATH="$HOME/.local/bin:$GROK_DIR/bin:$PATH"
        p="$(find_agent "$id")"; eval "FOUND_$id=\"\$p\""
        if [ -n "$p" ]; then say "  installed: $p"; READY="$READY $id"; state="$p"; note "The installer installed $(a_name "$id") ($inst)."
        else say "  not found after its installer: open a new Terminal and check \`$(a_prog "$id") --version\`"; state="NOT found after its installer ($inst)"; note "$(a_name "$id"): its installer ran ($inst) but it was not found afterwards: check it."; fi
      fi
    else state="NOT installed; its installer: $inst"; note "$(a_name "$id") is NOT installed; I chose not to install it in the installer. Its installer: $inst (ask me first)."; fi
  fi
  sig="-"
  case " $READY " in *" $id "*) sig="$(signed_in "$id")"; [ "$id" = claude ] || say "    signed in: $sig"
    case "$sig" in "not yet"*) [ "$id" = claude ] || note "$(a_name "$id") is not signed in yet: open a window with \`$(a_login "$id")\` for me.";; esac
    if [ "$id" = gemini ]; then note "Gemini (agy): whether it is signed in cannot be seen from outside: ask me, and open a window with \`agy login\` if I have not."; fi
    case "$id" in gemini) say "    accounts: the agy found is your first Gemini row (the deck adds it); another Google account needs an agy of its own";;
      codex|grok) say "    accounts: one install, no account rows";; esac;; esac
  AGENTS_ROWS="$AGENTS_ROWS| $(a_name "$id") ($(a_maker "$id")) | \`$(a_prog "$id")\` | $state | $sig |
"
  if [ "$id" = grok ]; then
    cfg="$GROK_DIR/config.toml"
    say "  Grok reads Claude Code's settings, skills, rules, MCP servers and hooks unless its config.toml says not to."
    say "  The lines ($cfg): [claude_compat] imported = true, and [compat.claude] skills, rules, agents, mcps, hooks, sessions = false"
    if [ "$DRY" = 1 ]; then             # a dry run changes no file of Grok's: the result goes beside the prompt
      dryc="$SETUP/grok-config.toml.dry-run"; rm -f "$dryc"; [ -f "$cfg" ] && cp "$cfg" "$dryc"
      say "  (dry run: $cfg is not changed; what it would become: $dryc)"; cfg="$dryc"
    fi
    QT="Grok reads Claude Code's settings, skills, rules, MCP servers and hooks unless its config.toml says not to. Write the two lines in $cfg now (every line already there is kept, a backup is made first)?"
    gy="$(answer "${SETUP_GROK_CONFIG:-}" yes "$QT" "no=No" "yes=Write them")"
    if [ "$gy" = yes ]; then
      r="$(grok_compat "$cfg")"
      case "$r" in
        written*) say "  ${r}"; note "The installer wrote Grok's compatibility lines to $cfg (${r#written }). Check them; do not write them again.";;
        already) say "  already there: nothing to write."; note "Grok's config.toml ($cfg) already has the compatibility lines.";;
        *) say "  NOT written - the file sets them another way: ${r#* }"; note "Grok's config.toml ($cfg) sets the compatibility lines another way (${r#* }): the installer left it as it is. Show me and ask.";;
      esac
    else note "Grok's compatibility lines were NOT written (I said no): Grok reads Claude's settings; the deck starts no Grok tile while Claude's settings exist without them. Ask me again."; fi
  fi
done

# ---- 3b. remote control: the makers' own apps (optional, default NO, unattended = no). A yes writes only the DECK's
# settings.json, while it is closed: accountRemote "<provider>:<id>" = "on" (the deck's own per-account option) for each
# Claude account and, only with a second yes (about ten linked sessions per Google account), each Gemini one plus
# agy.remoteControl. Edited as text (every line kept) by a small JavaScript run by osascript (macOS) or node (a test).
# (bash 3.2, the Mac's own: inside "$( ... )" an apostrophe in a question's text ("the deck's skills") is taken for the
# start of a quoted string, and everything up to the next apostrophe, lines further down, is swallowed. So a text with
# an apostrophe is put in QT first and handed over as "$QT"; a here-document sits in a function of its own.)
deck_remote_js() { cat <<'JS'
function main(a) {
  var text = a[0] || '', claude = a[1] ? a[1].split(',') : [], gemini = a[2] === '1';
  var bom = text.charCodeAt(0) === 0xFEFF, body = bom ? text.slice(1) : text;
  if (!/\S/.test(body)) body = '{\n}\n';
  var nl = body.indexOf('\r\n') >= 0 ? '\r\n' : '\n', obj, exp;
  try { obj = JSON.parse(body); exp = JSON.parse(body); } catch (e) { return 'unreadable\nx'; }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return 'unreadable\nx';
  var first = body.search(/\S/); if (body.charAt(first) !== '{') return 'unreadable\nx';
  function members(t, open) {
    var m = {}, depth = 0, i = open;
    while (i < t.length) {
      var c = t.charAt(i);
      if (c === '"') {
        var j = i + 1; while (j < t.length && t.charAt(j) !== '"') { if (t.charAt(j) === '\\') j++; j++; }
        var name = t.slice(i + 1, j), k = j + 1; while (k < t.length && /\s/.test(t.charAt(k))) k++;
        if (depth === 1 && t.charAt(k) === ':') { var v = k + 1; while (v < t.length && /\s/.test(t.charAt(v))) v++; if (!(name in m)) m[name] = v; }
        i = j + 1; continue;
      }
      if (c === '{' || c === '[') depth++; else if (c === '}' || c === ']') { depth--; if (depth <= 0) break; }
      i++;
    }
    return m;
  }
  function add(t, open, member) {
    var n = open + 1; while (n < t.length && /\s/.test(t.charAt(n))) n++;
    if (t.charAt(n) === '}') return t.slice(0, open + 1) + ' ' + member + ' ' + t.slice(n);
    var gap = t.slice(open + 1, n);
    if (gap.indexOf('\n') >= 0) return t.slice(0, open + 1) + nl + gap.slice(gap.lastIndexOf('\n') + 1) + member + ',' + t.slice(open + 1);
    return t.slice(0, open + 1) + ' ' + member + ',' + t.slice(open + 1);
  }
  function canon(o) {
    if (o === null || typeof o !== 'object') return JSON.stringify(o);
    if (Array.isArray(o)) return '[' + o.map(canon).join(',') + ']';
    return '{' + Object.keys(o).sort().map(function (k) { return JSON.stringify(k) + ':' + canon(o[k]); }).join(',') + '}';
  }
  var keys = claude.filter(function (k) { return k; }).map(function (k) { return 'claude:' + k; });
  if (gemini) {
    var ids = obj.agy && Array.isArray(obj.agy.accounts) ? obj.agy.accounts.map(function (r) { return r && r.id; }).filter(function (x) { return x; }) : [];
    if (!ids.length) ids = ['gm'];      // the row the deck makes for the agy found, at its first start (core/deck/agy.cpp listAll)
    ids.forEach(function (g) { keys.push('gemini:' + g); });
  }
  var out = body, added = [], kept = [], ar = obj.accountRemote;
  var want = keys.filter(function (k) { if (ar && typeof ar === 'object' && Object.prototype.hasOwnProperty.call(ar, k)) { kept.push(k + ' = ' + ar[k]); return false; } return true; });
  if (want.length) {
    var top = members(out, first);
    if (!('accountRemote' in top)) { out = add(out, first, '"accountRemote": { ' + want.map(function (k) { return JSON.stringify(k) + ': "on"'; }).join(', ') + ' }'); exp.accountRemote = {}; }
    else { var at = top.accountRemote; if (out.charAt(at) !== '{') return 'unreadable\nx'; want.slice().sort().reverse().forEach(function (k) { out = add(out, at, JSON.stringify(k) + ': "on"'); }); }
    want.forEach(function (k) { exp.accountRemote[k] = 'on'; added.push(k); });
  }
  if (gemini) {
    var f2 = out.search(/\S/), t2 = members(out, f2);
    if (!('agy' in t2)) { out = add(out, f2, '"agy": { "remoteControl": true }'); exp.agy = { remoteControl: true }; added.push('agy.remoteControl'); }
    else {
      var av = t2.agy; if (out.charAt(av) !== '{') return 'unreadable\nx';
      var inn = members(out, av);
      if ('remoteControl' in inn) {
        var vs = inn.remoteControl, tok = (/^(true|false|null|-?[0-9.eE+]+|"(?:[^"\\]|\\.)*")/.exec(out.slice(vs)) || [''])[0];
        if (tok === 'true') kept.push('agy.remoteControl = true');
        else if (tok) { out = out.slice(0, vs) + 'true' + out.slice(vs + tok.length); added.push('agy.remoteControl'); }
        else return 'unreadable\nx';
      } else { out = add(out, av, '"remoteControl": true'); added.push('agy.remoteControl'); }
      exp.agy.remoteControl = true;
    }
  }
  var keptText = kept.length ? ' (left as they were: ' + kept.join(', ') + ')' : '';
  if (!added.length) return 'already' + keptText + '\nx';
  var got; try { got = JSON.parse(out); } catch (e) { return 'not-written\nx'; }
  if (canon(got) !== canon(exp)) return 'not-written\nx';
  return 'written ' + added.join(', ') + keptText + '\n' + (bom ? '\uFEFF' : '') + out + 'x';
}
JS
}
DECK_REMOTE_JS="$(deck_remote_js)"
run_js() {        # code args... -> what main(args) returns (osascript's JavaScript on a Mac, else node)
  local code="$1"; shift
  if command -v osascript >/dev/null 2>&1; then osascript -l JavaScript -e "$code
function run(argv) { return main(argv); }" "$@"
  elif command -v node >/dev/null 2>&1; then node -e "$code
process.stdout.write(main(process.argv.slice(1)));" "$@"
  else return 1; fi
}
deck_remote() {   # claude-ids(csv) gemini(0|1) -> one status line; the deck's settings.json written on "written"
  local text="" out st
  [ -f "$SETTINGS" ] && { text="$(cat "$SETTINGS"; printf x)"; text="${text%x}"; }
  out="$(run_js "$DECK_REMOTE_JS" "$text" "$1" "$2")" || { echo "no-javascript"; return 0; }
  out="${out%x}"; st="${out%%$'\n'*}"
  case "$st" in written*)
    [ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.bak-$(date +%Y%m%d-%H%M%S)"
    printf '%s' "${out#*$'\n'}" > "$SETTINGS.writing" && mv "$SETTINGS.writing" "$SETTINGS";; esac
  echo "$st"
}
claude_ids() {    # the deck's id of each Claude account in the alias file: its shortest keyword, one per folder
  [ -f "$HOME/.claude-code-account-aliases" ] || return 0
  sed -n 's/^[[:space:]]*alias[[:space:]]\{1,\}\([A-Za-z0-9_]\{1,\}\)=.*CLAUDE_CONFIG_DIR="\([^"]*\)".*/\1 \2/p' "$HOME/.claude-code-account-aliases" |
    awk '{ if (!($2 in k) || length($1) < length(k[$2])) k[$2] = $1 } END { for (d in k) print k[d] }' | sort | paste -sd, -
}
REMOTE=no; REMOTE_GEMINI=no; REMOTE_LINES=""
rline() { REMOTE_LINES="$REMOTE_LINES- $1
"; say "  $1"; }
if [ -n "$CHOSEN" ]; then
  say ""; say "3b. Your sessions from the AI's own app or website (optional)"
  say "  It lets that company's app or website steer sessions on this computer. The deck does not need it: it has its own phone page."
  QT="Do you also want to reach your sessions from the AI's own app or website (Claude Code: claude.ai and the Claude app; Codex: ChatGPT's app; Grok: /remote)?
It lets that company's app or website steer sessions on this computer. The deck does not need it: it has its own phone page."
  REMOTE="$(answer "${SETUP_REMOTE_CONTROL:-}" no "$QT" "no=No" "yes=Yes")"
  if [ "$REMOTE" = yes ] && uses gemini; then
    say "  Gemini: Google allows about ten linked Gemini sessions per account, so it is better switched on per tile."
    REMOTE_GEMINI="$(answer "${SETUP_REMOTE_CONTROL_GEMINI:-}" no "Gemini too, for every session? Google allows about ten linked Gemini sessions per account, so it is better switched on per tile." "no=No" "yes=Yes")"
  fi
fi
if [ "$REMOTE" = yes ]; then
  IDS=""; uses claude && { IDS="$KWLIST"; [ -n "$IDS" ] || IDS="$(claude_ids)"; }
  G=0; [ "$REMOTE_GEMINI" = yes ] && G=1
  DECK_NOTE=""
  if [ -n "$IDS" ] || [ "$G" = 1 ]; then
    if deck_runs; then DECK_NOTE="the deck is running, so its settings were not changed: switch it on per account in the deck's Settings"
    else
      st="$(deck_remote "$IDS" "$G")"
      case "$st" in
        written*) DECK_NOTE="switched on in the deck's settings ($SETTINGS: ${st#written }); the file before is kept beside it (.bak-)";;
        already*) DECK_NOTE="already on in the deck's settings${st#already}";;
        *) DECK_NOTE="NOT written ($st): switch it on per account in the deck's Settings";;
      esac
    fi
  fi
  for id in $CHOSEN; do case "$id" in
    claude) if [ -n "$IDS" ]; then rline "Claude Code, accounts $IDS: $DECK_NOTE. Needs a claude.ai sign-in on a paid plan (not an API key); the sessions then show in claude.ai/code and the Claude app. Undo: the account's option in the deck's Settings."
            else rline "Claude Code: no account named yet: switch it on per account in the deck's Settings once they are there (the setup session can add them)."; fi;;
    gemini) if [ "$G" = 1 ]; then rline "Gemini, every session: $DECK_NOTE (Google allows about ten linked sessions per account). Undo: the account's option in the deck's Settings, or Settings > Providers > Gemini."
            else rline "Gemini: left off (Google allows about ten linked sessions per account): switch it on per tile in the deck."; fi;;
    codex) rline "Codex (experimental): after its sign-in the setup session runs \`codex remote-control start\`, then \`codex remote-control pair\`, and shows you the short-lived pairing code once (in no file). After a restart of the computer: \`codex remote-control start\` again. Undo: \`codex remote-control stop\`.";;
    grok) rline "Grok: no setting for it: type \`/remote\` inside a Grok session, from Grok Build 2.0 on (check \`grok --version\`; an older one needs \`grok update\`).";;
  esac; done
fi

# ---- 4. which agent runs the rest; Claude in Chrome; the ask mode
READY="${READY# }"
DRIVER=""
if [ -n "${SETUP_DRIVER:-}" ]; then
  DRIVER="$(a_id "$SETUP_DRIVER")"
  [ -n "$DRIVER" ] && uses "$DRIVER" || { say "  SETUP_DRIVER=$SETUP_DRIVER is not one of the agents you use ($CHOSEN)"; exit 2; }
elif [ -n "$READY" ]; then
  first="${READY%% *}"
  DRIVER="$first"
  if [ "$QUIET" = 0 ] && [ "$READY" != "$first" ]; then
    QT="Which agent should do the rest of the setup (the sign-ins, the deck's skills, Tailscale)?"
    d="$(dialog_list "$QT" "$first" $READY)"
    [ -n "$d" ] && DRIVER="${d%%,*}"
  fi
fi
CAN_RUN=0; case " $READY " in *" $DRIVER "*) [ -n "$DRIVER" ] && CAN_RUN=1;; esac
if [ "$CAN_RUN" = 0 ]; then
  [ -n "$CHOSEN" ] && say "  None of the agents chosen is installed to run the setup session: install one, then run this again."
  note "No agent was installed to run this session when the installer ran: whoever runs it now, say so in the report."
fi
say ""; say "4. The rest: ${DRIVER:-(no agent)}"
CHROME=no
if [ "$DRIVER" = claude ]; then
  say "   Claude in Chrome lets the session use your browser. It is a browser extension: this script CANNOT install"
  say "   it; you add it from its Web Store page: $CHROME_URL"
  CHROME="$(answer "${SETUP_CHROME:-}" no "Use Claude in Chrome? It is a browser extension: this script cannot install it - its Web Store page opens for you to click \"Add to Chrome\"." "no=No" "yes=Yes")"
  [ "$CHROME" = yes ] && [ "$QUIET" = 0 ] && open "$CHROME_URL"
fi
MODE="$(answer "${SETUP_ASK_MODE:-}" necessary "How should the setup session ask you things?
Only when necessary: it works on its own inside a permission block you can read and edit first.
As you go: it asks before each step." "as-you-go=As you go" "necessary=Only when necessary")"
say "   Chrome: $CHROME   ask mode: $MODE"
SESSION_DIR="$HOME"; case "$DRIVER" in codex|grok) SESSION_DIR="$SETUP";; esac

# ---- 5. the prompt, filled in
# (The Mac's own /bin/bash is 3.2: it cannot parse a line break inside ${X%...} within double quotes - "syntax error
# near unexpected token `|'", which is how this script failed on every Mac that ran it with its stock bash. So the
# line break is a variable, and each list loses its last one in an assignment of its own. .github/workflows: this
# script is parsed and previewed under /bin/bash on every Mac run.)
NL='
'
ROWS=${ROWS%$NL}; AGENTS_ROWS=${AGENTS_ROWS%$NL}
if [ -n "$ROWS" ]; then ACCOUNTS="| label | keyword | config folder | login e-mail |${NL}|---|---|---|---|${NL}${ROWS}"; else ACCOUNTS="(none named in the installer: ask me for them)"; fi
if [ -n "$AGENTS_ROWS" ]; then AGENTS="| agent | program | on this computer | signed in |${NL}|---|---|---|---|${NL}${AGENTS_ROWS}"; else AGENTS="(none named in the installer: ask me which agents I use: Claude Code, Gemini (agy), Codex, Grok)"; fi
CHROME_TEXT="no"; [ "$CHROME" = yes ] && CHROME_TEXT="yes - this session is started with --chrome; if /chrome says the extension is not connected, help me add it (Claude Code, g)"
uses claude && [ "$DRIVER" != claude ] && CHROME_TEXT="not asked (this session is not Claude Code's): ask me"
# ---- 5. the session (asked before the prompt is written): the agent's own way to take a first prompt, never a flag that skips its asking
POINTER="Read the file '$PROMPT' and do what it says. It is the $PRODUCT setup prompt."
sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
CMD=""
if [ "$CAN_RUN" = 1 ]; then
  case "$DRIVER" in
    claude) CMD="cd ~ && claude"; [ "$CHROME" = yes ] && CMD="$CMD --chrome"; CMD="$CMD \"$POINTER\"";;
    gemini) CMD="cd ~ && agy -i \"$POINTER\"";;
    codex) CMD="cd $(sq "$SESSION_DIR") && codex \"$POINTER\"";;
    grok) CMD="cd $(sq "$SESSION_DIR") && grok --permission-mode default --cwd $(sq "$SESSION_DIR") \"$POINTER\"";;
  esac
  [ "$INSTALLED_NOW" = 1 ] && CMD="export PATH=\"\$HOME/.local/bin:\$HOME/.grok/bin:\$PATH\" && $CMD"
fi
SESSION=later
if [ -n "$CMD" ]; then
  SDEF=terminal; [ "$UNATT" = 1 ] && SDEF=paste
  QT="$(a_name "$DRIVER") does what this script cannot: the sign-ins, the deck's skills, Tailscale. Open it now in Terminal?"
  SESSION="$(answer "${SETUP_SESSION:-}" "$SDEF" "$QT" "later=Later" "paste=I paste it myself" "terminal=Open Terminal")"
fi
case "$DRIVER" in      # where the session was started: said only when this script starts it
  gemini) SAFETY=" agy's Auto mode edits files and runs safe commands without asking: keep to the permission block all the same.";;
  codex) SAFETY=" Codex's own sandbox may need my yes for writing outside its folder even where the permission block allows it.";;
  grok) SAFETY=" Never switch Grok to always-approve or auto-review during this setup.";;
  *) SAFETY="";;
esac
if [ -z "$DRIVER" ]; then DRIVER_TEXT="- This session was not started by the installer: whoever runs this prompt, say which agent you are in the report."
elif [ "$SESSION" = terminal ]; then
  case "$DRIVER" in
    claude) DRIVER_TEXT="- This session, when the installer opens it: Claude Code in my home folder ($SESSION_DIR)"; [ "$CHROME" = yes ] && DRIVER_TEXT="$DRIVER_TEXT, with --chrome"; DRIVER_TEXT="$DRIVER_TEXT.";;
    gemini) DRIVER_TEXT="- This session, when the installer opens it: agy (Gemini) in my home folder ($SESSION_DIR), in its own default mode.";;
    codex) DRIVER_TEXT="- This session, when the installer opens it: Codex in the setup folder ($SESSION_DIR), with its own sandbox and approval settings.";;
    grok) DRIVER_TEXT="- This session, when the installer opens it: Grok in ask mode (\`--permission-mode default\`) in the setup folder ($SESSION_DIR).";;
  esac
  DRIVER_TEXT="$DRIVER_TEXT$SAFETY"
else DRIVER_TEXT="- The installer did not start this session: you ($(a_name "$DRIVER"), or whichever agent reads this) are in the folder you were started in.$SAFETY"; fi
KEEP=""
for b in CLAUDE GEMINI CODEX GROK; do uses "$(lower "$b")" && KEEP="$KEEP $b"; done
uses claude || KEEP="$KEEP NOCLAUDE"
[ "$REMOTE" = yes ] && KEEP="$KEEP REMOTE"
[ -n "$CHOSEN" ] && KEEP="$KEEP SKILLS"   # (Grok too since row 3.3: skills-grok, installed by the deck's button)
VER="$(defaults read "$PROGRAM/../Info" CFBundleShortVersionString 2>/dev/null || true)"
AGENT_NAME="your agent"; [ -n "$DRIVER" ] && AGENT_NAME="$(a_name "$DRIVER")"
REMOTE_TRIM=${REMOTE_LINES%$NL}; NOTES_TRIM=${NOTES%$NL}      # (each without its last line break: bash 3.2, as above)
F_PRODUCT="$PRODUCT" F_AGENT="$AGENT_NAME" F_AGENTS="$AGENTS" F_DRIVER="$DRIVER_TEXT" \
F_DECK="$PRODUCT for macOS${VER:+ $VER} (start it: ~/Applications/$PRODUCT.app - not the Finder sidebar's Applications - or Spotlight: $PRODUCT)" \
F_SYSTEM="macOS $(sw_vers -productVersion 2>/dev/null || uname -sr)" F_STATE="$STATE" F_PROGRAM="$PROGRAM" F_REPORT="$REPORT" \
F_REMOTE="$REMOTE_TRIM" F_CHROME="$CHROME_TEXT" F_ACCOUNTS="$ACCOUNTS" F_NOTES="$NOTES_TRIM" awk -v mode="$MODE" -v keep=" $KEEP " '
  function rep(s, k, v,   i, out) { out = ""; while ((i = index(s, k)) > 0) { out = out substr(s, 1, i - 1) v; s = substr(s, i + length(k)) } return out s }
  { sub(/\r$/, "") }
  NR == 1 && /^ASK MODE:/ { if (mode == "necessary") print "ASK MODE: only when necessary"; else print "ASK MODE: as you go"; next }
  /<!-- BEGIN PERMISSION BLOCK -->/ && mode != "necessary" && !skip { skip = 1; skipname = "PERMISSION BLOCK"; print "(No permission block: in \"as you go\" mode the session asks you before each step.)"; next }
  skip { if ($0 == "<!-- END " skipname " -->") skip = 0; next }
  /^<!-- BEGIN [A-Z]+ -->$/ { b = $0; sub(/^<!-- BEGIN /, "", b); sub(/ -->$/, "", b); if (index(keep, " " b " ")) next; skip = 1; skipname = b; next }
  /^<!-- END [A-Z]+ -->$/ { next }
  { l = $0
    l = rep(l, "{{PRODUCT}}", ENVIRON["F_PRODUCT"]); l = rep(l, "{{AGENTS}}", ENVIRON["F_AGENTS"]); l = rep(l, "{{AGENT}}", ENVIRON["F_AGENT"])
    l = rep(l, "{{DRIVER_NOTES}}", ENVIRON["F_DRIVER"]); l = rep(l, "{{REMOTE}}", ENVIRON["F_REMOTE"])
    l = rep(l, "{{DECK}}", ENVIRON["F_DECK"]); l = rep(l, "{{SYSTEM}}", ENVIRON["F_SYSTEM"]); l = rep(l, "{{STATE_DIR}}", ENVIRON["F_STATE"])
    l = rep(l, "{{PROGRAM_DIR}}", ENVIRON["F_PROGRAM"]); l = rep(l, "{{REPORT_FILE}}", ENVIRON["F_REPORT"]); l = rep(l, "{{CHROME}}", ENVIRON["F_CHROME"])
    l = rep(l, "{{ACCOUNTS}}", ENVIRON["F_ACCOUNTS"]); l = rep(l, "{{INSTALLER_NOTES}}", ENVIRON["F_NOTES"])
    print l }
' "$TEMPLATE" > "$PROMPT.writing" && mv "$PROMPT.writing" "$PROMPT"
say ""; say "5. the prompt: $PROMPT"; say "6. the session: $SESSION"

FINAL=""
case "$SESSION" in
  terminal)
    FINAL="${SETUP_COMMAND:-}"
    if [ -z "$FINAL" ]; then
      if [ "$QUIET" = 1 ]; then FINAL="$CMD"; else FINAL="$(dialog_text "This command starts your $(a_name "$DRIVER") session in Terminal. Change it if you like. The prompt it points at: $PROMPT" "$CMD")"; fi
    fi
    if [ -z "$FINAL" ]; then say "   not started: the prompt stays at $PROMPT"
    elif [ "$DRY" = 1 ]; then say "   would open Terminal and run: $FINAL"
    else
      osascript - "$FINAL" <<'AS' >/dev/null
on run argv
  tell application "Terminal"
    activate
    do script (item 1 of argv)
  end tell
end run
AS
      say "   Terminal opened. When the session is done it writes $REPORT; run this again to read it back."
    fi;;
  paste)
    say "   Open $(a_name "$DRIVER") yourself (in a normal Terminal) and paste this line, or the whole file:"
    say "     $POINTER"
    [ "$CHROME" = yes ] && say "   (start it as  claude --chrome  so it can use Claude in Chrome)"
    [ "$DRIVER" = grok ] && say "   (start Grok in ask mode, outside your home folder:  grok --permission-mode default --cwd <a folder>)"
    say "   An agent that ran this setup for you: read that file now and do what it says."
    say "   the file: $PROMPT";;
  *) say "   later: the prompt stays at $PROMPT";;
esac
esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
printf '{ "at": "%s", "stateDir": "%s", "agents": "%s", "driver": "%s", "askMode": "%s", "chrome": %s, "session": "%s", "command": "%s", "dryRun": %s, "unattended": %s }\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(esc "$STATE")" "$CHOSEN" "$DRIVER" "$MODE" "$([ "$CHROME" = yes ] && echo true || echo false)" "$SESSION" "$(esc "$FINAL")" \
  "$([ "$DRY" = 1 ] && echo true || echo false)" "$([ "$UNATT" = 1 ] && echo true || echo false)" > "$SETUP/setup-installer.json"
say "setup: done ($SETUP/setup-installer.json)"
