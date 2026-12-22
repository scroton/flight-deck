# mac/tools/ci-runs/m23-owntiles.sh - the person's own tiles (OwnTiles.swift, CloudPane.swift): a web tile and a program tile.
# Sourced by ../ci-run.sh: uses its `run`, $BIN, $WORK, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# No network: no web site is ever loaded. A local python http.server on 127.0.0.1 takes the rows' https origins
# (`--web-base`), and the rows name example.com-style hosts. No browser is opened: a driven run logs `OPEN <url>`.
# Each run's deck is a scratch one whose settings.json is written before it starts. The program is /bin/sh.
# Step added by OwnTiles.swift: ownrule <row url> <url> (what the address rules say, into `dump m17`).
#
# What a runner cannot show (a person at a Mac): a real sign-in that stays after a restart, the upload sheet, sound stopping
# when the page leaves the screen, a redirect to another host, letters outside ASCII into a program.

m23_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m23_has() { # <run> <fixed text the log must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m23_report 0 "$1: $3"; else m23_report 1 "$1: $3 (log lacks '$2')"; fi
}
m23_hasnt() { # <run> <fixed text the log must NOT contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m23_report 0 "$1: $3"; else m23_report 1 "$1: $3 (log has '$2')"; fi
}
m23_line_has() { # <run> <fixed text of the line> <fixed text that line must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -F -- "$2" "$l" | grep -q -F -- "$3"; then m23_report 0 "$1: $4"; else m23_report 1 "$1: $4 (no line with '$2' has '$3')"; fi
}
m23_stores() { # <run> <row id>: the different data stores of that row's panes, over every dump
  grep -F -- "cloudId=web:$2|" "$OUT/$1.png.log.txt" 2>/dev/null | sed -n 's/.* store=\([^ ]*\) .*/\1/p' | sort -u
}

# ---- the stand-in site
M23_SITE="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/m23-site.XXXXXX")"
M23_PID=""
M23_PORT=""
if command -v python3 >/dev/null 2>&1; then
  mkdir -p "$M23_SITE/app"
  printf '<!doctype html><title>M23 stand-in page</title><body style="background:#234;color:#ddd">stand-in <input type="file"> <a href="https://example.org/out" target="_blank">out</a></body>\n' > "$M23_SITE/app/index.html"
  M23_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 -m http.server "$M23_PORT" --bind 127.0.0.1 --directory "$M23_SITE" > "$M23_SITE/server.log" 2>&1 &
  M23_PID=$!
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    curl -s -o /dev/null "http://127.0.0.1:$M23_PORT/app/" && break
    sleep 0.25
  done
fi
if [ -z "$M23_PID" ] || [ -z "$M23_PORT" ]; then
  m23_report 1 "m23: no stand-in page server (python3 missing?): the web view runs will fail their own checks"
  M23_PORT=1
fi
M23_BASE="http://127.0.0.1:$M23_PORT"

# m23_state <state folder>: settings.json with two web rows and two program rows (the second also for remote desks)
m23_state() {
  mkdir -p "$1"
  python3 - "$1/settings.json" <<'M23PY'
import json, sys
standin = r"""printf '\033]0;stand-in\007READY\n'; env | grep '^CLAUDE_DECK' | sed 's/=.*//;s/^/ENV /'; while read l; do [ "$l" = quit ] && exit 3; echo "GOT $l"; done"""
json.dump({
  "webTiles": [{"id": "aaaa1111", "name": "Alphaweb", "url": "https://a.example/app/"},
               {"id": "bbbb2222", "name": "Bravoweb", "url": "https://b.example/app/"}],
  "programTiles": [{"id": "dddd0001", "name": "Standin", "command": "/bin/sh", "args": ["-c", standin], "cwd": "", "remote": False},
                   {"id": "dddd0003", "name": "Phoneok", "command": "/bin/sh", "args": ["-c", "echo ticked; sleep 120"], "cwd": "", "remote": True}],
}, open(sys.argv[1], "w"))
M23PY
}

# (1) a square makes the tile; its page is the stand-in, under the row's address and the row's own store; two rows, two
#     stores; two tiles of one row, one store
m23_state "$WORK/m23-web/state"
run m23-web "log:title='M23 stand-in page'" \
  --after 1500 --web-base "$M23_BASE" \
  --do "dump zones; zone new-web aaaa1111; wait 4000; dump m17; zone new-web bbbb2222; wait 4000; zone new-web aaaa1111; wait 4000; dump m17; dump tiles; dump zones; shot web"
m23_has m23-web "zone new-web aaaa1111" "a square per web row"
m23_has m23-web "zone new-program dddd0001" "a square per program row"
m23_line_has m23-web "cloudId=web:aaaa1111|" "web=1 card=0" "the pane is a web view"
m23_line_has m23-web "cloudId=web:aaaa1111|" "loaded=1" "the page loaded"
m23_line_has m23-web "cloudId=web:aaaa1111|" "url='https://a.example/app/'" "its address is shown as the row's (the stand-in mapped back)"
SA="$(m23_stores m23-web aaaa1111)"; SB="$(m23_stores m23-web bbbb2222)"
if [ -n "$SA" ] && [ -n "$SB" ] && [ "$SA" != "$SB" ] && [ "$(printf '%s\n' "$SA" | wc -l | tr -d ' ')" = "1" ]; then m23_report 0 "m23-web: a store per row, shared by the row's tiles"; else m23_report 1 "m23-web: stores ('$SA' / '$SB')"; fi

# (2) zoom and a click on the name load nothing again; Cmd+R and the button do; a zoomed-over page is hidden with its media
#     paused and closed after its time; the menu's rows; the browser row
m23_state "$WORK/m23-walk/state"
run m23-walk "log:web pane closed" \
  --after 1500 --web-base "$M23_BASE" --web-grace 1000,3000 \
  --do "zone new-web aaaa1111; wait 4000; key cmd+shift+enter; wait 1500; key cmd+shift+enter; wait 1500; zone pane-name sel; wait 1500; key cmd+r; wait 1500; zone tile-action sel reload; wait 1500; rzone tile sel; wait 300; dump zones; menu Open Alphaweb; wait 300; dump calls; zone new-program dddd0001; wait 3000; key cmd+shift+enter; wait 6000; dump m17; shot walk"
n="$(grep -c -F "web redraw" "$OUT/m23-walk.png.log.txt" 2>/dev/null)"
if [ "$n" = "2" ]; then m23_report 0 "m23-walk: zoom loads nothing again; Cmd+R and the button do"; else m23_report 1 "m23-walk: $n reloads, 2 expected (Cmd+R and the button, none for a zoom or a name click)"; fi
m23_has m23-walk "label='Reload Alphaweb'" "the menu reloads it"
m23_has m23-walk "label='Remove the tile'" "and removes it"
m23_has m23-walk "OPEN https://a.example/app/" "the menu row asks for the row's address in the browser"
m23_has m23-walk "hidden: media paused" "off screen: its media is paused at once"
m23_has m23-walk "web pane closed" "and it is closed after its time"

# (3) no stand-in: a test loads no web site, the card says so
m23_state "$WORK/m23-nobase/state"
run m23-nobase "log:cloudId=web:aaaa1111|" \
  --after 1500 \
  --do "zone new-web aaaa1111; wait 2000; dump m17; dump zones; shot nobase"
m23_line_has m23-nobase "cloudId=web:aaaa1111|" "web=0 card=1" "no web view"
m23_line_has m23-nobase "cloudId=web:aaaa1111|" "why='(a test run: no web site is ever loaded)'" "and the card says why"
m23_has m23-nobase "label='Open Alphaweb in the browser'" "the card's link names the row"

# (4) the address rules, the Swift twin of core/deck/owntiles.hpp
run m23-rules "log:own rule" \
  --after 1200 \
  --do "ownrule https://a.example/app https://sub.a.example/x; ownrule https://a.example/app https://a.example.evil.example/; ownrule https://www.a.example/ https://a.example/; ownrule https://a.example/ http://a.example/; ownrule https://a.example/ https://u:p@a.example/; ownrule https://a.example/ https://nota.example/; dump m17"
m23_has m23-rules "url=https://sub.a.example/x ok=1 may=1" "a subdomain may"
m23_has m23-rules "url=https://a.example.evil.example/ ok=1 may=0" "a look-alike may not"
m23_has m23-rules "row=https://www.a.example/ url=https://a.example/ ok=1 may=1" "www in the row"
m23_has m23-rules "url=http://a.example/ ok=0 may=0 frame=1" "plain http may not be a page, may be a frame"
m23_has m23-rules "url=https://u:p@a.example/ ok=0 may=0" "a sign-in inside an address is refused"
m23_has m23-rules "url=https://nota.example/ ok=1 may=0" "another host may not"

# (5) the program tile: it runs, gets two CLAUDE_DECK variables, echoes, names the tile, ends, Enter starts it again
m23_state "$WORK/m23-program/state"
run m23-program "log:GOT hello" \
  --after 1500 \
  --do "zone new-program dddd0001; wait 3000; key cmd+shift+enter; wait 1500; dump screen; text hello; key enter; wait 1000; dump screen; dump tiles; text quit; key enter; wait 2000; dump screen; text x; wait 500; dump screen; key enter; wait 3000; dump screen; dump calls; shot program"
m23_line_has m23-program "newTile" "\"ownId\":\"dddd0001\"" "the square sends the row's id"
m23_has m23-program "|READY" "the program runs in the tile"
env23="$(grep '^|ENV CLAUDE_' "$OUT/m23-program.png.log.txt" 2>/dev/null | sed 's/ *$//' | sort -u | tr '\n' ' ')"
if [ "$env23" = "|ENV CLAUDE_DECK_STATE |ENV CLAUDE_DECK_TILE " ]; then m23_report 0 "m23-program: it gets the tile's id and the state file, no more"; else m23_report 1 "m23-program: variables '$env23'"; fi
m23_has m23-program "|GOT hello" "what is typed reaches it"
m23_has m23-program "title='stand-in'" "its own title names the tile"
m23_has m23-program "the program has ended (exit code 3)" "the deck says how it ended"
m23_hasnt m23-program "process exited with code" "and no exit line of the shell's own"

# (6) a second start on the same state folder: the tile is back and its program is started again
run m23-again "log:|READY" \
  --state-dir "$WORK/m23-program/state" --after 4000 \
  --do "dump tiles; sel stand-in; wait 500; dump screen"
m23_has m23-again "kind=program" "the program tile is back"

# (7) Settings: the two blocks; a rename, a removed web row (its sign-in deleted), Save; a refused address
m23_state "$WORK/m23-settings/state"
run m23-settings "log:m09 own web 1" \
  --after 1500 --web-base "$M23_BASE" \
  --do "zone new-web bbbb2222; wait 3000; zone tool settings-btn; wait 800; zone set-fold set-own-web; wait 300; zone set-fold set-own-prog; wait 300; dump m09; m09set own:w:0:name Renamed; zone set-btn own-web-rm:1; wait 300; dump m09; shot settings; m09save; wait 5000; dump m17; dump calls; call saveSettings [{'webTiles':[{'name':'X','url':'http://x.example/'}]}]; wait 800"
m23_has m23-settings "m09 own web 0 id='aaaa1111' name='Alphaweb'" "the rows are shown"
m23_has m23-settings "m09 own program 0 id='dddd0001' name='Standin'" "both lists"
m23_has m23-settings "removed=1 forget=1" "a removed web row is marked, its tick on"
m23_line_has m23-settings "call saveSettings" "Renamed" "Save sends the list"
m23_has m23-settings "web sign-in bbbb2222 deleted" "the removed row's sign-in is deleted"
m23_has m23-settings "why='This page was removed in Settings.'" "its tile says so"
m23_has m23-settings "the address must start with https://" "an http address is refused by name"

# (8) a remote desk of such a deck: no square, no web view, no web tile; only the ticked program, as a terminal
m23_remote() {
  sd="$WORK/m23-remote-deck"; mkdir -p "$sd/home"; printf "PS1='\$ '\n" > "$sd/home/.bash_profile"
  m23_state "$sd/state"
  perl -e 'alarm 55; exec @ARGV' -- "$BIN" --state-dir "$sd/state" --home "$sd/home" --shell /bin/bash --size 1000x700 \
    --shot "$OUT/m23-remote-deck.png" --serve 8818 \
    --do "zone new-web aaaa1111; wait 1500; zone new-program dddd0001; wait 1500; zone new-program dddd0003; wait 25000; dump tiles" \
    > "$OUT/m23-remote-deck.stdout.txt" 2>&1 &
  deck=$!
  token=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    token="$(grep -o '"token": *"[^"]*"' "$sd/state/settings.json" 2>/dev/null | head -n 1 | sed 's/.*: *"\(.*\)"/\1/')"
    [ -n "$token" ] && break
    sleep 1
  done
  sleep 6
  run m23-remote "log:zones:" --remote "http://127.0.0.1:8818/?t=$token" --after 3000 --web-base "$M23_BASE" \
    --do "dump tiles; dump zones; key cmd+shift+P; wait 500; dump m16; dump m17"
  kill "$deck" 2>/dev/null; wait "$deck" 2>/dev/null
}
m23_remote
m23_has m23-remote "kind=shell" "the ticked program is there, as a terminal"
m23_hasnt m23-remote "kind=web" "no web tile"
m23_hasnt m23-remote "kind=program" "no program kind"
m23_hasnt m23-remote "Alphaweb" "no web row's name"
m23_hasnt m23-remote "Standin" "no unticked program's name"
m23_hasnt m23-remote "zone new-web" "no web square"
m23_hasnt m23-remote "zone new-program" "no program square"
m23_has m23-remote "m17 cloud panes=0" "no web view"

kill "$M23_PID" 2>/dev/null
