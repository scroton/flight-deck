# mac/tools/ci-runs/m18-local.sh - package M18, local-mode extras (LocalExtras.swift). Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# Steps: m18block <ms> (the main thread sleeps), m18query (a cursor-position query "arrives" on the selected tile), m18zoom.
# Dumps: `dump m18` (options, side, window, stall), `dump m18log` (deck.log: exists, its [spawn] / [stall] lines). Flags used: --persist-shells, --driver-claim, --stall-ms.
# A made-up tile (addtile) is not known to the deck: what the window SENT is read from `dump calls`.

m18_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m18_count() { # <run> <extended regexp>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ]; then grep -c -E -- "$2" "$l" || true; else echo 0; fi
}
m18_expect() { # <run> <what> <regexp> <wanted count>
  n="$(m18_count "$1" "$3")"
  if [ "$n" -eq "$4" ]; then m18_report 0 "$1: $2"; else m18_report 1 "$1: $2 ($n lines match /$3/, wanted $4)"; fi
}
m18_atleast() { # <run> <what> <regexp> <least count>
  n="$(m18_count "$1" "$3")"
  if [ "$n" -ge "$4" ]; then m18_report 0 "$1: $2"; else m18_report 1 "$1: $2 ($n lines match /$3/, wanted at least $4)"; fi
}

# (1) the deck's log: a shell that cannot start leaves a [spawn] line in <state dir>/deck.log (the last --shell wins over the runner's)
run m18-log "log:m18log exists=1" \
  --after 1200 --shell /nonexistent/no-such-shell \
  --do "zone new-shell; wait 1500; dump m18log; dump state"
m18_atleast m18-log "deck.log has a [spawn] line" "^m18log .*\[spawn\]" 1

# (2) the switches: a test run has every owner switch OFF; the two flags turn persist and the driver claim on
run m18-options-default "log:m18 options persist=0" \
  --after 1200 \
  --do "dump m18"
m18_expect m18-options-default "usage, cloud, cloud creation and the claim are off in a test run" "^m18 options persist=0 usage=0 cloud=0 cloudCreate=0 driverClaim=0 " 1
run m18-options-flags "log:m18 options persist=1" \
  --after 1200 --persist-shells --driver-claim \
  --do "dump m18"
m18_expect m18-options-flags "--persist-shells and --driver-claim reach the deck's options, nothing else turns on" "^m18 options persist=1 usage=0 cloud=0 cloudCreate=0 driverClaim=1 " 1

# (3) the stall logger: off in a test run unless --stall-ms; a 1.5 s block of the main thread is logged, and so is the answer
run m18-stall-off "log:m18 stall running=0" \
  --after 1200 \
  --do "dump m18"
run m18-stall "log:m18log exists=1" \
  --after 1200 --stall-ms 300 \
  --do "wait 400; m18block 1500; wait 600; dump m18; dump m18log"
m18_expect m18-stall "the watchdog runs at 300 ms" "^m18 stall running=1 thresholdMs=300 " 1
m18_atleast m18-stall "a stall line says how long and what it was doing" "^m18log .*\[stall\] the main thread has not answered for [0-9.]+ s .*doing: " 1
m18_atleast m18-stall "and the main thread's answer is logged" "^m18log .*\[stall\] the main thread answers again: the stall lasted " 1

# (4) a sleeping tile's terminal replies are not sent (an awake tile's are)
run m18-reply-asleep "log:reply NOT sent" \
  --after 1200 \
  --do "addtile {'id':'z1','kind':'claude','title':'Z','account':'a1','status':'asleep','asleep':true}; wait 600; m18query; wait 300; dump calls"
m18_expect m18-reply-asleep "the refusal is noted" "reply NOT sent for z1: the tile is asleep" 1
m18_expect m18-reply-asleep "no input reached the deck" "^ +[0-9]+ input z1 " 0
run m18-reply-awake "log:input z1" \
  --after 1200 \
  --do "addtile {'id':'z1','kind':'claude','title':'Z','account':'a1','status':'idle'}; wait 600; m18query; wait 300; dump calls"
m18_expect m18-reply-awake "an awake tile's reply is sent" "^ +[0-9]+ input z1 " 1

# (5) the trust prompt: the size is said again when the status leaves `starting` (one resize when the pane first shows, one more then)
run m18-trust-resize "log:resize z1" \
  --after 1200 \
  --do "addtile {'id':'z1','kind':'claude','title':'Z','account':'a1','status':'starting'}; wait 700; faketile status 'idle'; wait 700; dump calls"
m18_expect m18-trust-resize "resize sent on showing and again on leaving starting" "^ +[0-9]+ resize z1 [0-9]+x[0-9]+" 2
run m18-trust-none "log:resize z1" \
  --after 1200 \
  --do "addtile {'id':'z1','kind':'claude','title':'Z','account':'a1','status':'idle'}; wait 700; faketile status 'busy'; wait 700; dump calls"
m18_expect m18-trust-none "no second resize for a tile that was never starting" "^ +[0-9]+ resize z1 [0-9]+x[0-9]+" 1

# (6) the sidebar's side: right puts it after the terminal area, left puts it back
run m18-side "log:m18 side want=left" \
  --after 1200 \
  --do "dump m18; fakeset settings.sidebarSide 'right'; wait 700; dump m18; shot right; fakeset settings.sidebarSide 'left'; wait 700; dump m18"
m18_expect m18-side "left at first" "^m18 side want=left first=sidebar " 2
m18_expect m18-side "right: the area is first" "^m18 side want=right first=area " 1
side_right="$(grep -E '^m18 side want=right' "$OUT/m18-side.png.log.txt" 2>/dev/null | head -n 1)"
sx="$(echo "$side_right" | sed -n 's/.* sidebarX=\([0-9-]*\) .*/\1/p')"; ax="$(echo "$side_right" | sed -n 's/.* areaX=\([0-9-]*\) .*/\1/p')"
if [ -n "$sx" ] && [ -n "$ax" ] && [ "$sx" -gt "$ax" ]; then m18_report 0 "m18-side: on the right the sidebar's x ($sx) is past the area's ($ax)"; else m18_report 1 "m18-side: sidebar x '$sx' not past area x '$ax'"; fi

# (6b) 0.9.2: a COLLAPSED sidebar's rail is on the sidebar's side (it was always on the left): on the right its x is the
#      window's width less its own 14, the split starts at 0; back on the left it is at 0 and the split starts after it
run m18-rail-side "log:m18 rail shown=1" \
  --after 1200 \
  --do "fakeset settings.sidebarSide 'right'; wait 700; key cmd+b; wait 400; dump m18; shot rail-right; fakeset settings.sidebarSide 'left'; wait 700; dump m18; key cmd+b; wait 400; dump m18"
m18_expect m18-rail-side "collapsed on the right: the rail is at the right edge, the split at 0" "^m18 rail shown=1 right=1 x=1386 splitX=0 windowW=1400" 1
m18_expect m18-rail-side "the side changed while collapsed: the rail moved to the left edge" "^m18 rail shown=1 right=0 x=0 splitX=14 " 1
m18_expect m18-rail-side "opened again: no rail" "^m18 rail shown=0" 1

# (7) the window's zoom (the maximised state; it is only remembered in a real run)
run m18-zoom "log:m18 window zoomed=" \
  --after 1200 \
  --do "m18zoom; wait 800; dump m18"
m18_expect m18-zoom "the window is zoomed" "^m18 window zoomed=1" 1
