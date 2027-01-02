# mac/tools/ci-runs/m22-anyai.sh - release 41, "any AI" (2026-12-17): Codex and Grok in the Mac shell (AgentTiles.swift, Providers.swift,
# TileFacePieces.swift, Compaction.swift, Pause.swift, SendMany.swift, PullPanels.swift, SettingsProviders.swift): their squares and
# palette rows, no Claude square while the deck says claudeFound false, their tiles (the one colour table, the words on line 2, the
# effort, the bars), the tile menu's rows and their refusals, Send to several, Elsewhere / Past rows in their agent's colours,
# Settings > Providers' Codex and Grok blocks, and the per-level effort look (settings.effortLook).
# Sourced by ../ci-run.sh: uses its `run`, $WORK, $OUT, $PASS, $FAILN, $SUMMARY.
# UNRUN: written on Windows. No AI session is started: the tiles are made up with the driver's addtile / fakeset / fakesetting
# (`'` stands for `"` inside the JSON), and what the window sends is read in `dump calls`. The two "found" runs point the deck at
# EMPTY files (CLAUDE_DECK_CODEX / CLAUDE_DECK_GROK): nothing can run them, and no run clicks a square that would.
# The dump `m22` is AgentTiles.swift's; `dump m08` (squares), `dump m09` (Settings), `dump m11` (Send to several), `dump m12`
# (Elsewhere / Past, with an `m12 tone` line per row) and `dump m16` (the palette's rows) are the packages' own.
# JSON keys come out in any order and `/` as `\/`: the patterns below allow both.

m22_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m22_has() { # <run> <fixed text> <what>: the log has a line containing the text
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m22_report 0 "$1: $3"; else m22_report 1 "$1: $3 (no '$2' in the log)"; fi
}
m22_not() { # <run> <fixed text> <what>: the log does NOT have it
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m22_report 0 "$1: $3"; else m22_report 1 "$1: $3 ('$2' is in the log, or no log)"; fi
}
m22_count() { # <run> <extended regexp> <wanted count> <what>
  l="$OUT/$1.png.log.txt"
  n=0; [ -f "$l" ] && n="$(grep -c -E -- "$2" "$l" || true)"
  if [ "$n" -eq "$3" ]; then m22_report 0 "$1: $4"; else m22_report 1 "$1: $4 ($n lines match /$2/, wanted $3)"; fi
}

# The same programs on every Mac, whatever is really installed there (a Mac with agy on its PATH said "Found: Claude, Gemini"
# where the runner says "Found: Claude"): Gemini, Codex and Grok are "not found" (a path that is no file) unless a run names a
# stand-in; Claude is ci-run.sh's empty stand-in, or a run's own path. Put back as they were at the end of this file.
m22_had_agy="${CLAUDE_DECK_AGY+1}"; m22_was_agy="${CLAUDE_DECK_AGY-}"
m22_had_codex="${CLAUDE_DECK_CODEX+1}"; m22_was_codex="${CLAUDE_DECK_CODEX-}"
m22_had_grok="${CLAUDE_DECK_GROK+1}"; m22_was_grok="${CLAUDE_DECK_GROK-}"
export CLAUDE_DECK_AGY="$WORK/no-such-agy" CLAUDE_DECK_CODEX="$WORK/no-such-codex" CLAUDE_DECK_GROK="$WORK/no-such-grok"

M22_ACCTS="fakeset accounts [{'id':'a1','label':'A1','abbr':'a1'}]; fakeset allAccounts [{'provider':'claude','id':'a1','label':'a1','title':'New Claude session in a1'}]"
M22_OFFER="fakeset codexOption true; fakeset grokOption true; fakeset providers [{'id':'claude','offered':true},{'id':'gemini','offered':true},{'id':'codex','offered':true},{'id':'grok','offered':true}]; fakeset codexFound true; fakeset grokFound true"
# a Codex tile: idle, its effort only in its model's last word, its own limits, its context at the yellow level, a last answer
M22_CX="addtile {'id':'f-cx','kind':'codex','title':'Codex one','status':'shell','codexState':'idle','codexModel':'gpt-6.3-astra low','codexUsage':{'session':{'used':30},'week':{'used':10}},'context':42,'codexContext':{'used':42,'tokens':110000,'window':258000,'level':'yellow'},'lastText':'done with the parser'}"
# a Grok tile: waiting on a yes or no, its context only (green), its effort from the meta
M22_GK="addtile {'id':'f-gk','kind':'grok','title':'Grok one','status':'shell','grokState':'waiting','grokWaitingFor':'permission','effort':'high','context':12,'grokContext':{'used':12,'tokens':30000,'window':256000,'level':'green'}}"

# ---------------------------------------------------------------- squares and palette rows
# (1) the deck offers Codex and Grok: one square each, after the Claude account, in the one table's colours; their zones new-codex / new-grok
run m22-squares "log:m22 square provider=codex id=codex fill=#794ec7 hover=#865ed4 zone=new-codex" \
  --after 1200 \
  --do "$M22_ACCTS; $M22_OFFER; wait 900; dump m22; dump m08; shot squares"
m22_has m22-squares "m22 square provider=grok id=grok fill=#097773 hover=#168581 zone=new-grok" "Grok's square, teal"
m22_has m22-squares "m08 square provider=codex id=codex label=cx" "Codex's square says cx (no codexLabel sent)"
m22_has m22-squares "m08 square provider=grok id=grok label=gk" "Grok's says gk"
m22_has m22-squares "m22 square provider=claude id=a1 fill=#ac5233 hover=#b75d3d" "the Claude square in the balanced set"
# ...the labels the deck sends
run m22-square-labels "log:m08 square provider=codex id=codex label=OA" \
  --after 1200 \
  --do "$M22_ACCTS; $M22_OFFER; fakeset codexLabel 'OA'; fakeset grokLabel 'xG'; wait 900; dump m08"
m22_has m22-square-labels "m08 square provider=grok id=grok label=xG" "Grok's label from grokLabel"
# (2) not offered: no square
run m22-squares-off "log:m08 square provider=claude" \
  --after 1200 \
  --do "$M22_ACCTS; wait 900; dump m08; dump m22"
m22_not m22-squares-off "provider=codex" "no Codex square while codexOption is not true"
m22_not m22-squares-off "provider=grok" "no Grok square while grokOption is not true"
# (3) a click on each square sends newTile with its kind (the deck refuses it on this test deck: nothing starts)
run m22-new-codex 'log:call newTile [{"kind":"codex"}]' \
  --after 1200 \
  --do "$M22_ACCTS; $M22_OFFER; wait 900; m08new codex; wait 400; dump calls"
run m22-new-grok 'log:call newTile [{"kind":"grok"}]' \
  --after 1200 \
  --do "$M22_ACCTS; $M22_OFFER; wait 900; m08new grok; wait 400; dump calls"
# (4) claudeFound false: no Claude square and no "New <account> session" row in the palette; Codex's and Grok's stay
run m22-no-claude "log:m22 claudeFound=0" \
  --after 1200 \
  --do "$M22_ACCTS; $M22_OFFER; fakeset claudeFound false; wait 900; dump m22; dump m08; key cmd+shift+p; wait 400; m16pal new; wait 300; dump m16; shot noclaude"
m22_not m22-no-claude "m08 square provider=claude" "no Claude square"
m22_has m22-no-claude "m08 square provider=codex" "the Codex square stays"
m22_not m22-no-claude "| New A1 session" "no New Claude session row in the palette"
m22_has m22-no-claude "| New Codex session" "the palette's New Codex session row"
m22_has m22-no-claude "| New Grok session" "the palette's New Grok session row"
# ...and the same with claudeFound missing: the Claude rows are there (missing = true)
run m22-claude-default "log:m22 claudeFound=1" \
  --after 1200 \
  --do "$M22_ACCTS; wait 900; dump m22; dump m08; key cmd+shift+p; wait 400; m16pal new; wait 300; dump m16"
m22_has m22-claude-default "m08 square provider=claude" "a Claude square"
m22_has m22-claude-default "| New A1 session" "the New Claude session row"
# (5) the deck's own finding of Codex (an EMPTY file stands for the install; starting sessions is allowed in this one run, as
#     m08-found-agy does for agy): its square comes from the core's codexOption, no fake meta
m22_cx="$WORK/m22-codex"; : > "$m22_cx"; chmod +x "$m22_cx"
m22_gk="$WORK/m22-grok"; : > "$m22_gk"; chmod +x "$m22_gk"
m22_ag="$WORK/m22-agy"; : > "$m22_ag"; chmod +x "$m22_ag"
CLAUDE_DECK_AGY="$m22_ag" CLAUDE_DECK_CODEX="$m22_cx" CLAUDE_DECK_GROK="$m22_gk" run m22-found "log:m22 square provider=codex id=codex" \
  --allow-claude --after 1500 \
  --do "wait 800; dump m22; dump m08; dump zones"
m22_has m22-found "m22 square provider=grok id=grok" "and Grok's"
m22_has m22-found "m22 square provider=gemini" "and Gemini's, from the core's own account list (agy found)"
m22_not m22-found "zone programs line " "all four found: no found line"

# ---------------------------------------------------------------- the tiles
# (6) a Codex tile: its label in Codex's colour, its tint (selected: the first tile made), the effort from its model's last word,
#     its own limits and its context at the yellow level; the pane name's word and colour
run m22-codex-tile "log:m22 tile f-cx kind=codex label=cx labelColour=#bfa6dc busy=0" \
  --after 1200 \
  --do "$M22_CX; wait 700; dump m22; dump face; dump zones; shot codextile"
m22_has m22-codex-tile "selBorder=#c0b7d1" "Codex's selected border"
m22_has m22-codex-tile "effort='low' showsTag=1" "the effort is the last word of codexModel"
m22_has m22-codex-tile "bars=session,week,context ctx=yellow" "its own limits, and its context in its own level's colour"
m22_has m22-codex-tile "m22 pane f-cx word=cx colour=#bfa6dc" "its pane's name: cx in Codex's colour"
m22_has m22-codex-tile "face f-cx kind=codex fill=#24212b" "the selected Codex tile's fill (dump face)"
m22_has m22-codex-tile "used (110k of 258k tokens): prepare for compaction" "the context bar's tooltip says the tokens and what to do"
m22_has m22-codex-tile "arg=abbr label='Codex'" "the label's tooltip says Codex"
# (7) a Grok tile: teal; waits for a yes or no (amber); its context alone (no limits on disk)
run m22-grok-tile "log:m22 tile f-gk kind=grok label=gk labelColour=#9dcfc8 busy=0" \
  --after 1200 \
  --do "$M22_CX; $M22_GK; wait 700; dump m22; dump face; shot groktile"
m22_has m22-grok-tile "words='waits for a yes or no' wordsColour=#f0b429" "Grok's yes-or-no question, in amber"
m22_has m22-grok-tile "bars=context ctx=green" "Grok: the context bar alone"
m22_has m22-grok-tile "fill=#121a18 selBorder=#a2c5bf" "Grok's tint at rest (the second tile), its selected border"
# (8) busy: the label (and the pane's word) turn green; the other words
run m22-busy "log:m22 tile f-gk kind=grok label=gk labelColour=#3ecf5a busy=1" \
  --after 1200 \
  --do "addtile {'id':'f-gk','kind':'grok','title':'Grok one','status':'shell','grokState':'busy'}; addtile {'id':'f-c2','kind':'codex','title':'Codex asks','status':'shell','codexState':'busy','codexQuestion':'Which file?'}; addtile {'id':'f-c3','kind':'codex','title':'Codex setup','status':'shell','codexState':'setup'}; addtile {'id':'f-c4','kind':'codex','title':'Codex jobs','status':'shell','codexState':'idle','codexTasks':['3','7']}; addtile {'id':'f-g2','kind':'grok','title':'Grok plan','status':'shell','grokState':'waiting','grokWaitingFor':'plan'}; wait 700; dump m22; shot busy"
m22_has m22-busy "m22 pane f-gk word=gk colour=#3ecf5a" "the pane's name goes green with the turn"
m22_has m22-busy "m22 tile f-c2 kind=codex label=cx labelColour=#3ecf5a busy=1" "a busy Codex tile"
m22_has m22-busy "words='asked you something'" "Codex asked something while it works on"
m22_has m22-busy "words='Codex is setting up its sandbox'" "Codex's setup screen"
m22_has m22-busy "words='2 jobs still running'" "Codex's jobs after its turn"
m22_has m22-busy "words='a plan to review'" "Grok's plan"
# (7b) row 3.3: a Codex or Grok tile's ask id is its session, in lower case (GeminiTile.swift AskIds: the mark, F7, the
#      asks tile's rows find it by that id). WRITTEN 2026-12-17 ON WINDOWS, NOT RUN: the first Mac run settles it.
run m22-askids "log:m22 pane f-ca" \
  --after 1200 \
  --do "addtile {'id':'f-ca','kind':'codex','title':'Codex asks','status':'shell','codexState':'idle','codexSession':'CX-S1'}; addtile {'id':'f-ga','kind':'grok','title':'Grok asks','status':'shell','grokState':'idle','grokSession':'GK-S1'}; wait 700; dump m22"
m22_has m22-askids "m22 pane f-ca word=cx colour=#bfa6dc askId=cx-s1" "a Codex tile's ask id: its session, lower case"
m22_has m22-askids "askId=gk-s1" "a Grok tile's ask id: its session, lower case"

# ---------------------------------------------------------------- the tile menu and its refusals
# (9) a Codex tile's menu: Special prompt, Prepare for compaction (four), End session, Prompts > Pause / Pause until restart / Resume
run m22-codex-menu "log:label='Special prompt" \
  --after 1200 \
  --do "$M22_CX; wait 700; rzone tile f-cx; wait 300; dump zones"
m22_count m22-codex-menu "menu-row .*arg=Prepare for compaction label='(Continue|Park|Desk|Quick)'" 4 "four variants under Prepare for compaction"
m22_count m22-codex-menu "label='End session'" 1 "End session"
m22_count m22-codex-menu "menu-row .*arg=Pause label='Deck restart'" 1 "Pause > Deck restart (Codex's own PAUSE text)"
m22_count m22-codex-menu "menu-row .*arg=Make.* label='(Auditor|Chat|QB \(4\+ working sessions\))'" 3 "Make... > Auditor, Chat, QB (release 41: auditors for every kind, as (46) checks; the roles 2026-12-31; a line of its own 2027-01-01)"
m22_count m22-codex-menu "^zone menu-row .*arg=Prompts( .*)? label='(Make|Auditor|Chat|Set as child)" 0 "nothing about roles under Prompts"
# (10) Continue: three held prompts, Codex's own, the first asking for its checkpoint and the rest waiting for it
run m22-codex-compact "log:call holdAdd" \
  --after 1200 \
  --do "$M22_CX; wait 700; rzone tile f-cx; wait 300; menu Continue; wait 800; dump calls"
m22_count m22-codex-compact '^ +[0-9]+ call holdAdd \["f-cx"' 3 "three holdAdd"
m22_count m22-codex-compact '^ +[0-9]+ call holdAdd .*"checkpoint":"ask"' 1 "the first asks for the CHECKPOINT"
m22_count m22-codex-compact '^ +[0-9]+ call holdAdd .*"checkpoint":"need"' 2 "the two behind it wait for it"
m22_has m22-codex-compact "Prepare for compaction (continue)" "the first is Codex's own text (from the core, through the bridge)"
# (11) Pause > Deck restart on a Grok tile: one pauseTile call
run m22-grok-pause 'log:call pauseTile ["f-gk",{"kind":"deck"}]' \
  --after 1200 \
  --do "$M22_GK; wait 700; rzone tile f-gk; wait 300; dump zones; menu Deck restart; wait 400; dump calls"
# (12) the Special prompt form opens for a Codex tile
run m22-special "log:panel=SpecialPromptPanel" \
  --after 1200 \
  --do "$M22_CX; wait 700; sel Codex one; rzone tile sel; wait 300; menu Special prompt; wait 500; dump state"
# (13) a deck of an earlier build (no `prompts` in its meta): a Codex tile has no such texts, so no Prepare, End or Pause rows
run m22-codex-old-deck "log:label='Special prompt" \
  --after 1200 \
  --do "fakeset prompts null; $M22_CX; wait 700; rzone tile f-cx; wait 300; dump zones"
m22_count m22-codex-old-deck "Prepare for compaction|label='End session'|arg=Pause " 0 "no rows without the texts (app.cpp promptText)"
# (14) the user's own text for Codex's End session is the one sent
run m22-codex-own-end "log:call holdAdd" \
  --after 1200 \
  --do "fakeset prompts {'codex.end':'Bye now, Codex'}; $M22_CX; wait 700; rzone tile f-cx; wait 300; menu End session; wait 500; dump calls"
m22_has m22-codex-own-end "Bye now, Codex" "End session sends the text of the user's file"

# ---------------------------------------------------------------- Send to several
# (15) Codex and Grok tiles are in the list, with their quick picks; a prompt of my own goes to both
run m22-send "log:m11 acct c:codex cx" \
  --after 1200 \
  --do "$M22_CX; $M22_GK; wait 700; zone tool sendmany-btn; wait 400; dump m11; m11select action prompt; m11text check in; zone sm-send; wait 200; zone sm-yes; wait 900; dump calls"
m22_has m22-send "m11 acct x:grok gk" "Grok's quick pick"
m22_has m22-send 'm11 row f-cx on=1 why=""' "the Codex tile is ticked: it can take Prepare for compaction"
m22_count m22-send '^ +[0-9]+ call holdAdd .*check in' 2 "the prompt went to both"
# (16) without the texts (an earlier deck) the Codex row is dimmed with the reason
run m22-send-refused "log:m11 row f-cx on=0" \
  --after 1200 \
  --do "fakeset prompts null; $M22_CX; wait 700; zone tool sendmany-btn; wait 400; dump m11"
m22_has m22-send-refused 'm11 row f-cx on=0 why="not a Claude or Gemini session"' "the refusal is the Windows one (app.cpp smWhy: Gemini has the text, Codex not)"

# ---------------------------------------------------------------- Elsewhere and Past
# (17) each row in its agent's tile colours: the fill, the hover (selected colour, selected border at 45 %), the label; busy stays green
M22_EXT="m12fake externalSessions [{'label':'cx','kind':'codex','title':'Codex job','sessionId':'c1aaaaaaaa','status':'idle'},{'label':'gk','kind':'grok','title':'Grok job','sessionId':'g1bbbbbbbb','status':'busy'},{'label':'A1','title':'Claude job','sessionId':'a1cccccccc','status':'idle','account':'a1'},{'label':'gm','kind':'agy','title':'Gemini job','sessionId':'d1dddddddd','status':'idle'}]"
run m22-elsewhere-tones "log:m12 tone 0 kind=codex fill=#19171c hover=#24212b hoverBorder=#c0b7d1 label=#bfa6dc" \
  --after 1200 \
  --do "$M22_EXT; wait 400; zone elsewhere; wait 500; dump m12; shot elsewhere-tones"
m22_has m22-elsewhere-tones "m12 tone 1 kind=grok fill=#121a18 hover=#192624 hoverBorder=#a2c5bf label=#3ecf5a" "a busy Grok row: teal, its label green"
m22_has m22-elsewhere-tones "m12 tone 2 kind=claude fill=#1c1613 hover=#2a211b hoverBorder=#d1b6a7 label=#d5a58d" "a Claude row (no kind)"
m22_has m22-elsewhere-tones "m12 tone 3 kind=agy fill=#15181d hover=#1e232c hoverBorder=#afbdd5 label=#92b5ef" "a Gemini row"
run m22-past-tones "log:m12 tone 0 kind=grok fill=#121a18" \
  --after 1200 \
  --do "m12fake pastSessions [{'label':'gk','kind':'grok','title':'Old grok','sessionId':'g9aaaaaaaa','mtime':1}]; wait 400; zone past; wait 500; dump m12"

# ---------------------------------------------------------------- Settings > Providers
# (18) Codex's and Grok's blocks, only while the deck found each (EMPTY files stand for the installs); Save sends them
CLAUDE_DECK_CODEX="$m22_cx" CLAUDE_DECK_GROK="$m22_gk" run m22-settings "log:codexFound=1 grokFound=1" \
  --after 1200 \
  --do "zone tool settings-btn; wait 700; dump m09; dump zones; shot settings-agents; m09set set-codex-profile work; m09set set-grok-model grok-4-build; m09set set-codex-label OA; m09set set-grok-on off; m09save; wait 600; dump calls"
m22_has m22-settings "m09 check set-codex-on=1" "Codex: offered (on by default)"
m22_has m22-settings "m09 edit set-codex-label='cx'" "Codex's label box"
m22_has m22-settings "m09 edit set-codex-profile=''" "Codex's profile box"
m22_has m22-settings "m09 edit set-grok-model=''" "Grok's model box"
m22_has m22-settings "m09 edit set-grok-strip=" "Grok's kept-out list"
m22_has m22-settings '"profile":"work"' "Save sends Codex's profile"
m22_has m22-settings '"model":"grok-4-build"' "and Grok's model"
m22_has m22-settings '"label":"OA"' "and Codex's label"
m22_count m22-settings '"grok":\{[^{}]*"enabled":false' 1 "and Grok switched off"
run m22-settings-none "log:codexFound=0 grokFound=0" \
  --after 1200 \
  --do "zone tool settings-btn; wait 700; dump m09"
m22_not m22-settings-none "set-codex-on" "no Codex block when the deck found no Codex"

# ---------------------------------------------------------------- the per-level effort look (settings.effortLook)
# (19) effortStyle "none": no tag (the Mac showed it before)
run m22-effort-none "log:showsTag=0 look=none" \
  --after 1200 \
  --do "fakesetting effortStyle 'none'; addtile {'id':'f-e1','kind':'claude','title':'Plain','account':'a1','status':'idle','effort':'high'}; wait 600; dump m22"
# (20) one level its own way: low as tag and colour in #ff8800; high left as it was
run m22-effort-own "log:m22 tile f-lo kind=claude" \
  --after 1200 \
  --do "fakesetting effortLook {'low':{'show':'both','color':'#ff8800','motion':true}}; addtile {'id':'f-lo','kind':'claude','title':'Low one','account':'a1','status':'idle','effort':'low'}; addtile {'id':'f-hi','kind':'claude','title':'High one','account':'a1','status':'idle','effort':'high'}; wait 600; dump m22; shot effort-own"
m22_has m22-effort-own "look=tag+edge,colour=#ff8800 edgeColour=#ff8800" "low: the tag and the edge, in its own colour"
m22_count m22-effort-own "m22 tile f-hi .*showsTag=1 look=tag edgeColour=-" 1 "high: the tag as before, no edge"
# (21) a word no level has reads high's entry; xhigh in colour mode keeps its built-in white edge
run m22-effort-other "log:m22 tile f-cx" \
  --after 1200 \
  --do "fakesetting effortLook {'high':{'show':'none'},'xhigh':{'show':'color'}}; addtile {'id':'f-cx','kind':'codex','title':'Turbo','status':'shell','codexState':'idle','effort':'turbo'}; addtile {'id':'f-xh','kind':'claude','title':'XHigh','account':'a1','status':'idle','effort':'xhigh'}; wait 600; dump m22"
m22_count m22-effort-other "m22 tile f-cx .*effort='turbo' showsTag=0 look=none" 1 "an unknown word follows high (here: nothing)"
m22_count m22-effort-other "m22 tile f-xh .*showsTag=0 look=edge edgeColour=#ffffff" 1 "xhigh: the colour only, its built-in white"
# (22) motion off for ultracode: the one animation timer does not run (m06-anim-on: it does, with the built-in look)
run m22-effort-still "log:anim timer 0" \
  --after 1200 \
  --do "fakesetting effortLook {'ultracode':{'motion':false}}; addtile {'id':'f-ul','kind':'claude','title':'Ultra','account':'a1','status':'idle','effort':'max','ultracode':true}; wait 900; dump anim; dump m22"
m22_has m22-effort-still "look=tag,still" "the ultracode tile reads its entry: still"
# (23) Settings: a row per level; Save sends effortLook with what was picked
run m22-effort-settings 'log:"effortLook":' \
  --after 1200 \
  --do "zone tool settings-btn; wait 700; zone set-fold set-effortlook; wait 200; dump m09; dump zones; sscroll effort-show:low; wait 300; shot effort-settings; m09set effort-show:max both; m09set effort-color:max #22AA66; m09set effort-motion:max off; m09set effort-color:low nonsense; m09save; wait 600; dump calls"
m22_count m22-effort-settings "^m09 select effort-show:(low|medium|high|xhigh|max|ultracode)=" 6 "six levels, each with what it shows"
m22_has m22-effort-settings "sscroll effort-show:low y=" "Settings scrolled to the effort rows for the picture"
m22_has m22-effort-settings '"show":"both"' "max: both"
m22_has m22-effort-settings '"color":"#22aa66"' "its colour, as #rrggbb in lower case"
m22_has m22-effort-settings '"motion":false' "max does not move"
m22_not m22-effort-settings 'nonsense' "a colour that is not #rrggbb is not sent"

# ================================================================ round 3 (feat/any-ai-parity's Mac half, 2026-12-17)
# (24) no Claude on this computer, as the CORE finds it (DeckBridge.cpp claudeLookup; ci-run.sh gives every other run an empty
#      stand-in): no Claude square from the core's own meta; Settings > Providers > Claude says where it looked, its own rows
#      (folder, trust, resume, Sleep) are hidden; Codex's block says it was found
CLAUDE_DECK_CLAUDE="$WORK/no-claude-here" CLAUDE_DECK_CODEX="$m22_cx" run m22-core-no-claude "log:m22 claudeFound=0" \
  --after 1500 \
  --do "wait 800; dump m22; dump m08; zone tool settings-btn; wait 1000; dump m09; dump zones; shot core-no-claude; sscroll set-prog-claude; wait 300; shot core-no-claude-programs"
m22_not m22-core-no-claude "m08 square provider=claude" "no Claude square from the core's meta"
m22_has m22-core-no-claude "m09 program claude found=0 path='' looked='$WORK/no-claude-here'" "Settings says where it looked for Claude"
m22_has m22-core-no-claude "m09 claude found=0" "Claude Code not found"
m22_count m22-core-no-claude "^m09 claude found=0 rows=[0-9]+ shown=0$" 1 "Claude's own rows are all hidden"
m22_not m22-core-no-claude "zone set-check set-autotrust " "no trust-prompt box"
m22_has m22-core-no-claude "zone set-check set-hib-enabled " "Sleep stays without Claude: Codex sessions sleep too (feat/agent-links)"
m22_has m22-core-no-claude "m09 sleep shown=1 every=1" "...its own section, in the words that name every kind"
m22_has m22-core-no-claude "m09 program codex found=1 path='$m22_cx'" "Codex found where the deck was told"
m22_has m22-core-no-claude "zone edit set-prog-codex " "a path box for Codex"
m22_has m22-core-no-claude "label='Found: Codex. Not found: Claude, Gemini, Grok'" "the sidebar's found line (sidebar.cpp foundLine's words)"
m22_has m22-core-no-claude "sscroll set-prog-claude y=" "Settings scrolled to the path boxes for the picture"
m22_has m22-core-no-claude "zone programs line " "the found line is there (a click opens Settings)"
# (25) with Claude (the stand-in): its rows stand under Providers > Claude, shown; a path typed for Grok goes out with Save
run m22-programs "log:m09 claude found=1" \
  --after 1500 \
  --do "zone tool settings-btn; wait 1000; dump m09; dump zones; sscroll set-prog-codex; wait 300; shot programs-paths; m09set set-prog-grok /nowhere/grok; m09save; wait 800; dump calls"
m22_cl="$(grep '^m09 claude found=1 ' "$OUT/m22-programs.png.log.txt" 2>/dev/null | head -n 1)"
m22_rows="$(printf '%s' "$m22_cl" | sed -n 's/.* rows=\([0-9]*\) .*/\1/p')"; m22_shown="$(printf '%s' "$m22_cl" | sed -n 's/.* shown=\([0-9]*\)$/\1/p')"
if [ -n "$m22_rows" ] && [ "$m22_rows" -gt 0 ] && [ "$m22_rows" = "$m22_shown" ]; then m22_report 0 "m22-programs: Claude's own rows moved under Providers > Claude, all shown ($m22_rows)"
else m22_report 1 "m22-programs: Claude's own rows: '$m22_cl'"; fi
m22_has m22-programs "zone set-check set-autotrust " "the trust-prompt box is there"
m22_has m22-programs "m09 program grok found=0" "Grok not found here"
m22_has m22-programs "label='Found: Claude. Not found: Gemini, Codex, Grok'" "the found line, the same on every Mac"
m22_has m22-programs "zone edit set-prog-claude " "a path box for each program (Claude)"
m22_has m22-programs '"grok":"\/nowhere\/grok"' "Save sends the typed path (settings.programs)"
m22_has m22-programs "m09 check set-mac-login=0" "Settings > Layout: Start the deck when I sign in (audit B13; off in a bare binary)"
m22_has m22-programs "m09 prompts 'Your own prompts (Pause, Resume, Prepare for compaction, End session): one file per prompt in /" "Providers says where the person's own prompt files go (audit B9)"
# (26) a tile's own Model and Effort (setTileModel; agentmodel.hpp efforts): Codex a Model only; Grok a Model and Effort (none,
#      minimal ... max); Gemini an Effort beside its Model. A pick is setTileModel {effort}
M22_AG="addtile {'id':'f-ag','kind':'agy','title':'Gemini one','status':'shell','agyState':'idle','agyAccount':'default'}"
run m22-model-menus "log:arg=Effort label='minimal'" \
  --after 1200 \
  --do "fakeset modelOption true; $M22_GK; wait 700; rzone tile f-gk; wait 300; dump zones; menu high; wait 400; dump calls"
m22_has m22-model-menus "arg=Model label='Grok's default'" "Grok: its Model, the default first"
m22_has m22-model-menus "arg=Model label='Other" "Grok: Other..."
m22_has m22-model-menus 'call setTileModel ["f-gk",{"effort":"high"}]' "Effort > high sends setTileModel {effort: high}"
run m22-model-codex "log:arg=Model label='Codex's default'" \
  --after 1200 \
  --do "fakeset modelOption true; $M22_CX; wait 700; rzone tile f-cx; wait 300; dump zones"
m22_not m22-model-codex "arg=Effort " "Codex has no Effort (it takes one only through -c)"
run m22-model-agy "log:arg=Effort label='none'" \
  --after 1200 \
  --do "fakeset modelOption true; $M22_AG; wait 700; rzone tile f-ag; wait 300; dump zones; menu max; wait 400; dump calls"
m22_has m22-model-agy 'call setTileModel ["f-ag",{"effort":"max"}]' "Gemini: Effort > max"
# a Claude tile's own Model and Effort (app.cpp modelMenuItems, audit B3): Account default, the four models, the five efforts;
# what it runs is ticked while nothing is pinned; a pick is setTileModel
M22_CL="addtile {'id':'f-cl','kind':'claude','title':'Claude one','status':'idle','account':'default','model':'claude-sonnet-5-5','effort':'high'}"
run m22-model-claude "log:arg=Model label='Sonnet 5.5'" \
  --after 1200 \
  --do "fakeset modelOption true; $M22_CL; wait 700; rzone tile f-cl; wait 300; dump zones; menu Opus 5.5; wait 400; dump calls"
m22_has m22-model-claude "arg=Model label='Account default'" "Claude: Model > Account default"
m22_has m22-model-claude "arg=Effort label='xhigh'" "Claude: Effort > xhigh"
m22_has m22-model-claude 'call setTileModel ["f-cl",{"model":"claude-opus-5-5"}]' "Claude: Model > Opus 5.5 sends setTileModel {model}"
run m22-model-off "log:zones:" \
  --after 1200 \
  --do "fakeset modelOption false; $M22_GK; wait 700; rzone tile f-gk; wait 300; dump zones"
m22_not m22-model-off "arg=Effort " "no Model / Effort rows from a deck that takes no setTileModel (no modelOption)"
# (27) the Gemini status bridge: the app passes itself in its status mode (dump m22), and that mode, run as agy runs it,
#      writes the status file the tile reads and prints the person's own line
run m22-agy-command "log:m22 agyStatusCommand=" \
  --after 1200 \
  --do "dump m22"
m22_count m22-agy-command "^m22 agyStatusCommand=/[^ ]+ --agy-status$" 1 "the command is this program in its status mode, by a path with no blank"
m22_sd="$WORK/m22-agystatus"; mkdir -p "$m22_sd"
m22_conv="c0ffee00-1111-2222-3333-444455556666"
printf '%s' '{"agent_state":"authenticating"}' | DECK_TILE_ID=t1 DECK_AGY_STATUS_DIR="$m22_sd" perl -e 'alarm 20; exec @ARGV' -- "$BIN" --agy-status > "$m22_sd/out0.txt" 2> "$m22_sd/err0.txt"
m22_tile_first=0; [ -f "$m22_sd/tile-t1.json" ] && grep -q '"state":"starting"' "$m22_sd/tile-t1.json" && m22_tile_first=1
printf '%s' "{\"agent_state\":\"working\",\"conversation_id\":\"$m22_conv\",\"model\":{\"id\":\"gemini-x\",\"effort\":\"high\"},\"context_window\":{\"used_percentage\":42.34}}" \
  | DECK_TILE_ID=t1 DECK_AGY_STATUS_DIR="$m22_sd" DECK_AGY_STATUS_NEXT="/bin/echo my own line" perl -e 'alarm 20; exec @ARGV' -- "$BIN" --agy-status > "$m22_sd/out.txt" 2> "$m22_sd/err.txt"
m22_rc=$?
m22_line="before the conversation: tile-t1.json says starting ($m22_tile_first); then exit $m22_rc"
if [ "$m22_tile_first" = 1 ] && [ "$m22_rc" -eq 0 ] && [ -f "$m22_sd/$m22_conv.json" ] && grep -q '"state":"busy"' "$m22_sd/$m22_conv.json" && grep -q '"effort":"high"' "$m22_sd/$m22_conv.json" \
   && [ ! -e "$m22_sd/tile-t1.json" ] && [ "$(cat "$m22_sd/out.txt")" = "my own line" ]; then
  m22_report 0 "m22-agy-status: --agy-status wrote the tile's file, then the conversation's (busy, its effort) and removed the tile's, and printed the person's own line"
else m22_report 1 "m22-agy-status: $m22_line; conversation file: $(cat "$m22_sd/$m22_conv.json" 2>/dev/null | head -c 300); out: '$(cat "$m22_sd/out.txt" 2>/dev/null)'; err: $(head -c 300 "$m22_sd/err.txt" 2>/dev/null)"; fi

# ================================================================ the three-deck audit's Mac rows for 41 (2026-12-17)
# (28) B6: a move userswitch refused as DIVERGED: the amber strip with both copies' counts and three buttons; a button is
#      divergedChoice [id, force|target|stay] (sidebar.cpp divergedStrip)
M22_DV="addtile {'id':'f-dv','kind':'claude','title':'Moving one','status':'idle','account':'default','diverged':{'source':{'account':'default','label':'demo','only':3,'lastText':'2m ago','sizeText':'1.2 MB'},'target':{'account':'vv','label':'vv','only':5,'lastText':'1h ago','sizeText':'900 KB'},'shared':40}}"
run m22-diverged "log:arg=force label='Move anyway: vv" \
  --after 1200 \
  --do "$M22_DV; wait 700; dump zones; shot diverged; zone diverged f-dv target; wait 400; dump calls"
m22_has m22-diverged "label='The move to vv was refused: each copy has entries the other lacks.'" "the strip says what was refused"
m22_has m22-diverged "arg=target label='Use vv" "Use the other copy"
m22_has m22-diverged "arg=stay label='Stay on demo'" "Stay"
m22_has m22-diverged 'call divergedChoice ["f-dv","target"]' "a click on Use sends divergedChoice target"
# (29) B7: the deck's own fonts, registered from assets/fonts (each family in its folder) with no install: Reddit Mono usable
m22_repo="$(cd "$HERE/../.." && pwd)"
run m22-fonts "log:m09 fonts " \
  --assets "$m22_repo" --after 1200 \
  --do "zone tool settings-btn; wait 1000; dump m09"
m22_count m22-fonts "^m09 fonts [1-9][0-9]* reddit=1$" 1 "the bundled font files are registered and Reddit Mono is usable"
# (30) B8 + B10: line 2's words as sidebar.cpp statusText says them: an exit code, open in the other deck, an account no
#      longer in Settings, a cloud tile never made / being made; a Grok tile at its usage limit
M22_L2="addtile {'id':'f-ex','kind':'claude','title':'Ended','status':'idle','account':'default','exited':true,'exitCode':3}; addtile {'id':'f-el','kind':'claude','title':'Elsewhere one','status':'idle','account':'default','exited':true,'elsewhere':'deck'}; addtile {'id':'f-gone','kind':'claude','title':'Gone one','status':'idle','account':'old','exited':true,'accountGone':{'id':'old'}}; addtile {'id':'f-cn','kind':'cloud','title':'Cloud never','status':'idle','account':'default','exited':true}; addtile {'id':'f-cs','kind':'cloud','title':'Cloud making','status':'starting','account':'default'}; addtile {'id':'f-gl','kind':'grok','title':'Grok limit','status':'shell','grokState':'waiting','grokWaitingFor':'limit'}"
run m22-line2 "log:m22 line2 f-ex" \
  --after 1200 \
  --do "$M22_L2; wait 800; dump m22; shot line2"
m22_has m22-line2 "m22 line2 f-ex 'exited (3)'" "an exit code"
m22_has m22-line2 "m22 line2 f-el 'open in the other deck'" "open in the other deck"
m22_has m22-line2 "m22 line2 f-gone 'account old is not in Settings'" "an account no longer in Settings"
m22_has m22-line2 "m22 line2 f-cn 'no cloud session made'" "a cloud tile never made"
m22_has m22-line2 "m22 line2 f-cs 'making the cloud session'" "a cloud tile being made"
m22_has m22-line2 "m22 tile f-gl kind=grok" "the Grok tile"
m22_has m22-line2 "words='usage limit reached'" "a Grok tile at its usage limit says so (B10)"
# (31) B11 + B12: the palette's "New cloud session: <account>" while the deck offers cloud sessions; the asks tile's tooltip
#      says "Questions from sessions" (every kind can ask)
run m22-cloud-palette "log:m22 asksTip " \
  --after 1200 \
  --do "$M22_ACCTS; fakeset cloudOption true; wait 900; dump m22; key cmd+shift+p; wait 400; m16pal new; wait 300; dump m16"
m22_has m22-cloud-palette "| New cloud session: A1" "the palette's New cloud session row"
m22_has m22-cloud-palette "m22 asksTip 'Questions from sessions on ask pages." "the asks tile's tooltip"
# (32) a cloud pane off screen is closed after 15 minutes (the user's ruling for 41; two before)
run m22-cloud-grace "log:m17 closeAfter=" \
  --after 1000 \
  --do "dump m17"
m22_has m22-cloud-grace "m17 closeAfter=900s" "15 minutes off screen before a cloud pane is closed"

# ================================================================ feat/agent-accounts' Mac half (release 41, 2026-12-17)
# Codex and Grok accounts (docs/PROVIDERS.md "Codex and Grok accounts"), remote control per account and per tile ("Remote control").
M22_AA="fakeset accounts [{'id':'a1','label':'A1','abbr':'a1'}]; fakeset allAccounts [{'provider':'claude','id':'a1','label':'a1','title':'New Claude session in a1'},{'provider':'codex','id':'codex','label':'cx','title':'New Codex session'},{'provider':'codex','id':'work','label':'wk','title':'New Codex session in wk'},{'provider':'grok','id':'grok','label':'gk','title':'New Grok session'},{'provider':'grok','id':'lab','label':'lb','title':'New Grok session in lb'}]; fakeset codexAccounts [{'id':'codex','label':'cx'},{'id':'work','label':'wk'}]; fakeset grokAccounts [{'id':'grok','label':'gk'},{'id':'lab','label':'lb'}]; fakeset codexOption true; fakeset grokOption true; fakeset providers [{'id':'claude','offered':true},{'id':'gemini','offered':true},{'id':'codex','offered':true},{'id':'grok','offered':true}]; fakeset codexFound true; fakeset grokFound true"
M22_AT="addtile {'id':'f-cw','kind':'codex','title':'Codex work','status':'shell','codexState':'idle','codexAccount':'work'}; addtile {'id':'f-gl','kind':'grok','title':'Grok lab','status':'shell','grokState':'idle','grokAccount':'lab','context':12,'grokContext':{'used':12,'tokens':30000,'window':256000,'level':'green'},'grokUsage':{'session':null,'week':{'used':95,'left':5,'resetsAt':null},'at':1766000000000,'seen':true}}; addtile {'id':'f-cg','kind':'codex','title':'Codex gone','status':'shell','exited':true,'codexAccount':'old','accountGone':{'id':'old'}}; addtile {'id':'f-ag2','kind':'agy','title':'Gemini gone','status':'shell','exited':true,'agyAccount':'old2','accountGone':{'id':'old2'}}"
# (33) a square per account; a click names it (newTile codexAccount / grokAccount)
run m22-acct-squares "log:m22 square provider=codex id=work" \
  --after 1200 \
  --do "$M22_AA; wait 900; dump m22; shot acct-squares; m08new work; wait 300; m08new lab; wait 400; dump calls"
m22_has m22-acct-squares "m22 square provider=grok id=lab" "a Grok square for its second account"
m22_count m22-acct-squares "^m22 square provider=codex " 2 "two Codex squares, one per account"
m22_has m22-acct-squares '"codexAccount":"work"' "a click on wk's square starts a Codex tile of that account"
m22_has m22-acct-squares '"grokAccount":"lab"' "...and lb's a Grok tile of its account"
# ...a program the core does not offer here gets no square, whatever list names it (meta providers: Codex and Grok not found here)
run m22-squares-not-found "log:m22 claudeFound=" \
  --after 1200 \
  --do "$M22_ACCTS; fakeset codexOption true; fakeset grokOption true; fakeset allAccounts [{'provider':'claude','id':'a1','label':'a1','title':'New Claude session in a1'},{'provider':'codex','id':'work','label':'wk','title':'New Codex session in wk'}]; wait 900; dump m22"
m22_not m22-squares-not-found "m22 square provider=codex" "no Codex square while the core does not offer Codex"
m22_not m22-squares-not-found "m22 square provider=grok" "no Grok square either"
# ...Send to several names each account (app.cpp smAcct: c:<account>, its label)
run m22-acct-send "log:m11 acct c:work" \
  --after 1200 \
  --do "$M22_AA; $M22_AT; wait 800; zone tool sendmany-btn; wait 400; dump m11"
m22_has m22-acct-send "m11 acct c:work wk" "Send to several: the wk account, by its label"
# (34) the tile wears its account's label; Codex's limits are its account's (codexUsageByAccount); Grok's week as its footer said it
#      (grokUsage, seen); a tile whose account is gone says so
run m22-acct-tiles "log:m22 tile f-cw kind=codex label=wk" \
  --after 1200 \
  --do "$M22_AA; fakeset codexUsageByAccount {'work':{'session':{'used':40},'week':{'used':20}}}; $M22_AT; wait 800; dump m22; shot acct-tiles"
m22_has m22-acct-tiles "m22 tile f-gl kind=grok label=lb" "a Grok tile wears lb"
m22_has m22-acct-tiles "m22 pane f-cw word=wk" "...and so does its pane's name"
m22_count m22-acct-tiles "^m22 tile f-cw .* bars=session,week " 1 "a Codex tile with no limits of its own shows its account's"
m22_count m22-acct-tiles "^m22 tile f-gl .* bars=week,context " 1 "a Grok tile: its week bar beside its context"
m22_has m22-acct-tiles "m22 week f-gl seen=1 used=95 label=" "the week as its footer said it, labelled with when it was seen"
m22_has m22-acct-tiles "words='account old is not in Settings'" "a tile whose account row is gone says so (accountGone)"
m22_has m22-acct-tiles "words='account old2 is not in Settings'" "...a Gemini tile too"
m22_count m22-acct-tiles "^m22 tile f-ag2 .*wordsColour=#c94a4a" 1 "...drawn red, as Codex's (it was grey)"
# (35) Move to another account: a "↪ <label>" button per other account, the question, moveTile, and the deck's refusal said
run m22-acct-move "log:arg=open:codex" \
  --after 1200 \
  --do "$M22_AA; $M22_AT; wait 800; zone tile f-cw; wait 300; dump zones; zone tile-action f-cw open:codex; wait 300; dump zones; shot acct-move; zone confirm-yes f-cw; wait 800; dump calls"
m22_has m22-acct-move "label='Move this Codex session to cx? It stops; its session files are copied to that account (nothing is deleted here) and it resumes there.'" "the question, in the Windows words"
m22_has m22-acct-move 'call moveTile ["f-cw","codex"]' "Move to cx sends moveTile"
m22_has m22-acct-move "refused f-cw: " "the deck's refusal is said (its words, in the pane or a note)"
# (36) remote control on a NEW session: the Claude square's menu offers only what differs from the account's value; a Grok square
#      offers only "without"; a pick is newTile { remoteControl }
run m22-remote-new "log:right-click" \
  --after 1200 \
  --do "$M22_AA; fakeset accountRemote {'claude:a1':'off'}; wait 900; zone acct-menu a1; wait 300; dump zones; zone square-menu lab; wait 300; dump zones; menu New lb session without; wait 400; dump calls"
m22_has m22-remote-new "label='New A1 session with remote control'" "Claude: with remote control (its account is off)"
m22_not m22-remote-new "label='New A1 session without remote control'" "...and no 'without' (that is its account's own value)"
m22_has m22-remote-new "label='New lb session without remote control'" "Grok: without remote control"
m22_not m22-remote-new "label='New lb session with remote control'" "...never 'with' (no start option switches Grok's on)"
m22_has m22-remote-new '"remoteControl":false' "the pick sends newTile with remoteControl false"
# (37) ...and on a refresh (meta remote { can, next }): right-click refresh, the question, refreshTile { remoteControl }; the palette's
#      rows; a Codex tile has no choice, only the note
M22_RT="addtile {'id':'f-rc','kind':'claude','title':'Remote one','status':'idle','account':'a1','remote':{'can':['on','off'],'own':null,'account':'','next':null}}; addtile {'id':'f-rg','kind':'grok','title':'Grok remote','status':'shell','grokState':'idle','remote':{'can':['off'],'own':null,'account':'','next':null}}; addtile {'id':'f-rx','kind':'codex','title':'Codex remote','status':'shell','codexState':'idle','remote':{'can':[],'own':null,'account':'','next':null,'why':'Codex remote control is a service for the whole computer'}}"
run m22-remote-refresh "log:m22 remote f-rc" \
  --after 1200 \
  --do "$M22_AA; $M22_RT; wait 800; dump m22; zone tile f-rc; wait 300; rzone tile-action f-rc refresh; wait 300; dump zones; menu Refresh with remote; wait 300; dump zones; shot remote-refresh; zone confirm-yes f-rc; wait 600; key cmd+shift+p; wait 400; m16pal refresh; wait 300; dump m16; key escape; wait 200; rzone tile f-rx; wait 300; dump zones; dump calls"
m22_has m22-remote-refresh "m22 remote f-rc can=on,off own=- account=- next=- refresh='with remote control|without remote control'" "a Claude tile can be refreshed with or without"
m22_has m22-remote-refresh "m22 remote f-rg can=off own=- account=- next=- refresh='without remote control'" "a Grok tile only without"
m22_has m22-remote-refresh "label='Refresh with remote control'" "right-click refresh: with"
m22_has m22-remote-refresh "label='Refresh this session with remote control on? The process restarts and resumes where it was.'" "the question says it"
m22_has m22-remote-refresh 'call refreshTile ["f-rc",{"remoteControl":true}]' "Refresh sends refreshTile { remoteControl: true }"
m22_has m22-remote-refresh "| Refresh session without remote control" "the palette's row for the selected tile"
m22_has m22-remote-refresh "label='Remote control: Codex remote control is a service for the whole computer'" "a Codex tile: no choice, only the note"
# (38) Settings > Accounts with the real core (Codex and Grok found): their rows (folder, label, sign in, order), rc per row (Codex
#      "rc: computer"), + add Codex account, Save sends codexAccounts and accountRemote
CLAUDE_DECK_CODEX="$m22_cx" CLAUDE_DECK_GROK="$m22_gk" run m22-acct-settings "log:provider=codex id=codex" \
  --after 1500 \
  --do "zone tool settings-btn; wait 1000; dump m09; dump zones; shot acct-settings; zone set-btn acct-add-codex; wait 300; m09set acct:last:dir /tmp/cx2; m09set acct:last:label c2; zone set-btn acct-rc:grok:grok; wait 200; dump m09; sscroll acct:last:dir; wait 300; shot acct-settings-added; m09save; wait 800; dump calls"
m22_has m22-acct-settings "provider=grok id=grok" "Grok's first account is a row"
m22_has m22-acct-settings "m09 rc codex:codex 'rc: computer'" "Codex: no remote-control choice, the note"
m22_has m22-acct-settings "m09 rc grok:grok 'rc off' remote='off'" "Grok's rc cycles to off"
m22_has m22-acct-settings "zone set-btn acct-add-codex " "+ add Codex account"
m22_has m22-acct-settings '"accountRemote":{"grok:grok":"off"}' "Save sends each account's remote control"
m22_has m22-acct-settings '"id":"c2"' "Save sends the new Codex row"
m22_has m22-acct-settings '"codexAccounts":[' "...as codexAccounts"
m22_has m22-acct-settings "name='Codex " "What each account sees: a Codex account is called Codex, not Claude"
m22_has m22-acct-settings "name='Grok " "...a Grok account Grok"
# (39) a Past row of a Codex account opens under that account (newTile names it)
run m22-acct-past "log:m12 row 0 wk" \
  --after 1200 \
  --do "m12fake pastSessions [{'label':'wk','kind':'codex','title':'Codex old','sessionId':'c9aaaaaaaa','account':'work','mtime':1}]; wait 400; zone past; wait 500; dump m12; zone pull-row 0; wait 300; zone pull-yes 0; wait 500; dump calls"
m22_has m22-acct-past '"account":"work"' "Open here sends newTile with the row's account"

# ================================================================ feat/keys-and-questions' Mac half (release 41, 2026-12-17)
# (40) Shift+Enter by the tile's kind (core/input/newline.hpp through db_tile_key_bytes): on = ESC CR, off = Enter; a shell keeps ESC CR
run m22-shiftenter "log:m22 shiftenter codex" \
  --after 1000 \
  --do "fakesetting newlineKeys {'codex':{'shiftEnter':false},'shell':{'shiftEnter':false}}; wait 500; dump m22"
m22_has m22-shiftenter "m22 shiftenter codex 0d" "Codex with its box off: Shift+Enter sends Enter"
m22_has m22-shiftenter "m22 shiftenter claude 1b0d" "Claude with no setting: a new line (ESC CR)"
m22_has m22-shiftenter "m22 shiftenter shell 1b0d" "a terminal tile keeps ESC CR"
# (41) Settings > Providers: the boxes under each found program (settings.hpp newlineBoxes), Save sends newlineKeys for the kinds
#      shown, and the core's answer comes back in the meta (Codex's Shift+Enter is Enter after the save)
CLAUDE_DECK_CODEX="$m22_cx" CLAUDE_DECK_GROK="$m22_gk" run m22-newline-settings "log:m09 check set-nl-shift:codex=1" \
  --after 1500 \
  --do "zone tool settings-btn; wait 1000; dump m09; sscroll end; wait 300; shot settings-end; sscroll set-nl-shift:codex; wait 300; shot newline-settings; m09set set-nl-shift:codex off; m09set set-nl-bs:grok off; m09save; wait 1000; dump calls; dump m22"
m22_has m22-newline-settings "m09 check set-nl-shift:claude=1" "Claude: the Shift+Enter box, on by default"
m22_has m22-newline-settings "m09 check set-nl-bs:codex=1" "Codex: the \\ then Enter box"
m22_has m22-newline-settings "m09 check set-nl-bs:grok=1" "Grok: the \\ then Enter box"
m22_not m22-newline-settings "m09 check set-nl-bs:claude=" "Claude: no \\ box (the sentence instead)"
m22_has m22-newline-settings '"newlineKeys":{' "Save sends newlineKeys"
m22_has m22-newline-settings '"shiftEnter":false' "...with Codex's Shift+Enter off"
m22_has m22-newline-settings '"backslashEnter":false' "...and Grok's \\ then Enter off"
m22_has m22-newline-settings "m22 shiftenter codex 0d" "the deck kept it: Codex's Shift+Enter is Enter now"
# the product's name is the edition's (the public build is named otherwise): core/deck/edition.hpp; a checkout with CRLF leaves a CR behind the name
M22_NAME="$(sed -n 's/^#define DECK_EDITION_PRODUCT "\(.*\)"/\1/p' "$HERE/../../core/deck/edition.hpp" | head -1 | tr -d '\r')"; M22_NAME="${M22_NAME:-Flight Deck}"
# (43) the version (release 41: 0.9): "Flight Deck <version>, build <tag>" last in Settings (a bare binary: the core's version, build dev)
m22_has m22-newline-settings "sscroll end y=" "Settings scrolled to its end (the version line) for its picture"
m22_count m22-newline-settings "^m09 version '$M22_NAME [0-9]+\\.[0-9]+\\.[0-9]+'$" 1 "Settings says the number (no build outside a bundle; native's words)"
# (43b) the build goes to the deck (DBOptions.build -> HostOptions::build -> getSettings deckBuild), and Settings says it; a deck of
#       another build (a remote) is said beside this window's (app.cpp aboutLine); "Away after" is there (parity A2)
CLAUDE_DECK_BUILD_TAG="20261217-ci0test" run m22-version "log:m09 deckbuild " \
  --after 1200 \
  --do "zone tool settings-btn; wait 1000; dump m09; sscroll end; wait 300; shot version-line"
m22_has m22-version "m09 deckbuild '20261217-ci0test'" "the deck was told the build (getSettings deckBuild)"
m22_count m22-version "^m09 version '$M22_NAME [0-9]+\\.[0-9]+\\.[0-9]+, build 20261217-ci0test'$" 1 "Settings: Flight Deck <number>, build <tag>"
m22_has m22-version "m09 version-other-deck '$M22_NAME 0.8.0, build 20261201-abc1234 (the deck) · this window: $M22_NAME " "a deck of another build: both, in native's words"
m22_has m22-version "m09 edit set-away=" "Settings has Away after (parity A2)"
# (43c) resting on a tile's state line says it whole, with what it is (ui.hpp stateLineTip, parity A4)
run m22-statetip "log:zones:" \
  --after 1200 \
  --do "addtile {'id':'f-st','kind':'claude','title':'State one','status':'idle','account':'default','state':{'text':'the parser is done','from':'recap','needsYou':false}}; wait 700; dump zones"
m22_has m22-statetip "arg=state label='Recap: the parser is done'" "the state line's tooltip"
# (42) Codex's open question as buttons (sidebar.cpp codexAsk): the question, the options in a row that wraps, a click is codexAnswer;
#      an answer that waits is marked and says so
M22_CQ="addtile {'id':'f-cq','kind':'codex','title':'Codex asks','status':'shell','codexState':'idle','codexQuestion':'Which file should I change first?','codexOptions':['parser.c','lexer.c','both of them','neither, stop here','ask me later'],'codexAnswer':null}; addtile {'id':'f-cw2','kind':'codex','title':'Codex waits','status':'shell','codexState':'busy','codexQuestion':'Run the tests now?','codexOptions':['yes','no'],'codexAnswer':{'text':'yes','note':null}}"
run m22-codex-ask "log:zone cx-answer f-cq" \
  --after 1200 \
  --do "$M22_CQ; wait 800; dump zones; shot codex-ask; zone cx-answer f-cq 1; wait 600; dump calls"
m22_has m22-codex-ask "label='Codex asks: Which file should I change first?'" "the question, after Codex asks:"
m22_has m22-codex-ask "arg=1 label='lexer.c'" "each option a button"
m22_has m22-codex-ask "arg=4 label='ask me later'" "...all five, in a row that wraps"
m22_has m22-codex-ask 'call codexAnswer ["f-cq",1]' "a click sends codexAnswer [tile, index]"
m22_has m22-codex-ask "label='yes [chosen]'" "the waiting answer's button is marked"
m22_has m22-codex-ask "Your answer goes in when Codex is idle" "...and the line says it waits for Codex's idle prompt"

# ================================================================ feat/agent-links' Mac half (release 41, 2026-12-17)
# (44) sleep for Gemini, Codex and Grok tiles (meta sleepable / sleepBlocker): the sleep button once its session is on disk, wake
#      while asleep, the age's tooltip as a Claude tile's
M22_SL="addtile {'id':'f-gs','kind':'agy','title':'Gemini sleepy','status':'shell','agyState':'idle','sleepable':true,'conversationId':'abc'}; addtile {'id':'f-cs','kind':'codex','title':'Codex asleep','status':'asleep','asleep':true,'sleptAt':1766000000000,'codexSession':'cs1'}; addtile {'id':'f-ks','kind':'grok','title':'Grok typing','status':'shell','grokState':'idle','sleepBlocker':'text typed into its prompt and not sent'}"
run m22-agent-sleep "log:m22 agetip f-gs" \
  --after 1200 \
  --do "fakesetting tileButtons {'sleep':{'on':true},'wake':{'on':true},'refresh':{'on':true},'close':{'on':true}}; $M22_SL; wait 800; zone tile f-gs; wait 300; dump zones; zone tile-action f-gs sleep; wait 400; zone tile f-cs; wait 300; dump zones; zone tile-action f-cs wake; wait 400; dump m22; dump calls; shot agent-sleep"
m22_has m22-agent-sleep "arg=sleep label='sleep'" "a sleepable Gemini tile has its sleep button"
m22_has m22-agent-sleep 'call sleepTile ["f-gs"]' "...which sends sleepTile"
m22_has m22-agent-sleep 'call wakeTile ["f-cs"]' "an asleep Codex tile's wake sends wakeTile"
m22_has m22-agent-sleep "m22 agetip f-cs 'asleep since " "the age says asleep since ..."
m22_has m22-agent-sleep "m22 agetip f-ks 'Grok: its session is kept from its start | awake: text typed into its prompt and not sent'" "...and why a tile stays awake"
# (45) Sleep, every kind's: its own section while any program is found; none found, no section
CLAUDE_DECK_CLAUDE="$WORK/no-claude-here" run m22-sleep-none "log:m09 sleep shown=" \
  --after 1500 \
  --do "zone tool settings-btn; wait 1000; dump m09"
m22_has m22-sleep-none "m09 sleep shown=0" "no program found: no Sleep section"
# (46) Connect with... and the auditor rows for Codex and Grok tiles too (app.cpp linkKind / auditorItems)
run m22-agent-links "log:label='Connect with" \
  --after 1200 \
  --do "addtile {'id':'f-cl2','kind':'codex','title':'Codex links','status':'shell','codexState':'idle','links':[]}; addtile {'id':'f-gl2','kind':'grok','title':'Grok links','status':'shell','grokState':'idle','links':[]}; wait 800; rzone tile f-cl2; wait 300; dump zones; key escape; wait 200; rzone tile f-gl2; wait 300; dump zones"
# (the driver names a menu's rows by their place, "zone menu-row 6", not by the tile: the Codex menu's dump, then the Grok one's)
m22_count m22-agent-links "^zone menu-row .*label='Connect with" 2 "a Codex and a Grok tile: Connect with... (one in each menu)"
m22_count m22-agent-links "^zone menu-row .*label='Auditor'" 2 "a Codex and a Grok tile: Make... > Auditor (one in each menu)"
# (47) the deck copies a drag the program took and did not copy (ProgramDrag.swift): a tile whose program tracks the mouse (\e[?1002h),
#      a drag over "hello world" -> copied after 400 ms; the next Ctrl+C is held back once. Off for Claude; never over the program's copy
M22_DRAG="zone new-shell; wait 1500; feed \\e[2J\\e[Hhello world from the program\\r\\n\\r\\n\\e[?1002h; wait 300; clip clear"
run m22-dragcopy "log:program drag: " \
  --after 1200 \
  --do "$M22_DRAG; faketile kind 'codex'; wait 200; downcell 0 0; dragcell 0 10; upcell; wait 800; dump clipboard; key ctrl+c; wait 200; key ctrl+c; wait 200; dump calls; dump m23; shot dragcopy"
m22_has m22-dragcopy "program drag: copied by the deck: 11 chars" "Codex did not copy the drag: the deck did"
m22_has m22-dragcopy "clipboard [hello world]" "...the dragged range"
m22_count m22-dragcopy "ctrl\+c not sent: just copied" 1 "the next Ctrl+C is held back once, the one after it is the interrupt"
m22_has m22-dragcopy "m23 copy claude=0 agy=1 codex=1 grok=1" "on for Gemini, Codex and Grok, off for Claude (this Mac's own)"
run m22-dragcopy-theirs "log:program drag: " \
  --after 1200 \
  --do "$M22_DRAG; faketile kind 'codex'; wait 200; downcell 0 0; dragcell 0 10; upcell; m23clip; wait 800; dump clipboard; dump calls"
m22_has m22-dragcopy-theirs "program drag: the clipboard changed: the program copied it" "never over a copy the program made"
# (47b) 2026-12-19: the session prints right after the release (the screen is cleared within the 400 ms): what was dragged over is
#       copied all the same (the text is the release's); printed DURING the drag: nothing copied, as before
run m22-dragcopy-busy "log:program drag: " \
  --after 1200 \
  --do "$M22_DRAG; faketile kind 'codex'; wait 200; downcell 0 0; dragcell 0 10; upcell; feed \\e[2J\\e[Hother text now; wait 800; dump clipboard; downcell 0 0; dragcell 0 4; feed \\e[2J\\e[Hchanged under it; upcell; wait 800; dump clipboard; dump calls"
m22_has m22-dragcopy-busy "program drag: copied by the deck: 11 chars" "the session printed right after the release: still copied"
m22_count m22-dragcopy-busy "^clipboard \[hello world\]" 2 "...the text as it stood at the release, and the second drag changed nothing"
m22_has m22-dragcopy-busy "program drag: the screen changed under the drag: nothing copied" "printed during the drag: nothing copied"
run m22-dragcopy-claude "log:program drag: " \
  --after 1200 \
  --do "$M22_DRAG; faketile kind 'claude'; wait 200; downcell 0 0; dragcell 0 10; upcell; wait 800; dump calls"
m22_has m22-dragcopy-claude "program drag: not copied by the deck (off for this kind)" "Claude Code copies by itself: off"
# (49) 0.9.2: a program's own copy (OSC 52 "52 ; c ; <base64>") reaches the pasteboard at once (ProgramCopy.swift; 2026-12-18:
#      "it says #### chars copied but I can't paste it"): only shortly after a key or a button of the person's in that pane,
#      never from a replay of old output, never a read ("?"), never another selection than the clipboard. aGVsbG8gd29ybGQ= = "hello world"
M22_PC="\\e]52\\sc\\saGVsbG8gd29ybGQ=\\a"
run m22-programcopy "log:program copy: " \
  --after 1200 \
  --do "zone new-shell; wait 1500; clip clear; feed $M22_PC; wait 200; dump clipboard; key a; wait 200; feed $M22_PC; wait 200; dump clipboard; refeed \\e]52\\sc\\sb2xk\\a; feed \\e]52\\sc\\s?\\a; feed \\e]52\\sp\\sb2xk\\a; wait 200; dump clipboard; dump calls"
m22_has m22-programcopy "program copy: nobody pressed a key or a button in this pane just before: not copied" "output nobody asked for never reaches the pasteboard"
m22_has m22-programcopy "program copy: copied 11 chars" "after a key in that pane: the program's copy is on the pasteboard at once"
m22_count m22-programcopy "^clipboard \[hello world\]" 2 "...its text, and it is still there after a replay, a read and a copy to another selection"
m22_count m22-programcopy "^clipboard \[\]" 1 "...and nothing before the key"
m22_has m22-programcopy "program copy: in a replay of old output: not copied" "a replay of old output: never"
m22_count m22-programcopy "program copy: copied" 1 "a read is never answered, another selection is not the clipboard: one copy in all"
# (50) 0.9.2: one glyph atlas per font, size and backing scale (TerminalRenderer.atlas; Alex 2026-12-18: two deck windows on
#      displays of different scale drew text at double size over the other panes - the atlas was one for the process and the
#      last window to configure it won). `dump atlas` asks for scale 1, scale 2 and another size beside this window's own.
run m22-atlas "log:atlas rule: " \
  --after 1200 \
  --do "zone new-shell; wait 1500; dump atlas"
m22_has m22-atlas "distinct=true sameKeySameAtlas=true scale2IsTwiceScale1=true thisWindowUntouched=true" "each scale and size has its own atlas, the same key shares one, and this window's atlas is left alone"
# (48) Ctrl+Home / Ctrl+End go to a program that tracks the mouse (row 2.4): not the deck's scroll
run m22-ctrlhome "log:calls:" \
  --after 1200 \
  --do "$M22_DRAG; key ctrl+home; wait 200; dump calls"
m22_has m22-ctrlhome '\e[1;5H' "Ctrl+Home reached the program (CSI 1;5H), not the deck's scroll"

# the programs' variables as they were before this file (the files after it see their own)
if [ -n "$m22_had_agy" ]; then export CLAUDE_DECK_AGY="$m22_was_agy"; else unset CLAUDE_DECK_AGY; fi
if [ -n "$m22_had_codex" ]; then export CLAUDE_DECK_CODEX="$m22_was_codex"; else unset CLAUDE_DECK_CODEX; fi
if [ -n "$m22_had_grok" ]; then export CLAUDE_DECK_GROK="$m22_was_grok"; else unset CLAUDE_DECK_GROK; fi
