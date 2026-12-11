# mac/tools/ci-runs/m10-groups.sh - package M10, groups (Groups.swift). Sourced by ../ci-run.sh; uses its `run <name> <check> <driver args...>`.
# A test deck has Claude off: the tiles are made up with the driver's addtile, the group names with `fakeset groups [...]`
# (`'` stands for `"` inside the JSON). Two tiles are in group `a`, one is ungrouped, one is pinned; `beta` has no tile.
# `dump m10` (Groups.swift) prints the bars, each tile's section and whether its row is shown, the button's state, the open prompt.
# `m10prompt <text>` types into the inline prompt and presses Enter; `m10groupsmenu` builds the groups button's menu for `menu <row>`.
# (a sidebar wide enough that the groups button is not one of the tools the narrow rule hides: the runs click it)
M10_TILES="mfx1sidebar 640; wait 200; fakeset groups ['a','beta']; addtile {'id':'g-1','kind':'claude','title':'One','account':'a1','status':'idle','group':'a'}; addtile {'id':'g-2','kind':'claude','title':'Two','account':'a1','status':'idle','group':'a'}; addtile {'id':'g-3','kind':'claude','title':'Three','account':'a1','status':'idle'}; wait 700"
M10_PINNED="addtile {'id':'g-4','kind':'claude','title':'Four','account':'a1','status':'idle','pinned':true}"

# the plain list: no bars until the groups button is pressed
run m10-not-grouped "log:groups grouped=0 meta=a,beta bars=0" \
  --after 1200 \
  --do "$M10_TILES; dump m10; shot plain"

# the grouped view: a divider zone `divider a` (and the Windows kind `group a`) whose text is "a  (2)"
run m10-divider "log:label='a  (2)'" \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; dump zones; dump m10; shot grouped"

# the ungrouped tile has its own bar, and the button is lit
run m10-ungrouped-bar "log:group-bar ungrouped count=1 collapsed=0" \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; dump m10"
run m10-button-lit "log:groups-button on=1" \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; dump m10"

# a pinned tile sits under "pinned", first
run m10-pinned-first "log:group-bar pinned count=1 collapsed=0" \
  --after 1200 \
  --do "$M10_TILES; $M10_PINNED; wait 500; zone tool groups-btn; wait 400; dump m10"

# a click on the divider folds the group: its rows disappear; a second click brings them back
run m10-collapse "log:group-row g-1 section=a visible=0" \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; zone group a; wait 400; dump m10; dump zones; shot folded"
run m10-expand "log:group-row g-1 section=a visible=1" \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; zone divider a; wait 300; zone divider a; wait 400; dump m10"

# the tile menu: the groups, No group, New group..., and the halves (a 2x2 grid)
run m10-menu-no-group "log:label='No group'" \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; dump zones"
run m10-menu-new-group "log:label='New group" \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; dump zones"
run m10-menu-halves "log:label='Top half'" \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; dump zones"

# a group row of the menu sends setGroup with the group; New group... asks for the name and sends it
run m10-menu-set-group 'log:call setGroup ["g-3","beta"]' \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; menu beta; wait 400; dump calls"
run m10-menu-new-group-call 'log:call setGroup ["g-3","zeta"]' \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; menu New group; wait 300; dump m10; m10prompt zeta; wait 400; dump calls; dump m10"
run m10-menu-leave-group 'log:call setGroup ["g-1",null]' \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-1; wait 300; menu No group; wait 400; dump calls"

# the group bar's menu: Rename (a prompt, then setGroups with the new name) and Remove (setGroups without it)
run m10-bar-rename 'log:call setGroups [["c","beta"]]' \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; rzone group a; wait 300; menu Rename; wait 300; m10prompt c; wait 500; dump calls"
run m10-bar-remove 'log:call setGroups [["beta"]]' \
  --after 1200 \
  --do "$M10_TILES; zone tool groups-btn; wait 400; rzone group a; wait 300; menu Remove; wait 500; dump calls"

# the groups button's menu: the toggle, each group with its count (a submenu), New group...
run m10-groups-menu "log:label='Group the list'" \
  --after 1200 \
  --do "$M10_TILES; m10groupsmenu; wait 200; dump zones"
run m10-groups-menu-count "log:arg=a  (2)" \
  --after 1200 \
  --do "$M10_TILES; m10groupsmenu; wait 200; dump zones"
run m10-groups-menu-new 'log:call setGroups [["a","beta","gamma"]]' \
  --after 1200 \
  --do "$M10_TILES; m10groupsmenu; wait 200; menu New group; wait 300; m10prompt gamma; wait 500; dump calls"

# a half of the window from the menu
# (a made-up tile is not known to the deck, so the layout may drop it again: the check is the window's own note of what the row
# asked for - `dump calls` prints "place g-3 cells=[1, 2] now=[...]" - which only the row's action writes)
run m10-halves-place "log:place g-3 cells=[1, 2]" \
  --after 1200 \
  --do "$M10_TILES; rzone tile g-3; wait 300; menu Top half; wait 500; dump calls; dump layout"
