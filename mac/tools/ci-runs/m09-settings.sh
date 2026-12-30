# mac/tools/ci-runs/m09-settings.sh - package M09, Settings gaps (SettingsProviders.swift, SettingsRules.swift): Providers, the one
# account table, the Gemini block, the narrow-sidebar order, Tile buttons, the Shift tap, the rules table. Sourced by ../ci-run.sh:
# uses its `run`, $OUT, $PASS, $FAILN, $SUMMARY. UNRUN: written on Windows.
# Settings is opened with the driver's `zone tool settings-btn`; it answers from the deck's own getSettings, so the controls
# are the real ones. A scratch deck has no agy: CLAUDE_DECK_AGY names a file that stands for the install (as m08-gemini.sh
# does), which makes `agyFound` true and gives the Gemini rows and block. The window's calls are not blocked in a test deck (it has
# Claude off and a scratch state folder), so Save really runs and `dump calls` shows `call saveSettings [...]`. That deck refuses
# `saveAccounts` (allowAccountEdit off), so Save sends it only when a Claude row was changed; none of these runs touches one.
# Driver words of this package: m09set <id> <value> (on|off for a box, an item's value or title for a list, the text for a field),
# m09save (the panel's Save button), dump m09; zones set-check, set-select, edit, set-fold, set-btn with the Windows ids.
M09_AGY="$HERE/ci-runs/m09-settings.sh"
M09_OPEN="zone tool settings-btn; wait 1000"

m09_has() { # <run> <label> <fixed text one line of its log must contain>
  f="$OUT/$1.png.log.txt"
  if [ -f "$f" ] && grep -q -F -- "$3" "$f"; then PASS=$((PASS + 1)); line="ok   $1 / $2"
  else FAILN=$((FAILN + 1)); line="FAIL $1 / $2: log lacks '$3'"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}
m09_hasnt() { # <run> <label> <fixed text no line of its log may contain>
  f="$OUT/$1.png.log.txt"
  if [ -f "$f" ] && ! grep -q -F -- "$3" "$f"; then PASS=$((PASS + 1)); line="ok   $1 / $2"
  else FAILN=$((FAILN + 1)); line="FAIL $1 / $2: log has '$3'"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}

# every id of the audit's section 5b the Mac lacked: the Gemini block (the deck found agy), the Shift tap, the connect box,
# the two folds' buttons (a fold is shut until clicked: its rows appear after the click)
CLAUDE_DECK_AGY="$M09_AGY" run m09-ids "log:m09 check set-agy-on" \
  --after 1200 \
  --do "$M09_OPEN; dump m09; dump zones; zone set-fold set-tb; zone set-fold set-toolhide; wait 200; dump m09; dump zones; shot m09-ids"
for id in set-agy-on set-agy-rc set-agy-full set-shift-zoom set-sessions-connect; do
  m09_has m09-ids "control $id exists" "m09 check $id="
  m09_has m09-ids "zone for $id" "zone set-check $id "
done
m09_has m09-ids "set-agy-cwd is an edit" "m09 edit set-agy-cwd="
m09_has m09-ids "zone set-fold set-tb" "zone set-fold set-tb "
m09_has m09-ids "zone set-fold set-toolhide" "zone set-fold set-toolhide "
m09_has m09-ids "a Tile buttons row once the fold is open" "m09 check tb-on:move="
m09_has m09-ids "tool-hide buttons once the fold is open" "zone set-btn toolhide-down:sendmany-btn "
# the deck sends the rules table, so the strip lists are rules there (as on Windows): neither strip box is shown
m09_hasnt m09-ids "no strip box beside the rules table" "m09 edit set-agy-strip="
m09_hasnt m09-ids "no Claude strip box beside the rules table" "m09 edit set-claude-strip="
m09_has m09-ids "the rules are sent" "m09 flags installed=1 providersSent=1 rulesSent=1 agyFound=1"

# without agy: no Gemini block and no Gemini row, the rest is there
CLAUDE_DECK_AGY="$WORK/no-such-agy" run m09-no-agy "log:m09 flags installed=1 providersSent=1 rulesSent=1 agyFound=0" \
  --after 1200 \
  --do "$M09_OPEN; dump m09; shot m09-no-agy"
m09_hasnt m09-no-agy "no set-agy-on without agy" "m09 check set-agy-on="
m09_has m09-no-agy "the Shift tap is there anyway" "m09 check set-shift-zoom="

# Save sends agy.fullScreen, tileButtons, shiftTapZoom and accountOrder (the call is logged by the window)
CLAUDE_DECK_AGY="$M09_AGY" run m09-save 'log:call saveSettings' \
  --after 1200 \
  --do "$M09_OPEN; m09set set-agy-full off; m09set set-shift-zoom on; zone set-fold set-tb; wait 200; m09set tb-on:sleep on; m09set tb-label:move Go; dump m09; m09save; wait 1500; dump calls"
m09_has m09-save "fullScreen false" '"fullScreen":false'
m09_has m09-save "the agy block is a whole list" '"listed":true'
m09_has m09-save "tileButtons sent" '"tileButtons":'
m09_has m09-save "the sleep button is on" "m09 check tb-on:sleep=1"
m09_has m09-save "the move button's own words" '"label":"Go"'
m09_has m09-save "shiftTapZoom true" '"shiftTapZoom":true'
m09_has m09-save "the order of the rows" '"accountOrder":'
# the Claude rows are unchanged, so Save does not ask the deck to write the alias file (a --state-dir deck refuses saveAccounts:
# Settings.swift save()); the settings still go, with the labels block and the flag Electron sends
m09_hasnt m09-save "no saveAccounts for an unchanged table" "call saveAccounts"
m09_has m09-save "aliases sent" '"aliases":'
m09_has m09-save "aliasesExplicit sent" '"aliasesExplicit":true'

# two new Gemini rows. A scratch deck is not empty of accounts: the deck lists the install it finds in the home as the Gemini row `gm`
# (core/deck/deck.cpp explicitAccounts, agy.hpp listAll), after the Claude row `claude` (the order of allAccountRows), so the table
# starts [claude, gm] and the two added rows are 2 and 3 (the rows' places are the stack's, SettingsProviders rowsInOrder). The run
# labels the NEW rows, moves the second up, and checks the order, the ids made from the labels, and that gm is saved beside them.
CLAUDE_DECK_AGY="$M09_AGY" run m09-gemini-row "log:m09 account 2 provider=gemini id=(new)" \
  --after 1200 \
  --do "$M09_OPEN; zone set-btn acct-add-gem; zone set-btn acct-add-gem; wait 200; m09set acct:2:label One; m09set acct:3:label Zed Two; zone set-btn acct-up:3; wait 200; dump calls; dump m09; m09save; wait 1500; dump calls"
m09_has m09-gemini-row "the deck's own rows come first" "m09 account 1 provider=gemini id=gm"
m09_has m09-gemini-row "moving a row logs the order" "account order: claude:claude gemini:gm gemini:(new) gemini:(new)"
m09_has m09-gemini-row "the moved row is the first new one" "m09 account 2 provider=gemini id=(new) kw='' dir='' label='Zed Two'"
m09_has m09-gemini-row "the other new row follows it" "m09 account 3 provider=gemini id=(new) kw='' dir='' label='One'"
m09_has m09-gemini-row "gm is saved" '"id":"gm"'
m09_has m09-gemini-row "the new account is saved with an id from its label" '"id":"zed-two"'
m09_has m09-gemini-row "the other new account too" '"id":"one"'
# the order, in one line of the log: zed-two before one (the keys of an object come in any order, the array's do not)
if grep -Eq -- '"key":"gm".*"key":"zed-two".*"key":"one"' "$OUT/m09-gemini-row.png.log.txt" 2>/dev/null; then
  PASS=$((PASS + 1)); line="ok   m09-gemini-row / the order is saved: gm, zed-two, one"
else FAILN=$((FAILN + 1)); line="FAIL m09-gemini-row / the order is saved: log lacks keys gm, zed-two, one in that order"; fi
echo "$line"
SUMMARY="$SUMMARY$line
"
m09_hasnt m09-gemini-row "no saveAccounts: only Gemini rows changed" "call saveAccounts"

# the narrow-sidebar order: one step down; kept on this Mac, not sent to the deck
run m09-toolhide "log:m09 toolhide move,send,drive,restart,groups,messages,bars,search" \
  --after 1200 \
  --do "$M09_OPEN; zone set-fold set-toolhide; wait 200; zone set-btn toolhide-down:sendmany-btn; wait 200; dump m09; dump calls"
m09_has m09-toolhide "the move is in the call notes" "tool hide order: move, send, drive"

# the rules table: add a row, type it, Save sends it (the deck cleans it)
run m09-rules 'log:"accountRules":' \
  --after 1200 \
  --do "$M09_OPEN; zone set-btn rule-add; wait 200; m09set rule:0:name M09_TEST_VAR; m09set rule:0:who provider gemini; m09set rule:0:note from the runner; dump zones; dump m09; m09save; wait 1500; dump calls"
m09_has m09-rules "the row is in the table" "m09 rule 0 kind=variable way=hide name='M09_TEST_VAR' who='provider gemini'"
m09_has m09-rules "its zones" "zone set-select rule-way:0 "
m09_has m09-rules "Save sends the row" '"name":"M09_TEST_VAR"'
m09_has m09-rules "and the labels" '"accountLabels":'
m09_hasnt m09-rules "no saveAccounts: the Claude rows are untouched" "call saveAccounts"

# Providers > Deck skills (2026-12-17; settings.hpp 674-682, as windows/test/shell.ps1 -Only skills): the skills shown are this checkout's
# own (--assets: the repo's skills/, skills-gemini/, skills-codex/ and bin/), the deck's line for each kind of session, the button. The
# home is made up before the run (two accounts in its alias file, one skill of the person's own in the first); CODEX_HOME is cleared,
# and there is no agy. The scratch deck refuses the install (it runs on a scratch state folder): NOTHING is written into the home.
M09_REPO="$(cd "$HERE/../.." && pwd)"
m09_home="$WORK/m09-skills/home"
mkdir -p "$m09_home/.claude-aa/skills/prep-compact" "$m09_home/.claude-bb"
printf '%s' "a skill of the person's own" > "$m09_home/.claude-aa/skills/prep-compact/SKILL.md"
printf '%s\n' "alias claudeaa='CLAUDE_CONFIG_DIR=\"\$HOME/.claude-aa\" claude'" "alias claudebb='CLAUDE_CONFIG_DIR=\"\$HOME/.claude-bb\" claude'" > "$m09_home/.claude-code-account-aliases"
m09_nc=0; for m09_d in "$M09_REPO"/skills/*/; do [ -f "$m09_d/SKILL.md" ] && m09_nc=$((m09_nc + 1)); done
CODEX_HOME= run m09-skills "log:call deckSkills []" \
  --assets "$M09_REPO" --after 1500 \
  --do "$M09_OPEN; wait 1000; dump m09; dump zones; shot m09-skills; zone set-btn skills-install; wait 1500; dump m09; dump calls; shot m09-skills-said"
m09_has m09-skills "the block is shown (the deck ships skills)" "m09 skills available=1 busy=0 shown=1"
m09_has m09-skills "Claude's line: two accounts, one skill there, and that one is not the deck's copy" "m09 skills line Claude: 1 of $((2 * m09_nc)) installed ($m09_nc skills, 2 accounts), 1 of them not the deck's copy"
m09_has m09-skills "the commands' line" "m09 skills line Commands in ~/.local/bin: 0 of 4 installed"
m09_hasnt m09-skills "no Gemini line (no agy on this deck)" "m09 skills line Gemini"
m09_has m09-skills "the button is a zone" "zone set-btn skills-install "
m09_has m09-skills "a click asks the deck (installDeckSkills)" "call installDeckSkills []"
m09_has m09-skills "which a scratch deck refuses, in words under the button" "m09 skills said Not installed: this deck runs on a scratch state folder"
if [ ! -e "$m09_home/.claude-bb/skills" ] && [ ! -e "$m09_home/.local/bin" ] && [ "$(find "$m09_home/.claude-aa/skills" -type f | wc -l | tr -d ' ')" = "1" ]; then
  PASS=$((PASS + 1)); line="ok   m09-skills / nothing was written into an account or ~/.local/bin"
else FAILN=$((FAILN + 1)); line="FAIL m09-skills / something was written into the home's account folders or ~/.local/bin"; fi
echo "$line"
SUMMARY="$SUMMARY$line
"
# a deck that ships no skills (its assets an empty folder, whichever binary runs): no block, no button
mkdir -p "$WORK/m09-noskills"
run m09-skills-none "log:m09 skills available=0" \
  --assets "$WORK/m09-noskills" --after 1200 \
  --do "$M09_OPEN; wait 800; dump m09; dump zones"
m09_hasnt m09-skills-none "no button without skills" "zone set-btn skills-install "
# 0.9.12: skill drafts (SettingsProviders.swift paintDrafts; settings.hpp "Skill drafts waiting for you"; as windows/test/shell.ps1
# -Only drafts). A skill a Codex session wrote into its start folder's .flight-deck/skill-drafts is listed under Deck skills in the
# deck's own words, read with "Read it" (a test opens nothing: it notes OPEN draft text ...), and only then offered for Install,
# which a scratch deck refuses. No Codex runs: the drafts lie in Codex's standard start folder (<home>/codex) of the run's home.
m09d_home="$WORK/m09-drafts/home"
m09d_dd="$m09d_home/codex/.flight-deck/skill-drafts"
mkdir -p "$m09d_home/.codex/skills" "$m09d_dd/night-notes" "$m09d_dd/prep-compact" "$m09d_dd/untitled"
printf -- '---\nname: %s\ndescription: "What it is for."\n---\n\nWrite the notes of the night into the work file.\n' night-notes > "$m09d_dd/night-notes/SKILL.md"
printf -- '---\nname: %s\ndescription: "What it is for."\n---\n\nSave the state.\n' prep-compact > "$m09d_dd/prep-compact/SKILL.md"
printf '%s\n' "Only words, no block at its top." > "$m09d_dd/untitled/SKILL.md"
CODEX_HOME= run m09-drafts "log:call deckSkills []" \
  --assets "$M09_REPO" --after 1500 \
  --do "$M09_OPEN; wait 1000; dump m09; dump zones; shot m09-drafts; zone set-btn draft-read:0; wait 1500; dump m09; dump zones; zone set-btn draft-install:0; wait 1500; dump m09; dump calls; shot m09-drafts-read"
m09_has m09-drafts "the draft is listed in the deck's words: its name, the kind, that it is new" "m09 draft night-notes (Codex): a new skill, 1 file, "
m09_has m09-drafts "a draft with one of the deck's own names cannot be installed, and the line says why" "m09 draft prep-compact (Codex): cannot be installed: the deck ships a skill of this name"
m09_has m09-drafts "a draft without a name and a description at its top cannot either" "m09 draft untitled (Codex): cannot be installed: its SKILL.md does not start with a name and a description"
m09_has m09-drafts "Read it is a zone" "zone set-btn draft-read:0 "
m09_has m09-drafts "Read it asks the deck for the text (skillDraftRead)" "call skillDraftRead [{"
m09_has m09-drafts "the shell opens the text (a test only notes it)" "OPEN draft text codex-night-notes.txt ("
m09_has m09-drafts "the draft is then marked read, and Install is a zone" "zone set-btn draft-install:0 "
m09_has m09-drafts "Install asks the deck (skillDraftInstall)" "call skillDraftInstall [{"
m09_has m09-drafts "which a scratch deck refuses, in words" "m09 draft said Not done: this deck runs on a scratch state folder"
if [ -z "$(ls -A "$m09d_home/.codex/skills" 2>/dev/null)" ] && [ -f "$m09d_dd/night-notes/SKILL.md" ]; then
  PASS=$((PASS + 1)); line="ok   m09-drafts / nothing was installed and the draft is still there"
else FAILN=$((FAILN + 1)); line="FAIL m09-drafts / something was installed, or the draft is gone"; fi
echo "$line"
SUMMARY="$SUMMARY$line
"
# 0.9.17: Settings > Terminal > Triggers (SettingsProviders.swift paintTriggers; settings.hpp "Triggers"; as windows/test/shell.ps1
# -Only triggers). The list is the deck's own (`triggersView`), and each button is a call to the deck at once, with no Save: a new
# one from the box, turned on, turned off, removed. The scratch deck starts with no trigger.
run m09-triggers "log:m09 triggers said Removed build_green." \
  --after 1200 \
  --do "$M09_OPEN; wait 800; dump m09; dump zones; m09set trig-new build_green; zone set-btn trig-add; wait 1000; dump m09; dump zones; shot m09-triggers; zone set-btn trig-on:build_green; wait 1000; dump m09; dump zones; shot m09-triggers-on; zone set-btn trig-off:build_green; wait 1000; dump m09; zone set-btn trig-del:build_green; wait 1000; dump m09; dump calls"
m09_has m09-triggers "the panel asks the deck for its triggers" "call triggersView []"
m09_has m09-triggers "no trigger yet: the block is shown, with no row" "m09 triggers told=1 shown=1 rows=0"
m09_has m09-triggers "Add is a zone" "zone set-btn trig-add "
m09_has m09-triggers "Add asks the deck (triggerDeclare)" 'call triggerDeclare ["build_green"]'
m09_has m09-triggers "the new one is listed in the deck's words, off" "m09 trigger build_green off | Off; never turned on. No prompt waits for it."
m09_has m09-triggers "its row has Turn on" "zone set-btn trig-on:build_green "
m09_has m09-triggers "Turn on asks the deck at once (triggerSet)" 'call triggerSet ["build_green",true]'
m09_has m09-triggers "on: the line says since when" "m09 trigger build_green on | On since "
m09_has m09-triggers "...and that it was turned on at this deck" "turned on at this deck. No prompt waits for it."
m09_has m09-triggers "its row then has Turn off" "zone set-btn trig-off:build_green "
m09_has m09-triggers "off again: when it was last on" "m09 trigger build_green off | Off; last turned on "
m09_has m09-triggers "Remove asks the deck (triggerRemove)" 'call triggerRemove ["build_green"]'
m09_has m09-triggers "and the panel says it is removed" "m09 triggers said Removed build_green."
m09_hasnt m09-triggers "nothing of it went through Save" "call saveSettings"
# 0.9.11: Settings shows its groups one of three ways (Settings.swift SettingsLayout): folding sections (a test run starts with
# every one open; `ssec none` = what a first run shows), tabs along the top, a list on the left. Driver words: slayout
# fold|tabs|list, ssec all|none|<group>, sgroup <name>; `dump m09` says `m09 layout ...`.
run m09-layout "log:m09 layout mode=list" \
  --after 1200 \
  --do "$M09_OPEN; dump m09; ssec none; wait 200; dump m09; shot m09-layout-closed; ssec Layout; wait 200; dump m09; slayout tabs; wait 300; dump m09; shot m09-layout-tabs; sgroup Notifications; wait 200; dump m09; slayout list; wait 300; dump m09; shot m09-layout-list"
m09_has m09-layout "a test run starts as folding sections, Accounts first" "m09 layout mode=fold groups=Accounts,"
m09_has m09-layout "all closed: no group's rows are on the page" "rows-shown= headers="
m09_has m09-layout "one heading clicked: its rows alone" "rows-shown=Layout headers="
m09_has m09-layout "tabs: the first group is on the page, with no header and the tabs' row" "rows-shown=Accounts headers=0 tabs=1 list=0"
m09_has m09-layout "tabs: a picked group's rows alone" "rows-shown=Notifications headers=0 tabs=1 list=0"
m09_has m09-layout "list: the names in a column, the same group beside it" "rows-shown=Notifications headers=0 tabs=0 list=1"
# 0.9.14: Find a setting (the head's box; Settings.swift findRun). Driver words: sfind <words> | + | -; `dump m09` says
# `m09 find ...`. Every group is closed first: the hit's group must be opened by the search. Then the tabs: the hit's
# group is put on the page. A word no row has says so.
run m09-find "log:m09 find 'zzqx'" \
  --after 1200 \
  --do "$M09_OPEN; ssec none; wait 200; sfind away after; wait 300; dump m09; shot m09-find-fold; sfind +; wait 200; dump m09; slayout tabs; wait 300; sgroup Notifications; wait 200; sfind away after; wait 300; dump m09; shot m09-find-tabs; sfind zzqx; wait 200; dump m09"
m09_has m09-find "the words find their row, in Tiles" "m09 find 'away after' hits=1 at=1 group=Tiles said='1 of 1'"
m09_has m09-find "folding sections: the hit's group alone was opened" "rows-shown=Tiles headers="
m09_has m09-find "tabs: the hit's group is put on the page" "rows-shown=Tiles headers=0 tabs=1 list=0"
m09_has m09-find "a word no row has: no match" "m09 find 'zzqx' hits=0 at=0 group= said='no match'"
