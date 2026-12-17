# m11-prompts.sh - package M11: Prepare for compaction (the tile menu's four variants), End session, a busy session's plain-words
# first prompt, a Gemini tile (its rows from the core's Gemini texts, through the bridge since 2026-12-17), and Send to several (picks, dimmed rows, busy marks, the
# question, the per-tile calls, "Pause these..."). Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY.
# UNRUN: written on Windows. The tiles are made up with the driver's addtile / fakeset (mac/Tests/TESTDRIVER.md), so no Claude
# session is needed; `dump calls` shows every deck call the window sent. `'` stands for `"` inside the JSON.
# Steps and dumps added for this file (SendMany.swift): m11select action|sub <id or label>, m11text <prompt>, m11pausebl, dump m11.
# The core refuses a made-up tile's holdAdd; the queue goes on anyway for a driver tile (Compaction.queue), so all the calls show.
# JSON keys come out in any order and `/` as `\/`: the patterns below allow both.

m11_log() { printf '%s/%s.png.log.txt' "$OUT" "$1"; }
m11_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m11_count() { # <run> <extended regexp> -> how many log lines match
  if [ -f "$(m11_log "$1")" ]; then grep -c -E -- "$2" "$(m11_log "$1")" || true; else echo 0; fi
}
m11_expect() { # <run> <what> <regexp> <wanted count>
  n="$(m11_count "$1" "$3")"
  if [ "$n" -eq "$4" ]; then m11_report 0 "$1: $2"; else m11_report 1 "$1: $2 ($n lines match /$3/, wanted $4)"; fi
}
m11_nth_call() { # <run> <call name> <n> <extended regexp the n-th such call line must match> <what>
  l="$(grep -E -- "^ +[0-9]+ call $2 " "$(m11_log "$1")" 2>/dev/null | sed -n "$3p")"
  if printf '%s' "$l" | grep -q -E -- "$4"; then m11_report 0 "$1: $5"; else m11_report 1 "$1: $5 (call $3 of $2 is: ${l:-none})"; fi
}

CL="'kind':'claude','account':'a1','status':'idle'"

# (1) the menu of a Claude tile has Prepare for compaction with four children and End session; picking Continue sends the skill, the
#     /compact line and the carry-on as three holdAdd, one after the other, all kind next
run m11-compact "log:label='Continue'" \
  --after 1200 \
  --do "addtile {'id':'f-m11a','title':'Compact me',$CL}; wait 600; rzone tile f-m11a; dump zones; menu Continue; wait 700; dump calls; shot compact"
m11_expect m11-compact "four variants under Prepare for compaction" "label='(Continue|Park|Desk|Quick)'" 4
m11_expect m11-compact "the parent row is Prepare for compaction" "menu-row .*arg=Prepare for compaction label='Continue'" 1
m11_expect m11-compact "End session is a row" "label='End session'" 1
m11_expect m11-compact "three holdAdd for Continue" "^ +[0-9]+ call holdAdd " 3
m11_nth_call m11-compact holdAdd 1 '\\?/prep-compact continue' "the first is the skill with its variant"
m11_nth_call m11-compact holdAdd 2 '"kind":"next".*\\?/compact Lead the summary|\\?/compact Lead the summary.*"kind":"next"' "the second is kind next and begins /compact"
m11_nth_call m11-compact holdAdd 3 'Carry on: open the' "the third is the carry-on"

# (2) Park has no carry-on; a BUSY session's first prompt is kind typed, in plain words
run m11-park-busy "log:call holdAdd" \
  --after 1200 \
  --do "addtile {'id':'f-m11b','title':'Busy one','kind':'claude','account':'a1','status':'busy'}; wait 600; rzone tile f-m11b; menu Park; wait 700; dump calls; shot parkbusy"
m11_expect m11-park-busy "two holdAdd for Park" "^ +[0-9]+ call holdAdd " 2
m11_nth_call m11-park-busy holdAdd 1 '"kind":"typed".*Asked while you are working: run the prep-compact skill now with the argument \\"park\\"|Asked while you are working: run the prep-compact skill now with the argument \\"park\\".*"kind":"typed"' "a busy session gets the plain-words first prompt as typed"
m11_nth_call m11-park-busy holdAdd 2 '\\?/compact Lead the summary' "the /compact line follows"

# (3) End session: one prompt, /end-session at the next turn (idle) or plain words at once (busy)
run m11-end-idle "log:call holdAdd" \
  --after 1200 \
  --do "addtile {'id':'f-m11c','title':'End me',$CL}; wait 600; rzone tile f-m11c; menu End session; wait 700; dump calls"
m11_expect m11-end-idle "one holdAdd" "^ +[0-9]+ call holdAdd " 1
m11_nth_call m11-end-idle holdAdd 1 '\\?/end-session' "the prompt is /end-session"
run m11-end-busy "log:call holdAdd" \
  --after 1200 \
  --do "addtile {'id':'f-m11d','title':'End busy','kind':'claude','account':'a1','status':'busy'}; wait 600; rzone tile f-m11d; menu End session; wait 700; dump calls"
m11_nth_call m11-end-busy holdAdd 1 'typed.*run the end-session skill now|run the end-session skill now.*typed' "a busy session gets it typed in plain words"

# (4) a Gemini tile has Prepare for compaction and End session with the core's Gemini texts (db_prompt_builtin, 2026-12-17: before,
#     the bridge gave none and the rows were missing); both editions ship Gemini prep / end texts (core/deck/prompts.cpp)
run m11-gemini-rows "log:zones:" \
  --after 1200 \
  --do "addtile {'id':'f-m11g','title':'Gemini one','kind':'agy','status':'idle','agyAccount':'g1'}; wait 600; rzone tile f-m11g; dump zones; menu Continue; wait 700; dump calls"
m11_expect m11-gemini-rows "Prepare for compaction on a Gemini tile" "menu-row .*arg=Prepare for compaction label='Continue'" 1
m11_expect m11-gemini-rows "End session on a Gemini tile" "label='End session'" 1
m11_expect m11-gemini-rows "Continue queues Gemini's own first prompt, not the Claude skill" '^ +[0-9]+ call holdAdd \["f-m11g".*prep-compact continue' 0
m11_expect m11-gemini-rows "three holdAdd for Continue (Gemini's first prompt, the /compact line, the carry-on)" '^ +[0-9]+ call holdAdd \["f-m11g"' 3

# (5) Send to several: the tool button opens it with every running session ticked; a prompt of my own to three tiles = three holdAdd
run m11-send-three "log:m11 send label=" \
  --after 1200 \
  --do "addtile {'id':'f-s1','title':'One',$CL}; addtile {'id':'f-s2','title':'Two',$CL}; addtile {'id':'f-s3','title':'Three',$CL}; wait 600; zone tool sendmany-btn; wait 400; dump m11; dump zones; m11select action prompt; m11text hello there; wait 200; zone sm-send; wait 200; dump m11; zone sm-yes; wait 900; dump m11; dump calls; shot sendthree"
m11_expect m11-send-three "opens with three ticked" "^m11 panel=open action=compact .* ticked=3 rows=3" 1
m11_expect m11-send-three "a pick zone per session" "^zone sm-pick f-s[123] " 3
m11_expect m11-send-three "the question is asked before sending" "^m11 panel=open action=prompt .* asking=1 " 1
m11_expect m11-send-three "three holdAdd with the prompt" "^ +[0-9]+ call holdAdd .*hello there" 3

# (6) rows that cannot take the action are dimmed with their reason and never ticked; None clears; one pick toggles
run m11-send-dim "log:m11 row" \
  --after 1200 \
  --do "addtile {'id':'f-d1','title':'Fine',$CL}; addtile {'id':'f-d2','title':'Gone','kind':'claude','account':'a1','status':'idle','exited':true}; addtile {'id':'f-d3','title':'Gem','kind':'agy','status':'idle','agyAccount':'g1'}; wait 600; zone tool sendmany-btn; wait 400; dump m11; zone sm-quick none; wait 100; dump m11; zone sm-pick f-d1; wait 100; dump m11; zone sm-pick f-d2; wait 100; dump m11; shot senddim"
m11_expect m11-send-dim "an exited session says so" 'm11 row f-d2 on=0 why="the session has exited"' 4
m11_expect m11-send-dim "a Gemini tile takes Prepare for compaction (its own texts)" 'm11 row f-d3 on=[01] why=""' 4
m11_expect m11-send-dim "the live one is ticked at first, not after None, ticked again by its pick" 'm11 row f-d1 on=1 ' 3
m11_expect m11-send-dim "a dimmed row cannot be ticked by a click" 'm11 row f-d2 on=1' 0

# (7) busy marks from the restart strip's blockers, the Busy quick pick, and "Pause these..." (Pause until restart, only them ticked)
run m11-send-busy "log:m11 row" \
  --after 1200 \
  --do "fakeset restart.blockers [{'id':'f-b2','reason':'working'},{'id':'f-b2','reason':'an ask is waiting'}]; addtile {'id':'f-b1','title':'Quiet',$CL}; addtile {'id':'f-b2','title':'Working',$CL}; wait 600; zone tool sendmany-btn; wait 400; zone sm-quick busy; wait 100; dump m11; m11pausebl; wait 300; dump m11; zone sm-send; wait 200; dump m11; zone sm-yes; wait 900; dump calls; shot sendbusy"
m11_expect m11-send-busy "the busy mark names the first reason and the rest" 'm11 row f-b2 .*busy="working  \+1 more"' 3
m11_expect m11-send-busy "Busy ticks only the busy one" '^m11 panel=open action=compact .* ticked=1 ' 1
m11_expect m11-send-busy "Pause these opens on Pause until restart" '^m11 panel=open action=pauseRestart sub=deck ' 2
m11_expect m11-send-busy "the question names the action and its reason" 'question="Send Pause until restart: Deck restart to 1 session\? "' 1
m11_expect m11-send-busy "one pauseTile call for the one session" '^ +[0-9]+ call pauseTile \["f-b2",' 1
