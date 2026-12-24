# mac/tools/ci-runs/m14-restart.sh - package M14, the restart strip, the driver button and the clock (RestartStrip.swift, Driver.swift).
# Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# A test deck has Claude off, so the state is made up: `fakeset restart {...}` (meta.restart), `fakeset remoteDesk {...}`,
# `addtile` for tiles. The three restart calls (restartWhenQuiet / restartNow / updateLater) are never sent in a driven run: they are
# NOTED as `call <fn> <args>` and `BLOCKED <fn>` (dump calls). setDriver is sent (a scratch deck; harmless).
# Zones: restart-strip, restart <arm|later|pause|now|cancel|row>, tool restart-btn / drive-btn. Dump: `dump m14`. Step: m14confirm.

m14_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m14_count() { # <run> <extended regexp>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ]; then grep -c -E -- "$2" "$l" || true; else echo 0; fi
}
m14_expect() { # <run> <what> <regexp> <wanted count>
  n="$(m14_count "$1" "$3")"
  if [ "$n" -eq "$4" ]; then m14_report 0 "$1: $2"; else m14_report 1 "$1: $2 ($n lines match /$3/, wanted $4)"; fi
}

M14_ARMED="fakeset restart {'armed':true,'why':'manual','shells':2,'settleLeftMs':0,'blockers':[{'id':'b1','title':'Alpha','reason':'working'},{'id':'b2','title':'Beta','reason':'an ask is waiting'}]}"
M14_TILES="addtile {'id':'b1','kind':'claude','title':'Alpha','account':'a1','status':'busy'}; addtile {'id':'b2','kind':'claude','title':'Beta','account':'a1','status':'busy'}"

# (1) armed with blockers: the strip is a zone, titled "Restart when quiet, waiting on 2", with its two rows, the note, and Pause these / Now / Cancel
run m14-strip "log:zone restart-strip" \
  --after 1200 \
  --do "$M14_TILES; $M14_ARMED; wait 700; dump zones; dump m14; shot strip"
m14_expect m14-strip "the title counts the blockers" "^m14 strip shown=1 armed=1 offer=0 settling=0 title='Restart when quiet, waiting on 2' rows=2 note='2 terminals restart empty'" 1
m14_expect m14-strip "one row per blocker, naming its session" "^zone restart row .*arg=b[12] label='Show this session'" 2
m14_expect m14-strip "the buttons are Pause these, Now, Cancel" "^m14 buttons pause=Pause these.*,now=Now,cancel=Cancel confirming=0" 1
m14_expect m14-strip "the restart button is armed" "^m14 restartbtn supported=1 state=armed " 1
m14_expect m14-strip "the restart button is a tool zone" "^zone tool restart-btn " 1

# (2) "Now" past a blocker: the first click does NOT send restartNow (it reads "Stop 2 and restart"), the second within 4 s does (blocked in a test)
run m14-now-confirm "log:BLOCKED restartNow" \
  --after 1200 \
  --do "$M14_TILES; $M14_ARMED; wait 700; zone restart now; wait 300; dump calls; dump m14; zone restart now; wait 300; dump calls"
m14_expect m14-now-confirm "after the first click the button asks for the second" "^m14 buttons pause=Pause these.*,now=Stop 2 and restart,cancel=Cancel confirming=1" 1
m14_expect m14-now-confirm "restartNow is called once, by the second click" "^ +[0-9]+ call restartNow " 1
m14_expect m14-now-confirm "and blocked, not sent" "^ +[0-9]+ BLOCKED restartNow" 1

# (2b) whose restart it is (2026-12-23: on a remote desk he meant to restart the desk and armed the office deck's restart).
# The deck's own window says nothing more; a REMOTE desk (m07_remote: a scratch deck on loopback, this client its desk) says
# whose deck the restart is, on the strip, the confirm button and the tool button, with the computer's name when the deck gives one.
m14_expect m14-strip "the deck's own window: no line about whose restart it is" "^m14 whose remote=0 pc='' where='' self=''" 1
m07_remote m14-remote-whose "log:m14 whose remote=1" \
  "fakeset pc ''; $M14_TILES; $M14_ARMED; wait 700; dump m14; zone restart now; wait 300; dump m14; zone restart cancel; wait 200; fakeset pc 'OFFICE-MAC'; wait 500; dump m14; zone restart now; wait 300; dump m14; zone restart cancel; wait 200; fakeset pc 'A-COMPUTER-WITH-A-NAME-MUCH-TOO-LONG-FOR-A-BUTTON'; wait 500; dump m14; dump calls; shot whose"
m14_expect m14-remote-whose "no name from the deck: the strip says it is the deck this desk shows, not this desk" "^m14 whose remote=1 pc='' where='This restarts the deck this desk shows, not this desk.' self='This desk alone: close it and open it again.'" 2
m14_expect m14-remote-whose "...and the confirm button says 'there'" "now=Stop 2 there and restart,cancel=Cancel confirming=1" 1
m14_expect m14-remote-whose "a name from the deck: the strip names the computer" "^m14 whose remote=1 pc='OFFICE-MAC' where='This restarts the deck on OFFICE-MAC, not this desk.'" 2
m14_expect m14-remote-whose "...the confirm button too" "now=Stop 2 on OFFICE-MAC and restart,cancel=Cancel confirming=1" 1
m14_expect m14-remote-whose "...and the tool button's tip" "^m14 restartbtn supported=1 state=armed tip='Restart of the deck on OFFICE-MAC armed: " 2
m14_expect m14-remote-whose "a name too long is cut to 24 characters" "^m14 whose remote=1 pc='A-COMPUTER-WITH-A-NAME-M[^A-Z']+' where=" 1
m14_expect m14-remote-whose "nothing is sent by a test: restartNow blocked, never called for real" "^ +[0-9]+ call restartNow " 0

# (3) the update offer: the title lists the files, Restart when quiet arms with why=update, Later is updateLater; no blockers, no Now
run m14-offer "log:zone restart later" \
  --after 1200 \
  --do "fakeset restart {'armed':false,'update':{'files':['main.js','lib/pause.js'],'since':1}}; wait 700; dump zones; dump m14; zone restart arm; wait 200; zone restart later; wait 200; dump calls; shot offer"
m14_expect m14-offer "the offer's title lists the files" "^m14 strip shown=1 armed=0 offer=1 .*title='Deck update waiting: main.js, lib/pause.js' rows=0" 1
m14_expect m14-offer "the button is the offer's" "^m14 restartbtn supported=1 state=offer " 1
m14_expect m14-offer "Arm sends restartWhenQuiet(true, update)" '^ +[0-9]+ call restartWhenQuiet \[true,"update"\]' 1
m14_expect m14-offer "Later sends updateLater" "^ +[0-9]+ call updateLater " 1

# (4) nothing to show: a meta with no restart has no strip and no button; one with restart but neither armed nor an update has the button only
run m14-none "log:m14 strip shown=0" \
  --after 1200 \
  --do "fakeset restart {'armed':false}; wait 600; dump zones; dump m14; zone tool restart-btn; wait 200; dump calls"
m14_expect m14-none "no strip zone" "^zone restart-strip" 0
m14_expect m14-none "the button is plain" "^m14 restartbtn supported=1 state=plain " 1
m14_expect m14-none "the button arms (manual)" '^ +[0-9]+ call restartWhenQuiet \[true,"manual"\]' 1

# (5) the restart button cancels when armed, and the strip's Cancel does the same
run m14-cancel "log:call restartWhenQuiet" \
  --after 1200 \
  --do "$M14_TILES; $M14_ARMED; wait 700; zone tool restart-btn; wait 200; zone restart cancel; wait 200; dump calls"
m14_expect m14-cancel "two cancels sent" '^ +[0-9]+ call restartWhenQuiet \[false\]' 2

# (6) Pause these...: the Send-to-several panel opens (nothing is sent)
run m14-pause-these "log:state" \
  --after 1200 \
  --do "$M14_TILES; $M14_ARMED; wait 700; zone restart pause; wait 600; dump state; dump calls"
m14_expect m14-pause-these "the send-many panel is open" "panel=SendManyPanel" 1
m14_expect m14-pause-these "nothing was sent" "^ +[0-9]+ call (pauseTile|restartNow|restartWhenQuiet) " 0

# (7) a blocker row selects its session
run m14-row "log:state" \
  --after 1200 \
  --do "$M14_TILES; $M14_ARMED; wait 700; zone restart row b2; wait 400; dump state"
m14_expect m14-row "the clicked blocker is the selection" "state selected=b2 " 1

# (8) the driver button, with a deck that speaks the claim's words (a remoteDesk in the meta): auto is plain, a click claims (office, a local deck)
run m14-driver-claim "log:call setDriver" \
  --after 1200 \
  --do "fakeset remoteDesk {'name':'Home'}; fakeset settings.driver 'auto'; wait 700; dump m14; zone tool drive-btn; wait 300; dump calls"
m14_expect m14-driver-claim "new words, auto, plain" "^m14 drive words=new driver=auto me=office look=auto " 1
m14_expect m14-driver-claim "the tooltip names the office deck" "^m14 drive tip 'Auto: a phone attached to a session drives its size, else a remote desk showing it, else this PC \(the office deck\)\. Click to drive from here\.'" 1
m14_expect m14-driver-claim "the click claims the size for the office" '^ +[0-9]+ call setDriver \["office"\]' 1

# (9) the claim is held: green (mine) and a click releases to auto; a phone claim is another's (faint) and a click claims
run m14-driver-mine "log:call setDriver" \
  --after 1200 \
  --do "fakeset remoteDesk null; fakeset settings.driver 'office'; wait 700; dump m14; zone tool drive-btn; wait 300; dump calls"
m14_expect m14-driver-mine "mine" "^m14 drive words=new driver=office me=office look=mine " 1
m14_expect m14-driver-mine "a click on the own claim releases to auto" '^ +[0-9]+ call setDriver \["auto"\]' 1
run m14-driver-other "log:call setDriver" \
  --after 1200 \
  --do "fakeset remoteDesk null; fakeset settings.driver 'phone'; wait 700; dump m14; zone tool drive-btn; wait 300; dump calls"
m14_expect m14-driver-other "another screen's claim" "^m14 drive words=new driver=phone me=office look=other " 1
m14_expect m14-driver-other "the tooltip says who the sizes follow" "^m14 drive tip 'Sizes follow: the phone\. Every other screen shows its size, and typing at the office deck is off\. Click to drive from here\.'" 1
m14_expect m14-driver-other "a click claims" '^ +[0-9]+ call setDriver \["office"\]' 1

# (10) a deck before the claim: the three-state cycle auto -> phone -> desk -> auto
run m14-driver-old "log:call setDriver" \
  --after 1200 \
  --do "fakeset settings.driver 'auto'; wait 700; dump m14; zone tool drive-btn; wait 300; dump calls"
m14_expect m14-driver-old "old words, auto" "^m14 drive words=old driver=auto me=office look=plain " 1
m14_expect m14-driver-old "auto -> phone" '^ +[0-9]+ call setDriver \["phone"\]' 1

# (11) per-tile words under auto: a tile some other screen sizes (it has a mirror) says who
run m14-tile-words "log:m14 drive tile" \
  --after 1200 \
  --do "fakeset remoteDesk {'name':'Home'}; fakeset settings.driver 'auto'; addtile {'id':'w1','kind':'claude','title':'P','account':'a1','status':'idle','mirror':{'cols':80,'rows':24},'sizeBy':'phone','ptySize':{'cols':80,'rows':24}}; addtile {'id':'w2','kind':'claude','title':'O','account':'a1','status':'idle','mirror':{'cols':100,'rows':30},'sizeBy':'office'}; wait 700; dump m14; shot words"
m14_expect m14-tile-words "the phone's tile says so" "^m14 drive tile w1 sizeBy=phone mirror=80x24 .*words='on your phone'" 1
m14_expect m14-tile-words "the office deck's tile says so" "^m14 drive tile w2 sizeBy=office mirror=100x30 .*words='sized by the office deck'" 1

# (12) the clock: the deck's time, "h:mm", in the tool row (and in the dump)
run m14-clock "log:m14 clock" \
  --after 1200 \
  --do "wait 300; dump m14; shot clock"
m14_expect m14-clock "the clock reads h:mm" "^m14 clock '(1[0-2]|[1-9]):[0-5][0-9]'" 1
