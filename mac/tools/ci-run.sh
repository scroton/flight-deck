#!/usr/bin/env bash
# mac/tools/ci-run.sh — three short driven runs of the built Mac shell, for a GitHub macOS runner. UNRUN: written on Windows.
# Builds nothing. Takes the built binary, runs it under the test driver (mac/Tests/TESTDRIVER.md) with a scratch state
# folder and a fake home, and collects pictures + logs in mac/test-out/. Never stops at the first failure: it always
# prints one line per run and a summary, and exits non-zero if any run failed.
#
#   cd mac && swift build && tools/ci-run.sh .build/debug/ClaudeDeck
#
# A run is `ok` when the process exited 0 within 60 s, its log ends `DONE steps=<n> failed=0`, and the run's own check
# (below) holds. Needs a logged-in screen (a window is shown); on a runner `--shot-mode auto` falls back to screencapture.
set -u

BIN="${1:-}"
if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
  echo "usage: $0 <built ClaudeDeck binary>" >&2
  exit 2
fi
case "$BIN" in /*) ;; *) BIN="$PWD/$BIN" ;; esac

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/../test-out"
mkdir -p "$OUT"
WORK="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/deck-ci.XXXXXX")" || { echo "no scratch folder" >&2; exit 2; }
touch "$WORK/stamp"
# release 41: the deck looks for Claude Code itself (core/deck/deck.hpp claudeLookup) and offers it only where found. A test deck
# keeps the Claude it had: an EMPTY file stands for it (nothing starts it - a driven run has Claude off). A run that wants no
# Claude names a path that is not a file: `CLAUDE_DECK_CLAUDE="$WORK/no-claude" run ...` (ci-runs/m22-anyai.sh).
: > "$WORK/fake-claude"; chmod +x "$WORK/fake-claude"
export CLAUDE_DECK_CLAUDE="${CLAUDE_DECK_CLAUDE:-$WORK/fake-claude}"
export BASH_SILENCE_DEPRECATION_WARNING=1      # the shell tile runs /bin/bash: no "default shell is now zsh" line on its screen

PASS=0
FAILN=0
SUMMARY=""
# which edition this tree is (Sources/ClaudeDeck/Edition.swift: the public export swaps that file): a few runs differ,
# e.g. the public build has no "Move every session" (ci-runs/m13-moveall.sh)
CI_EDITION=private
grep -q 'isPublic = true' "$HERE/../Sources/ClaudeDeck/Edition.swift" 2>/dev/null && CI_EDITION=public
export CI_EDITION
echo "edition: $CI_EDITION"
: > "$OUT/summary.txt"      # written line by line too: a run that is cut short still leaves what it got to

# run <name> <check> <driver args…>      check: "" | log:<fixed text a line of the log must start with / contain> | screen:<exact output line>
run() {
  name="$1"; check="$2"; shift 2
  d="$WORK/$name"
  mkdir -p "$d/state" "$d/home"
  printf "PS1='\$ '\n" > "$d/home/.bash_profile"          # a bare prompt; bash -l reads this and nothing of the runner's
  png="$OUT/$name.png"
  log="$png.log.txt"
  rm -f "$png" "$log" "$OUT/n-$name.png"
  start="$(date +%s)"
  perl -e 'alarm 60; exec @ARGV' -- "$BIN" \
    --state-dir "$d/state" --home "$d/home" --shell /bin/bash --size 1400x900 --shot "$png" "$@" \
    > "$OUT/$name.stdout.txt" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  why=""
  [ "$rc" -eq 0 ] || why="exit $rc"
  if [ ! -f "$log" ]; then
    why="${why:+$why; }no log"
  elif ! grep -q '^DONE steps=[0-9]* failed=0$' "$log"; then
    done_line="$(grep '^DONE ' "$log" | tail -n 1)"
    why="${why:+$why; }${done_line:-no DONE line}"
  fi
  case "$check" in
    screen:*)
      want="${check#screen:}"
      if [ -f "$log" ] && ! grep -q "^|$want *\$" "$log"; then why="${why:+$why; }screen lacks '$want'"; fi ;;
    log:*)
      want="${check#log:}"
      if [ -f "$log" ] && ! grep -q -F "$want" "$log"; then why="${why:+$why; }log lacks '$want'"; fi ;;
  esac
  [ -f "$png" ] || why="${why:+$why; }no picture"
  if [ -z "$why" ]; then
    PASS=$((PASS + 1)); line="ok   $name (${secs}s)"
  else
    FAILN=$((FAILN + 1)); line="FAIL $name (${secs}s): $why"
  fi
  echo "$line"
  echo "$line" >> "$OUT/summary.txt"
  SUMMARY="$SUMMARY$line
"
}

# (a) launch only: what is on screen, what the deck thinks
run launch "log:zones:" \
  --after 2500 \
  --do "dump zones; dump state; dump tiles; dump layout"

# (b) a shell tile: click New terminal, type a command, read the screen
run shell "screen:hello-from-mac" \
  --after 1200 \
  --do "zone new-shell; wait 1500; text echo hello-from-mac; key enter; wait 800; dump screen; dump calls; shot shell"

# (c) the palette: open with its key, list its rows, picture, close
run palette "log:zone palette-row" \
  --after 1200 \
  --do "key cmd+shift+P; wait 300; dump zones; shot palette; key esc"

# (d) the tile menu and Settings: every row the menu of a shell tile has (the list a refactor must not change), a second
#     tile beside the first, the rename box, the Settings panel
run menu "log:zone menu-row" \
  --after 1200 \
  --do "zone new-shell; wait 1200; rzone tile sel; dump zones; zone new-shell; wait 1200; dump tiles; dump layout; shot two; zone tool settings-btn; wait 500; dump zones; dump state; shot settings; key esc"

# the feature packages' own runs: one file each in ci-runs/ (sourced in name order; each calls `run` as above), so a
# package adds a file here and never edits this script
# CI_RUNS_ONLY="m08,m13" runs only those packages' files (a by-hand run on the private repo, where Mac minutes count)
for f in "$HERE"/ci-runs/*.sh; do
  [ -f "$f" ] || continue
  if [ -n "${CI_RUNS_ONLY:-}" ]; then
    case ",$CI_RUNS_ONLY," in *",$(basename "$f" | cut -d- -f1),"*) ;; *) continue ;; esac
  fi
  . "$f"
done

# a crash leaves a report; keep the ones this script's runs made
if [ -d "$HOME/Library/Logs/DiagnosticReports" ]; then
  find "$HOME/Library/Logs/DiagnosticReports" -name 'ClaudeDeck*' -newer "$WORK/stamp" -exec cp {} "$OUT/" \; 2>/dev/null
fi

echo "---- summary: $PASS ok, $FAILN FAIL (pictures and logs in $OUT)"
printf '%s' "$SUMMARY" > "$OUT/summary.txt"
rm -rf "$WORK"
[ "$FAILN" -eq 0 ]
