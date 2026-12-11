# mac/tools/ci-runs/m12-pull.sh - package M12, Elsewhere and Past (PullPanels.swift): the two counts on the sidebar's buttons, both lists
# (account / title / status), the picked row asking IN PLACE, Cancel, Bring it here / Open here / Open it here, the Past filter, "n on disk",
# the 60-row cap. Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY.
# UNRUN: written on Windows. A test deck lists nothing real, so `m12fake <call> <json array>` stands in for the deck's answer (the call is
# still logged: `dump calls`). The buttons wear "Elsewhere [n]" / "Past [n]" (45-elsewhere.js; the audit says "(n)": the brackets are the
# real wording on both other shells). adoptSession is BLOCKED by the panel in a test run: `BLOCKED adoptSession` in `dump calls`.
# Steps / dump / zones added to the driver by PullPanels.swift: m12fake, m12badges, m12pick, m12yes, m12no, m12filter; dump m12;
# zones pull-row, pull-yes, pull-no, edit past-filter, panel elsewhere|past.

M12_EXT="m12fake externalSessions [{'label':'CD','title':'Alpha job','sessionId':'e1aaaaaaaa','status':'busy','account':'a1'},{'label':'CD','title':'Beta job','sessionId':'e2bbbbbbbb','status':'waiting','account':'a1'},{'label':'MV','name':'Gamma','sessionId':'e3cccccccc','status':'idle','account':'a2','cloud':true}]"
M12_PAST="m12fake pastSessions [{'label':'CD','title':'Old invoice work','sessionId':'p1aaaaaaaa','account':'a1','cwd':'/tmp/x','mtime':1},{'label':'MV','title':'Pricing study','sessionId':'p2bbbbbbbb','account':'a2','mtime':2},{'label':'CD','sessionId':'p3cccccccc','account':'a1','mtime':3}]"

m12_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m12_has() { # <run> <fixed text> <what>: the log has a line containing the text
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m12_report 0 "$1: $3"; else m12_report 1 "$1: $3 (no '$2' in the log)"; fi
}
m12_not() { # <run> <fixed text> <what>: the log does NOT have it
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m12_report 0 "$1: $3"; else m12_report 1 "$1: $3 ('$2' is in the log, or no log)"; fi
}

# the counts on the buttons equal the call's length; the call was sent
run m12-badges "log:m12 badge elsewhere=Elsewhere [3] past=Past [3]" \
  --after 1200 \
  --do "$M12_EXT; $M12_PAST; wait 600; dump m12; dump calls; shot badges"
m12_has m12-badges "call externalSessions []" "the Elsewhere count was asked of the deck"
m12_has m12-badges "call pastSessions []" "the Past count was asked of the deck"

# no sessions anywhere: the buttons wear no number
run m12-badges-none "log:m12 badge elsewhere=Elsewhere past=Past" \
  --after 1200 \
  --do "m12fake externalSessions []; m12fake pastSessions []; wait 600; dump m12"

# the Elsewhere list: account / title (else name, else id) / status
run m12-elsewhere-list "log:m12 panel=elsewhere rows=3" \
  --after 1200 \
  --do "$M12_EXT; wait 400; zone elsewhere; wait 500; dump m12; dump zones; shot elsewhere"
m12_has m12-elsewhere-list "m12 row 0 CD | Alpha job | busy busy" "a busy session says busy"
m12_has m12-elsewhere-list "m12 row 1 CD | Beta job | waiting" "a waiting one says waiting"
m12_has m12-elsewhere-list "m12 row 2 MV | Gamma |" "the title falls back to the name"
m12_has m12-elsewhere-list "cloud" "the cloud session carries its mark"
m12_has m12-elsewhere-list "zone pull-row 0" "each row is a pull-row zone"

# nothing out there: the panel says so
run m12-elsewhere-empty "log:empty=No Claude sessions running outside this window." \
  --after 1200 \
  --do "m12fake externalSessions []; wait 300; zone elsewhere; wait 500; dump m12"

# picking a busy row asks in place, with the busy warning; Bring it here
run m12-elsewhere-ask "log:m12 ask 0 question=It is busy: the turn in progress will be lost. Close the copy in the other window and open it here? yes=Bring it here" \
  --after 1200 \
  --do "$M12_EXT; wait 400; zone elsewhere; wait 500; zone pull-row 0; wait 300; dump m12; dump zones; shot asking"
m12_has m12-elsewhere-ask "zone pull-yes 0" "the confirm shows its Yes zone"
m12_has m12-elsewhere-ask "zone pull-no 0" "and its Cancel zone"

# Confirm sends nothing real in a test: the panel logs BLOCKED adoptSession, and closes
run m12-elsewhere-yes "log:BLOCKED adoptSession" \
  --after 1200 \
  --do "$M12_EXT; wait 400; zone elsewhere; wait 500; zone pull-row 1; wait 300; zone pull-yes 1; wait 300; dump m12; dump calls"
m12_has m12-elsewhere-yes "m12 panel=closed" "Yes closes the panel"
m12_not m12-elsewhere-yes "call adoptSession" "adoptSession itself never reached the deck"

# a cloud row: its own words, "Open it here"
run m12-elsewhere-cloud "log:question=Open this cloud session here? It keeps running in the cloud. yes=Open it here" \
  --after 1200 \
  --do "$M12_EXT; wait 400; zone elsewhere; wait 500; zone pull-row 2; wait 300; dump m12"

# Cancel puts the plain row back: nothing asking, nothing sent
run m12-elsewhere-cancel "log:m12 panel=elsewhere rows=3 total=3 confirm=-1" \
  --after 1200 \
  --do "$M12_EXT; wait 400; zone elsewhere; wait 500; zone pull-row 0; wait 300; zone pull-no 0; wait 300; dump m12; dump calls"
m12_not m12-elsewhere-cancel "BLOCKED adoptSession" "Cancel sent nothing"

# Past: "n on disk", newest first as the deck sends them, a title falls back to the id's first 8
run m12-past-list "log:m12 panel=past rows=3 total=3 confirm=-1 note=3 on disk" \
  --after 1200 \
  --do "$M12_PAST; wait 400; zone past; wait 500; dump m12; dump zones; shot past"
m12_has m12-past-list "m12 row 2 CD | p3cccccc |" "an untitled session shows the id's first 8"
m12_has m12-past-list "zone edit past-filter" "the filter box is a zone"

# the filter: every word must be in "account title account-id"
run m12-past-filter "log:m12 panel=past rows=1 total=3" \
  --after 1200 \
  --do "$M12_PAST; wait 400; zone past; wait 500; m12filter pricing mv; wait 300; dump m12"
run m12-past-nomatch "log:empty=No match." \
  --after 1200 \
  --do "$M12_PAST; wait 400; zone past; wait 500; m12filter zzzz; wait 300; dump m12"

# a Past row asks "Open this <label> session here?" / Open here; Yes sends newTile resuming it under its account
run m12-past-open "log:call newTile" \
  --after 1200 \
  --do "$M12_PAST; wait 400; zone past; wait 500; zone pull-row 0; wait 300; dump m12; zone pull-yes 0; wait 500; dump calls"
m12_has m12-past-open "m12 ask 0 question=Open this CD session here? yes=Open here" "the question and the button are Past's"
m12_has m12-past-open "\"sessionId\":\"p1aaaaaaaa\"" "newTile carries the session id"
m12_has m12-past-open "\"account\":\"a1\"" "and its account"
m12_has m12-past-open "\"kind\":\"claude\"" "as a Claude session"

# at most 60 rows, whatever the disk holds
M12_BIG="m12fake pastSessions ["
for i in $(seq 1 75); do M12_BIG="$M12_BIG{'label':'CD','title':'S$i','sessionId':'s$i','account':'a1','mtime':$i},"; done
M12_BIG="${M12_BIG%,}]"
run m12-past-60 "log:m12 panel=past rows=60 total=75 confirm=-1 note=75 on disk" \
  --after 1200 \
  --do "$M12_BIG; wait 400; zone past; wait 500; dump m12"
