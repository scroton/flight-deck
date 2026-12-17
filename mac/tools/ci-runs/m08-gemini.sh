# m08 Gemini and providers (mac/tools/ci-runs/): the new-session squares in the provider's colours, the Claude-off look, a click on the
# Gemini square, a Gemini tile's label word, its model menu, the special prompt, its ask id.
# Sourced by ../ci-run.sh; uses its `run <name> <check> <driver args...>`. A test deck has Claude off and no agy, so the meta is made up
# with the driver's addtile / fakeset (mac/Tests/TESTDRIVER.md); `'` stands for `"` inside the JSON. The step m08new and `dump m08`
# are Providers.swift's own. A call the window sends is checked in `dump calls`, so no real session is needed.
M08_ACCTS="fakeset accounts [{'id':'a1','label':'A1'}]; fakeset allAccounts [{'provider':'claude','id':'a1','label':'A1','title':'New Claude session in a1'},{'provider':'gemini','id':'default','label':'gm','title':'New Gemini session (agy)'},{'provider':'gemini','id':'g2','label':'G2','title':'New Gemini session (agy) in G2'}]; fakeset providers [{'id':'claude','offered':true},{'id':'gemini','offered':true},{'id':'codex','offered':true},{'id':'grok','offered':true}]; fakeset agyFound true"
M08_TILE="addtile {'id':'f-agy','kind':'agy','title':'Gemini one','status':'shell','agyAccount':'default','conversationId':'C0FFEE00-1111-2222-3333-444455556666','agyState':'idle'}"

# the squares: Gemini blue with white letters, Claude's terracotta (AgentTone: 2026-12-17, over the registry's); the Gemini one is zone new-agy
run m08-square-colour "log:m08 square provider=gemini id=agy label=gm fill=#3363bc hover=#4071cb dim=0 zone=new-agy" \
  --after 1200 \
  --do "$M08_ACCTS; wait 700; dump m08; dump zones; shot squares"

# this deck has Claude off: the Claude square is dimmed, the Gemini one is not
run m08-claude-off "log:m08 square provider=claude id=a1 label=A1 fill=#ac5233 hover=#b75d3d dim=1 zone=new-acct" \
  --after 1200 \
  --do "$M08_ACCTS; wait 700; dump m08; shot claudeoff"

# a click on the Gemini square sends newTile {kind: agy} ...
run m08-new-gemini 'log:call newTile [{"kind":"agy"}]' \
  --after 1200 \
  --do "$M08_ACCTS; wait 700; m08new agy; wait 500; dump calls"

# ... and on another Gemini account's square the account too
run m08-new-gemini-account 'log:"agyAccount":"g2"' \
  --after 1200 \
  --do "$M08_ACCTS; wait 700; m08new g2; wait 500; dump calls"

# the deck's own finding of agy (a fake file stands for the install): its square comes from the core's allAccounts, no fake meta
# (the deck offers Gemini only where Claude sessions are allowed - the switch a test deck has off - so this one run
#  turns it on, as the Windows suite's agy run does; the fake install is an EMPTY file: nothing can run it)
m08_agy="$WORK/m08-agy"; : > "$m08_agy"; chmod +x "$m08_agy"
CLAUDE_DECK_AGY="$m08_agy" run m08-found-agy "log:m08 square provider=gemini" \
  --allow-claude --after 1500 \
  --do "wait 800; dump m08; dump zones"

# a Gemini tile wears its account's label word in Gemini blue (the face's own colour), and agy's turn is its agyState's
run m08-tile-label "log:m08 tile f-agy label=gm labelColour=#92b5ef busy=0 waiting=0" \
  --after 1200 \
  --do "$M08_TILE; wait 600; dump m08; shot gmtile"
run m08-tile-busy "log:busy=1 waiting=0" \
  --after 1200 \
  --do "addtile {'id':'f-agy','kind':'agy','title':'Gemini one','status':'shell','agyState':'busy'}; wait 600; dump m08; shot gmbusy"
run m08-tile-waiting "log:words='waiting for you'" \
  --after 1200 \
  --do "addtile {'id':'f-agy','kind':'agy','title':'Gemini one','status':'shell','agyState':'waiting'}; wait 600; dump m08"

# the model menu (a Gemini tile only): its rows are the core's models(); a pick is setTileModel {model: id}
run m08-model-ids "log:m08 models gemini-4-neon-low,gemini-4-neon-medium," \
  --after 1200 \
  --do "$M08_TILE; wait 600; dump m08"
run m08-model-pick 'log:call setTileModel ["f-agy",{"model":"gemini-4-neon-low"}]' \
  --after 1200 \
  --do "fakeset modelOption true; $M08_TILE; wait 600; sel Gemini one; rzone tile sel; wait 300; dump zones; menu Gemini 4 Neon (Low); wait 400; dump calls; shot model"
run m08-model-default 'log:call setTileModel ["f-agy",{"model":null}]' \
  --after 1200 \
  --do "fakeset modelOption true; $M08_TILE; wait 600; sel Gemini one; rzone tile sel; wait 300; menu agy's default; wait 400; dump calls"

# its own remote control (2026-12-11): the row and its submenu, the call a pick sends, "(this tile)" for a tile with its own value
# (a row with a submenu has no line of its own in `dump zones`: its title is the `arg=` of its rows)
run m08-remote-row "log:arg=Remote control: off label='As in Settings (off)'" \
  --after 1200 \
  --do "$M08_TILE; wait 600; sel Gemini one; rzone tile sel; wait 300; dump zones"
run m08-remote-pick 'log:call setTileModel ["f-agy",{"remoteControl":true}]' \
  --after 1200 \
  --do "$M08_TILE; wait 600; sel Gemini one; rzone tile sel; wait 300; menu On for this tile; wait 400; dump calls"
run m08-remote-own "log:arg=Remote control: on (this tile) label='On for this tile'" \
  --after 1200 \
  --do "$M08_TILE; wait 600; sel Gemini one; faketile agyRemote true; faketile agyRemoteOwn true; wait 400; rzone tile sel; wait 300; dump zones"

# the special prompt opens for a Gemini tile (the form is the Claude one's; its wordings are the core's)
run m08-special-prompt "log:panel=SpecialPromptPanel" \
  --after 1200 \
  --do "$M08_TILE; wait 600; sel Gemini one; rzone tile sel; wait 300; menu Special prompt; wait 500; dump state; shot special"

# asks by conversation id (lower case): the tile's menu offers the questions waiting under that id
run m08-ask-id "log:Answer its questions (2)" \
  --after 1200 \
  --do "fakeset asks [{'sessionId':'c0ffee00-1111-2222-3333-444455556666','name':'Gemini one','rounds':[{'id':'r1','total':2,'answered':0}]}]; $M08_TILE; wait 700; dump m08; sel Gemini one; rzone tile sel; wait 300; dump zones"
