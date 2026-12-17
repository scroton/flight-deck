# mac/tools/ci-runs/m07-remote.sh - package M07 (remote-desk rules). Sourced by ../ci-run.sh: uses its `run`, $BIN, $WORK, $OUT,
# PASS / FAILN / SUMMARY. UNRUN: written on Windows.
#
# A remote desk needs a deck to be a desk OF: each remote run below starts its own scratch deck on loopback (`--serve <port>`, a
# driven process whose shell tile asks for the mouse: DECSET 1000 + 1006), reads the link's token from its settings.json, runs the
# client with `--remote <link>`, then stops the deck. Ports cycle through 8811-8819 (the scratch range).
#
# What is checked (audit M07, "Mac runner test"):
#   click          a click on a mouse-tracking pane: `click report <id> ... sent` (the bridge built the press + release)
#   held paste     31 lines after `idle 31`: the note "Paste 31 lines into", NO `input` until Enter; Esc drops; a short paste and a
#                  paste with nobody away go straight in
#   layout         a layout change is "kept (not sent)"; a second run (same --home) restores it; `layout:evict` is ignored; a
#                  `grid:changed` re-fits it; the note of "typing refused" (a local run: the event is the same)
#   pictures       a picture file's path pasted -> `call pasteImage`; two files copied -> nothing sent
# Names start m07-.

m07_n=0
m07_keep="$WORK/m07-keep"; mkdir -p "$m07_keep/home"; printf "PS1='\$ '\n" > "$m07_keep/home/.bash_profile"

# a second check on a finished run's log: m07_expect <run> present|absent|count=<n> <fixed text>; counted in the summary
m07_expect() {
  name="$1"; how="$2"; text="$3"; log="$OUT/$name.png.log.txt"; ok=0
  case "$how" in
    present) grep -q -F -- "$text" "$log" 2>/dev/null && ok=1 ;;
    either)  grep -q -E -- "$text" "$log" 2>/dev/null && ok=1 ;;      # an extended regexp: one of its alternatives
    absent)  [ -f "$log" ] && ! grep -q -F -- "$text" "$log" && ok=1 ;;
    count=*) [ "$(grep -c -F -- "$text" "$log" 2>/dev/null)" = "${how#count=}" ] && ok=1 ;;
  esac
  if [ "$ok" = 1 ]; then PASS=$((PASS + 1)); line="ok   $name: log $how '$text'"
  else FAILN=$((FAILN + 1)); line="FAIL $name: log lacks ($how) '$text'"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}

# m07_remote <name> <check> <driver steps> [more client options...]: a scratch deck, then the client against it
m07_remote() {
  name="$1"; check="$2"; steps="$3"; shift 3
  port=$((8811 + m07_n % 9)); m07_n=$((m07_n + 1))
  sd="$WORK/$name-deck"; mkdir -p "$sd/state" "$sd/home"
  printf "PS1='\$ '\n" > "$sd/home/.bash_profile"
  perl -e 'alarm 55; exec @ARGV' -- "$BIN" --state-dir "$sd/state" --home "$sd/home" --shell /bin/bash --size 1000x700 \
    --shot "$OUT/$name-deck.png" --serve "$port" \
    --do "zone new-shell; wait 1500; text printf '\\033[?1000h\\033[?1006h'; key enter; wait 25000; dump tiles" \
    > "$OUT/$name-deck.stdout.txt" 2>&1 &
  deck=$!
  token=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    token="$(grep -o '"token": *"[^"]*"' "$sd/state/settings.json" 2>/dev/null | head -n 1 | sed 's/.*: *"\(.*\)"/\1/')"
    [ -n "$token" ] && break
    sleep 1
  done
  sleep 3                                              # the deck's shell tile is up and has asked for the mouse
  run "$name" "$check" --remote "http://127.0.0.1:$port/?t=$token" --after 2000 --do "$steps" "$@"
  kill "$deck" 2>/dev/null; wait "$deck" 2>/dev/null
}

L31="$(printf 'line%s\\n' $(seq 1 31))"                # 31 lines, joined by the two characters \n (the driver's escape)

# ---- the click: press and release on one cell, nothing selected
m07_remote m07-click "log:ctrl=false alt=false sent" \
  "dump tiles; zone pane sel; wait 600; dump calls"

# ---- the held paste
m07_remote m07-held "log:Paste 31 lines into" \
  "idle 31; clip $L31; paste; wait 400; dump calls"
m07_expect m07-held absent " input "                    # nothing is sent until Enter
m07_remote m07-held-enter "log:the held paste went in (Enter)" \
  "idle 31; clip $L31; paste; wait 300; key enter; wait 500; dump calls"
m07_expect m07-held-enter present "line31"
m07_remote m07-held-esc "log:the held paste was dropped (Esc)" \
  "idle 31; clip $L31; paste; wait 300; key esc; wait 300; dump calls"
m07_expect m07-held-esc absent " input "
m07_remote m07-paste-short "log: input " \
  "idle 31; clip one line only; paste; wait 400; dump calls"
m07_expect m07-paste-short absent "paste: held"
m07_remote m07-paste-fresh "log: input " \
  "clip $L31; paste; wait 400; dump calls"                # nobody was away: no question
m07_expect m07-paste-fresh absent "paste: held"

# ---- a picture's path: the FILE goes to the deck (the deck's answer may be an error: only the call is checked)
printf '\211PNG\r\n\032\n0000000000000000' > "$WORK/m07-pic.png"
m07_remote m07-picture "log:call pasteImage" \
  "clip $WORK/m07-pic.png; paste; wait 1500; dump calls"
# ...and its note (parity A7, app.cpp pastePicture): "Picture pasted" once the path went in, else "The picture was not taken: <why>"
m07_expect m07-picture either "note 'Picture pasted'|note 'The picture was not taken: |note 'This deck cannot take pictures yet"
m07_remote m07-picture-files "log:not one picture file: nothing sent" \
  "clipfile $WORK/m07-pic.png|$WORK/m07-pic.png; paste; wait 400; dump calls"

# ---- the layout stays on this machine; a second run restores it; evict is ignored; a grid change re-fits it
m07_remote m07-layout "log:own layout kept (not sent)" \
  "tap alt+1; wait 400; dump layout; dump calls" --home "$m07_keep/home"
# NOT RUN (2026-12-10): "a second run restores it" cannot be shown here. Each m07_remote starts its own serving deck
# (its own port and state folder, and a test deck keeps no shell tile over a restart), so the second run's tile has
# another id and the kept layout rightly does not apply. It needs a serving deck that outlives two driven runs.
#m07_remote m07-relaunch "log:own layout restored" \
#  "dump layout; event layout:evict ['\$sel']; wait 300; dump layout" --home "$m07_keep/home"
#m07_expect m07-relaunch count=2 "cells=[1]"             # restored, and still there after the evict
m07_remote m07-grid "log:layout grid=1x1 empty=true" \
  "tap alt+4; wait 300; event grid:changed {'rows':1,'cols':1}; wait 300; dump layout"

# ---- "typing refused" is said in the pane note (local deck: the event is the same on both)
run m07-refused "log:input refused (phone): note 'The phone is driving, so typing here is ignored." \
  --after 1200 \
  --do "zone new-shell; wait 1200; event input:refused {'reason':'phone'}; wait 200; dump calls"
