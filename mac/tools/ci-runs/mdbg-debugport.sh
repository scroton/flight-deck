# mac/tools/ci-runs/mdbg-debugport.sh - the debug port (DebugPort.swift; `--debug [port]`, docs/DEBUG-PORT.md). Sourced by ../ci-run.sh:
# uses its `run`, $HERE, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows. (Package id `mdbg`: `m23` is ProgramDrag's steps.)
# (1) a deck started with --debug 9777 is asked with curl while its own --do waits: what listens (lsof: 127.0.0.1 only), /json/version,
#     /json, /call (getSettings, and a bad body), /do (dumps, an unknown step, a picture, no steps, a second /do while one runs), the
#     refusals (an Origin header, another Host), a route that is none; (2) --debug=9778, the other spelling; (3) a deck started
#     WITHOUT --debug, where nothing may answer on 9777. Every answer is kept in $OUT/mdbg-port/<what>.txt, its HTTP status on the
#     last line ("status 200"). 9777: the tests' port, never the live deck's 9334 (or an Electron deck's 9333).
# The Mac's /bin/bash is 3.2: no line break inside ${X%...} in double quotes, no apostrophe inside "$( ... )", no mapfile.

MDBG_PORT=9777
MDBG_URL="http://127.0.0.1:$MDBG_PORT"
MDBG_DIR="$OUT/mdbg-port"
MDBG_NAME=$(sed -n 's/.*static let productName = "\(.*\)".*/\1/p' "$HERE/../Sources/ClaudeDeck/Edition.swift" | head -n 1)
[ -n "$MDBG_NAME" ] || MDBG_NAME="Flight Deck"

mdbg_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
mdbg_has() { # <answer file name> <fixed text> <what>: the answer has it
  f="$MDBG_DIR/$1"
  if [ -f "$f" ] && grep -q -F -- "$2" "$f"; then mdbg_report 0 "mdbg $1: $3"; else mdbg_report 1 "mdbg $1: $3 (no '$2' in it)"; fi
}
mdbg_not() { # <answer file name> <fixed text> <what>: the answer does NOT have it
  f="$MDBG_DIR/$1"
  if [ -f "$f" ] && ! grep -q -F -- "$2" "$f"; then mdbg_report 0 "mdbg $1: $3"; else mdbg_report 1 "mdbg $1: $3 ('$2' is in it, or no file)"; fi
}
# mdbg_get <file> <url> [curl args...] / mdbg_post <file> <url> <body> [curl args...]: the answer and its status into the file
# (${1+"$@"}: no extra arguments is nothing, also under ci-run.sh's `set -u` in an old bash)
mdbg_get() {
  f="$MDBG_DIR/$1"; u="$2"; shift 2
  curl -s --max-time 10 -w "\nstatus %{http_code}\n" ${1+"$@"} "$u" > "$f" 2>&1
}
mdbg_post() {
  f="$MDBG_DIR/$1"; u="$2"; b="$3"; shift 3
  curl -s --max-time 40 -X POST --data-binary "$b" -w "\nstatus %{http_code}\n" ${1+"$@"} "$u" > "$f" 2>&1
}
mdbg_wait_port() { # <url>: up to 20 s for it to answer at all
  n=0
  while [ "$n" -lt 80 ]; do
    if curl -s -o /dev/null --max-time 1 "$1/json/version"; then return 0; fi
    sleep 0.25; n=$((n + 1))
  done
  return 1
}
mdbg_wait_meta() { # up to 10 s for the first window to have the deck's first meta (/json then carries its tiles)
  n=0
  while [ "$n" -lt 40 ]; do
    curl -s --max-time 1 "$MDBG_URL/json" > "$MDBG_DIR/json-first.txt" 2>&1
    if grep -q -F '"tiles":' "$MDBG_DIR/json-first.txt"; then return 0; fi
    sleep 0.25; n=$((n + 1))
  done
  return 1
}

# everything asked of the deck of run (1), in the background while that run's --do waits
mdbg_ask() {
  if mdbg_wait_port "$MDBG_URL"; then echo "answered" > "$MDBG_DIR/up.txt"; else echo "never answered" > "$MDBG_DIR/up.txt"; fi
  mdbg_wait_meta
  lsof -nP -iTCP:$MDBG_PORT -sTCP:LISTEN > "$MDBG_DIR/listen.txt" 2>&1
  mdbg_get version.txt "$MDBG_URL/json/version"
  mdbg_get json.txt "$MDBG_URL/json"
  mdbg_get localhost.txt "http://localhost:$MDBG_PORT/json/version"
  mdbg_post call.txt "$MDBG_URL/call" '{"fn":"getSettings","args":[]}'
  mdbg_post call-bad.txt "$MDBG_URL/call" '{"args":[]}'
  mdbg_post do.txt "$MDBG_URL/do" "dump tiles; dump state"
  mdbg_post do-lines.txt "$MDBG_URL/do" "dump tiles
nosuchstep one"
  mdbg_post do-shot.txt "$MDBG_URL/do" "shot $MDBG_DIR/shot.png"
  mdbg_post do-empty.txt "$MDBG_URL/do" " ; "
  # a second /do while one runs
  curl -s --max-time 20 -X POST --data-binary "wait 2500; dump tiles" -w "\nstatus %{http_code}\n" "$MDBG_URL/do" > "$MDBG_DIR/do-first.txt" 2>&1 &
  mdbg_first=$!
  sleep 0.7
  mdbg_post do-busy.txt "$MDBG_URL/do" "dump tiles"
  wait "$mdbg_first"
  # the refusals, and a route that is none
  mdbg_get origin.txt "$MDBG_URL/json/version" -H "Origin: http://example.com"
  mdbg_get host.txt "$MDBG_URL/json/version" -H "Host: example.com"
  mdbg_get nothing.txt "$MDBG_URL/nothing"
  echo "done" > "$MDBG_DIR/asked.txt"
}

mkdir -p "$MDBG_DIR"
rm -f "$MDBG_DIR"/*.txt "$MDBG_DIR"/*.png

# (1) --debug 9777
mdbg_ask &
mdbg_pid=$!
run mdbg-port "log:debug port: listening on 127.0.0.1:$MDBG_PORT (this computer only; --debug)" \
  --after 800 --debug $MDBG_PORT \
  --do "wait 15000; dump state"
wait "$mdbg_pid"
mdbg_has up.txt "answered" "the port answered while the deck ran"
mdbg_has asked.txt "done" "every question was asked before the deck quit"
mdbg_has listen.txt "127.0.0.1:$MDBG_PORT (LISTEN)" "it listens on 127.0.0.1"
mdbg_not listen.txt "*:$MDBG_PORT" "and on no other address"
mdbg_has version.txt '"shell":"mac"' "/json/version says the Mac shell"
mdbg_has version.txt "\"product\":\"$MDBG_NAME\"" "/json/version says the product"
mdbg_has version.txt "\"port\":$MDBG_PORT" "/json/version says its port"
mdbg_has version.txt '"GET /json/version"' "/json/version lists the routes"
mdbg_has version.txt "status 200" "/json/version is answered 200"
mdbg_has json.txt '"tiles":' "/json carries the meta's tiles"
mdbg_has json.txt '"shown":' "/json carries the window's own view"
mdbg_has json.txt "status 200" "/json is answered 200"
mdbg_has localhost.txt "status 200" "Host: localhost is answered too"
mdbg_has call.txt '"ok":true' "/call getSettings is answered by the deck"
mdbg_has call.txt '"deckVersion"' "and its answer is the deck's settings"
mdbg_has call-bad.txt "status 400" "/call without a fn is refused with 400"
mdbg_has call-bad.txt '"ok":false' "and says how to ask"
mdbg_has do.txt "dump tiles" "/do answers with what its steps logged"
mdbg_has do.txt "tiles: " "/do ran dump tiles"
mdbg_has do.txt "state window=" "/do ran dump state"
mdbg_has do-lines.txt "tiles: " "/do takes a step a line"
mdbg_has do-lines.txt "UNKNOWN STEP: nosuchstep" "/do says what a step could not do"
mdbg_has do-shot.txt "shot saved " "/do shot <path> saves the window's picture"
if [ -s "$MDBG_DIR/shot.png" ]; then mdbg_report 0 "mdbg shot.png: the picture is there"; else mdbg_report 1 "mdbg shot.png: no picture at $MDBG_DIR/shot.png"; fi
mdbg_has do-empty.txt "status 400" "/do without steps is refused with 400"
mdbg_has do-empty.txt "no steps" "and says so"
mdbg_has do-first.txt "tiles: " "the first /do ran to its end"
mdbg_has do-busy.txt "status 409" "a second /do while one runs is refused with 409"
mdbg_has do-busy.txt "another /do is still running" "and says so"
mdbg_has origin.txt "status 403" "a request with an Origin is refused with 403"
mdbg_has origin.txt "carries an Origin" "and says why"
mdbg_has host.txt "status 403" "a request naming another Host is refused with 403"
mdbg_has host.txt "127.0.0.1 and localhost only" "and says why"
mdbg_has nothing.txt "status 404" "a route that is none is answered 404"
mdbg_has nothing.txt "not a route of the debug port" "with the list of routes"

# (2) the other spelling, --debug=<port>
mdbg_ask_eq() {
  if mdbg_wait_port "http://127.0.0.1:9778"; then mdbg_get version-eq.txt "http://127.0.0.1:9778/json/version"; else echo "never answered" > "$MDBG_DIR/version-eq.txt"; fi
}
mdbg_ask_eq &
mdbg_pid=$!
run mdbg-port-eq "log:debug port: listening on 127.0.0.1:9778" \
  --after 800 --debug=9778 \
  --do "wait 6000; dump state"
wait "$mdbg_pid"
mdbg_has version-eq.txt '"port":9778' "--debug=9778 listens on 9778"

# (3) no --debug: nothing answers on the port, and the log says nothing of one
mdbg_ask_off() {
  for t in 1 2 3; do
    sleep 2
    curl -s -o /dev/null --max-time 2 "$MDBG_URL/json/version"
    echo "try $t: curl exit $?" >> "$MDBG_DIR/off.txt"
  done
  lsof -nP -iTCP:$MDBG_PORT -sTCP:LISTEN >> "$MDBG_DIR/off.txt" 2>&1
  echo "asked" >> "$MDBG_DIR/off.txt"
}
: > "$MDBG_DIR/off.txt"
mdbg_ask_off &
mdbg_pid=$!
run mdbg-off "log:state window=" \
  --after 800 \
  --do "wait 8000; dump state"
wait "$mdbg_pid"
mdbg_has off.txt "try 3: curl exit" "without --debug the port was tried three times"
mdbg_not off.txt "curl exit 0" "and nothing answered"
mdbg_not off.txt "(LISTEN)" "and nothing listens on it"
if [ -f "$OUT/mdbg-off.png.log.txt" ] && ! grep -q -F "debug port:" "$OUT/mdbg-off.png.log.txt"; then mdbg_report 0 "mdbg-off: the log says nothing of a debug port"; else mdbg_report 1 "mdbg-off: the log mentions a debug port (or there is no log)"; fi
