#!/usr/bin/env bash
# mac/kit/kit.sh - every command of the Mac test kit, so the Claude session that runs the tests needs one permission
# rule: Bash(bash kit.sh *). bash 3.2 (macOS). START-HERE.md says in which order; `bash kit.sh help` lists them.
# It only stops programs it started itself (their process ids are in results/state) and only writes in this folder, but
# for what the app under test keeps for itself (its state folder, its Keychain item: `cleanup` removes both).
set -u
KIT="$(cd "$(dirname "$0")" && pwd)"; cd "$KIT" || exit 2
HANDBACK_TO=""; HANDBACK_NAME="the sender"; KIT_ID="dev"; REPO="scroton/flight-deck"; COMMIT=""; PRIVATE_COMMIT=""
XTERM="xterm-6.0.0 addon-fit-0.11.0 addon-unicode11-0.9.0"
[ -f "$KIT/kit.conf" ] && . "$KIT/kit.conf"
SRC="$KIT/src"; RES="$KIT/results"; ST="$RES/state"; LOGS="$RES/logs"; SHOTS="$RES/shots"; PRIV="$RES/private-shots"; BIN="$KIT/bin"
mkdir -p "$ST" "$LOGS" "$SHOTS" "$PRIV" "$BIN"
UI="$BIN/uidrive"; DEBUG="$SRC/mac/.build/debug/ClaudeDeck"
CI="${KIT_CI:-0}"
date +%s > "$ST/beat"                                     # the watchdog's sign of life
say() { printf '%s\n' "$*"; }
die() { printf 'kit: %s\n' "$*" >&2; exit 1; }
is_mac() { [ "$(uname -s)" = Darwin ]; }
now() { date '+%Y-%m-%d %H:%M:%S'; }

edname() { sed -n "s/^#define DECK_EDITION_$1 \"\(.*\)\"/\1/p" "$SRC/core/deck/edition.hpp" 2>/dev/null | head -1; }
app_path() { printf '%s/app/%s.app' "$KIT" "$(edname MAC_APP)"; }
app_bin() { printf '%s/Contents/MacOS/ClaudeDeck' "$(app_path)"; }
app_state() { printf '%s/Library/Application Support/%s' "$HOME" "$(edname STATE_DIR)"; }

# ---------------------------------------------------------------- programs this kit started
alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
pid_of() {                                                # scratch | serve | app -> its process id, "" when it is not running
  local p=""
  if [ "$1" = app ]; then p="$(pgrep -f "^$(app_bin)" 2>/dev/null | head -1)"      # a restart inside the app changes the id
  else [ -f "$ST/pid.$1" ] && p="$(cat "$ST/pid.$1")"; fi
  alive "$p" && printf '%s' "$p"
}
stop_one() {                                              # only a program whose command line is this kit's own build
  local p i; p="$(pid_of "$1")"
  if [ -n "$p" ]; then
    case "$(ps -o command= -p "$p" 2>/dev/null)" in
      "$KIT"/*|"$DEBUG"*) kill "$p" 2>/dev/null; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do alive "$p" || break; sleep 1; done; alive "$p" && kill -9 "$p" 2>/dev/null; say "stopped $1 ($p)" ;;
      *) say "process $p is not this kit's: left alone" ;;
    esac
  fi
  rm -f "$ST/pid.$1"
}
target() { local t; t="$(cat "$ST/target" 2>/dev/null)"; printf '%s' "${t:-scratch}"; }
target_pid() { local p; p="$(pid_of "$(target)")"; [ -n "$p" ] || die "$(target) is not running"; printf '%s' "$p"; }
wait_window() {                                           # up to 25 s for a window of $1
  local i; for i in $(seq 1 50); do "$UI" info "$1" >/dev/null 2>&1 && return 0; alive "$1" || return 1; sleep 0.5; done; return 1
}
start_debug() {                                           # name, options... : the debug build on its own scratch state folder
  local name="$1"; shift
  [ -x "$DEBUG" ] || die "no build yet: bash kit.sh build"
  [ -n "$(pid_of "$name")" ] && die "$name runs already"
  mkdir -p "$ST/$name" "$ST/home"; printf "PS1='\$ '\n" > "$ST/home/.bash_profile"
  ( cd "$ST/home" && exec env HOME="$ST/home" SHELL=/bin/bash BASH_SILENCE_DEPRECATION_WARNING=1 ${ASKS_DIR:+ASK_PAGE_STATE_DIR="$ASKS_DIR"} \
      nohup "$DEBUG" --test --state-dir "$ST/$name" "$@" ) > "$LOGS/$name.out.txt" 2>&1 < /dev/null &
  echo $! > "$ST/pid.$name"; sleep 1
  wait_window "$(cat "$ST/pid.$name")" || { tail -20 "$LOGS/$name.out.txt"; die "$name shows no window (is it running: $(alive "$(cat "$ST/pid.$name")" && echo yes || echo no))"; }
  echo "$name" > "$ST/target"; say "$name runs, process $(cat "$ST/pid.$name"); ui and shot now act on it"
}

# ---------------------------------------------------------------- what a person must do
tools_ok() { xcode-select -p >/dev/null 2>&1 && [ -x "$(xcode-select -p)/usr/bin/swiftc" -o -x "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" ]; }
build_ui() { tools_ok || return 1; [ -x "$UI" ] && [ "$UI" -nt "$KIT/uidrive.swift" ] || swiftc -O "$KIT/uidrive.swift" -o "$UI" > "$LOGS/uidrive-build.txt" 2>&1; }
answer_of() { sed -n "s/^$1=//p" "$ST/answers" 2>/dev/null | tail -1; }
cmd_people() {                                            # one line per item: OK, DO (a person), NOTE. Exit 0 = nothing left for a person
  local left=0 v t
  ok() { say "OK    $1"; }; todo() { left=$((left + 1)); say "DO    $1"; }
  v="$(sw_vers -productVersion)"; if [ "${v%%.*}" -ge 13 ]; then ok "macOS $v ($(uname -m))"; else todo "macOS 13 or newer is needed (this is $v): the test cannot run here"; fi
  if [ "$(df -g "$KIT" | awk 'NR==2 {print $4}')" -ge 6 ]; then ok "disk space"; else todo "free up disk space: about 6 GB is needed"; fi
  if tools_ok; then ok "Apple's developer tools ($(swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9.]*\).*/Swift \1/p' | head -1))"
  else todo "install Apple's developer tools: 'bash kit.sh tools' opens Apple's window; click Install (5 to 20 minutes)"; fi
  if build_ui; then
    t="$("$UI" trust)"
    case "$t" in *"accessibility yes"*) ok "this terminal may control the Mac (Accessibility)";; *) todo "allow this terminal under Accessibility: 'bash kit.sh grant' opens the page; switch on the terminal app's row";; esac
    case "$t" in *"screen yes"*) ok "this terminal may record the screen";; *) todo "allow this terminal under Screen & System Audio Recording, then quit and reopen the terminal and run: claude --continue";; esac
  elif tools_ok; then say "NOTE  the mouse and keyboard helper did not build: see results/logs/uidrive-build.txt"; left=$((left + 1)); fi
  if [ "$CI" = 1 ]; then ok "(a test run: no mail, no account)"; [ "$left" = 0 ]; return; fi
  pmset -g batt 2>/dev/null | grep -q "AC Power" && ok "plugged in" || todo "plug the Mac in and leave its lid open"
  case "$(answer_of account)" in yes|no) ok "own Claude account for two short test sessions: $(answer_of account)";; *) todo "say yes or no: may the test start two short sessions on this Mac's own Claude account (a few small messages)?";; esac
  if [ -f "$ST/mail-ok" ]; then ok "mail goes out ($(cat "$ST/mail-ok"))"; else todo "the 'started' mail to $HANDBACK_NAME has not gone out yet (START-HERE.md, step 1)"; fi
  [ "$left" = 0 ]
}
cmd_tools() {  # opens Apple's window to install the developer tools
  tools_ok && { say "already installed"; return; }; xcode-select --install 2>&1 | head -2; say "Apple's window is open: a person clicks Install and Agree. Then: bash kit.sh wait-tools"; }
cmd_wait_tools() {  # waits up to 9 minutes for that install
  local i; for i in $(seq 1 110); do tools_ok && { say "installed"; return 0; }; date +%s > "$ST/beat"; sleep 5; done; say "not there yet: run this again"; return 1; }
cmd_grant() {  # asks macOS for this terminal's two permissions and opens the right page
  build_ui || die "the helper did not build: results/logs/uidrive-build.txt (are the developer tools installed?)"
  "$UI" request
  local t; t="$("$UI" trust)"
  case "$t" in *"accessibility yes"*) case "$t" in *"screen yes"*) ;; *) open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";; esac ;;
    *) open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";; esac
  say "$t"
}
cmd_answer() {  # account yes|no: what the person said
  case "${1:-}=${2:-}" in account=yes|account=no) echo "$1=$2" >> "$ST/answers"; say "noted";; *) die "answer account yes|no";; esac; }

# ---------------------------------------------------------------- the source, the builds
cmd_fetch() {                                             # the open-source code at this kit's commit, and the two xterm.js packages
  if [ ! -f "$SRC/mac/Package.swift" ]; then
    [ -n "$COMMIT" ] || die "kit.conf names no COMMIT"
    local tmp="$ST/fetch"; rm -rf "$tmp"; mkdir -p "$tmp"
    curl -fsSL --retry 3 -o "$tmp/src.tar.gz" "https://codeload.github.com/$REPO/tar.gz/$COMMIT" || die "the code did not download from github.com/$REPO"
    mkdir -p "$tmp/src" && tar -xzf "$tmp/src.tar.gz" -C "$tmp/src" --strip-components 1 || die "the code did not unpack"
    rm -rf "$SRC"; mv "$tmp/src" "$SRC"; rm -rf "$tmp"
  fi
  local p name ver
  for p in $XTERM; do
    ver="${p##*-}"; name="${p%-*}"; [ -f "$SRC/node_modules/@xterm/$name/package.json" ] && continue
    mkdir -p "$SRC/node_modules/@xterm/$name"
    curl -fsSL --retry 3 "https://registry.npmjs.org/@xterm/$name/-/$name-$ver.tgz" | tar -xzf - -C "$SRC/node_modules/@xterm/$name" --strip-components 1 || die "@xterm/$name did not download"
  done
  if [ ! -d "$SRC/.git" ]; then                           # a history of its own: every fix is a commit, and the commits are the patch
    git -C "$SRC" init -q && printf 'node_modules\nmac/.build\nmac/test-out\n.DS_Store\n' >> "$SRC/.git/info/exclude"
    git -C "$SRC" add -A && gitc commit -q -m "base: $REPO $COMMIT" && git -C "$SRC" rev-parse HEAD > "$ST/base"
  fi
  say "code: github.com/$REPO at ${COMMIT:-(this checkout)}"
}
gitc() { git -C "$SRC" -c user.name="mac test" -c user.email="mac-test@localhost" -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
build_one() {                                             # debug | release
  local log="$LOGS/build-$1.txt" t0 rc; t0=$(date +%s)
  ( cd "$SRC/mac" && swift build $([ "$1" = release ] && echo "-c release") ) > "$log" 2>&1; rc=$?
  if [ $rc = 0 ]; then say "build $1: ok ($(( $(date +%s) - t0 )) s)"; else say "build $1: FAILED"; grep -E -A6 "error:" "$log" | head -60; tail -5 "$log"; fi
  return $rc
}
cmd_build() {  # [debug|release]: both by default (fetches the code first)
  [ -f "$SRC/mac/Package.swift" ] || cmd_fetch; case "${1:-both}" in debug) build_one debug;; release) build_one release;; *) build_one debug && build_one release;; esac; }
cmd_checks() {                                            # [m08,m13]: the scripted runs (all: about 20 minutes)
  [ -x "$DEBUG" ] || die "no build yet: bash kit.sh build"
  local only="${1:-}" name="checks${1:+-$(printf '%s' "$1" | tr ',' '-')}"
  CI_RUNS_ONLY="$only" bash "$SRC/mac/tools/ci-run.sh" "$DEBUG" > "$LOGS/$name.txt" 2>&1; local rc=$?
  rm -rf "$RES/$name"; cp -R "$SRC/mac/test-out" "$RES/$name"
  grep -E "^FAIL" "$LOGS/$name.txt"; grep -E "^---- summary" "$LOGS/$name.txt" || { tail -5 "$LOGS/$name.txt"; rc=1; }
  return $rc
}
cmd_try() {                                               # "<driver steps>" [options]: one driven run (mac/Tests/TESTDRIVER.md), its log printed
  local d="$ST/try"; rm -rf "$d"; mkdir -p "$d/state" "$d/home"; printf "PS1='\$ '\n" > "$d/home/.bash_profile"
  local steps="${1:-dump zones}"; shift || true
  perl -e 'alarm 60; exec @ARGV' -- "$DEBUG" --state-dir "$d/state" --home "$d/home" --shell /bin/bash --size 1400x900 --shot "$d/try.png" --do "$steps" "$@" > "$d/out.txt" 2>&1
  local rc=$?; tail -120 "$d/try.png.log.txt" 2>/dev/null || cat "$d/out.txt"; say "exit $rc, picture results/state/try/try.png"; return $rc
}
cmd_app() {                                               # the real .app, from the release build, in this folder
  [ -x "$SRC/mac/.build/release/ClaudeDeck" ] || die "no release build yet: bash kit.sh build"
  stop_one app; mkdir -p "$KIT/app"
  ( cd "$SRC/mac" && bash tools/make-app.sh "$KIT/app" ) > "$LOGS/make-app.txt" 2>&1 || { cat "$LOGS/make-app.txt"; die "make-app.sh failed"; }
  [ -x "$(app_bin)" ] || die "make-app.sh left no app at $(app_path)"
  if codesign --verify --deep --strict "$(app_path)" > "$LOGS/codesign.txt" 2>&1; then say "app: $(app_path) (its ad-hoc signature holds)"; else cat "$LOGS/codesign.txt"; die "the app's signature does not hold"; fi
}

# ---------------------------------------------------------------- running the app
cmd_begin() {                                             # once, after the person's part: keep the Mac awake, note what was there before
  [ -f "$ST/began" ] || now > "$ST/began"
  if ! alive "$(cat "$ST/pid.awake" 2>/dev/null)"; then nohup caffeinate -dimsu -t 28800 >/dev/null 2>&1 & echo $! > "$ST/pid.awake"; fi
  if [ ! -f "$ST/before" ]; then
    { [ -d "$(app_state)" ] && echo state=there || echo state=absent; } > "$ST/before"
    if [ -f "$HOME/.claude-code-account-aliases" ]; then cp -p "$HOME/.claude-code-account-aliases" "$ST/aliases.before"; echo aliases=there >> "$ST/before"; else echo aliases=absent >> "$ST/before"; fi
  fi
  if [ "$(cat "$ST/mail-ok" 2>/dev/null)" = "Apple Mail" ] && ! alive "$(cat "$ST/pid.watchdog" 2>/dev/null)"; then
    nohup bash "$KIT/kit.sh" watchdog >/dev/null 2>&1 & echo $! > "$ST/pid.watchdog"
  fi
  say "the Mac stays awake for 8 hours or until 'finish'; began $(cat "$ST/began")"
}
cmd_scratch() {                                           # start | stop | again: a throwaway deck, no Claude, its own folder
  case "${1:-}" in start) shift; start_debug scratch "$@";; stop) stop_one scratch;; again) stop_one scratch; start_debug scratch;; *) die "scratch start|stop|again";; esac
}
cmd_asks() {                                              # a scratch deck with one made-up ask page on it (the ask pane)
  local d="$ST/asks"; rm -rf "$d"; mkdir -p "$d/state" "$d/pages"
  local id="ask_kit-test_aaaaaaaa_r1_1215-1200_abcd"
  cp "$SRC/mac/Tests/askhost-test/fakepage.html" "$d/pages/$id.html" || die "no fake ask page in the source"
  printf '{"session_id":"aaaaaaaa-1111-2222-3333-444444444444","session_name":"kit-test","account":"","answers":{},"rounds":[{"round":1,"id":"%s","page":"%s","created":"%s","items":[{"qid":"Q1","key":"r1-Q1","title":"first question","question":"first question?"},{"qid":"Q2","key":"r1-Q2","title":"second question","question":"second question?"}],"status":"open","source":"skill","background":false,"read_at":null}]}\n' \
    "$id" "$d/pages/$id.html" "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" > "$d/state/aaaaaaaa-1111-2222-3333-444444444444.json"
  stop_one scratch; ASKS_DIR="$d/state" start_debug scratch --asks
}
cmd_serve() {                                             # start | stop | copy-link: a second scratch deck to be a remote OF, on this Mac only
  case "${1:-}" in
    start) start_debug serve --serve 8811; sleep 2; say "it serves on 127.0.0.1:8811";;
    stop) stop_one serve;;
    copy-link) serve_link | tr -d '\n' | pbcopy; say "its link is on the clipboard (a throwaway: it works on this Mac, while that deck runs)";;
    *) die "serve start|stop|copy-link";;
  esac
}
serve_link() { printf 'http://127.0.0.1:8811/?t=%s' "$(grep -o '"token": *"[^"]*"' "$ST/serve/settings.json" | head -1 | sed 's/.*: *"\(.*\)"/\1/')"; }
cmd_real() {                                              # start | second | stop | forget: the .app as a person opens it
  case "${1:-}" in
    start) [ -n "$(pid_of app)" ] || open "$(app_path)"; local i; for i in $(seq 1 30); do [ -n "$(pid_of app)" ] && break; sleep 0.5; done
           echo app > "$ST/target"; wait_window "$(pid_of app)" || die "the app shows no window (running: $([ -n "$(pid_of app)" ] && echo yes || echo no))"; say "the app runs, process $(pid_of app); ui and shot now act on it";;
    second) open -n "$(app_path)"; sleep 4; say "processes of the app now: $(pgrep -f "^$(app_bin)" | wc -l | tr -d ' ')";;
    stop) stop_one app;;
    forget) stop_one app; security delete-generic-password -s "$(edname MAC_BUNDLE_ID).link" -a deck-link >/dev/null 2>&1; defaults delete "$(edname MAC_BUNDLE_ID)" deckMode >/dev/null 2>&1; say "the app has forgotten which deck it was on: its next start asks";;
    token-check) if ps -axo command= | grep -F "$(app_bin)" | grep -q "[?&]t="; then say "BAD: the app's command line shows a deck token"; return 1; else say "good: no deck token on the app's command line"; fi;;
    *) die "real start|second|stop|forget|token-check";;
  esac
}
cmd_target() {  # [scratch|serve|app]: which running deck ui and shot act on
  case "${1:-}" in scratch|serve|app) echo "$1" > "$ST/target"; say "ui and shot act on $1";; *) say "$(target)";; esac; }
cmd_ui() {                                                # <uidrive command> <arguments>: without the process id, it is the target's
  local c="${1:-}"; [ -n "$c" ] || die "ui <click|key|text|drag|scroll|chord|place|ax|info|windows|front|move> ..."; shift
  local p; p="$(target_pid)" || exit 1; "$UI" "$c" "$p" "$@"
}
cmd_shot() {                                              # <name> [area]: results/shots/<name>.png at 1x (its pixels are ui's points) and <name>.full.png
  local name="${1:-}" mode="${2:-window}" dir="$SHOTS" p dim; [ -n "$name" ] || die "shot <name> [area]"
  case "$name" in *[!A-Za-z0-9._-]*) die "shot: letters, digits, . _ - only";; esac
  [ "$(target)" = app ] && dir="$PRIV"                    # the app under the person's own account: stays on this Mac unless `share`d
  p="$(target_pid)" || exit 1; dim="$("$UI" shot "$p" "$dir/$name.full.png" "$mode")" || exit $?
  cp "$dir/$name.full.png" "$dir/$name.png"; dim="${dim%% *}"; sips -z "${dim#*x}" "${dim%x*}" "$dir/$name.png" >/dev/null 2>&1
  say "${dir#$KIT/}/$name.png ${dim} (and .full)"
}
cmd_share() {  # <name>: a private picture that may go into the handback
  [ -f "$PRIV/${1:-}.png" ] || die "no private picture ${1:-}"; cp "$PRIV/$1.png" "$SHOTS/$1.png"; say "$1 goes into the handback"; }
cmd_log() {                                               # [n]: the target's deck.log, its newest lines
  local f; case "$(target)" in app) f="$(app_state)/local/deck.log";; *) f="$ST/$(target)/deck.log";; esac
  [ -f "$f" ] && tail -n "${1:-30}" "$f" || say "no deck.log at $f"
}
cmd_clip() {  # get | set <text>: the clipboard
  case "${1:-get}" in get) pbpaste;; set) shift; printf '%s' "$*" | pbcopy; say "set";; esac; }
cmd_crashes() {  # crash reports of the app since the start
  local d="$HOME/Library/Logs/DiagnosticReports" f; mkdir -p "$RES/crashes"
  [ -f "$ST/began" ] && [ -d "$d" ] && find "$d" -name 'ClaudeDeck*' -newer "$ST/began" -exec cp {} "$RES/crashes/" \; 2>/dev/null
  f="$(ls "$RES/crashes" 2>/dev/null | wc -l | tr -d ' ')"; say "crash reports since the start: $f"; [ "$f" = 0 ]; }
cmd_soak() {                                              # <minutes>: the target runs on; memory and processor every 15 s
  local mins="${1:-20}" p end csv="$RES/soak.csv"; p="$(target_pid)" || exit 1; end=$(( $(date +%s) + mins * 60 )); echo "seconds,rss_mb,cpu_percent" > "$csv"
  local t0; t0=$(date +%s); vmmap -summary "$p" 2>/dev/null | grep "Physical footprint:" | head -1 | sed 's/^/start: /'
  while [ "$(date +%s)" -lt "$end" ]; do
    alive "$p" || { say "THE APP DIED after $(( $(date +%s) - t0 )) s"; cmd_crashes; return 1; }
    date +%s > "$ST/beat"; ps -o rss=,%cpu= -p "$p" | awk -v t="$(( $(date +%s) - t0 ))" '{printf "%d,%.0f,%s\n", t, $1/1024, $2}' >> "$csv"; sleep 15
  done
  vmmap -summary "$p" 2>/dev/null | grep "Physical footprint:" | head -1 | sed 's/^/end:   /'
  awk -F, 'NR==2 {f=$2} NR>1 {n++; l=$2; c+=$3; if ($2>m) m=$2; if ($3+0>=x+0) x=$3+0} END {printf "memory (resident): first %s MB, last %s MB, most %s MB; processor: %.1f %% on average, %s %% at most (%d readings)\n", f, l, m, c/n, x, n}' "$csv"
}

# ---------------------------------------------------------------- results
cmd_note() {                                              # <id> <pass|fail|fixed|gap|skip> "<what was seen>"
  case "${2:-}" in pass|fail|fixed|gap|skip) ;; *) die 'note <id> <pass|fail|fixed|gap|skip> "<what was seen>"';; esac
  [ -n "${3:-}" ] || die "note: say what was seen"
  printf '%s\t%s\t%s\t%s\n' "$(now)" "$1" "$2" "$(printf '%s' "$3" | tr '\t\n' '  ')" >> "$RES/results.tsv"; say "noted: $1 $2"
}
cmd_status() {  # where the run stands: what runs, the fixes, every test's last note
  say "kit $KIT_ID, began $(cat "$ST/began" 2>/dev/null || echo 'not yet'), now $(now)"
  local n; for n in scratch serve app; do [ -n "$(pid_of $n)" ] && say "running: $n ($(pid_of $n))"; done; say "ui acts on: $(target)"
  [ -d "$SRC/.git" ] && git -C "$SRC" log --oneline | sed '$d' | sed 's/^/fix: /'
  [ -f "$RES/results.tsv" ] && awk -F'\t' '{r[$2]=$3; w[$2]=$4; if (!($2 in o)) {o[$2]=++n; id[n]=$2}} END {for (i=1;i<=n;i++) printf "%-5s %-6s %s\n", id[i], r[id[i]], w[id[i]]}' "$RES/results.tsv" || say "no test noted yet"
}
cmd_fix() {                                               # "<what was wrong, what changed>": the source as it is now becomes one commit
  [ -n "${1:-}" ] || die 'fix "<what was wrong, what changed>"'
  git -C "$SRC" add -A && gitc commit -q -m "$1" && git -C "$SRC" log -1 --stat --format='fix %h: %s'
}
cmd_undo() {  # throws away the changes since the last fix
  git -C "$SRC" checkout -q -- . && git -C "$SRC" clean -fdq -e node_modules -e mac/.build -e mac/test-out && say "back to the last fix (or the base)"; }
cmd_handback() {  # the results as a mail text and a zip (results/handback)
  cmd_crashes >/dev/null; python3 -I "$KIT/handback.py" "$KIT" "${1:-results}"; }

# ---------------------------------------------------------------- mail (Apple Mail; START-HERE.md has the other way)
send_mail() {                                             # subject, body file, [attachment]
  osascript - "$HANDBACK_TO" "$1" "$2" "${3:-}" <<'AS'
on run argv
  set theBody to read POSIX file (item 3 of argv) as «class utf8»
  set thePath to item 4 of argv
  tell application "Mail"
    if (count of accounts) is 0 then error "Apple Mail has no account on this Mac"
    set m to make new outgoing message with properties {subject:(item 2 of argv), content:theBody, visible:false}
    tell m
      make new to recipient at end of to recipients with properties {address:(item 1 of argv)}
      if thePath is not "" then
        set f to (POSIX file thePath) as alias
        tell content to make new attachment with properties {file name:f} at after the last paragraph
      end if
    end tell
    delay 5
    send m
  end tell
  return "handed to Apple Mail"
end run
AS
}
cmd_mail() {                                              # started | results | used-other
  [ "$CI" = 1 ] && { say "(a test run: no mail)"; return 0; }
  [ -n "$HANDBACK_TO" ] || die "kit.conf names no HANDBACK_TO"
  case "${1:-}" in
    started) printf 'The Mac test (%s) has started on a Mac with macOS %s. It runs by itself for two to four hours; the results come as a second mail.\n' "$KIT_ID" "$(sw_vers -productVersion)" > "$RES/started.txt"
             send_mail "[deck-mac-test] STARTED $KIT_ID" "$RES/started.txt" && echo "Apple Mail" > "$ST/mail-ok";;
    used-other) echo "${2:-another mail tool}" > "$ST/mail-ok"; say "noted";;
    results) local s; s="$(cat "$RES/handback/subject.txt")" || die "no handback yet: bash kit.sh handback"
             send_mail "$s" "$RES/handback/email.txt" "$RES/handback/deck-mac-test-$KIT_ID.zip" && now > "$ST/sent" && say "sent: $s";;
    *) die "mail started|results|used-other";;
  esac
}
cmd_watchdog() {                                          # started by `begin`: an hour without a kit command = the session stopped; mail what there is
  while sleep 60; do
    [ -f "$ST/sent" ] && exit 0
    [ $(( $(stat -f %m "$ST/beat") + 3600 )) -gt "$(date +%s)" ] && continue
    python3 -I "$KIT/handback.py" "$KIT" stopped > "$LOGS/watchdog.txt" 2>&1
    send_mail "$(cat "$RES/handback/subject.txt")" "$RES/handback/email.txt" "$RES/handback/deck-mac-test-$KIT_ID.zip" >> "$LOGS/watchdog.txt" 2>&1 && now > "$ST/sent-stopped"
    exit 0
  done
}
cmd_finish() {                                            # after the mail: stop what runs, remove what the app made for itself
  local n; for n in app serve scratch; do stop_one $n; done
  if [ "$(sed -n 's/^state=//p' "$ST/before" 2>/dev/null)" = absent ] && [ -n "$(edname STATE_DIR)" ] && [ -d "$(app_state)" ]; then rm -rf "$(app_state)"; say "removed the app's own folder ($(app_state))"; fi
  if [ -n "$(edname MAC_BUNDLE_ID)" ]; then
    security delete-generic-password -s "$(edname MAC_BUNDLE_ID).link" -a deck-link >/dev/null 2>&1; defaults delete "$(edname MAC_BUNDLE_ID)" >/dev/null 2>&1
  fi
  if [ -f "$ST/aliases.before" ]; then cmp -s "$ST/aliases.before" "$HOME/.claude-code-account-aliases" || { cp -p "$ST/aliases.before" "$HOME/.claude-code-account-aliases"; say "the account keyword file is as it was before"; }
  elif [ "$(sed -n 's/^aliases=//p' "$ST/before" 2>/dev/null)" = absent ] && [ -f "$HOME/.claude-code-account-aliases" ]; then rm -f "$HOME/.claude-code-account-aliases"; say "removed the account keyword file the app had made"; fi
  for n in awake watchdog; do alive "$(cat "$ST/pid.$n" 2>/dev/null)" && kill "$(cat "$ST/pid.$n")" 2>/dev/null; rm -f "$ST/pid.$n"; done
  say "done. What is left is this folder ($KIT): it can go in the Trash. The terminal's two permissions can be switched off again in System Settings > Privacy & Security."
}
cmd_help() {  # this list
  sed -nE 's/^cmd_([a-z_]+)\(\) \{ *# (.*)$/\1	\2/p' "$KIT/kit.sh" | while IFS="$(printf '\t')" read -r n d; do printf '  %-11s %s\n' "$(printf '%s' "$n" | tr _ -)" "$d"; done
}

c="${1:-help}"; [ $# -gt 0 ] && shift
f="cmd_$(printf '%s' "$c" | tr '-' '_')"
type "$f" >/dev/null 2>&1 || die "no command '$c' (bash kit.sh help)"
is_mac || [ "$CI" = 1 ] || case "$c" in help|note|status|handback) ;; *) die "macOS only";; esac
"$f" "$@"
