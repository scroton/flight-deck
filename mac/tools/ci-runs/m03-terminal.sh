# mac/tools/ci-runs/m03-terminal.sh — package M03 (the terminal view): scrollbar, drag-scroll, copy on select, tidy
# alt-screen copy, Ctrl+Shift+C, Cmd+Up / Cmd+Down, synchronized output, block glyphs. Sourced by ../ci-run.sh, which
# defines `run`, $OUT, $PASS, $FAILN and $SUMMARY. UNRUN: written on Windows.
#
# Every run starts a shell tile (bash -l with a bare `$ ` prompt: row 0 = the prompt line, row 1 = what a command prints).
# What `run` cannot say (one `log:` check each) is said by the two helpers below, which count as runs of their own.
# Driver words used (mac/Tests/TESTDRIVER.md): downzone / dragby / up / downcell / dragcell / upcell / dblcell / wheel /
# clip clear; dump pane / selection / clipboard / cell / block.

# m03_has <run name> <label> <fixed text one line of that run's log must contain>
m03_has() {
  f="$OUT/$1.png.log.txt"
  if [ -f "$f" ] && grep -q -F -- "$3" "$f"; then
    PASS=$((PASS + 1)); line="ok   $1 / $2"
  else
    FAILN=$((FAILN + 1)); line="FAIL $1 / $2: log lacks '$3'"
  fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
# m03_awk <run name> <label> <awk program over that run's log; it exits 0 when the claim holds>
m03_awk() {
  f="$OUT/$1.png.log.txt"
  if [ -f "$f" ] && awk "$3" "$f"; then
    PASS=$((PASS + 1)); line="ok   $1 / $2"
  else
    FAILN=$((FAILN + 1)); line="FAIL $1 / $2: the log does not say so"
  fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
# the `pane` dump lines as arrays: off[n] (offset), sb[n] (scrollback), n lines
M03_PANE='/^pane /{ n++; for (i = 1; i <= NF; i++) { split($i, a, "="); if (a[1] == "offset") off[n] = a[2] + 0; if (a[1] == "scrollback") sb[n] = a[2] + 0 } }'

# the scrollbar: after 200 lines there is scrollback, so a zone `scrollbar <tile>`; a click in the gutter puts the thumb there
run m03-scrollbar "log:zone scrollbar" \
  --after 1200 \
  --do "zone new-shell; wait 1500; text seq 1 200; key enter; wait 1000; dump zones; dump pane; zone scrollbar; wait 300; dump pane; shot m03-scrollbar"
m03_awk m03-scrollbar "a click in the gutter moves the view (0 < offset < scrollback)" \
  "$M03_PANE END { exit !(n >= 2 && off[1] == 0 && off[2] > 0 && off[2] < sb[2]) }"

# a selection dragged past the grid's top edge scrolls the view on the 50 ms tick: more than one step in 300 ms
run m03-drag-scroll-up "log:pane " \
  --after 1200 \
  --do "zone new-shell; wait 1500; text seq 1 300; key enter; wait 1000; wheel 40; dump pane; downzone pane sel; dragby 0 -800; wait 300; dump pane; up; wait 100; dump selection; shot m03-drag-up"
m03_awk m03-drag-scroll-up "the drag past the top scrolled more than one step" \
  "$M03_PANE END { exit !(n >= 2 && off[2] - off[1] > 15) }"

# ... and past the bottom edge the view comes back down
run m03-drag-scroll-down "log:pane " \
  --after 1200 \
  --do "zone new-shell; wait 1500; text seq 1 300; key enter; wait 1000; wheel 200; dump pane; downzone pane sel; dragby 0 900; wait 300; dump pane; up; wait 100; shot m03-drag-down"
m03_awk m03-drag-scroll-down "the drag past the bottom scrolled more than one step" \
  "$M03_PANE END { exit !(n >= 2 && off[1] - off[2] > 15) }"

# Cmd+Up = top of the scrollback, Cmd+Down = the bottom (20-terminals.js :155-160)
run m03-cmd-updown "log:pane " \
  --after 1200 \
  --do "zone new-shell; wait 1500; text seq 1 200; key enter; wait 1000; key cmd+up; wait 200; dump pane; key cmd+down; wait 200; dump pane"
m03_awk m03-cmd-updown "Cmd+Up scrolls to the top, Cmd+Down back to the bottom" \
  "$M03_PANE END { exit !(n >= 2 && sb[1] > 0 && off[1] == sb[1] && off[2] == 0) }"

# synchronized output (DEC 2026): while the application is mid-frame the pane keeps its picture, its damage waits
run m03-sync-held "log:held=1 pending=1" \
  --after 1200 \
  --do "zone new-shell; wait 1500; feed \\e[?2026hHELD; dump pane"
run m03-sync-released "log:held=0 pending=0" \
  --after 1200 \
  --do "zone new-shell; wait 1500; feed \\e[?2026hHELD; wait 100; feed \\e[?2026l; wait 150; dump pane"

# block elements are shapes: a U+2588 cell carries the block flag (the shader draws it edge to edge); the geometry is Windows's
run m03-block "log:cell 0 0 ch=U+2588 block=1" \
  --after 1200 \
  --do "zone new-shell; wait 1500; feed \\e[2J\\e[H█; wait 150; dump cell 0 0; dump block 2588 8 17; dump block 2591 8 17; dump block 2584 8 17; dump block 259A 8 17; shot m03-block"
m03_has m03-block "the full block fills the cell" "block U+2588 8x17: 0,0,8,17@1.0"
m03_has m03-block "a shade is a quarter over the background" "block U+2591 8x17: 0,0,8,17@0.25"
m03_has m03-block "a lower half is the lower rows" "block U+2584 8x17: 0,8,8,17@1.0"

# copy on select: a double click in a shell tile selects the word and puts it on the (test) pasteboard
run m03-copy-on-select "log:clipboard [copyme_m03]" \
  --after 1200 \
  --do "zone new-shell; wait 1500; text echo copyme_m03; key enter; wait 800; clip clear; dblcell 1 3; wait 300; dump selection; dump clipboard; shot m03-copy"
m03_has m03-copy-on-select "the selection is the word" "text=[copyme_m03]"

# Ctrl+Shift+C copies the selection (cleared first, so it is the key that copies)
run m03-ctrl-shift-c "log:clipboard [copyme_m03]" \
  --after 1200 \
  --do "zone new-shell; wait 1500; text echo copyme_m03; key enter; wait 800; dblcell 1 3; wait 200; clip clear; key ctrl+shift+c; wait 200; dump clipboard"

# a copy of selected alt-screen text has no trailing spaces (the application's padding is not text)
run m03-alt-copy 'log:clipboard [hello\nworld]' \
  --after 1200 \
  --do "zone new-shell; wait 1500; feed \\e[?1049h\\e[2J\\e[Hhello   \\r\\nworld   ; wait 200; clip clear; downcell 0 0; dragcell 1 20; upcell; wait 300; dump selection; dump clipboard; shot m03-alt-copy"

# the palette's switch: on by default (turn off), and again after it is switched (turn on); switched back at the end
run m03-palette-switch "log:Copy on select: turn off" \
  --after 1200 \
  --do "key cmd+shift+P; wait 300; dump zones; zone palette-row 'title:Copy on select'; wait 300; key cmd+shift+P; wait 300; dump zones; zone palette-row 'title:Copy on select'; wait 200"
m03_has m03-palette-switch "after the switch it offers turn on" "Copy on select: turn on"
