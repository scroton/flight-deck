# M06 tile face (mac/tools/ci-runs/): the provider's tint, the effort tag, the bars, the link mark, the animation timer.
# Sourced by ../ci-run.sh; uses its `run <name> <check> <driver args...>`. The tiles are made up with the driver's addtile /
# fakesetting / fakeusage (mac/Tests/TESTDRIVER.md), so no Claude session is needed. `'` stands for `"` inside the JSON.

# a Gemini tile sits cool (#15181d), a Claude tile warm (#1c1613; 2026-12-17: AgentTone); the face's pieces include the M06 ones
run m06-tint "log:face f-agy kind=agy fill=#15181d" \
  --after 1200 \
  --do "addtile {'id':'f-cl','kind':'claude','title':'Claude one','account':'a1','status':'idle'}; addtile {'id':'f-agy','kind':'agy','title':'Gemini one','status':'idle','agyAccount':'g1'}; wait 600; dump face; dump zones; shot tint"   # (the first tile made is the selected one, whose fill is the lighter tint: the Gemini tile is second)

# ultracode: the tag pulses, so the one animation timer runs; animations off: no timer at all
run m06-anim-on "log:anim timer 1" \
  --after 1200 \
  --do "addtile {'id':'f-ul','kind':'claude','title':'Ultra','account':'a1','status':'idle','effort':'max','ultracode':true}; wait 900; dump anim; dump face; shot anim"
run m06-anim-off "log:anim timer 0" \
  --after 1200 \
  --do "fakesetting animations false; addtile {'id':'f-ul','kind':'claude','title':'Ultra','account':'a1','status':'idle','effort':'max','ultracode':true}; wait 900; dump anim; shot animoff"

# restart pending replaces the effort word; the link mark names the other side; the age's tip is a zone
run m06-marks "log:restart pending" \
  --after 1200 \
  --do "addtile {'id':'f-a','kind':'claude','title':'First','account':'a1','status':'idle','effort':'high','modelPending':true,'lastAt':1,'links':[{'other':'f-b','otherTitle':'Second'}]}; addtile {'id':'f-b','kind':'claude','title':'Second','account':'a1','status':'idle'}; wait 600; dump face; dump zones; shot marks"

# bars: session, week, Fable and context rows; the labels in countdown mode; the zone `tile-tip` of a bar says its percent
# the reset times are near ones, computed from the runner's own clock (macOS `date -v`; the driver has no clock of its own), so the
# labels read as a user sees them: "3h 00m", "2d" (fix-up 1: 2099 dates made "631660h", which ran over the bars)
BARS_S="$(date -u -v+3H +%Y-%m-%dT%H:%M:%SZ)"; BARS_W="$(date -u -v+2d +%Y-%m-%dT%H:%M:%SZ)"
run m06-bars "log:Fable (if applicable): 40%" \
  --after 1200 \
  --do "fakeusage a1 {'session':{'used':62,'resetsAt':'$BARS_S'},'week':{'used':18,'resetsAt':'$BARS_W'},'scoped':[{'model':'fable','used':40,'resetsAt':'$BARS_W'}]}; fakesetting barLabelMode 'countdown'; addtile {'id':'f-fb','kind':'claude','title':'Fable tile','account':'a1','status':'idle','model':'claude-fable-5','context':55}; wait 800; dump face; dump zones; shot bars"
