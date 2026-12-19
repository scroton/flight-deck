# mac/tools/ci-runs/mfit-fontfit.sh - a pane drawn at ANOTHER screen's size gets a font size of its own (PaneFit.swift).
# Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN on this PC: written on Windows.
# A test deck has no phone, so the tile is made up (`addtile`, with a `mirror`), selected (`sel <title>`: with no layout the
# selected tile fills the window) and read with `dump fit`: one line for the window, one per pane on screen.
# The setting is this Mac's own (UserDefaults `mirrorFontFit`, Settings > Layout); a run turns it on with
# `-mirrorFontFit YES`, which UserDefaults reads from the command line and the deck's own argument reading passes over.
# The window is 1400x900 points; at the deck's default font about 48 rows fit. So a mirror of 70 rows needs a
# smaller font, and one of 400 rows does not fit at the smallest (6): its bottom is shown.

mfit_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
mfit_count() { # <run> <extended regexp>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ]; then grep -c -E -- "$2" "$l" || true; else echo 0; fi
}
mfit_expect() { # <run> <what> <regexp> <wanted count>
  n="$(mfit_count "$1" "$3")"
  if [ "$n" -eq "$4" ]; then mfit_report 0 "$1: $2"; else mfit_report 1 "$1: $2 ($n lines match /$3/, wanted $4)"; fi
}

MFIT_70="addtile {'id':'f70','kind':'claude','title':'Seventy','account':'a1','status':'idle','mirror':{'cols':80,'rows':70},'sizeBy':'phone','ptySize':{'cols':80,'rows':70}}"
MFIT_400="addtile {'id':'f400','kind':'claude','title':'Tall','account':'a1','status':'idle','mirror':{'cols':60,'rows':400},'sizeBy':'phone','ptySize':{'cols':60,'rows':400}}"
MFIT_20="addtile {'id':'f20','kind':'claude','title':'Short','account':'a1','status':'idle','mirror':{'cols':60,'rows':20},'sizeBy':'phone','ptySize':{'cols':60,'rows':20}}"

# (1) the setting off (as shipped): a mirrored pane is drawn at the window's own font, one draw call, nothing clipped
run mfit-off "log:fit pane f70" \
  --after 1200 \
  --do "$MFIT_70; wait 600; sel Seventy; wait 600; dump fit; shot off"
mfit_expect mfit-off "the setting is off unless ticked" "^fit on=0 base=[0-9.]+ .* drawCalls=1 " 1
mfit_expect mfit-off "70 rows at the window's font: its own atlas none, not lifted, not clipped" "^fit pane f70 kind=rows grid=80x70 font=[0-9.]+ own=0 .* rowsFit=false .* lift=0 clip=0 drawnAtItsCell=true" 1

# (2) on: 70 rows fit at a smaller font of the pane's own, and the cells are drawn at that atlas's size
run mfit-on "log:fit pane f70" \
  --after 1200 -mirrorFontFit YES \
  --do "$MFIT_70; wait 600; sel Seventy; wait 600; dump fit; feed line one\\r\\nline two; wait 200; dump fit; shot on"
mfit_expect mfit-on "the command line turned the setting on" "^fit on=1 base=[0-9.]+ " 2
mfit_expect mfit-on "a smaller font of its own at which the rows fit, nothing lifted" "^fit pane f70 kind=rows grid=80x70 font=[0-9.]+ own=1 .* rowsFit=true .* lift=0 clip=1 drawnAtItsCell=true" 2
mfit_expect mfit-on "the fitted pane is a draw call of its own (here the only pane)" "^fit on=1 .* drawCalls=1 " 2

# (3) on: 400 rows do not fit at the smallest font: 6 points, the grid lifted so that the bottom shows, clipped to the pane
run mfit-tall "log:fit pane f400" \
  --after 1200 -mirrorFontFit YES \
  --do "$MFIT_400; wait 600; sel Tall; wait 600; feed \\e[400\\s1HBOTTOM ROW; wait 200; dump fit; dump cell 399 0; shot tall"
mfit_expect mfit-tall "the smallest font, and the rows still do not fit" "^fit pane f400 kind=rows grid=60x400 font=6\.0 own=1 .* rowsFit=false " 1
mfit_expect mfit-tall "lifted by what is over, and clipped" "^fit pane f400 .* lift=[1-9][0-9]* clip=1 drawnAtItsCell=true" 1
mfit_expect mfit-tall "the last row holds what was written there (the picture n-tall.png shows it at the pane's foot)" "^cell 399 0 ch=U\+0042 " 1

# (4) on: 20 rows fit at the window's own font: nothing changes for that pane (no atlas of its own, no clip)
run mfit-short "log:fit pane f20" \
  --after 1200 -mirrorFontFit YES \
  --do "$MFIT_20; wait 600; sel Short; wait 600; dump fit"
mfit_expect mfit-short "rows that fit keep the window's font" "^fit pane f20 kind=rows grid=60x20 font=[0-9.]+ own=0 .* rowsFit=true .* lift=0 clip=0 drawnAtItsCell=true" 1

# (5) on: a pane this window sizes itself (a new shell) is never fitted
run mfit-plain "log:fit pane " \
  --after 1200 -mirrorFontFit YES \
  --do "zone new-shell; wait 1500; dump fit"
mfit_expect mfit-plain "a pane this window sizes is never fitted" "^fit pane [^ ]+ kind=none .* own=0 .* lift=0 clip=0 drawnAtItsCell=true" 1

# (6) Settings > Layout has the box, unticked
run mfit-settings "log:m09 check set-mac-fontfit" \
  --after 1200 \
  --do "zone tool settings-btn; wait 1000; dump m09"
mfit_expect mfit-settings "Settings > Layout: the box, off" "^m09 check set-mac-fontfit=0" 1
