# mac/tools/ci-runs/m05-strip.sh - package M05, the selected tile's action strip (TileStrip.swift). Sourced by ../ci-run.sh.
# A test deck has Claude off, so the selected shell tile is turned into a "claude" one by the driver's faketile / fakeset
# (fields laid over every meta): account a1 with a session, and two accounts so there is somewhere to move it to.
# What a run cannot say with its one `log:` check is in the log beside the picture: a SHELL tile's strip has no tile-action
# sleep zone (the first dump below, before the fake), a Claude one has.
M05_FAKE="faketile kind 'claude'; faketile account 'a1'; faketile sessionId 's1'; fakeset accounts [{'id':'a1','label':'A1'},{'id':'a2','label':'A2'}]; wait 500"

# the strip: sleep for a Claude tile (the shell tile before the fake has only its close icon)
run m05-strip-sleep "log:zone tile-action" \
  --after 1200 \
  --do "zone new-shell; wait 1200; dump zones; $M05_FAKE; dump zones; shot strip"

# a click on the move button asks first, in the tile: the question's words are the confirm-text zone's label
run m05-confirm-text "log:Move this session to A2? This window closes and reopens there." \
  --after 1200 \
  --do "zone new-shell; wait 1200; $M05_FAKE; zone tile-action sel open:a2; wait 400; dump zones; shot confirm"

# Move sends the call (the test deck refuses it: the tile is a shell underneath) ...
run m05-move-call "log:call moveTile" \
  --after 1200 \
  --do "zone new-shell; wait 1200; $M05_FAKE; zone tile-action sel open:a2; wait 300; zone confirm-yes sel; wait 800; dump calls; dump screen; shot moved"

# ... and the refusal is written in the pane, in red
run m05-refused-red "log:pane-note" \
  --after 1200 \
  --do "zone new-shell; wait 1200; $M05_FAKE; zone tile-action sel open:a2; wait 300; zone confirm-yes sel; wait 800; dump calls; dump screen"

# Cancel closes the question without a call
run m05-confirm-cancel "log:zone tile-action" \
  --after 1200 \
  --do "zone new-shell; wait 1200; $M05_FAKE; zone tile-action sel open:a2; wait 300; zone confirm-no sel; wait 300; dump zones; dump calls"   # (the move asks; a refresh of a fresh tile does not)

# the pin button
run m05-pin "log:call pin" \
  --after 1200 \
  --do "zone new-shell; wait 1200; zone tile-pin sel; wait 500; dump calls"

# the messages / bars toggles in the tool row
run m05-toggles "log:toggle bars hidden=true" \
  --after 1200 \
  --do "zone tool msgs-btn; wait 200; zone tool bars-btn; wait 200; dump calls; shot toggled"

# the tile menu from the keyboard
run m05-menu-key "log:zone menu-row" \
  --after 1200 \
  --do "zone new-shell; wait 1200; key shift+F10; wait 300; dump zones"

# "New ... session in a new window" has a zone per account (not clicked: it would open a second window)
run m05-new-window "log:zone new-acct-window" \
  --after 1200 \
  --do "fakeset accounts [{'id':'a1','label':'A1'}]; wait 600; dump zones"
