# mac/tools/ci-runs/m04-keys.sh - package M04: the walk (F11 / F12 as a preview), zoom and its refusal note, the selected empty
# slot, the Shift tap, the drop's zone label, the collapsed rail, the window title's suffix, the name's flash, the keyboard's
# owner (chrome / terminal). Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# Window content is 1400x900, the sidebar 340 wide: on the default 2x2 grid the centre of cell 4 (bottom right) is about (1135, 675).
# Steps added to the driver for this file: shift down|up, focus chrome|terminal, dropover|dropat|dropend, dump walk
# (mac/Tests/TESTDRIVER.md). Two tiles are made with `zone new-shell` twice; `tap alt+1` then puts the selected one in cell 1.

# ---- extra checks on a finished run's log (each is its own ok / FAIL line; `run` only takes one check)
m04_log() { printf '%s/%s.png.log.txt' "$OUT" "$1"; }
m04_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m04_count() { # <run> <extended regexp> -> how many log lines match
  if [ -f "$(m04_log "$1")" ]; then grep -c -E -- "$2" "$(m04_log "$1")" || true; else echo 0; fi
}
m04_expect() { # <run> <what> <regexp> <wanted count>
  n="$(m04_count "$1" "$3")"
  if [ "$n" -eq "$4" ]; then m04_report 0 "$1: $2"; else m04_report 1 "$1: $2 ($n lines match /$3/, wanted $4)"; fi
}
m04_walk_line() { # <run> <n | $> -> the n-th `walk=` line of the dump
  [ -f "$(m04_log "$1")" ] && grep '^walk=' "$(m04_log "$1")" | sed -n "${2}p"
}
m04_walk_field() { # <run> <n | $> <field> -> its value
  m04_walk_line "$1" "$2" | sed -n "s/.*$3=\([^ ]*\).*/\1/p"
}
m04_field_is() { # <run> <n | $> <field> <wanted> <what>
  v="$(m04_walk_field "$1" "$2" "$3")"
  if [ "$v" = "$4" ]; then m04_report 0 "$1: $5"; else m04_report 1 "$1: $5 (walk line $2: $3=$v, wanted $4)"; fi
}

TWO="zone new-shell; wait 1200; zone new-shell; wait 1200; tap alt+1; wait 300"

# (1) the walk, Esc: Cmd+Shift+] twice then Esc ends on the first tile; the zone `walk` is there during the walk and gone after; no
#     layout is sent (a preview saves nothing)
run m04-walk-esc "log:walk=off" \
  --after 1200 \
  --do "$TWO; dump walk; key cmd+shift+]; wait 300; dump walk; dump zones; key cmd+shift+]; wait 300; dump walk; key esc; wait 300; dump walk; dump zones; dump calls; shot walk"
m04_field_is m04-walk-esc 2 walk on "a step starts the walk"
m04_field_is m04-walk-esc 3 walk on "a second step keeps it"
m04_field_is m04-walk-esc '$' walk off "Esc ends it"
a="$(m04_walk_field m04-walk-esc 1 selected)"; b="$(m04_walk_field m04-walk-esc '$' selected)"
if [ -n "$a" ] && [ "$a" = "$b" ]; then m04_report 0 "m04-walk-esc: Esc ends on the tile the walk began on ($a)"; else m04_report 1 "m04-walk-esc: Esc ended on '$b', the walk began on '$a'"; fi
m04_expect m04-walk-esc "zone walk is listed during the walk, once" '^zone walk ' 1
m04_expect m04-walk-esc "no layout was sent by the preview" 'm04 layout-save' 0

# (2) the walk, committed by any key that is not a step: the layout is saved once
run m04-walk-commit "log:m04 layout-save" \
  --after 1200 \
  --do "$TWO; key cmd+shift+]; wait 200; text x; wait 400; dump walk; dump layout; dump calls"
m04_field_is m04-walk-commit '$' walk off "a key that is not a step ended the walk"
m04_expect m04-walk-commit "the commit saved the layout once" 'm04 layout-save' 1

# (3) zoom: a hand change to the grid while zoomed is refused with a note (Windows wording: "Zoomed - double-click the pane name or
#     press <key> ..."), and the zoom key brings the grid back
run m04-zoom "log:note Zoomed" \
  --after 1200 \
  --do "$TWO; key cmd+shift+enter; wait 400; dump walk; tap alt+2; wait 300; dump layout; key cmd+shift+enter; wait 400; dump walk"
v="$(m04_walk_field m04-zoom 1 zoomed)"
if [ -n "$v" ] && [ "$v" != "-" ]; then m04_report 0 "m04-zoom: the zoom key zoomed the selected pane ($v)"; else m04_report 1 "m04-zoom: not zoomed ($v)"; fi
m04_field_is m04-zoom '$' zoomed - "the zoom key again brought the grid back"

# (4) the Shift tap: off by default (nothing), then on (a tap zooms, a second tap unzooms)
run m04-shifttap "log:a tap of Shift" \
  --after 1200 \
  --do "$TWO; shift down; shift up; wait 300; dump walk; call saveSettings [{'shiftTapZoom':true}]; wait 800; shift down; shift up; wait 300; dump walk; shift down; shift up; wait 300; dump walk"
m04_field_is m04-shifttap 1 zoomed - "setting off: a tap of Shift does nothing"
v="$(m04_walk_field m04-shifttap 2 zoomed)"
if [ -n "$v" ] && [ "$v" != "-" ]; then m04_report 0 "m04-shifttap: setting on: a tap zoomed ($v)"; else m04_report 1 "m04-shifttap: setting on, still not zoomed ($v)"; fi
m04_field_is m04-shifttap 3 zoomed - "a second tap brought the grid back"

# (4b) release 41 (2026-12-17: "add it to the mac for 41 too"), as windows/test/shell.ps1's `shifttap` group: with the setting on, a
#      tap zooms and a tap takes it back; held too long, a capital, Shift+click, Shift+wheel, Ctrl or Option held, Ctrl pressed
#      during the press, Caps Lock pressed during it, a key right behind the release, Sticky Keys, a lone release, an open panel and
#      a text box do nothing; then a tap zooms again. One letter per `dump walk`: Z = zoomed, - = the grid.
#      The steps: `shift down|up` and `m04mod <key> down|up` feed the tap the flagsChanged macOS sends (a run cannot post one a
#      monitor sees), `m04wheel` the monitor's own wheel handling, `m04tapthen` a tap with a key (x) at once behind it, `m04sticky`
#      Sticky Keys as the tap reads it (ShiftTap.swift); `dump shifttap` says why a tap is blocked.
M04_ON="call saveSettings [{'shiftTapZoom':true}]; wait 800"
m04_zooms() { # <run> -> one letter per `walk=` line
  [ -f "$(m04_log "$1")" ] && grep '^walk=' "$(m04_log "$1")" | sed -n 's/.* zoomed=\([^ ]*\).*/\1/p' | while read -r z; do if [ "$z" = "-" ]; then printf -- '-'; else printf 'Z'; fi; done
}
run m04-shifttap-guards "log:a tap of Shift" \
  --after 1200 \
  --do "$TWO; $M04_ON; shift down; shift up; wait 300; dump walk; shift down; shift up; wait 300; dump walk; shift down; wait 450; shift up; wait 300; dump walk; shift down; text A; shift up; wait 300; dump walk; shift down; downcell 1 1; upcell; shift up; wait 300; dump walk; shift down; m04wheel; shift up; wait 300; dump walk; m04mod ctrl down; shift down; shift up; m04mod ctrl up; wait 300; dump walk; m04mod option down; shift down; shift up; m04mod option up; wait 300; dump walk; shift down; m04mod ctrl down; m04mod ctrl up; shift up; wait 300; dump walk; shift down; m04mod caps down; shift up; m04mod caps up; wait 300; dump walk; m04tapthen; wait 300; dump walk; m04sticky on; shift down; shift up; wait 300; dump walk; dump shifttap; m04sticky off; shift up; wait 300; dump walk; zone tool settings-btn; wait 600; shift down; shift up; wait 300; dump walk; dump shifttap; key esc; wait 300; rzone tile sel; wait 200; menu Rename; wait 300; shift down; shift up; wait 300; dump walk; dump shifttap; key esc; wait 300; downcell 1 1; upcell; wait 200; shift down; shift up; wait 300; dump walk; dump shifttap; shot shifttap-guards"
z="$(m04_zooms m04-shifttap-guards)"
if [ "$z" = "Z--------------Z" ]; then m04_report 0 "m04-shifttap-guards: a tap zooms, a tap takes it back, every guard holds, a tap zooms again ($z)"
else m04_report 1 "m04-shifttap-guards: zoom pattern $z, wanted Z--------------Z (tap, tap, held, capital, click, wheel, ctrl, option, ctrl-during, caps, key-behind, sticky, lone release, panel, text box, tap)"; fi
m04_expect m04-shifttap-guards "exactly the three taps that acted are in the log" 'a tap of Shift \(held [0-9]+ ms\): the zoom key' 3
m04_expect m04-shifttap-guards "Sticky Keys blocks it" "^shifttap .*blocked='Sticky Keys'" 1
m04_expect m04-shifttap-guards "an open panel blocks it" "^shifttap .*blocked='a panel'" 1
m04_expect m04-shifttap-guards "a text box blocks it" "^shifttap .*blocked='a text box or a page has the keys'" 1
m04_expect m04-shifttap-guards "back in the pane, nothing blocks it" "^shifttap sides=0 waiting=0 blocked=- " 1
# (4c) Cmd+Shift chords are never also a tap: Cmd+Shift+Enter zooms ONCE (the Shift's release does not take it back), and
#      Cmd+Shift+[ (refused while zoomed) leaves it zoomed
run m04-shifttap-chord "log:walk=" \
  --after 1200 \
  --do "$TWO; $M04_ON; m04mod shift down; m04mod cmd down; key cmd+shift+enter; m04mod cmd up; m04mod shift up; wait 300; dump walk; m04mod cmd down; m04mod shift down; key cmd+shift+[; m04mod shift up; m04mod cmd up; wait 300; dump walk"
z="$(m04_zooms m04-shifttap-chord)"
if [ "$z" = "ZZ" ]; then m04_report 0 "m04-shifttap-chord: Cmd+Shift+Enter zoomed once; no tap after either chord ($z)"; else m04_report 1 "m04-shifttap-chord: zoom pattern $z, wanted ZZ"; fi
m04_expect m04-shifttap-chord "no tap acted" 'a tap of Shift \(held' 0
# (4d) a walk, then a tap: the walk is committed first (Esc afterwards does not go back to where it started), as the zoom key does
run m04-shifttap-walk "log:walk=" \
  --after 1200 \
  --do "$TWO; $M04_ON; dump walk; key cmd+shift+]; wait 300; dump walk; shift down; shift up; wait 300; key esc; wait 300; dump walk"
w1="$(m04_walk_field m04-shifttap-walk 1 selected)"; w2="$(m04_walk_field m04-shifttap-walk 2 selected)"; w3="$(m04_walk_field m04-shifttap-walk 3 selected)"
if [ -n "$w2" ] && [ "$w1" != "$w2" ] && [ "$w3" = "$w2" ]; then m04_report 0 "m04-shifttap-walk: the tap committed the walk ($w1 -> $w2, kept)"
else m04_report 1 "m04-shifttap-walk: selected $w1 -> $w2 -> $w3 (wanted the walked-to tile kept)"; fi
m04_expect m04-shifttap-walk "the tap acted" 'a tap of Shift \(held' 1

# (5) the selected empty slot: a click on an empty cell selects it (zone slot); stepping to the unplaced tile fills THAT slot
run m04-slot "log:cells=[4]" \
  --after 1200 \
  --do "$TWO; click 1135 675; wait 200; dump walk; dump zones; key cmd+shift+]; wait 300; dump layout; dump walk; key esc"
m04_field_is m04-slot 1 emptySlot "[4]" "a click on the empty cell selected it"
m04_expect m04-slot "zone slot is listed" '^zone slot 4 ' 1

# (6) the drop's zone label (zone drop-label while a tile is over the area), the collapsed rail (zone rail; a click opens), the
#     window title's suffix
run m04-drop-rail "log:zone drop-label" \
  --after 1200 \
  --do "$TWO; dropover other 1135 675; wait 200; dump zones; dropend; wait 100; dump zones; key cmd+b; wait 400; dump zones; dump state; dump walk; shot rail; zone rail; wait 400; dump zones"
m04_expect m04-drop-rail "the label goes with the drop (listed once)" '^zone drop-label ' 1
m04_expect m04-drop-rail "the collapsed sidebar leaves a rail (listed once, gone after the click)" '^zone rail ' 1
m04_expect m04-drop-rail "the window title ends with the deck's kind" "local' content=" 1

# (7) the name's flash after a pane-name click (a beat later), the keyboard's owner: Enter hands it to the terminal; a bare digit with
#     the chrome holding the keys makes the chord
run m04-redraw-focus "log:m04 flash" \
  --after 1200 \
  --do "zone new-shell; wait 1200; zone pane-name sel; wait 700; dump calls; focus chrome; dump walk; key enter; wait 200; dump walk; focus chrome; tap 3; wait 300; dump layout"
m04_field_is m04-redraw-focus 1 chromeKeys true "focus chrome: the chrome holds the keys"
m04_field_is m04-redraw-focus 2 chromeKeys false "Enter handed the keyboard to the terminal"
m04_expect m04-redraw-focus "a bare digit in the chrome placed the tile in cell 3" 'cells=\[3\]' 1

# (8) settings.newSessionPane (0.9.18): what a new session takes of the grid's free cells. The first tile is put in cell 1, so
#     cells 2, 3 and 4 are free. Nothing saved (the default, "one"): cell 2 only, and the next new session cell 3. "fill":
#     cells 2 and 4 as one pane. "none": no pane: the layout stays one tile and the new session is a tile in the sidebar.
M04_ONE="zone new-shell; wait 1200; tap alt+1; wait 300"
run m04-newpane-one "log:layout grid" \
  --after 1200 \
  --do "$M04_ONE; zone new-shell; wait 1500; zone new-shell; wait 1500; dump layout; dump tiles"
m04_expect m04-newpane-one "nothing saved: the new session takes cell 2 only" '^layout [^g].* cells=\[2\]' 1
m04_expect m04-newpane-one "...and the next new session cell 3" '^layout [^g].* cells=\[3\]' 1
m04_expect m04-newpane-one "three tiles" '^tiles: 3$' 1
run m04-newpane-fill "log:layout grid" \
  --after 1200 \
  --do "$M04_ONE; call saveSettings [{'newSessionPane':'fill'}]; wait 800; zone new-shell; wait 1500; dump layout; dump tiles"
m04_expect m04-newpane-fill "\"fill\": the new session takes the free cells 2 and 4 as one pane" '^layout [^g].* cells=\[2, 4\]' 1
m04_expect m04-newpane-fill "two tiles" '^tiles: 2$' 1
run m04-newpane-none "log:layout grid" \
  --after 1200 \
  --do "$M04_ONE; call saveSettings [{'newSessionPane':'none'}]; wait 800; zone new-shell; wait 1500; dump layout; dump tiles"
m04_expect m04-newpane-none "\"none\": the new session takes no pane (one tile is laid out, in cell 1)" '^layout [^g].* cells=' 1
m04_expect m04-newpane-none "...the first tile is still in cell 1" '^layout [^g].* cells=\[1\]' 1
m04_expect m04-newpane-none "...and the new session is a tile in the sidebar" '^tiles: 2$' 1
