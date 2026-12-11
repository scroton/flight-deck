# mac/tools/ci-runs/m15-connect.sh - package M15, Connect (Connect.swift): the tile menu's "Connect with…" and "Disconnect",
# picking mode (lit / dimmed tiles, a click asks "what for?", Esc / a click elsewhere ends it, a pane counts as its tile), the
# link mark's zone, the palette's rows, a Gemini tile as a side. Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY.
# UNRUN: written on Windows. A test deck has Claude off, so the tiles are made up with `addtile` (no pane); the one test that clicks a
# PANE turns the real shell tile into a Claude one with faketile (M05's way). Steps / zones / dump added to the driver by Connect.swift:
# m15pick <id|sel>, m15what [text], m15cancel, m15end; zones link-mark, pick-ok, pick-dim, connect-what; dump m15.

M15_A="addtile {'id':'c1','kind':'claude','title':'Alpha','account':'a1','status':'idle','sessionId':'s1aaaaaaaa','links':[]}"
M15_B="addtile {'id':'c2','kind':'claude','title':'Beta','account':'a1','status':'idle','sessionId':'s2bbbbbbbb','links':[]}"
M15_S="addtile {'id':'c3','kind':'shell','title':'Plain shell','status':'idle'}"
M15_G="addtile {'id':'g1','kind':'agy','title':'Gem','account':'a1','status':'idle','links':[]}"
M15_PICK="$M15_A; $M15_B; $M15_S; wait 600; rzone tile c1; wait 300; menu Connect with; wait 300"

m15_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m15_last() { # <run> <fixed prefix> <wanted text> <what>: the LAST log line starting with the prefix contains the text
  l="$OUT/$1.png.log.txt"
  v=""; [ -f "$l" ] && v="$(grep -F -- "$2" "$l" | grep '^m15 ' | tail -n 1)"
  case "$v" in *"$3"*) m15_report 0 "$1: $4" ;; *) m15_report 1 "$1: $4 (last '$2' line: '$v', wanted '$3')" ;; esac
}

# a connected pair: each tile shows the ⇄ mark, as the zone link-mark with the mark's text
run m15-link-mark "log:zone link-mark c1" \
  --after 1200 \
  --do "addtile {'id':'c1','kind':'claude','title':'Alpha','account':'a1','status':'idle','sessionId':'s1aaaaaaaa','links':[{'id':'L1','other':'c2','by':'me','channel':'deck'}]}; addtile {'id':'c2','kind':'claude','title':'Beta','account':'a1','status':'idle','sessionId':'s2bbbbbbbb','links':[{'id':'L1','other':'c1','by':'other','channel':'deck'}]}; wait 600; dump zones; shot mark"

# the tile menu: "Connect with… (click a tile)" starts picking: the other Claude tile is lit, the tile itself and the shell are not
run m15-pick-start "log:m15 pick=on from=c1 lit=c2" \
  --after 1200 \
  --do "$M15_PICK; dump m15; dump zones; shot picking"
run m15-pick-zones "log:zone pick-ok c2" \
  --after 1200 \
  --do "$M15_PICK; dump zones"
run m15-pick-dim "log:zone pick-dim c3" \
  --after 1200 \
  --do "$M15_PICK; dump zones"

# a click on the lit tile asks "what for?" (a sheet): nothing is sent yet; the answer sends connectTiles(from, other, text)
run m15-pick-click "log:call connectTiles [\"c1\",\"c2\",\"because\"]" \
  --after 1200 \
  --do "$M15_PICK; zone tile c2; wait 400; dump m15; m15what because; wait 400; dump m15; dump calls"
l="$OUT/m15-pick-click.png.log.txt"
if [ -f "$l" ] && grep -q '^m15 sheet=open from=c1 other=c2' "$l" && grep -q '^m15 sheet=none' "$l"; then m15_report 0 "m15-pick-click: the click opened \"what for?\", the answer closed it"; else m15_report 1 "m15-pick-click: sheet=open then sheet=none not both in the log"; fi

# Cancel on "what for?" sends nothing
run m15-pick-cancel "log:m15 sheet=none" \
  --after 1200 \
  --do "$M15_PICK; zone tile c2; wait 400; m15cancel; wait 400; dump m15; dump calls"
l="$OUT/m15-pick-cancel.png.log.txt"
if [ -f "$l" ] && ! grep -q 'call connectTiles' "$l"; then m15_report 0 "m15-pick-cancel: Cancel sent no connectTiles"; else m15_report 1 "m15-pick-cancel: connectTiles was sent (or no log)"; fi

# a click on a tile that is NOT lit only ends the mode: no sheet, no call
run m15-pick-dim-click "log:m15 pick=off" \
  --after 1200 \
  --do "$M15_PICK; zone tile c3; wait 400; dump m15; dump calls"
l="$OUT/m15-pick-dim-click.png.log.txt"
if [ -f "$l" ] && grep -q '^m15 sheet=none' "$l" && ! grep -q 'call connectTiles' "$l"; then m15_report 0 "m15-pick-dim-click: no sheet, no call"; else m15_report 1 "m15-pick-dim-click: a sheet or a call came of a click on a dimmed tile"; fi

# Esc ends the mode (and goes nowhere else)
run m15-pick-esc "log:m15 pick=" \
  --after 1200 \
  --do "$M15_PICK; dump m15; key esc; wait 300; dump m15; shot ended"
m15_last m15-pick-esc "m15 pick=" "pick=off" "Esc ended picking"

# a PANE counts as its tile: the real shell tile becomes a Claude one; picking from a made-up tile, a click on its pane asks "what for?"
M15_REAL="faketile kind 'claude'; faketile account 'a1'; faketile sessionId 's9zzzzzzzz'; faketile links []; wait 500"
run m15-pick-pane "log:call connectTiles [\"c2\"," \
  --after 1200 \
  --do "zone new-shell; wait 1200; $M15_REAL; $M15_B; wait 600; m15pick c2; wait 300; dump m15; zone pane sel; wait 400; dump m15; m15what; wait 400; dump calls; shot pane"

# the tile menu offers Disconnect: one link = the row itself, two = "Connected (2)" with a row each
run m15-disconnect "log:call disconnectLink [\"L1\"]" \
  --after 1200 \
  --do "addtile {'id':'c1','kind':'claude','title':'Alpha','account':'a1','status':'idle','sessionId':'s1aaaaaaaa','links':[{'id':'L1','other':'c2','by':'me','channel':'deck'}]}; $M15_B; wait 600; rzone tile c1; wait 300; dump zones; menu Disconnect; wait 400; dump calls"
run m15-disconnect-two "log:Disconnect Gem" \
  --after 1200 \
  --do "addtile {'id':'c1','kind':'claude','title':'Alpha','account':'a1','status':'idle','sessionId':'s1aaaaaaaa','links':[{'id':'L1','other':'c2','by':'me','channel':'deck'},{'id':'L2','other':'g1','by':'other','channel':'native','purpose':'review'}]}; $M15_B; $M15_G; wait 600; rzone tile c1; wait 300; dump zones"

# a Gemini tile is a side of a connection: a candidate of the Claude tile, and the tile with its own menu rows
run m15-gemini "log:candidates=c2,g1" \
  --after 1200 \
  --do "$M15_A; $M15_B; $M15_G; wait 600; dump m15"
run m15-gemini-menu "log:label='Connect with… (click a tile)'" \
  --after 1200 \
  --do "$M15_A; $M15_G; wait 600; rzone tile g1; wait 300; dump zones"

# a tile whose account rule hides "links", an exited one, and a Claude tile with no session are never candidates
run m15-not-linkable "log:m15 tile c1 linkKind=1 links=0 candidates=-" \
  --after 1200 \
  --do "$M15_A; addtile {'id':'h1','kind':'claude','title':'Hidden','sessionId':'sh','hiddenFeatures':['links'],'links':[]}; addtile {'id':'x1','kind':'claude','title':'Gone','sessionId':'sx','exited':true,'links':[]}; addtile {'id':'n1','kind':'claude','title':'NoSession','links':[]}; wait 600; dump m15"

# the palette (Cmd+Shift+P) with the tile selected: a row per candidate and the picking row
run m15-palette "log:label='Connect with Beta'" \
  --after 1200 \
  --do "$M15_A; $M15_B; wait 600; zone tile c1; wait 300; key cmd+shift+p; wait 400; text connect; wait 400; dump zones; shot palette"
