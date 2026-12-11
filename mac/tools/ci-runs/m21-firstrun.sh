# mac/tools/ci-runs/m21-firstrun.sh - package M21, first run and the remembered link (FirstRun.swift, LinkStore.swift).
# Sourced by ../ci-run.sh: uses its `run`, $BIN, $WORK, $OUT, PASS / FAILN / SUMMARY. UNRUN: written on Windows.
#
# A driven run never touches the real Keychain: LinkStore is a dictionary in memory, seeded from the environment
# (DECK_TEST_LINK, DECK_TEST_MODE) - that is "a link written to the test Keychain service, read at launch with no --remote".
# Steps / dump added by FirstRun.swift: m21link set <link>|clear, m21mode local|remote|none, m21box, m21type <text>, m21ok,
# m21local, m21cancel, m21paste <link>, m21pastecancel; `dump m21` (never prints the link). Names start m21-.

M21_LINK="http://127.0.0.1:1/?t=SECRETTOKEN123"

# m21_log <run> present|absent <fixed text>: a check on the m21 lines of a finished run's log
m21_log() {
  name="$1"; how="$2"; text="$3"; log="$OUT/$name.png.log.txt"; ok=0
  case "$how" in
    present) grep '^m21 ' "$log" 2>/dev/null | grep -q -F -- "$text" && ok=1 ;;
    absent)  [ -f "$log" ] && ! grep '^m21 ' "$log" | grep -q -F -- "$text" && ok=1 ;;
  esac
  if [ "$ok" = 1 ]; then PASS=$((PASS + 1)); line="ok   $name: m21 lines $how '$text'"
  else FAILN=$((FAILN + 1)); line="FAIL $name: m21 lines lack ($how) '$text'"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}

# ---- nothing remembered: a driven run is this Mac (never the box), link: none
run m21-none "log:m21 link: none" --after 1200 --do "dump m21"
m21_log m21-none present "m21 start: local"
m21_log m21-none present "m21 store: memory"
m21_log m21-none present "m21 box: none"

# ---- the store: set -> remembered, the dump never says the token, clear -> none
run m21-store "log:m21 link: remembered" --after 1200 \
  --do "m21link set $M21_LINK; dump m21; m21link clear; dump m21"
m21_log m21-store absent "SECRETTOKEN123"
m21_log m21-store present "m21 link: none"

# ---- a scratch deck to be a remote desk of (as m07-remote.sh); the client gets its link ONLY through the store
m21_n=0
# m21_remote <name> <check> <driver steps> <mode seed: remote|local|none>
m21_remote() {
  name="$1"; check="$2"; steps="$3"; mode="$4"
  port=$((8831 + m21_n % 9)); m21_n=$((m21_n + 1))
  sd="$WORK/$name-deck"; mkdir -p "$sd/state" "$sd/home"
  printf "PS1='\$ '\n" > "$sd/home/.bash_profile"
  perl -e 'alarm 55; exec @ARGV' -- "$BIN" --state-dir "$sd/state" --home "$sd/home" --shell /bin/bash --size 1000x700 \
    --shot "$OUT/$name-deck.png" --serve "$port" \
    --do "zone new-shell; wait 1500; dump tiles; wait 22000" \
    > "$OUT/$name-deck.stdout.txt" 2>&1 &
  deck=$!
  token=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    token="$(grep -o '"token": *"[^"]*"' "$sd/state/settings.json" 2>/dev/null | head -n 1 | sed 's/.*: *"\(.*\)"/\1/')"
    [ -n "$token" ] && break
    sleep 1
  done
  sleep 3
  export DECK_TEST_LINK="http://127.0.0.1:$port/?t=$token"
  if [ "$mode" = none ]; then unset DECK_TEST_MODE; else export DECK_TEST_MODE="$mode"; fi
  run "$name" "$check" --after 2000 --do "$steps"
  unset DECK_TEST_LINK DECK_TEST_MODE
  kill "$deck" 2>/dev/null; wait "$deck" 2>/dev/null
}

# ---- launch: a link in the store and NO --remote flag: the window is a remote desk
m21_remote m21-launch-remote "log:m21 start: remote" "dump m21; dump tiles" none
m21_log m21-launch-remote present "m21 this window: remote"
m21_log m21-launch-remote present "m21 link: remembered"
m21_log m21-launch-remote present "m21 mode: remote"          # a launch on a remembered link remembers the mode (app.cpp:7130)
m21_remote m21-launch-remote-mode "log:m21 this window: remote" "dump m21" remote

# ---- the mode "local" wins over a remembered link: this Mac
m21_remote m21-launch-local-mode "log:m21 start: local" "dump m21" local
m21_log m21-launch-local-mode present "m21 this window: local"
m21_log m21-launch-local-mode present "m21 link: remembered"

# ---- the palette on this Mac with a remembered link: both rows; the sheet; a cancel sends nothing; a link switches
export DECK_TEST_LINK="$M21_LINK" DECK_TEST_MODE=local
run m21-palette-local "log:zone palette-row" --after 1200 \
  --do "key cmd+shift+P; wait 300; dump zones; zone palette-row 'title:Connect to a deck'; wait 400; dump m21; m21pastecancel; wait 300; dump m21; key cmd+shift+P; wait 300; zone palette-row 'title:Connect to a deck'; wait 400; m21paste $M21_LINK; wait 400; dump m21"
# (the two rows are `zone palette-row` lines of `dump zones`, not `m21 ` lines: looked for in the whole log; 2026-12-11)
for want in "label='Connect to the remembered deck'" "label='Connect to a deck"; do
  if grep -q -F -- "$want" "$OUT/m21-palette-local.png.log.txt" 2>/dev/null; then PASS=$((PASS + 1)); line="ok   m21-palette-local: the palette lists $want"
  else FAILN=$((FAILN + 1)); line="FAIL m21-palette-local: the palette lacks $want"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
done
m21_log m21-palette-local present "m21 sheet: open"
m21_log m21-palette-local present "m21 sheet: none"
m21_log m21-palette-local present "m21 switch: remote"
m21_log m21-palette-local present "m21 mode: remote"
run m21-palette-remembered "log:m21 switch: remote" --after 1200 \
  --do "key cmd+shift+P; wait 300; zone palette-row 'title:Connect to the remembered deck'; wait 400; dump m21"
unset DECK_TEST_LINK DECK_TEST_MODE

# ---- the palette on a remote desk: the way back to this Mac
m21_remote m21-palette-remote "log:Use this PC (local preview)" "key cmd+shift+P; wait 300; dump zones; zone palette-row 'title:Use this PC'; wait 400; dump m21" remote
m21_log m21-palette-remote present "m21 switch: local"
m21_log m21-palette-remote present "m21 mode: local"

# ---- the first-run box (opened by a step: at a real launch it is the window; here the deck is up behind it)
run m21-box "log:m21 box: open" --after 1200 \
  --do "m21box; wait 300; dump m21; m21type not a link; m21ok; wait 200; dump m21; m21type $M21_LINK; m21ok; wait 300; dump m21; m21box; wait 200; m21local; wait 200; dump m21; m21box; wait 200; m21cancel; wait 200; dump m21"
m21_log m21-box present "m21 zone button link-local Use this PC (local preview)"
m21_log m21-box present "not a deck link"
m21_log m21-box present "m21 box answer: remote"
m21_log m21-box present "m21 box answer: local"
m21_log m21-box present "m21 box answer: cancel"
m21_log m21-box absent "SECRETTOKEN123"
