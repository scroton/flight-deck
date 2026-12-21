# mac/tools/ci-runs/mone-onedeck.sh - one deck at a time on a Mac (OneDeck.swift; core/deck/onedeck.hpp).
# Sourced by ../ci-run.sh: uses its `run`, $BIN, $WORK, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN on this PC: written on Windows.
# The setting is this Mac's own (UserDefaults `oneDeckAtATime`); a run turns it on with `-oneDeckAtATime YES`, which
# UserDefaults reads from the command line. Every deck here is on a scratch state folder, so its shared folder is the
# one CLAUDE_DECK_SHARED_DIR names and it never looks at a real deck's processes or files.
# "The other deck" is a marker file (active.json, as the Electron deck writes it) naming a process this script started
# (`sleep`): its pid is alive, its file is /bin/sleep, its heartbeat is now.
# The Mac's /bin/bash is 3.2: no apostrophe inside "$( ... )", no line break inside ${X%...} in double quotes.

mone_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
mone_has() { # <file> <fixed text> <what>
  if [ -f "$1" ] && grep -q -F -- "$2" "$1"; then mone_report 0 "mone: $3"; else mone_report 1 "mone: $3 (no line with: $2)"; fi
}
mone_marker() { # <shared folder> <pid> <live sessions>: the Electron deck's marker, its heartbeat now
  mkdir -p "$1"
  mone_beat="$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"
  printf '{"v":1,"deck":"electron","running":true,"pid":%s,"exe":"/bin/sleep","args":[],"stateDir":"%s","startedAt":"%s","heartbeatAt":"%s","liveSessions":%s}' "$2" "$WORK/mone-electron-state" "$mone_beat" "$mone_beat" "$3" > "$1/active.json"
}

MONE="$WORK/mone"
rm -rf "$MONE"; mkdir -p "$MONE/blocked/state" "$MONE/blocked/home" "$MONE/shared-busy" "$MONE/shared-idle" "$MONE/shared-off"
/bin/sleep 240 &
MONE_PID=$!

# (1) the other deck runs with 3 sessions: this deck says so and ends; it made no deck and wrote nothing
mone_marker "$MONE/shared-busy" "$MONE_PID" 3
CLAUDE_DECK_SHARED_DIR="$MONE/shared-busy" perl -e 'alarm 40; exec @ARGV' -- "$BIN" \
  --state-dir "$MONE/blocked/state" --home "$MONE/blocked/home" --shell /bin/bash --size 1400x900 -oneDeckAtATime YES --do "wait 200" \
  > "$OUT/mone-blocked.stdout.txt" 2>&1
mone_has "$OUT/mone-blocked.stdout.txt" "onedeck: blocked - The other deck is running with 3 sessions - quit it first (the Electron deck runs (pid $MONE_PID) with 3 live sessions (its marker))" "the other deck with 3 sessions blocks this one, in the strip's words"
if [ ! -f "$MONE/blocked/state/tiles.json" ] && [ ! -f "$MONE/blocked/state/running.json" ] && [ ! -f "$MONE/blocked/state/settings.json" ] && [ ! -f "$MONE/blocked/state/onedeck.json" ]; then
  mone_report 0 "mone: blocked: no tiles.json, running.json, settings.json or onedeck.json was written"
else mone_report 1 "mone: blocked: the state folder has files: $(ls "$MONE/blocked/state" | tr '\n' ' ')"; fi
mone_has "$MONE/shared-busy/active.json" '"deck":"electron"' "blocked: the other deck's marker is as it was"

# (2) the other deck runs with NO live session: this deck starts, and the marker becomes its own
mone_marker "$MONE/shared-idle" "$MONE_PID" 0
export CLAUDE_DECK_SHARED_DIR="$MONE/shared-idle"
run mone-idle "log:zones:" \
  --after 1200 -oneDeckAtATime YES \
  --do "zone new-shell; wait 1500; dump zones"
unset CLAUDE_DECK_SHARED_DIR
mone_has "$OUT/mone-idle.stdout.txt" "onedeck: at start: " "the other deck with no session: this deck goes on to the shared layout"
mone_has "$MONE/shared-idle/active.json" '"deck": "native"' "started: the marker is this deck's"
mone_has "$MONE/shared-idle/active.json" '"running": false' "ended: the marker says it stopped"
if [ -f "$MONE/shared-idle/shared-layout.json" ]; then mone_report 0 "mone: started, a session made: the shared layout was written"; else mone_report 1 "mone: started: no shared-layout.json in the shared folder ($(ls "$MONE/shared-idle" | tr '\n' ' '))"; fi

# (3) the setting off (as shipped): the same busy marker blocks nothing, and nothing is written in the shared folder
mone_marker "$MONE/shared-off" "$MONE_PID" 3
export CLAUDE_DECK_SHARED_DIR="$MONE/shared-off"
run mone-off "log:zones:" \
  --after 1200 \
  --do "wait 600; dump zones"
unset CLAUDE_DECK_SHARED_DIR
mone_has "$MONE/shared-off/active.json" '"deck":"electron"' "off: the other deck's marker is untouched"
if [ ! -f "$MONE/shared-off/shared-layout.json" ] && ! grep -q "onedeck:" "$OUT/mone-off.stdout.txt" 2>/dev/null; then mone_report 0 "mone: off: no shared layout, no guard"; else mone_report 1 "mone: off: the rule ran although the setting is off"; fi

kill "$MONE_PID" 2>/dev/null || true

# (4) Settings > Layout has the box, unticked
run mone-settings "log:m09 check set-mac-onedeck" \
  --after 1200 \
  --do "zone tool settings-btn; wait 1000; dump m09"
mone_has "$OUT/mone-settings.png.log.txt" "m09 check set-mac-onedeck=0" "Settings > Layout: the box, off"
