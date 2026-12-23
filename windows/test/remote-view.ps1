# windows/test/remote-view.ps1 — what a REMOTE draws and selects, checked: the exe as a desk of the FAKE deck
# (windows/web-test/fake-deck.js through asks.ps1: loopback, a made-up token, never the live deck, no Claude session).
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/remote-view.ps1 [-Only size,select,scroll,narrowbar,auxwin,heldpaste]
#   size    a tile another kind of screen sizes (sizeBy) is drawn at the pty's size, mirror or not; none sent
#           (windows/test/size-pty.txt; the home remote's "wrapped line far right", 2026-11-23)
#   select  a drag on the alternate screen goes on while the application scrolls by redrawing: the anchor follows,
#           rows that leave the pane are kept, the copy is exact or cut at a redraw it cannot match, and a drag past
#           the edge asks the application to scroll, throttled (windows/test/select-scroll.txt; 2026-11-24)
#   paste   text that is only a picture's path on THIS machine sends the file, not the path (Ctrl+V, a right click,
#           Shift+Insert); any other text stays text (2026-11-24); ONE picture file copied
#           as in Explorer goes the same way, other files send nothing (the office, 2026-11-24; the script is made here)
#   copy    a copy from a full-screen application leaves out its padding and does not run its rows together; a URL
#           cut by the edge stays whole (the user, hand test R2, 2026-11-24; the script is made here)
#   scroll  a view scrolled back keeps the same lines while output arrives, local-path twin in shell.ps1 scrolldrift
#           (windows/test/scroll-drift-lib.ps1; 2026-11-25)
#   pause   the pause mark drawn from the office deck's meta.pause: the pause glyph and "paused" while a PAUSE prompt went in (the deck's or
#           pasted by hand, read off the transcript there), gone once the session gets another prompt (2026-11-24)
#   memory  twelve busy tiles for two minutes (windows/test/soak.ps1 -Minutes 2): the text-run cache stays within two
#           generations, every terminal within its 10,000 lines of scroll-back (the home remote, 2026-11-24)
#   reconnect  the socket given up (the 60 s watchdog, forced: `ws silence`) and made again: ws.log's lines say why it closed, which client
#           and compression it came back with, how long it was down, and the tile count once the deck's state is back (windows/test/ws-reconnect.txt)
#   auxwin  the windows beside the first are remembered on this machine (config.json `remoteWindows`): kept across a
#           quit, back at the next start with their layout, forgotten when closed by hand (kept when the first window
#           follows within 2 minutes), not opened when their sessions are gone (2026-12-08; the scripts are made here)
#   restartpc  a remote desk's restart is the deck's on another computer: the strip, the confirm button, the tool
#           button and the palette say whose it is, with the computer's name when the deck sends one (meta.pc), and
#           how the desk itself is restarted (windows/test/restart-pc.txt; the user at home, 2026-12-23: he meant to
#           restart the desk and armed the office deck's restart). The local twin: shell.ps1 pausebusy
#   heldpaste  a remote nobody has been at for 30 minutes asks before it pastes more than one line: Enter pastes, Esc
#           or another key drops it, a second paste meanwhile is dropped; one line, or a paste a few seconds after
#           somebody came back, goes in as ever (2026-12-08; the script is made here)
# Needs node; lib/phone.js needs `ws` (a checkout's node_modules, or NODE_PATH). Exit 1 when a check fails.
param([string]$Only = '')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
New-Item -ItemType Directory -Force (Join-Path $root 'windows\test\out') | Out-Null
$script:pass = 0; $script:fail = @()
function Check([bool]$ok, [string]$what, [string]$detail = '') { if ($ok) { $script:pass++; "  ok   $what" } else { $script:fail += $what; "  FAIL $what $detail" } }
function Want([string]$n) { (-not $Only) -or (($Only -split ',') -contains $n) }
function Run-Script([string]$name, [string]$script) {
  $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'asks.ps1') -Name $name -Script (Join-Path $PSScriptRoot $script) -NoAsks -Shot 2>&1 | ForEach-Object { "$_" }
  $log = Join-Path $root "windows\test\out\n-$name.png.log.txt"
  $lines = if (Test-Path $log) { @(Get-Content $log -Encoding UTF8) } else { @() }
  @{ out = $o; log = $lines; exit0 = [bool]($o | Where-Object { $_ -match '^exit 0 ' }); clean = [bool]($o | Where-Object { $_ -match '\(clean\)$' }) }
}
function Lines($r, [string]$re) { @($r.log | Where-Object { $_ -match $re }) }

if (Want 'size') {
  '== size: drawn at the pty''s size when another screen drives (mirror or not)'
  $r = Run-Script 'rv-size' 'size-pty.txt'
  $d = Lines $r '^drive tile t1 '
  $d | ForEach-Object { "    | $_" }
  Check $r.exit0 'the run ended cleanly'
  Check ($d.Count -eq 5) 'five drive dumps' "$($d.Count)"
  if ($d.Count -eq 5) {
    Check ($d[0] -match 'sizeBy - .* draws (\d+)x(\d+)') 'a deck that says no sizeBy: fitted to the pane, as before'
    $own = if ($d[0] -match 'draws (\d+x\d+)') { $Matches[1] } else { '?' }
    Check ($d[1] -match 'sizeBy "office" mirror null pty \{"cols":100,"rows":30\} draws 100x30') 'sizeBy office, no mirror: drawn at the pty''s 100x30'
    Check ($d[2] -match 'pty \{"cols":120,"rows":40\} draws 120x40') 'the pty grows to 120x40: the pane follows'
    Check ($d[3] -match "sizeBy `"remote`" .* draws $own") "sizeBy remote: this window drives again, fitted to its pane ($own)"
    Check ($d[4] -match 'sizeBy "phone" mirror \{"cols":60,"rows":20\} .* draws 60x20') 'a mirror still wins (the phone drives)'
  }
  $sent = Lines $r '^resize t1 '
  Check (@($sent | Where-Object { $_ -match '^resize t1 (100x30|120x40)\b' }).Count -eq 0) 'no size of the pty''s is ever sent back (none while another screen drives)'
  Check (@($sent | Where-Object { $_ -match 'reassert: the pty is 120x40' }).Count -eq 1) 'driving again: its own size is said at once (reassert)'
  Check ((Lines $r '^pty size t1 100x30 \(sized by office').Count -eq 1) 'the log says why (pty size ... sized by office)'
  Check $r.clean 'nothing left behind'
}

if (Want 'select') {
  '== select: a drag on the alternate screen while the application scrolls by redrawing'
  # select-scroll.txt: 48 rows, rows 0-41 "L<nnn> transcript line" (frame k shows L(k+1)..), a 6-row footer kept in
  # its own scroll region (the fake deck's once-a-second "tick" lands there, as a status line would). Scenes, each
  # ended by `dump grid`: A drag down while the app scrolls 3, 9, 8 rows; B rows come back; C a clear; D the anchor's
  # row rewritten in place; E drag up while the app scrolls up 15; F past the bottom edge, near then far; G an app
  # that does not take the wheel.
  $r = Run-Script 'rv-select' 'select-scroll.txt'
  $raw = ($r.log -join "`n")
  $nl = "`r`n"
  $rows = { param($a, $b) (($a..$b) | ForEach-Object { 'L{0:D3} transcript line' -f $_ }) -join $nl }
  $clips = @([regex]::Matches($raw, "(?s)clipboard '(.*?)'\n+(?=grid )") | ForEach-Object { $_.Groups[1].Value -replace "`n", $nl -replace "`r`r", "`r" })
  Check $r.exit0 'the run ended cleanly'
  $grid = @(); for ($i = 0; $i -lt $r.log.Count; $i++) { if ($r.log[$i] -match '^grid \d') { $grid += $i } }
  Check ($grid.Count -eq 9) 'nine scenes ran (grid markers)' "$($grid.Count)"
  # A
  Check ($raw -match 'drag follows: anchor on screen, row 7, 0 rows kept') 'A: the app scrolls 3 rows - the anchor follows its row (10 -> 7)'
  Check ($raw -match 'drag follows: anchor kept above, junction row 0, 2 rows kept') 'A: it scrolls 9 more - the anchor''s row leaves the top, it and the row after it are kept'
  Check ($raw -match 'drag follows: anchor kept above, junction row 0, 10 rows kept') 'A: 8 more - every row that leaves is kept (10)'
  Check ($raw -match 'drag ended past the screen: 10 rows kept, 350 chars held') 'A: the release holds the text (kept rows + the screen''s, 350 chars)'
  Check ($clips.Count -ge 1 -and $clips[0] -ceq (& $rows 11 26)) 'A: copied EXACTLY L011..L026 (kept rows, then the screen up to the head)' $(if ($clips.Count) { "got $($clips[0].Length) chars" })
  # B
  Check ($raw -match '(?s)drag follows: anchor kept above, junction row 0, 2 rows kept\ndrag follows: anchor on screen, row 10, 0 rows kept') 'B: the rows come back and match the kept ones - the anchor is on screen again (row 10)'
  Check ($raw -match "selection 0,10 - 40,15 \(top line 0\) '$([regex]::Escape(((& $rows 11 16) -replace "`r", '')))'") 'B: the selection is L011..L016, as if it had never left'
  # C, D
  Check ($raw -match 'drag cut at the redraw: 196 chars as it stood') 'C: a clear it cannot match CUTS the drag (no guess)'
  Check ($raw -match 'drag ended cut: copied 196 chars') 'C: the release copies what was selected before the clear, and says so'
  Check ($clips.Count -ge 2 -and $clips[1] -ceq (& $rows 11 19)) 'C: copied EXACTLY L011..L019 (the selection as it stood)'
  Check ($raw -match 'drag cut at the redraw: 130 chars as it stood') 'D: the anchor''s row rewritten in place cuts it too'
  # E
  Check ($raw -match 'drag follows: anchor kept below, junction row 41, 4 rows kept') 'E: dragging up while the app scrolls up 15 - the anchor leaves the bottom of the moving block (not the footer)'
  Check ($raw -match 'drag ended past the screen: 4 rows kept, 880 chars held') 'E: the release holds 880 chars'
  Check ($clips.Count -ge 3 -and $clips[2] -ceq ((& $rows 11 50) + $nl)) 'E: copied EXACTLY L011..L050 + the anchor''s row up to its column (empty)'
  # F, G: past the edge
  $asked = { param($a, $b) @($r.log[($a + 1)..($b - 1)] | Where-Object { $_ -match '^drag past the bottom: the application asked to scroll' }).Count }
  if ($grid.Count -eq 9) {
    $near = & $asked $grid[5] $grid[6]; $far = & $asked $grid[6] $grid[7]
    "    past the bottom: just past (1 line a tick) $near reports in 600 ms, far past (15 a tick) $far"
    Check ($near -ge 2 -and $near -le 6) 'F: just past the edge - about one wheel report every 3 ticks (2..6 in 600 ms)' "$near"
    Check ($far -ge 8 -and $far -le 14 -and $far -gt $near) 'F: far past - at most one a tick (8..14 in 600 ms), more than near' "$far"
    $relF = -1; for ($i = $grid[7]; $i -lt $grid[8]; $i++) { if ($r.log[$i] -match '^copy on select') { $relF = $i; break } }
    Check ($relF -gt 0 -and (& $asked $relF $grid[8]) -eq 0) 'G: an application that does not take the wheel is asked nothing (no report, no arrow key)'
  }
  $reports = @($r.log | Where-Object { $_ -match '^wheel report t1 ' })
  Check ($reports.Count -gt 0 -and @($reports | Where-Object { $_ -notmatch '^wheel report t1 \\e\[<65;\d+;48M$' }).Count -eq 0) 'every report is ONE SGR wheel-down at the bottom row (nothing else is sent)'
  Check (-not ($r.log | Where-Object { $_ -match '^(input|click report)' -and $_ -notmatch 'click report t1' })) 'no keys were typed into the session'
  Check $r.clean 'nothing left behind'
}

if (Want 'paste') {
  '== paste: a picture''s path on this machine sends the picture'
  # Files made here (windows/test/out/paste-path): a png, a jpeg whose name has spaces (pasted in quotes, as a macro
  # may), a bmp (not a type the deck takes). The script names them by full path; a path with \r or \n in it (the
  # script's own escapes) is written with forward slashes, which the remote takes too.
  $dir = Join-Path $root 'windows\test\out\paste-path'; New-Item -ItemType Directory -Force $dir | Out-Null
  $png = Join-Path $dir 'shot.png'; $jpg = Join-Path $dir 'my shot 2.JPG'; $bmp = Join-Path $dir 'old.bmp'
  [IO.File]::WriteAllBytes($png, [byte[]](@(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) + @(0x70) * 2992))
  [IO.File]::WriteAllBytes($jpg, [byte[]](@(0xFF, 0xD8, 0xFF, 0xE0) + @(0x6A) * 1196))
  [IO.File]::WriteAllBytes($bmp, [byte[]](@(0x42, 0x4D) + @(0x62) * 498))
  $full = Join-Path $dir 'full.png'   # 4242 bytes: the fake deck refuses a picture of that size ("the disk is full")
  [IO.File]::WriteAllBytes($full, [byte[]](@(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) + @(0x66) * 4234))
  $p = { param($f) if ($f -match '\\[rn]') { $f -replace '\\', '/' } else { $f } }
  $none = (& $p (Join-Path $dir 'gone.png'))
  $steps = @(
    'wait 900; tap f6; wait 300; click 700 400; wait 300; feed \e[?2004h; wait 100;',
    "clip $(& $p $png); tap ctrl+V; wait 1500;",
    "clip `"$(& $p $jpg)`"; rclick 700 400; wait 1500;",
    "clip $(& $p $png)\r\n; tap shift+ins; wait 1500;",
    "clip $none; tap ctrl+V; wait 300;",
    "clip $(& $p $bmp); tap ctrl+V; wait 300;",
    "clip see $(& $p $png) please; tap ctrl+V; wait 300;",
    "clipfile $png; tap ctrl+V; wait 1500;",
    "clipfile $jpg; rclick 700 400; wait 1500; dump state;",
    "clipfile $bmp; tap ctrl+V; wait 300;",
    "clipfile $png|$jpg; tap ctrl+V; wait 300;",
    "clipimg 0; tap ctrl+V; wait 300;",
    "clip $(& $p $full); tap ctrl+V; wait 1500; dump state")
  $script = Join-Path $PSScriptRoot 'out\paste-path.txt'
  [IO.File]::WriteAllText($script, ($steps -join "`r`n") + "`r`n")
  $r = Run-Script 'rv-paste' 'out\paste-path.txt'
  $inputs = @($r.log | Where-Object { $_ -match '^input t1 ' })
  $inputs | ForEach-Object { "    | $_" }
  Check $r.exit0 'the run ended cleanly'
  Check ((Lines $r '^paste: the text is a picture''s path on this machine \(shot\.png\)').Count -eq 2) 'Ctrl+V and Shift+Insert (a trailing new line too): the png''s path is taken for the picture'
  Check ((Lines $r '^paste: the text is a picture''s path on this machine \(my shot 2\.JPG\)').Count -eq 1) 'a right click: the quoted jpeg path with spaces, any case'
  Check ((Lines $r '^paste: the copied file is a picture on this machine \(shot\.png\)').Count -eq 1) 'a png FILE copied as in Explorer, Ctrl+V: the picture goes'
  Check ((Lines $r '^paste: the copied file is a picture on this machine \(my shot 2\.JPG\)').Count -eq 1) 'a jpeg file copied, a right click: the picture goes'
  Check ((Lines $r '^paste: 1 copied file\(s\), not one picture file: nothing sent').Count -eq 1) 'a bmp file copied: nothing sent (the note says what can be)'
  Check ((Lines $r '^paste: 2 copied file\(s\), not one picture file: nothing sent').Count -eq 1) 'two files copied: nothing sent'
  Check ((Lines $r '^paste: no text on this machine''s clipboard, nothing sent \(remote\)').Count -eq 1) 'an empty clipboard: nothing to paste, as before'
  Check ((Lines $r '^paste: a picture \(3000 bytes, image/png\) sent to the deck').Count -eq 3) 'the png''s own 3000 bytes go to the deck, as image/png (two pastes of its path, one of the file)'
  Check ((Lines $r '^paste: a picture \(1200 bytes, image/jpeg\) sent to the deck').Count -eq 2) 'the jpeg''s 1200 bytes go as image/jpeg (its path, its file)'
  Check ((Lines $r '^paste: the deck saved it as C:\\fake\\paste\\pasted-3000\.png; that path pasted').Count -eq 3 -and (Lines $r '^paste: the deck saved it as C:\\fake\\paste\\pasted-1200\.jpg; that path pasted').Count -eq 2) 'the deck''s saved paths are what is pasted'
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\e\[200~C:\\fake\\paste\\pasted-(3000\.png|1200\.jpg)\\e\[201~$' }).Count -eq 5) 'each as one bracketed paste of the deck''s path'
  Check (@($inputs | Where-Object { $_ -match 'shot\.png|my shot 2' -and $_ -notmatch 'see .*please' }).Count -eq 0) 'this machine''s own path is never sent as text'
  Check (@($inputs | Where-Object { $_ -match 'gone\.png' }).Count -eq 1) 'a path to no file stays text'
  Check (@($inputs | Where-Object { $_ -match 'old\.bmp' }).Count -eq 1) 'a type the deck does not take (bmp) stays text'
  Check (@($inputs | Where-Object { $_ -match 'see .*shot\.png please' }).Count -eq 1) 'a sentence with a path in it stays text'
  Check ((Lines $r '^call pasteImage ').Count -eq 6) 'six pictures asked of the deck, no more (the last one the deck refuses)'
  # A7 (the browser desk's notes, 20-terminals.js deskPastePicture): "Picture pasted" once the path went in; "The picture was not taken: <why>"
  Check ((Lines $r "^paste: the deck saved it as .*; that path pasted \(note 'Picture pasted'\)").Count -eq 5) 'each picture the deck took says "Picture pasted"'
  Check ((Lines $r "renaming .*note 'Picture pasted'").Count -ge 1) 'the note is on the pane after a picture went'
  Check ((Lines $r "^paste: the picture was refused: the disk is full .*\(note 'The picture was not taken: the disk is full").Count -eq 1) 'a picture the deck refuses: "The picture was not taken: <why>"'
  Check ((Lines $r "note 'The picture was not taken: the disk is full").Count -ge 2) 'that note is on the pane'
  Check (@($inputs | Where-Object { $_ -match 'full\.png|pasted-4242' }).Count -eq 0) 'nothing is typed for the refused picture'
  Check $r.clean 'nothing left behind'
}

if (Want 'copy') {
  '== copy: a copy from a full-screen application, tidied'
  # Claude Code's way on the alternate screen, in the fake deck's 126 columns: rows padded with WRITTEN spaces to the
  # edge and the next row written straight on (the terminal marks it wrapped), a blank row of spaces, a URL longer
  # than the row. The fake deck's ticks land in a footer region (rows 43-48). A drag from row 0 to row 5, released:
  # copy-on-select puts it on the test's clipboard.
  $W = 126
  $pad = { param($s) $s + (' ' * ($W - $s.Length)) }
  $url = 'https://example.com/' + ('a' * ($W - 20)) + '/end'
  $body = (& $pad '  Here is the plan:') + (& $pad '  - press Ctrl+V in') + (& $pad '    my tile.') + (' ' * $W) + $url
  $steps = @(
    "wait 900; tap f6; wait 300; click 700 400; wait 300; feed \e[?1049h\e[43\s48r\e[H$body\e[48\s1H; wait 200;",
    'down 352 31; move 400 121; up 400 121; wait 300; dump clipboard; dump grid')
  [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'out\copy-tidy.txt'), ($steps -join "`r`n") + "`r`n")
  $r = Run-Script 'rv-copy' 'out\copy-tidy.txt'
  $raw = ($r.log -join "`n")
  $nl = "`r`n"
  $clips = @([regex]::Matches($raw, "(?s)clipboard '(.*?)'\n+(?=grid )") | ForEach-Object { $_.Groups[1].Value -replace "`n", $nl -replace "`r`r", "`r" })
  $want = @('  Here is the plan:', '  - press Ctrl+V in', '    my tile.', '', $url) -join $nl
  Check $r.exit0 'the run ended cleanly'
  Check ($clips.Count -eq 1) 'one copy made (copy on select)' "$($clips.Count)"
  if ($clips.Count) {
    ($clips[0] -split "`r`n") | ForEach-Object { "    | [$_]" }
    Check (-not ($clips[0] -split "`r`n" | Where-Object { $_ -match ' $' })) 'no line ends in the padding'
    Check ($clips[0] -cmatch "Ctrl\+V in`r`n    my tile\.") 'a row padded to the edge ends its line (not "in      my tile.")'
    Check ($clips[0] -cmatch "my tile\.`r`n`r`nhttps://") 'the blank row is an empty line'
    Check ($clips[0].Contains($url)) 'the URL cut by the edge is whole'
    Check ($clips[0] -ceq $want) 'the copy is EXACTLY the five lines as the application drew them' "got $($clips[0].Length) chars, want $($want.Length)"
  }
  Check $r.clean 'nothing left behind'
}

if (Want 'scroll') {
  '== scroll: a view scrolled back keeps the same lines while output arrives (xterm.js does; the C++ view drifted, 2026-11-25)'
  . (Join-Path $PSScriptRoot 'scroll-drift-lib.ps1')
  [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'out\scroll-drift.txt'), (New-ScrollDriftScript 'wait 900; tap f6; wait 300; click 700 400; wait 300') + "`r`n")
  $r = Run-Script 'rv-scroll' 'out\scroll-drift.txt'
  Check $r.exit0 'the run ended cleanly'
  foreach ($c in (Get-ScrollDriftChecks $r.log)) { Check $c.ok "scroll: $($c.what)" $c.detail }
  Check $r.clean 'nothing left behind'
}

if (Want 'pause') {
  '== pause: the pause mark, as the office deck''s meta says it (lib/pause.js view; drawn, never worked out here)'
  $r = Run-Script 'rv-pause' 'pause-mark.txt'
  $a = Lines $r '^aud tile t1 '
  $a | ForEach-Object { "    | $_" }
  $g = [string][char]0x2016
  Check $r.exit0 'the run ended cleanly'
  Check ($a.Count -eq 4) 'four dumps' "$($a.Count)"
  if ($a.Count -eq 4) {
    Check ($a[0] -match "pause - words ''$") 'no pause in the meta: nothing drawn'
    Check ($a[1] -match ('"by":"prompt"[^\n]* words ''' + [regex]::Escape($g + ' paused') + "'$")) ('a PAUSE seen in the office session: "' + $g + ' paused"')
    Check ($a[2] -match ("words '" + [regex]::Escape($g + ' pausing until restart') + "'$")) 'the deck''s own Pause until restart: its words'
    Check ($a[3] -match "pause - words ''$") 'another prompt there (the meta drops it): gone'
  }
  Check $r.clean 'nothing left behind'
}

if (Want 'narrowbar') {
  '== narrowbar: the same sidebar on a remote desk: a narrow window moves icons into "...", never squeezes them'
  $publicEdition = (Get-Content (Join-Path $root 'core\deck\edition.hpp') -Raw) -match 'constexpr bool kPublic = true'   # no move-all there: the menu's first entry is the drive button's
  $r = Run-Script 'rv-narrowbar' 'narrowbar-remote.txt'
  $raw = ($r.log -join "`n")
  $parts = $raw -split '(?m)^zone tool collapse '                   # [0] before; [1] the wide row's zones, [2] the narrow row's
  $rowOf = { param($t) $h = @{}; foreach ($m in [regex]::Matches($t, '(?m)^zone tool (\S+) \[(-?[\d.]+),(-?[\d.]+) ([\d.]+)x([\d.]+)\]')) { $h[$m.Groups[1].Value] = @([double]$m.Groups[2].Value, [double]$m.Groups[4].Value) }; $h }
  Check $r.exit0 'the run ended cleanly'
  Check ($parts.Count -ge 3) 'the row was dumped wide and narrow' "$($parts.Count)"
  if ($parts.Count -ge 3) {
    $wide = & $rowOf ('zone tool collapse ' + ($parts[1] -split '(?m)^sidebar ')[0]); $narrow = & $rowOf ('zone tool collapse ' + $parts[2])
    $icons = @($narrow.Keys | Where-Object { $_ -match '-btn$' -and $_ -ne 'settings-btn' })
    Check (-not $wide.ContainsKey('tools-more')) 'wide: no "..." button'
    Check ($narrow.ContainsKey('tools-more') -and $narrow.ContainsKey('settings-btn') -and $narrow.ContainsKey('collapse') -and $narrow['collapse'][1] -lt 30) 'narrow: the clock is gone, "..." and settings are there'
    $v = @($narrow.GetEnumerator() | Sort-Object { $_.Value[0] }); $bad = 0; for ($i = 1; $i -lt $v.Count; $i++) { if ($v[$i].Value[0] -lt $v[$i - 1].Value[0] + $v[$i - 1].Value[1] - 0.01) { $bad++ } }
    Check ($bad -eq 0 -and @($narrow.GetEnumerator() | Where-Object { $_.Key -ne 'collapse' -and $_.Value[1] -lt 26 }).Count -eq 0) 'narrow: no overlap, every icon at its natural 26px'
    Check ($icons.Count -lt @($wide.Keys | Where-Object { $_ -match '-btn$' -and $_ -ne 'settings-btn' }).Count) 'narrow: fewer icons than wide (the rest are in the menu)'
  }
  Check ($raw -match '(?m)^ctx \[' -and $raw -match $(if ($publicEdition) { '(?m)^  Who drives the size ' } else { '(?m)^  Move sessions ' })) 'the "..." menu lists the hidden icons by their short names'
  Check $r.clean 'nothing left behind'
}

if (Want 'reconnect') {
  '== reconnect: a drop and the reconnect leave their lines (ws.log and the test log)'
  $r = Run-Script 'rv-reconnect' 'ws-reconnect.txt'
  $w = Lines $r '^ws (closed|reconnected|attempt)|^ws: the deck''s state is back'
  $w | ForEach-Object { "    | $_" }
  Check $r.exit0 'the run ended cleanly'
  Check ((Lines $r '^ws open: ').Count -eq 1) 'the first open is said once (the old line)'
  Check ((Lines $r '^ws closed: nothing heard for 60 s \(watchdog\); it had been open \d+ s$').Count -eq 1) 'the drop is one line: why it closed, how long it had been open'
  Check ((Lines $r '^ws reconnected: raw.*permessage-deflate.*, down \d+\.\d s, \d+ failed attempts$').Count -eq 1) 'the reconnect says the client, the compression and how long it was down'
  Check ((Lines $r '^ws: the deck''s state is back, 1 tile, \d+ ms after the socket opened$').Count -eq 1) 'then one line when the deck''s state is back, with the tile count'
  $i = @($r.log | ForEach-Object { if ($_ -match '^ws closed:') { 'c' } elseif ($_ -match '^ws reconnected:') { 'r' } elseif ($_ -match '^ws: the deck''s state is back') { 's' } }) -join ''
  Check ($i -eq 'crs') 'in that order, nothing repeated' $i
  Check ((Lines $r '^ws connections 1 ').Count -eq 2) 'one connection before and after (no leaked socket)'
  Check $r.clean 'nothing left behind'
}

if (Want 'restartpc') {
  '== restartpc: on a remote desk every place that offers the restart says whose deck it restarts'
  $r = Run-Script 'rv-restartpc' 'restart-pc.txt'
  $w = Lines $r '^restart words '; $t = Lines $r '^tip (tool restart-btn|restart now) '
  $w | ForEach-Object { "    | $_" }; $t | ForEach-Object { "    | $_" }
  Check $r.exit0 'the run ended cleanly'
  Check ($w.Count -eq 3) 'three dumps of the words' "$($w.Count)"
  if ($w.Count -eq 3) {
    Check ($w[0] -eq "restart words where 'This restarts the deck this desk shows, not this desk.' stop 'Stop 3 there and restart' self 'This desk alone: close it and open it again.'") 'a deck that sends no name: "the deck this desk shows, not this desk", the confirm button says "there", and a line says how the desk itself is restarted'
    Check ($w[1] -eq "restart words where 'This restarts the deck on OFFICE-PC, not this desk.' stop 'Stop 3 on OFFICE-PC and restart' self 'This desk alone: close it and open it again.'") 'a deck that sends its computer''s name: the strip and the confirm button name it'
    Check ($w[2] -match "^restart words where 'This restarts the deck on A-COMPUTER-WITH-A-NAME-M\S, not this desk\.' stop 'Stop 3 on A-COMPUTER-WITH-A-NAME-M\S and restart'") 'a name longer than 24 characters is cut'
  }
  Check (@($t | Where-Object { $_ -match "^tip tool restart-btn 'Restart of the deck this desk shows armed: " }).Count -eq 1) 'the tool button''s tip, armed, no name'
  Check (@($t | Where-Object { $_ -match "^tip tool restart-btn 'Restart of the deck on OFFICE-PC armed: " }).Count -eq 1) 'the tool button''s tip, armed, named'
  Check (@($t | Where-Object { $_ -match "^tip restart now 'This restarts the deck on OFFICE-PC, not this desk\.'" }).Count -eq 1) 'the Now button''s tip says whose restart it is'
  Check (@($t | Where-Object { $_ -match "^tip tool restart-btn 'Restart the deck on A-COMPUTER-WITH-A-NAME-M\S when every session is quiet\. Not this desk: to restart this desk, close it and open it again\.'" }).Count -eq 1) 'not armed: the tool button''s tip says it is not this desk''s restart, and how the desk is restarted'
  Check (@(Lines $r 'call restartNow').Count -eq 0) 'restartNow is never called (one click on Now only asks)'
}

if (Want 'heldpaste') {
  '== heldpaste: a remote nobody has been at asks before it pastes more than one line'
  # `idle 45` = as if nothing had been pressed in this exe's windows for 45 minutes, the next input beginning now.
  $steps = @(
    'wait 900; tap f6; wait 300; click 700 400; wait 300; feed \e[?2004h; wait 100;',
    'clip one line only; tap ctrl+V; wait 300;',
    'clip first\r\nsecond\r\nthird; tap ctrl+V; wait 300;',
    'idle 45; clip alpha\r\nbeta\r\ngamma; tap ctrl+V; wait 300; shot rv-heldpaste-asked;',
    'clip \r\n; tap ctrl+V; wait 200;',
    'key enter; wait 300;',
    'idle 45; clip one\r\ntwo; rclick 700 400; wait 300; key esc; wait 300;',
    'idle 45; clip uno\r\ndos; tap shift+ins; wait 200; key right; wait 300;',
    'idle 45; clip single line after quiet; tap ctrl+V; wait 300;',
    'idle 45; click 700 400; wait 3300; clip later\r\npaste; tap ctrl+V; wait 300')
  $script = Join-Path $PSScriptRoot 'out\held-paste.txt'
  [IO.File]::WriteAllText($script, ($steps -join "`r`n") + "`r`n")
  $r = Run-Script 'rv-heldpaste' 'out\held-paste.txt'
  $raw = ($r.log -join "`n")
  $inputs = @($r.log | Where-Object { $_ -match '^input t1 ' })
  (Lines $r '^(paste: |input t1 |idle: )') | ForEach-Object { "    | $_" }
  Check $r.exit0 'the run ended cleanly'
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\e\[200~one line only\\e\[201~$' }).Count -eq 1) 'somebody is here, one line: pasted at once'
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\e\[200~first\\x0dsecond\\x0dthird\\e\[201~$' }).Count -eq 1) 'somebody is here, three lines: pasted at once, as ever'
  $held = Lines $r '^paste: held - \d+ lines \(\d+ characters\) for "Bug queue" after 45 minutes without a key or a click here; Enter pastes, Esc drops$'
  Check ($held.Count -eq 3) 'nobody for 45 minutes, then more than one line by Ctrl+V, a right click, Shift+Insert: held each time, and said' "$($held.Count)"
  Check ($held.Count -ge 1 -and $held[0] -match 'held - 3 lines \(18 characters\)') 'the line says how much, never what'
  Check ($raw -notmatch 'paste: held[^\n]*(alpha|one|uno)') 'no word of the text in the log line'
  Check ((Lines $r '^paste: another paste while one waits for its answer: dropped$').Count -eq 1) 'a second paste while it waits (a macro''s own newline) is dropped'
  $i1 = [array]::IndexOf($r.log, 'paste: the held paste went in (Enter)'); $i2 = -1; for ($k = 0; $k -lt $r.log.Count; $k++) { if ($r.log[$k] -match '^input t1 \\e\[200~alpha\\x0dbeta\\x0dgamma\\e\[201~$') { $i2 = $k } }
  Check ($i1 -ge 0 -and $i2 -gt $i1 -and @($inputs | Where-Object { $_ -match 'alpha' }).Count -eq 1) 'Enter: the held paste goes in then, once, bracketed' "$i1 $i2"
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\x0d$' }).Count -eq 0) '... and that Enter is the answer: no Enter reaches the session'
  Check ((Lines $r '^paste: the held paste was dropped \(Esc\)$').Count -eq 1 -and @($inputs | Where-Object { $_ -match 'one\\x0dtwo' }).Count -eq 0 -and @($inputs | Where-Object { $_ -match '^input t1 \\e$' }).Count -eq 0) 'Esc drops it: nothing pasted, and the Esc goes nowhere'
  Check ((Lines $r '^paste: the held paste was dropped \(another key\)$').Count -eq 1 -and @($inputs | Where-Object { $_ -match 'uno' }).Count -eq 0 -and @($inputs | Where-Object { $_ -match '^input t1 \\e\[C$|^input t1 \\eOC$' }).Count -eq 1) 'another key drops it too, and that key is typed as usual'
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\e\[200~single line after quiet\\e\[201~$' }).Count -eq 1) 'one line after 45 quiet minutes: never asked'
  Check (@($inputs | Where-Object { $_ -match '^input t1 \\e\[200~later\\x0dpaste\\e\[201~$' }).Count -eq 1) 'somebody came back, and pasted 3 seconds later: not asked'
  Check $r.clean 'nothing left behind'
}

if (Want 'auxwin') {
  '== auxwin: a remote''s other windows are remembered on this machine and come back at the next start'
  # The exe as a desk of the fake deck, six runs over ONE state folder (asks.ps1 -State: config.json is kept and saved).
  $auxSt = Join-Path $env:TEMP ("cdn-auxwin-" + [guid]::NewGuid().ToString('N').Substring(0, 10))
  $auxDo = "$auxSt-steps"
  New-Item -ItemType Directory -Force $auxSt, $auxDo | Out-Null
  $auxKey = '127.0.0.1:8796'
  function Run-Aux([string]$name, [string]$steps) {
    $f = Join-Path $auxDo "$name.txt"; [IO.File]::WriteAllText($f, $steps)
    $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'asks.ps1') -Name $name -Script $f -NoAsks -Shot -State $auxSt 2>&1 | ForEach-Object { "$_" }
    $log = Join-Path $root "windows\test\out\n-$name.png.log.txt"
    $lines = if (Test-Path $log) { @(Get-Content $log -Encoding UTF8) } else { @() }
    @{ out = $o; log = $lines; exit0 = [bool]($o | Where-Object { $_ -match '^exit 0 ' }); clean = [bool]($o | Where-Object { $_ -match '\(clean\)$' }) }
  }
  # what config.json holds for this deck: the windows' layouts, and the first window's own layout
  function Aux-Kept {
    $c = Get-Content (Join-Path $auxSt 'config.json') -Raw | ConvertFrom-Json
    $w = @(if ($c.PSObject.Properties['remoteWindows'] -and $c.remoteWindows.PSObject.Properties[$auxKey]) { $c.remoteWindows.$auxKey })   # (@(): PS 5.1 hands back a one-window list as the window itself)
    $own = if ($c.PSObject.Properties['layouts'] -and $c.layouts.PSObject.Properties[$auxKey]) { ($c.layouts.$auxKey | ConvertTo-Json -Compress -Depth 5) } else { '-' }
    @{ windows = $w; layouts = @($w | ForEach-Object { $_.layout | ConvertTo-Json -Compress -Depth 5 }); own = $own }
  }
  $open = 'wait 900; click 700 400; wait 300; tap alt+1; wait 500; dump layout; rzone tile sel; wait 200; menu Open in a new window; wait 1500; dump windows'

  $r = Run-Aux 'rv-aux-open' $open
  (Lines $r '^(window opened|remote windows kept|own layout kept|window w|windows \d)') | ForEach-Object { "    | $_" }
  Check $r.exit0 'opened: the run ended cleanly'
  Check ((Lines $r '^layout \{"t1":\[').Count -ge 1) 'the tile was placed in the first window'
  Check ((Lines $r '^window opened \(remote, shared socket\): holding t1, 2 remote windows').Count -eq 1) 'the tile goes to a second window'
  Check ((Lines $r '^remote windows kept \[\{"bounds":\{.*\},"layout":\{"t1":\[[\d,]+\]\},"selected":"t1"\}\]$').Count -ge 1) 'the second window is written down at once: its place, its layout, its selected tile'
  $k = Aux-Kept
  Check ($k.windows.Count -eq 1 -and $k.layouts[0] -match '^\{"t1":\[[\d,]+\]\}$') 'after the quit config.json still has it (every window going at once forgets nothing)' "$($k.layouts -join ' ')"
  Check ($k.own -notmatch 't1') 'the first window''s own kept layout no longer has the tile' $k.own
  Check $r.clean 'nothing left behind'

  $r = Run-Aux 'rv-aux-back' 'wait 1500; dump windows'
  (Lines $r '^(window restored|window not restored|remote windows kept|own layout restored|window w|windows \d|share: window)') | ForEach-Object { "    | $_" }
  Check $r.exit0 'next start: the run ended cleanly'
  Check ((Lines $r '^window restored \(remote\): layout \{"t1":\[[\d,]+\]\}, 2 remote windows$').Count -eq 1) 'the second window comes back with its layout'
  Check ((Lines $r '^windows 2 ').Count -eq 1) 'two windows'
  Check ((Lines $r '^window w\d+ inited 1 \S+ selected t1 layout \{"t1":\[[\d,]+\]\} shown \[t1\]').Count -eq 1) 'it shows the tile, selected'
  Check ((Lines $r '^window w\d+ primary inited 1 \S+ selected \S* layout \{\} shown \[\]').Count -eq 1) 'the first window neither holds nor shows it (as before the quit)'
  Check ((Lines $r '^share: window 1 joined the shared socket').Count -eq 1) 'it joined the first window''s socket (one desk for the deck)'
  $k = Aux-Kept
  Check ($k.windows.Count -eq 1) 'and it is still remembered after this quit' "$($k.windows.Count)"

  $r = Run-Aux 'rv-aux-closed' 'wait 1500; win 1 close; wait 800; dump windows'
  (Lines $r '^(window restored|remote windows kept|windows \d)') | ForEach-Object { "    | $_" }
  Check $r.exit0 'closed by hand: the run ended cleanly'
  Check ((Lines $r '^remote windows kept \[\]$').Count -eq 1) 'a window closed by hand is taken out of the record'
  $k = Aux-Kept
  Check ($k.windows.Count -eq 0) 'config.json has no window for this deck' "$($k.windows.Count)"

  $r = Run-Aux 'rv-aux-none' 'wait 1500; dump windows'
  Check ($r.exit0 -and (Lines $r '^windows 1 ').Count -eq 1 -and (Lines $r '^window restored').Count -eq 0) 'the start after that: one window, none restored'

  $r = Run-Aux 'rv-aux-lately' ($open + '; win 1 close; wait 600; dump windows; close')
  (Lines $r '^(window opened|remote windows kept|windows \d)') | ForEach-Object { "    | $_" }
  $k = Aux-Kept
  Check ((Lines $r '^windows 1 ').Count -ge 1 -and $k.windows.Count -eq 1 -and $k.layouts[0] -match '^\{"t1":\[[\d,]+\]\}$') 'closed by hand, then the first window closed within 2 minutes: kept (a remote closed window by window was quit)' "$($k.layouts -join ' ')"

  # its session gone: the record's tile renamed to one the deck does not have
  $cfgFile = Join-Path $auxSt 'config.json'
  [IO.File]::WriteAllText($cfgFile, ([IO.File]::ReadAllText($cfgFile) -replace '"t1"', '"gone-1"'))
  $r = Run-Aux 'rv-aux-gone' 'wait 1500; dump windows'
  (Lines $r '^(window restored|window not restored|remote windows kept|windows \d)') | ForEach-Object { "    | $_" }
  Check ($r.exit0 -and (Lines $r '^window not restored \(remote\): none of its sessions is there any more').Count -eq 1 -and (Lines $r '^windows 1 ').Count -eq 1) 'a window whose sessions are all gone is not opened'
  $k = Aux-Kept
  Check ($k.windows.Count -eq 0) 'and is dropped from the record' "$($k.windows.Count)"
  Check $r.clean 'nothing left behind'
  Remove-Item -Recurse -Force $auxSt, $auxDo -ErrorAction SilentlyContinue
}

if (Want 'memory') {
  '== memory: twelve busy tiles for two minutes; the text-run cache stays bounded, the scroll-back at its 10,000 lines'
  # windows/test/soak.ps1's short form (the long one: -Minutes 30; the home remote, 2026-11-24: 68 -> 305 MB private
  # in 2.5 h). Before the fix the run cache reached ~17,000 layouts in the first minute and was dropped whole at 30,000.
  $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'soak.ps1') -Minutes 2 -Every 30 -Name rv-memory -Port 8794 2>&1 | ForEach-Object { "$_" }
  $mem = @($o | Where-Object { $_ -match '^\s*MEM private' })
  $mem | ForEach-Object { "    | $($_.Trim())" }
  Check (@($o | Where-Object { $_ -match '^exit 0 ' }).Count -eq 1) 'the run ended cleanly'
  Check ($mem.Count -ge 5) 'a sample every 30 s' "$($mem.Count)"
  $runs = @($mem | ForEach-Object { if ($_ -match 'runs (\d+) ') { [int]$Matches[1] } })
  $max = ($runs | Measure-Object -Maximum).Maximum
  Check ($max -le 8192) 'the run cache never holds more than two generations (8,192 layouts)' "max $max"
  $turns = if ($mem.Count -and $mem[-2] -match '(\d+) generations let go') { [int]$Matches[1] } else { 0 }
  Check ($turns -ge 2) 'the stream outgrew a generation (the bound was reached and kept)' "$turns"
  $kept = @($mem | Select-Object -Skip 1 | Select-Object -SkipLast 1 | Where-Object { $_ -match 'runs (\d+) ' -and [int]$Matches[1] -ge 1000 })
  Check ($kept.Count -eq [Math]::Max(0, $mem.Count - 2)) 'never dropped whole (each sample keeps at least a screen of runs)'
  $lines = @($mem | ForEach-Object { if ($_ -match 'terms (\d+) lines (\d+)') { [int]$Matches[2] / [Math]::Max(1, [int]$Matches[1]) } })
  Check ((($lines | Measure-Object -Maximum).Maximum) -le 10100) 'no terminal holds more than its 10,000 lines of scroll-back + the screen'
  $fr = @($mem | ForEach-Object { if ($_ -match 'frames (\d+)') { [int]$Matches[1] } })
  Check ($fr.Count -ge 2 -and $fr[-1] -gt $fr[0] + 100) 'the panes were painted all along' "$($fr -join ',')"
  Check (@($o | Where-Object { $_ -match 'MEM drop runs' }).Count -eq 1) 'the cache can be emptied (dump mem drop)'
}

''
"remote-view: $($script:pass) passed, $($script:fail.Count) failed"
if ($script:fail.Count) { $script:fail | ForEach-Object { "  - $_" }; exit 1 }
exit 0
