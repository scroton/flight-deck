# mac/tools/ci-runs/mfx1-toolrow.sh - fix-up 1, the sidebar's tool row (SidebarView.fitTools; the order is Settings > Tiles "Narrow sidebar").
# Sourced by ../ci-run.sh; uses its `run <name> <check> <driver args...>`. `dump mfx1` (FixupSteps.swift) prints one line:
#   toolrow settings=<0|1> inside=<0|1> order-ok=<0|1> some-hidden=<0|1> sidebar=<w> hidden=<keys>
# settings = `zone tool settings-btn` exists; inside = every shown tool's right edge is inside the sidebar; order-ok = what is
# hidden is exactly the first k of the hide order (send, move, drive, restart, groups, messages, bars, then Past, Elsewhere,
# New terminal, the palette button); `mfx1sidebar <w>` sets the sidebar's width.

mfx1_has() { # <run> <fixed text the log must contain> <what>
  l="$OUT/$1.png.log.txt"
  if [ -f "$l" ] && grep -q -F -- "$2" "$l"; then PASS=$((PASS + 1)); line="ok   $1: $3"; else FAILN=$((FAILN + 1)); line="FAIL $1: $3 (log lacks '$2')"; fi
  echo "$line"
  SUMMARY="$SUMMARY$line
"
}

# the default 340-point sidebar (1400 wide): Settings is there and whole, nothing sticks out
run mfx1-toolrow-340 "log:toolrow settings=1 inside=1 order-ok=1" \
  --after 1200 \
  --do "wait 500; dump zones; dump mfx1; shot wide"

# fix-up 3: with the compact tools (SF Symbols) every tool fits the default 340 points: nothing hidden, so no "..." button
run mfx1-toolrow-all "log:toolrow settings=1 inside=1 order-ok=1 some-hidden=0" \
  --after 1200 \
  --do "wait 500; dump zones; dump mfx1; shot all"
mfx1_has mfx1-toolrow-all "hidden=-" "at 340 points no tool is hidden"
mfx1_has mfx1-toolrow-all "zone tool settings-btn" "Settings is there"
if grep -q -F -- "zone tool more-btn" "$OUT/mfx1-toolrow-all.png.log.txt" 2>/dev/null; then
  FAILN=$((FAILN + 1)); echo "FAIL mfx1-toolrow-all: the \"...\" button shows while nothing is hidden"
else
  PASS=$((PASS + 1)); echo "ok   mfx1-toolrow-all: no \"...\" button while nothing is hidden"
fi

# a 900 x 700 window and the sidebar at its least: tools have gone, the first ones of the order, and Settings is still there;
# the "..." button shows and its menu has a row for the first one gone (send: "Send to several")
run mfx1-toolrow-narrow "log:toolrow settings=1 inside=1 order-ok=1 some-hidden=1" \
  --after 1200 \
  --do "size 900 700; wait 500; mfx1sidebar 220; wait 600; dump zones; dump mfx1; zone tool more-btn; wait 200; dump zones; shot narrow"
mfx1_has mfx1-toolrow-narrow "zone tool more-btn" "the \"...\" button is a zone while something is hidden"
mfx1_has mfx1-toolrow-narrow "zone menu-row" "its menu has rows"
mfx1_has mfx1-toolrow-narrow "label='Send to several'" "a hidden tool (Send) is a row of the \"...\" menu, by its full name"
