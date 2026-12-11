# mac/tools/ci-runs/m17-cloud.sh - package M17, the cloud panes (CloudPane.swift) and the New cloud session dialog
# (CloudDialog.swift). Sourced by ../ci-run.sh: uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# No network: claude.ai is never loaded. A local python http.server on 127.0.0.1 stands in for it (`--cloud-base`, the Windows
# driver's flag): every https://claude.ai address of a cloud tile is mapped onto it. A test deck has Claude off: accounts and cloud
# tiles are made up with `fakeset accounts` / `addtile`; `fakeset cloudOption true` makes the deck offer cloud sessions. A driven
# run never sends newTile: it logs `call newTile <args>` and `BLOCKED newTile <args>`, and never opens a browser: `OPEN <url>`.
# Steps / dump added by CloudPane.swift and CloudDialog.swift: m17rule <url>, m17age <tile> <s>, m17tick, m17focus <tile>,
# m17reload <tile>, m17task <text>, m17folder <text>, dump m17; zones cloud-pane, cloud-hint, cloud-link, acct-menu,
# panel cloud, edit cdlg-task / cdlg-folder, cdlg-go, cdlg-cancel.

m17_report() { # <ok 0|1> <line>
  if [ "$1" -eq 0 ]; then PASS=$((PASS + 1)); line="ok   $2"; else FAILN=$((FAILN + 1)); line="FAIL $2"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m17_has() { # <run> <fixed text the log must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then m17_report 0 "$1: $3"; else m17_report 1 "$1: $3 (log lacks '$2')"; fi
}
m17_hasnt() { # <run> <fixed text the log must NOT contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && ! grep -q -F -- "$2" "$l"; then m17_report 0 "$1: $3"; else m17_report 1 "$1: $3 (log has '$2')"; fi
}
m17_line_has() { # <run> <fixed text of the line> <fixed text that line must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -F -- "$2" "$l" | grep -q -F -- "$3"; then m17_report 0 "$1: $4"; else m17_report 1 "$1: $4 (no line with '$2' has '$3')"; fi
}
m17_store() { # <run> <tile>: the store id of the tile's pane, from the last dump
  grep -F -- "m17 pane $2 " "$OUT/$1.png.log.txt" 2>/dev/null | tail -n 1 | sed -n 's/.* store=\([^ ]*\) .*/\1/p'
}

# ---- the stand-in for claude.ai
M17_SITE="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/m17-site.XXXXXX")"
M17_PID=""
M17_PORT=""
if command -v python3 >/dev/null 2>&1; then
  for d in code/session_m17a code/session_m17b login; do mkdir -p "$M17_SITE/$d"; done
  printf '<!doctype html><title>M17 stand-in page</title><body style="background:#223;color:#ddd">session m17a</body>\n' > "$M17_SITE/code/session_m17a/index.html"
  printf '<!doctype html><title>M17 second page</title><body style="background:#232;color:#ddd">session m17b</body>\n' > "$M17_SITE/code/session_m17b/index.html"
  printf '<!doctype html><title>M17 sign-in stand-in</title><body style="background:#322;color:#ddd">sign in</body>\n' > "$M17_SITE/login/index.html"
  M17_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 -m http.server "$M17_PORT" --bind 127.0.0.1 --directory "$M17_SITE" > "$M17_SITE/server.log" 2>&1 &
  M17_PID=$!
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    curl -s -o /dev/null "http://127.0.0.1:$M17_PORT/" && break
    sleep 0.25
  done
fi
if [ -z "$M17_PID" ] || [ -z "$M17_PORT" ]; then
  m17_report 1 "m17: no stand-in page server (python3 missing?): the web view runs are skipped"
  M17_PORT=1                                                        # the runs below then fail on their own checks
fi
M17_BASE="http://127.0.0.1:$M17_PORT"

M17_ACCTS="fakeset accounts [{'id':'a1','label':'Alpha','email':'alpha@example.com'},{'id':'a2','label':'Beta','email':'beta@example.com'}]"
M17_A="addtile {'id':'f-m17a','kind':'cloud','title':'Cloud one','account':'a1','status':'idle','cloudId':'session_m17a','cloudUrl':'https://claude.ai/code/session_m17a/'}"
M17_B="addtile {'id':'f-m17b','kind':'cloud','title':'Cloud two','account':'a2','status':'idle','cloudId':'session_m17b','cloudUrl':'https://claude.ai/code/session_m17b'}"
M17_O="addtile {'id':'f-m17o','kind':'claude','title':'Other','account':'a1','status':'idle'}"

# (1) a cloud tile shows a web view (zone cloud-pane) loaded with the stand-in page, under the account's own store
run m17-pane "log:m17 pane f-m17a" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; $M17_A; wait 4000; dump m17; dump zones; shot pane"
m17_line_has m17-pane "m17 pane f-m17a" "web=1 card=0" "the pane is a web view, not the card"
m17_line_has m17-pane "m17 pane f-m17a" "loaded=1" "the page loaded"
m17_line_has m17-pane "m17 pane f-m17a" "url='https://claude.ai/code/session_m17a/'" "its address is shown as claude.ai's (the stand-in mapped back)"
m17_line_has m17-pane "m17 pane f-m17a" "title='M17 stand-in page'" "it is the stand-in page"
m17_line_has m17-pane "m17 pane f-m17a" "hint=-" "no sign-in hint on a session page"
m17_has m17-pane "zone cloud-pane f-m17a" "the pane is a zone (cloud-pane)"
m17_has m17-pane "cloud pane built f-m17a" "the pane was built once"

# (2) a second account: another tile, another WKWebsiteDataStore id; a server redirect (no trailing slash) still loads
run m17-accounts "log:m17 pane f-m17b" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; $M17_A; $M17_B; wait 3500; sel Cloud two; wait 4000; dump m17; sel Cloud one; wait 800; dump m17; dump zones"
SA="$(m17_store m17-accounts f-m17a)"; SB="$(m17_store m17-accounts f-m17b)"
if [ -n "$SA" ] && [ -n "$SB" ] && [ "$SA" != "$SB" ]; then m17_report 0 "m17-accounts: the two accounts have different data stores ($SA / $SB)"; else m17_report 1 "m17-accounts: data stores not different ('$SA' / '$SB')"; fi
m17_line_has m17-accounts "m17 pane f-m17b" "loaded=1" "the second page loaded (through the server's redirect)"
m17_line_has m17-accounts "m17 pane f-m17b" "title='M17 second page'" "it is the second stand-in page"
m17_has m17-accounts "m17 cloud panes=2" "both panes are kept while one is off screen"

# (3) the sign-in hint: a page at claude.ai/login shows which login it wants
run m17-hint "log:m17 pane f-m17h" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; addtile {'id':'f-m17h','kind':'cloud','title':'Cloud login','account':'a1','status':'idle','cloudId':'session_m17h','cloudUrl':'https://claude.ai/login/'}; wait 4000; dump m17; dump zones; shot hint"
m17_line_has m17-hint "m17 pane f-m17h" "hint='Sign in as alpha@example.com (Alpha). Once is enough: every cloud pane of this account shares the login.'" "the hint names the email and the account"
m17_has m17-hint "zone cloud-hint f-m17h" "the hint is a zone"

# (4) the load rules, as functions of the address (main.js paneUrl / signInUrl / guardWebview; 48-cloud.js onNav)
run m17-rules "log:m17 log rule" \
  --after 1200 \
  --do "m17rule https://claude.ai/code/x; m17rule https://accounts.google.com/o/oauth2/auth; m17rule https://example.com/; m17rule https://claude.ai.evil.com/; m17rule http://claude.ai/; m17rule https://docs.anthropic.com/en; m17rule https://claude.ai/login?x=1; dump m17"
m17_has m17-rules "rule https://claude.ai/code/x pane=1 signin=0 pageok=1 signinpage=0" "a claude.ai session page: allowed, no hint"
m17_has m17-rules "rule https://accounts.google.com/o/oauth2/auth pane=1 signin=1 pageok=0 signinpage=1" "a Google sign-in page: allowed, hint, may open as a popup"
m17_has m17-rules "rule https://example.com/ pane=0 signin=0 pageok=0 signinpage=1" "another site: refused (it opens outside), hint"
m17_has m17-rules "rule https://claude.ai.evil.com/ pane=0 signin=0 pageok=0 signinpage=1" "a look-alike host is refused"
m17_has m17-rules "rule http://claude.ai/ pane=0 signin=0 pageok=0 signinpage=1" "plain http is refused"
m17_has m17-rules "rule https://docs.anthropic.com/en pane=1 signin=0 pageok=0 signinpage=1" "anthropic.com may be gone to by the page itself, but is not a pane's own page"
m17_has m17-rules "rule https://claude.ai/login?x=1 pane=1 signin=0 pageok=1 signinpage=1" "claude.ai/login is the sign-in page: the hint"

# (5) a pane is only made for an https://claude.ai/ address; with no stand-in a test makes no web view: the card
run m17-refuse "log:m17 pane f-m17x" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; addtile {'id':'f-m17x','kind':'cloud','title':'Elsewhere','account':'a1','status':'idle','cloudId':'session_m17x','cloudUrl':'https://example.com/code/session_m17x'}; wait 1500; dump m17; shot refuse"
m17_line_has m17-refuse "m17 pane f-m17x" "web=0 card=1" "an address that is not claude.ai's gets no web view, the card"
m17_line_has m17-refuse "m17 pane f-m17x" "why='This session's address is not a claude.ai page.'" "and says why"
run m17-nobase "log:m17 pane f-m17a" \
  --after 1500 \
  --do "$M17_ACCTS; $M17_A; wait 1500; dump m17; dump zones; zone cloud-link f-m17a; wait 300; dump calls; shot nobase"
m17_line_has m17-nobase "m17 pane f-m17a" "web=0 card=1" "no stand-in page: a test makes no web view"
m17_line_has m17-nobase "m17 pane f-m17a" "why='(a test run: claude.ai is never loaded)'" "the card says so"
m17_has m17-nobase "zone cloud-link f-m17a" "the card's link is a zone (cloud-link)"
m17_has m17-nobase "OPEN https://claude.ai/code/session_m17a/" "its click asked for the page in the browser (logged, not opened)"

# (6) focus: the page has the keyboard; the window's own keys still work while it has it
run m17-focus "log:m17 pane f-m17a" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; $M17_A; wait 4000; m17focus f-m17a; wait 400; dump m17; key cmd+shift+P; wait 500; dump state; dump m17"
m17_has m17-focus "focused=1" "the page took the keyboard"
m17_has m17-focus "panel=PalettePanel" "Cmd+Shift+P opened the palette while the page had the keyboard"

# (7) reload: F5 / the name / the button load the page again; a page that wandered goes back to the session
run m17-reload "log:cloud redraw f-m17a" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; $M17_A; wait 4000; m17reload f-m17a; wait 1500; dump m17"
m17_has m17-reload "cloud redraw f-m17a: reload" "a page at its own session reloads"

# (8) a page off screen for the grace is closed (2 min; the test shortens it), and built again when shown
run m17-idle "log:cloud pane closed" \
  --after 1500 --cloud-base "$M17_BASE" --web-grace 1000,1500 \
  --do "$M17_ACCTS; $M17_A; $M17_O; wait 4000; sel Other; wait 800; m17age f-m17a 3; m17tick; wait 400; dump m17; sel Cloud one; wait 4000; dump m17"
m17_has m17-idle "cloud pane closed (off screen" "the idle page was closed"
m17_has m17-idle "m17 cloud panes=0" "and no pane is kept"
m17_line_has m17-idle "m17 pane f-m17a" "loaded=1" "back on screen it is built again and loaded"

# (9) the tile menu: Open on claude.ai in the browser; its `browser` button; nothing opens a real browser in a test
run m17-menu "log:OPEN https://claude.ai/code/session_m17a/" \
  --after 1500 --cloud-base "$M17_BASE" \
  --do "$M17_ACCTS; $M17_A; wait 3000; rzone tile sel; wait 300; dump zones; menu Open on claude.ai; wait 300; dump calls"
m17_has m17-menu "label='Open on claude.ai in the browser'" "a cloud tile's menu has the row"
m17_has m17-menu "OPEN https://claude.ai/code/session_m17a/" "the row asks for the page in the browser (logged)"

# (10) an account button's right-click: with the browser / in a new window / cloud session… (the last two when the deck offers them)
run m17-acctmenu "log:zone acct-menu a1" \
  --after 1200 \
  --do "$M17_ACCTS; fakeset cloudOption true; fakeset browserOption true; wait 500; dump zones; zone acct-menu a1; wait 300; dump zones"
m17_has m17-acctmenu "label='New Alpha session with the browser'" "the browser row"
m17_has m17-acctmenu "label='New Alpha session in a new window'" "the new window row"
m17_has m17-acctmenu "label='New Alpha cloud session…'" "the cloud session row"
run m17-acctmenu-off "log:zone acct-menu a1" \
  --after 1200 \
  --do "$M17_ACCTS; wait 500; zone acct-menu a1; wait 300; dump zones"
m17_has m17-acctmenu-off "label='New Alpha session in a new window'" "without the deck's offers: the new window row"
m17_hasnt m17-acctmenu-off "cloud session" "and no cloud row"
run m17-acct-rclick "log:zone acct-menu a1" \
  --after 1200 \
  --do "$M17_ACCTS; fakeset cloudOption true; wait 500; rzone acct-menu a1; wait 300; dump zones"
m17_has m17-acct-rclick "label='New Alpha cloud session…'" "a real right-click on the button pops the same menu"

# (11) the dialog: the row opens it; Start without a task says so; with one, the call newTile {kind cloud, account, task, cwd} is sent (held back by the driver)
run m17-dialog "log:m17 dialog open=1" \
  --after 1200 \
  --do "$M17_ACCTS; fakeset cloudOption true; wait 500; zone acct-menu a1; wait 300; menu New Alpha cloud; wait 500; dump m17; dump zones; shot dialog; zone cdlg-go; wait 200; dump m17; m17task Fix the build; m17folder m17work; zone cdlg-go; wait 300; dump calls; dump m17"
m17_has m17-dialog "m17 dialog open=1 account=a1 label=Alpha email=alpha@example.com" "the dialog is open for the account"
m17_has m17-dialog "zone cdlg-go" "Start is a zone"
m17_has m17-dialog "zone cdlg-cancel" "Cancel is a zone"
m17_has m17-dialog "zone edit cdlg-task" "the task box is a zone"
m17_has m17-dialog "zone edit cdlg-folder" "the folder box is a zone"
m17_has m17-dialog "err='Say what it should do.'" "Start with no task says so"
m17_line_has m17-dialog "BLOCKED newTile" "\"kind\":\"cloud\"" "Start sent newTile with kind cloud"
m17_line_has m17-dialog "BLOCKED newTile" "\"account\":\"a1\"" "... the account"
m17_line_has m17-dialog "BLOCKED newTile" "\"task\":\"Fix the build\"" "... the task"
m17_line_has m17-dialog "BLOCKED newTile" "\"cwd\":\"m17work\"" "... the folder"

# (12) Cancel and Esc close it; Cmd+Enter starts
run m17-dialog-close "log:m17 dialog open=0" \
  --after 1200 \
  --do "$M17_ACCTS; fakeset cloudOption true; wait 500; zone acct-menu a1; wait 300; menu New Alpha cloud; wait 500; zone cdlg-cancel; wait 300; dump m17; zone acct-menu a1; wait 300; menu New Alpha cloud; wait 500; key esc; wait 300; dump m17; zone acct-menu a1; wait 300; menu New Alpha cloud; wait 500; key cmd+enter; wait 300; dump m17"
m17_has m17-dialog-close "m17 dialog open=0" "Cancel / Esc closed it"
m17_has m17-dialog-close "err='Say what it should do.'" "Cmd+Enter started (and wanted a task)"

kill "$M17_PID" 2>/dev/null
