# mac/tools/ci-runs/m16-palette-search.sh - package M16 (SearchPane.swift, PaletteExtras.swift): the palette's added rows and its word
# filter, and the search pane (open, filter, `n / total`, Enter, Esc, x). Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY.
# UNRUN: written on Windows. A test deck has Claude off and no tiles: the tiles / accounts are made up with the driver's addtile / fakeset
# (`'` stands for `"` inside the JSON); what the window sends is checked in `dump calls`.
# Steps / dump / zones this package adds: m16search <text>, m16searchkey enter|esc|clear, m16pal <text>; dump m16; zones tool search-input,
# tool search-clear (the button is tool search-btn).
# NOT tested (not built, see the notes): Connect to another deck…, Use this PC, Connect to the remembered deck.

M16_ACCTS="fakeset accounts [{'id':'a1','label':'A1','abbr':'a1','email':'a1@example.com'},{'id':'a2','label':'A2','abbr':'a2'}]"
M16_GEM="fakeset allAccounts [{'provider':'claude','id':'a1','label':'A1','title':'New Claude session in a1'},{'provider':'gemini','id':'default','label':'gm','title':'New Gemini session (agy)'},{'provider':'gemini','id':'g2','label':'G2','title':'New Gemini session (agy) in G2'}]; fakeset providers [{'id':'claude','offered':true},{'id':'gemini','offered':true},{'id':'codex','offered':true},{'id':'grok','offered':true}]; fakeset agyFound true"
M16_TWO="addtile {'id':'s1','kind':'claude','title':'foo bar','account':'a1','status':'idle','effort':'high'}; addtile {'id':'s2','kind':'claude','title':'baz','account':'a1','status':'idle','lastText':'the quick fox'}"

m16_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m16_has() { # <run> <fixed text> <what>: the log has a line containing the text
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m16_report 0 "$1: $3"; else m16_report 1 "$1: $3 (no '$2' in the log)"; fi
}
m16_not() { # <run> <fixed text> <what>: the log does NOT have it
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m16_report 0 "$1: $3"; else m16_report 1 "$1: $3 ('$2' is in the log, or no log)"; fi
}

# ---------------------------------------------------------------- the palette
# the filter "gem" lists the Gemini rows (and not the Claude one)
run m16-palette-gem "log:m16 palette row" \
  --after 1200 \
  --do "$M16_GEM; wait 600; key cmd+shift+p; wait 400; m16pal gem; wait 300; dump m16; dump zones; shot palette-gem"
m16_has m16-palette-gem "| New Gemini session (agy)" "the first Gemini square has its row"
m16_has m16-palette-gem "| New Gemini session (agy) in G2" "and the second account its own"
m16_not m16-palette-gem "| New Claude session" "the Claude rows are filtered out"

# every typed word must be there, in any order (88-palette.js renderPalette); "gem new" is not one run of the text
run m16-palette-words "log:| New Gemini session (agy)" \
  --after 1200 \
  --do "$M16_GEM; wait 600; key cmd+shift+p; wait 400; m16pal gem new; wait 300; dump m16"

# Send to several sessions…: the row opens the panel (SendMany.swift's zones)
run m16-palette-sendmany "log:| Send to several sessions" \
  --after 1200 \
  --do "$M16_TWO; wait 600; key cmd+shift+p; wait 400; m16pal send several; wait 300; dump m16; zone palette-row 'title:Send to several'; wait 500; dump zones; shot sendmany"
m16_has m16-palette-sendmany "zone sm-" "the Send panel is open (its sm- zones)"

# the window rows: sidebar, fullscreen, the two tile toggles; the toggle is the same code as the sidebar's two buttons
run m16-palette-window "log:| Hide usage bars" \
  --after 1200 \
  --do "$M16_TWO; wait 600; key cmd+shift+p; wait 400; m16pal hide; wait 300; dump m16; zone palette-row 'title:Hide usage bars'; wait 400; dump calls"
m16_has m16-palette-window "| Hide sidebar" "Hide sidebar is a row"
m16_has m16-palette-window "| Hide recent messages" "so is Hide recent messages"
m16_has m16-palette-window "toggle bars hidden=true" "running Hide usage bars flipped the same switch as the button"
run m16-palette-deck-rows "log:| Toggle fullscreen" \
  --after 1200 \
  --do "$M16_TWO; wait 600; key cmd+shift+p; wait 400; dump m16"
m16_has m16-palette-deck-rows "| Redraw the selected pane" "a selected tile offers Redraw"
m16_has m16-palette-deck-rows "| Search sessions" "Search sessions is a row"
m16_has m16-palette-deck-rows "| Send to several sessions" "Send to several sessions is a row"

# Restart deck now…: with a blocker it asks on the strip (the call is only noted in a test run: the run makes the deck's reply, armed=true, itself)
run m16-palette-restart "log:| Restart deck now" \
  --after 1200 \
  --do "fakeset restart {'armed':false,'blockers':[{'id':'x','title':'Busy one','reason':'busy'}]}; wait 500; key cmd+shift+p; wait 400; m16pal restart now; wait 300; dump m16; zone palette-row 'title:Restart deck now'; wait 400; dump calls; fakeset restart {'armed':true,'blockers':[{'id':'x','title':'Busy one','reason':'busy'}]}; wait 400; dump m14"
m16_has m16-palette-restart "call restartWhenQuiet" "a blocker: the deck is first armed"
m16_has m16-palette-restart "confirming=1" "and, once the deck says it is armed (the call is only noted in a test, so the run says it), the strip is still asking (6 s)"
run m16-palette-restart-armed "log:| Cancel quiet restart" \
  --after 1200 \
  --do "fakeset restart {'armed':true,'blockers':[]}; wait 500; key cmd+shift+p; wait 400; m16pal restart; wait 300; dump m16"

# this session: Open in <the other account> asks on the tile; the browser rows only when the deck offers the browser
run m16-palette-openin "log:zone confirm-yes" \
  --after 1200 \
  --do "$M16_ACCTS; $M16_TWO; wait 600; sel foo bar; key cmd+shift+p; wait 400; m16pal open in; wait 300; dump m16; zone palette-row 'title:Open in A2'; wait 400; dump zones; shot openin"
m16_has m16-palette-openin "| Open in A2" "the other Claude account is a row"
m16_not m16-palette-openin "| Open in A1" "the tile's own account is not"
run m16-palette-browser "log:\"browser\":true" \
  --after 1200 \
  --do "$M16_ACCTS; fakeset browserOption true; wait 600; key cmd+shift+p; wait 400; m16pal browser; wait 300; dump m16; zone palette-row 'title:New Claude session with the browser: A2'; wait 400; dump calls"
m16_has m16-palette-browser "| New Claude session with the browser: A1" "one browser row per account"
m16_has m16-palette-browser "call newTile" "the row sent newTile"
run m16-palette-no-browser "log:m16 palette rows=" \
  --after 1200 \
  --do "$M16_ACCTS; fakeset browserOption false; wait 600; key cmd+shift+p; wait 400; m16pal with the browser; wait 300; dump m16"
m16_not m16-palette-no-browser "| New Claude session with the browser" "no browserOption, no browser rows (the core always sends browserOption=true: the run turns it off)"
run m16-palette-close-session "log:zone confirm-yes" \
  --after 1200 \
  --do "$M16_TWO; wait 600; sel foo bar; key cmd+shift+p; wait 400; m16pal close session; wait 300; zone palette-row 'title:Close session'; wait 400; dump zones"

# the palette's Search sessions row opens the pane
run m16-palette-search-row "log:m16 search open=1" \
  --after 1200 \
  --do "$M16_TWO; wait 600; key cmd+shift+p; wait 400; m16pal search; wait 300; zone palette-row 'title:Search sessions'; wait 400; dump m16"

# ---------------------------------------------------------------- the search pane
# the button, the box and the x are zones; "foo" over two tiles leaves one: "1 / 2"
run m16-search-count "log:count='1 / 2'" \
  --after 1200 \
  --do "$M16_TWO; wait 600; zone tool search-btn; wait 400; m16search foo; wait 400; dump m16; dump zones; shot search"
m16_has m16-search-count "m16 search open=1 text='foo' count='1 / 2' shown=1 total=2 tiles=s1" "one of two tiles is left, and it is the right one"
m16_has m16-search-count "zone tool search-input" "the box is a zone"
m16_has m16-search-count "zone tool search-clear" "so is the x"
m16_has m16-search-count "zone tool search-btn" "and the button"
m16_not m16-search-count "zone tile s2" "the other tile has no zone"

# every word must match, in any order; the last message, the effort and the account label count
run m16-search-words "log:m16 search open=1 text='bar foo'" \
  --after 1200 \
  --do "$M16_TWO; wait 600; m16search bar foo; wait 300; dump m16; m16search foo baz; wait 300; dump m16; m16search fox; wait 300; dump m16; m16search HIGH; wait 300; dump m16"
m16_has m16-search-words "count='1 / 2' shown=1 total=2 tiles=s1" "bar foo: both words, either order"
m16_has m16-search-words "text='foo baz' count='0 / 2'" "foo baz: no tile has both"
m16_has m16-search-words "text='fox' count='1 / 2' shown=1 total=2 tiles=s2" "the last message is searched"
m16_has m16-search-words "text='HIGH' count='1 / 2' shown=1 total=2 tiles=s1" "the effort too, whatever the case"

# no words: no count, every tile
run m16-search-open-empty "log:m16 search open=1 text='' count=''" \
  --after 1200 \
  --do "$M16_TWO; wait 600; zone tool search-btn; wait 400; dump m16"
m16_has m16-search-open-empty "tiles=s1,s2" "an empty box hides nothing"

# Enter selects the first tile left and hands its terminal the keys
run m16-search-enter "log:selected=s2" \
  --after 1200 \
  --do "$M16_TWO; wait 600; sel foo bar; m16search baz; wait 300; m16searchkey enter; wait 400; dump m16"

# Esc shuts the pane and the filter goes with it
run m16-search-esc "log:m16 search open=0 text=''" \
  --after 1200 \
  --do "$M16_TWO; wait 600; m16search foo; wait 300; m16searchkey esc; wait 400; dump m16; dump zones"
m16_has m16-search-esc "tiles=s1,s2" "both tiles are back"
m16_not m16-search-esc "zone tool search-input" "the box is gone"

# the x empties the box, the pane stays
run m16-search-clear "log:m16 search open=1 text='' count=''" \
  --after 1200 \
  --do "$M16_TWO; wait 600; m16search foo; wait 300; zone tool search-clear; wait 400; dump m16"
m16_has m16-search-clear "tiles=s1,s2" "the filter is off"

# the button again shuts the pane (app.cpp search-btn toggles)
run m16-search-toggle "log:m16 search open=0 text=''" \
  --after 1200 \
  --do "$M16_TWO; wait 600; zone tool search-btn; wait 300; m16search foo; wait 300; zone tool search-btn; wait 400; dump m16"
