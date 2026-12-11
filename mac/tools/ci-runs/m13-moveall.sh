# mac/tools/ci-runs/m13-moveall.sh - package M13, Move every session (MoveAll.swift): the panel (tool moveall-btn), all / these, the two
# selects, the tick list, the "continue" option, the checks, the question, and the call Go sends. Sourced by ../ci-run.sh: uses its
# `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows. A test deck has Claude off: accounts and tiles are made up with
# `fakeset accounts` / `addtile`. A driven run never sends moveAll: it logs `call moveAll <args>` and `BLOCKED moveAll <args>`.
# Steps / dump added to the driver by MoveAll.swift: m13select from|to <id or label prefix>, dump m13; zones panel moveall,
# move-mode all|these, move-select from|to, move-pick <tile>, move-continue, move-yes, move-no, move-go.

M13_ACCTS="fakeset accounts [{'id':'a1','label':'Alpha'},{'id':'a2','label':'Beta'}]"
M13_TILES="addtile {'id':'f-m13a','kind':'claude','title':'One','account':'a1','status':'idle','lastText':'Done.\\nYou have hit your usage limit'}; addtile {'id':'f-m13b','kind':'claude','title':'Two','account':'a1','status':'idle'}; addtile {'id':'f-m13c','kind':'claude','title':'Three','account':'a2','status':'idle'}"
M13_OPEN="$M13_ACCTS; $M13_TILES; wait 600; zone tool moveall-btn; wait 400"

m13_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m13_has() { # <run> <fixed text the log must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m13_report 0 "$1: $3"; else m13_report 1 "$1: $3 (log lacks '$2')"; fi
}
m13_hasnt() { # <run> <fixed text the log must NOT contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m13_report 0 "$1: $3"; else m13_report 1 "$1: $3 (log has '$2')"; fi
}

# (1)-(7) are the owner's build only: the public build has no move-all (2026-12-11: the first public runs failed every one)
if [ "${CI_EDITION:-private}" != public ]; then

# (1) with two accounts the panel has the selects and Go; the busiest account is "from" and the other is "as"
run m13-zones "log:zone move-select from" \
  --after 1200 \
  --do "$M13_OPEN; dump zones; dump m13; shot panel"
m13_has m13-zones "zone move-select to" "the as select is a zone"
m13_has m13-zones "zone move-go" "Go is a zone"
m13_has m13-zones "zone move-mode all" "the all button is a zone"
m13_has m13-zones "zone move-mode these" "the these button is a zone"
m13_has m13-zones "m13 panel=open from=a1 to=a2 advanced=0 continue=0" "from is the busiest account, as the first other"
m13_has m13-zones "a1=Alpha (2)" "from lists each account with its session count"

# (2) Go asks first (nothing sent); Move them sends moveAll(from, to, continue, null) - held back by the driver
run m13-go "log:BLOCKED moveAll" \
  --after 1200 \
  --do "$M13_OPEN; zone move-go; wait 200; dump m13; dump zones; dump calls; zone move-yes; wait 400; dump m13; dump calls; shot go"
m13_has m13-go "asking=1" "Go asks the question"
m13_has m13-go "question=\"Move 2 Alpha sessions to Beta? Busy ones lose the turn in progress. \"" "the question names the count and both accounts"
m13_has m13-go "zone move-yes" "the question has Move them"
m13_has m13-go "zone move-no" "the question has Cancel"
m13_has m13-go "BLOCKED moveAll [\"a1\",\"a2\",false,null]" "the call is moveAll [from, to, false, null]"

# (3) Cancel sends nothing
run m13-cancel "log:asking=0" \
  --after 1200 \
  --do "$M13_OPEN; zone move-go; wait 200; zone move-no; wait 200; dump m13; dump calls"
m13_hasnt m13-cancel "BLOCKED moveAll" "Cancel sent nothing"

# (4) "these": a row each, ticked; unticking one sends only the others' ids
run m13-these "log:zone move-pick f-m13a" \
  --after 1200 \
  --do "$M13_OPEN; zone move-mode these; wait 300; dump zones; dump m13; zone move-pick f-m13b; wait 200; dump m13; zone move-go; wait 200; dump m13; zone move-yes; wait 400; dump calls; shot these"
m13_has m13-these "zone move-pick f-m13b" "the second session has a row"
m13_has m13-these "m13 row f-m13a on=1 usageNotice=1" "a usage notice is marked"
m13_has m13-these "m13 row f-m13b on=0" "a click unticks the row"
m13_has m13-these "BLOCKED moveAll [\"a1\",\"a2\",false,[\"f-m13a\"]]" "only the ticked session is sent"

# (5) the option "say continue" goes as the third argument
run m13-continue "log:BLOCKED moveAll" \
  --after 1200 \
  --do "$M13_OPEN; zone move-continue; wait 200; dump m13; zone move-go; wait 200; zone move-yes; wait 400; dump calls"
m13_has m13-continue "continue=1" "the box is ticked"
m13_has m13-continue "BLOCKED moveAll [\"a1\",\"a2\",true,null]" "continue is sent as true"

# (6) the checks: an account with no sessions says so, and nothing is asked
run m13-empty "log:asking=0" \
  --after 1200 \
  --do "$M13_ACCTS; addtile {'id':'f-m13d','kind':'claude','title':'Only','account':'a1','status':'idle'}; wait 600; zone tool moveall-btn; wait 400; m13select from Beta; wait 200; zone move-go; wait 200; dump m13"
m13_has m13-empty "status=\"No Beta sessions are open here.\"" "no sessions: said, not asked"
run m13-same "log:asking=0" \
  --after 1200 \
  --do "fakeset accounts [{'id':'a1','label':'Alpha'}]; addtile {'id':'f-m13e','kind':'claude','title':'Only','account':'a1','status':'idle'}; wait 600; zone tool moveall-btn; wait 400; zone move-go; wait 200; dump m13"
m13_has m13-same "status=\"Pick two different accounts.\"" "one account: pick two different ones"

# (7) Gemini accounts join the selects as g:<id> when there are two; "as" lists only the same provider; no bars on a Gemini account
G_ACCTS="fakeset agyAccounts [{'id':'default','label':'Gem one'},{'id':'g2','label':'Gem two'}]"
run m13-gemini "log:select from options=" \
  --after 1200 \
  --do "$M13_ACCTS; $G_ACCTS; $M13_TILES; addtile {'id':'f-m13g','kind':'agy','title':'Gem tile','agyAccount':'g2','status':'idle'}; wait 600; zone tool moveall-btn; wait 400; dump m13; m13select from g:g2; wait 200; dump m13; zone move-go; wait 200; zone move-yes; wait 400; dump m13; dump calls"
m13_has m13-gemini "g:default=Gem one (0)" "Gemini accounts are in the from select, as g:<id>"
m13_has m13-gemini "m13 select to options=g:default=Gem one" "as lists only the Gemini accounts once a Gemini one is on top"
m13_has m13-gemini "bars from=none" "a Gemini account has no bars"
m13_has m13-gemini "BLOCKED moveAll [\"g:g2\",\"g:default\",false,null]" "a Gemini move goes between Gemini accounts"

fi

# (8) the public edition has no move-all at all: no button in the tool row, no panel (MoveAll.swift asks Edition.isPublic).
# The owner's build is told so by the meta (edition.moveAll false): its button is there and opens nothing.
if [ "$CI_EDITION" = public ]; then
  run m13-public "log:m13 panel=closed" \
    --after 1200 \
    --do "$M13_ACCTS; wait 400; dump zones; dump m13"
  m13_hasnt m13-public "moveall-btn" "the public build has no move-all button"
else
  run m13-public "log:m13 panel=closed" \
    --after 1200 \
    --do "fakeset edition.moveAll false; $M13_ACCTS; wait 400; zone tool moveall-btn; wait 300; dump m13"
fi
