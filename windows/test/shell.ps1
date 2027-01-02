# windows/test/shell.ps1 — the SHELL half of local mode, headless: what windows/src does around the core deck so the
# native exe can stand in for the Electron one on this PC (windows/README.md "Local mode: the shell half").
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/shell.ps1 [-Only keys,agentui,undim,phone,windows,restart,single,notify,state,update,asks,claude,agy,accounts,skills,rules,copyguard,tiles,askfeed,summaries,askcards,office,register,corewindow,ime,trans,holdform,prepcompact,sendmany,pausebusy,ghost,strip,tilebuttons,webtile,owntiles,modelmenu,diverged,sbmin,auditors,pausemark,tail,onedeck,quitwin,setlayout,scrolldrift,anyai,gaps,keynav,editundo,paneltext,programcopy,debugport,tipplace,bartip,triggers] [-Exe <path>]
#
# Every run is `--shot` (no window is ever shown) on a deck of its own in a TEMP --state-dir with a TEMP --home (so
# accounts, the alias file, sessions and transcripts are never the user's), shells are cmd.exe in pseudoconsoles,
# the notifier only records (no toast, no flash, no Start-menu shortcut), the listener binds 127.0.0.1:8811-8819 or
# refuses (deckhost.hpp TestListener), `tailscale` is never run, and no Claude session can start (the exe has no
# switch for it; a test's newTile for anything but a shell is blocked besides). At the end: no process left.
# Shots: windows/test/out/n-shell-*.png (+ .log.txt).
param([string]$Only = '', [string]$Exe = '')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $root 'windows\edition.ps1')   # the edition's names: the exe ($DeckEdition.Exe), ...
$exe = if ($Exe) { $Exe } else { Join-Path $root ('windows\build\' + $DeckEdition.Exe) }
$outDir = Join-Path $root 'windows\test\out'
New-Item -ItemType Directory -Force $outDir | Out-Null
$env:CLAUDE_DECK_LINK = $null
$env:CLAUDE_DECK_AGY = Join-Path $env:TEMP 'cdn-shell-no-agy\agy.exe'   # this PC's own agy is never found (the agy test names a fake one; the deck as before agy)
$env:CLAUDE_DECK_CODEX = Join-Path $env:TEMP 'cdn-shell-no-codex\codex.exe'   # ...nor its own codex (the codex test names a fake one)
$env:CLAUDE_DECK_GROK = Join-Path $env:TEMP 'cdn-shell-no-grok\grok.exe'   # ...nor its own grok (the grok test names a fake one)
$env:GROK_HOME = Join-Path $env:TEMP 'cdn-shell-no-grok\.grok'   # ...and never this PC's ~/.grok: a folder that does not exist (the grok test names its own)
$script:pass = 0; $script:fail = 0; $script:pids = @(); $script:temps = @(); $script:procs = @{}
# Every deck this suite starts is KEPT (its Process object, so its handle) until the end: Windows does not hand a
# process id to another process while a handle to it is open. Dropped, a dead deck's id went to some other process on
# a busy PC, and that process's conhost.exe failed "nothing left behind" (3 of 3 full runs, 2026-11-24, release 5).
function Keep-Proc($p) { $script:pids += $p.Id; $script:procs[$p.Id] = $p; try { $null = $p.Handle } catch { } }
# A child of a recorded id is ours unless it was made after that deck had exited (the id then belongs to another).
function Is-OurChild($c) {
  $p = $script:procs[[int]$c.ParentProcessId]
  if (-not $p) { return $true }
  try { if ($p.HasExited -and $c.CreationDate -gt $p.ExitTime) { return $false } } catch { }
  $true
}
function Check([string]$what, $cond) { if ($cond) { $script:pass++; "  ok    $what" } else { $script:fail++; "  FAIL  $what" } }
function New-Temp([string]$tag) { $d = Join-Path $env:TEMP ("cdn-shell-$tag-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Force $d | Out-Null; $script:temps += $d; $d }
function Shot([string]$name) { Join-Path $outDir "n-shell-$name.png" }
# One run. Returns its log. -NoWait: started and left running (the caller waits for it); the process is returned.
function Run([string]$name, [string]$do, [string]$state, [string]$homeDir, [string]$extra = '', [switch]$NoWait, [int]$After = 1200, [string]$Size = '1400x900', [switch]$WindowShot) {
  $png = Shot $name
  Remove-Item $png, "$png.error.txt", "$png.log.txt" -ErrorAction SilentlyContinue
  $a = "--local --verify-scene --state-dir `"$state`" --home `"$homeDir`" --after $After --size $Size --shell cmd.exe $(if ($WindowShot) { '--window-shot' } else { '--shot' }) `"$png`""
  if ($extra) { $a += " $extra" }
  if ($do) { $a += " --do `"$($do -replace '"', '\"')`"" }
  if ($NoWait) { $p = Start-Process -FilePath $exe -ArgumentList $a -PassThru; Keep-Proc $p; return $p }
  $p = Start-Process -FilePath $exe -ArgumentList $a -Wait -PassThru
  Keep-Proc $p
  $log = if (Test-Path "$png.log.txt") { Get-Content "$png.log.txt" -Raw -Encoding UTF8 } else { '' }
  if (Test-Path "$png.error.txt") { $log += "`nERROR FILE: " + (Get-Content "$png.error.txt" -Raw) }
  "exit $($p.ExitCode)`n$log"
}
# (`click 60 800` = the New terminal tile's own line: with ONE account, as under a fake home, the tile's centre is its account button)
function Want([string]$t) { -not $Only -or (($Only -split ',') -contains $t) }
function Wait-File([string]$path, [int]$sec) { for ($i = 0; $i -lt $sec * 5; $i++) { if (Test-Path $path) { return $true }; Start-Sleep -Milliseconds 200 }; return $false }
function Wait-Gone([int]$procId, [int]$sec) { for ($i = 0; $i -lt $sec * 5; $i++) { if (-not (Get-Process -Id $procId -ErrorAction SilentlyContinue)) { return $true }; Start-Sleep -Milliseconds 200 }; return $false }
function NoMismatch([string]$log) { $log -notmatch 'SCENE MISMATCH' }
# the public build (core/deck/edition.hpp kPublic): no move-all, auditor auto-send off by default
$publicEdition = (Get-Content (Join-Path $root 'core\deck\edition.hpp') -Raw) -match 'constexpr bool kPublic = true'

# ---------------------------------------------------------------- 1. what local mode no longer hides
if (Want 'undim') {
  '== undim: Elsewhere, Past, restart when quiet are live in local mode; only what the core refuses stays off'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  # a past session on the (fake) disk: a transcript of more than 2000 bytes with a title
  $proj = Join-Path $hm '.claude\projects\C--x'; New-Item -ItemType Directory -Force $proj | Out-Null
  $line = '{"type":"user","cwd":"C:\\x","sessionId":"11111111-2222-3333-4444-555555555555","message":{"role":"user","content":"' + ('pad ' * 600) + '"}}'
  [IO.File]::WriteAllText((Join-Path $proj '11111111-2222-3333-4444-555555555555.jsonl'), $line + "`n" + '{"type":"custom-title","customTitle":"a past session of the test"}' + "`n")
  $log = Run 'undim' "click 60 800; wait 1400; hzone elsewhere; shot shell-undim-links; zone elsewhere; wait 500; shot shell-undim-elsewhere; key esc; zone past; wait 600; shot shell-undim-past; key esc; zone tool restart-btn; wait 600; dump restart; shot shell-undim-armed; zone tool restart-btn; wait 500; dump restart; zone tool moveall-btn; wait 200; dump state; zone new-acct -; wait 200; dump state" $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'Elsewhere asks the deck (externalSessions)' ($log -match 'call externalSessions')
  Check 'Past asks the deck (pastSessions)' ($log -match 'call pastSessions')
  Check 'the restart button arms it (restartWhenQuiet, meta.restart.armed)' (($log -match 'call restartWhenQuiet \[true') -and ($log -match 'restart \{"armed":true'))
  Check 'a second click cancels it' ($log -match '(?s)restart \{"armed":true.*restart \{"armed":false')
  Check 'nothing is refused as "not in the local …"' ($log -notmatch 'not in the local')
  if ($publicEdition) { Check 'move-all: not in the public build (no button to press, no note)' ($log -notmatch "note 'Moving sessions between accounts") }
  else { Check 'move-all says the Claude launch is off (allowClaude)' ($log -match "note 'Moving sessions between accounts is switched off") }
  Check 'an account button says the same, and starts nothing' (($log -match "note 'Starting a Claude session is switched off") -and ($log -notmatch 'call newTile \[\{"account'))
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 2. --serve and Settings -> Phone
if (Want 'phone') {
  '== phone: --serve as an option; Settings -> Phone against the native deck (enable, port, bind, new token, the link)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $p = Run 'serve' 'wait 400; dump phone; wait 6000; dump phone' $st $hm ('--serve 8813 --assets "' + $root + '"') -NoWait
  $code = 0; $ctype = ''; $unauth = 0
  for ($i = 0; $i -lt 25 -and -not $code; $i++) { Start-Sleep -Milliseconds 200; try { $r = Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:8813/manifest.webmanifest' -TimeoutSec 3; $code = $r.StatusCode; $ctype = $r.Headers['Content-Type'] } catch { } }
  try { Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:8813/' -TimeoutSec 3 | Out-Null } catch { $unauth = [int]$_.Exception.Response.StatusCode }
  $p.WaitForExit(30000) | Out-Null
  $log = Get-Content ((Shot 'serve') + '.log.txt') -Raw -Encoding UTF8
  Check '--serve 8813: the deck serves on 127.0.0.1:8813 (phoneStatus)' ($log -match '"address":"127.0.0.1".*"port":8813,"running":true')
  Check 'a public file answers 200 over real loopback HTTP' ($code -eq 200)
  Check 'the page itself answers 401 without the token' ($unauth -eq 401)
  Check 'the link shown is the loopback link with the token' ($log -match '"url":"http://127.0.0.1:8813/\?t=<token>"')

  $st = New-Temp 'st'
  $do = "wait 300; dump phone; call saveSettings [{'phone':{'enabled':true,'port':8814,'bind':'localhost'}}]; wait 500; dump phone; zone tool settings-btn; wait 600; wheel 300 400 -6000; wait 200; wheel 300 400 -6000; wait 200; shot shell-phone-panel; ozone set-btn phone-newtoken; wait 300; shot shell-phone-ask; ozone set-btn phone-newtoken; wait 600; dump phone; shot shell-phone-newtoken; ozone set-btn cancel; call saveSettings [{'phone':{'enabled':true,'port':8788,'bind':'tailscale'}}]; wait 400; dump phone; call saveSettings [{'phone':{'enabled':true,'port':8788,'bind':'all'}}]; wait 400; dump phone; call saveSettings [{'phone':{'enabled':false,'port':8814,'bind':'localhost'}}]; wait 400; dump phone"
  $log = Run 'phone' $do $st $hm
  $ph = [regex]::Matches($log, '(?m)^phone (\{.*?\})\s*(TEST BIND REFUSED \S+)?\s*$')
  Check 'six phoneStatus readings' ($ph.Count -eq 6)
  if ($ph.Count -eq 6) {
    $j = $ph | ForEach-Object { $_.Groups[1].Value | ConvertFrom-Json }
    Check 'off at first: enabled false, nothing listens, a token exists' ((-not $j[0].enabled) -and (-not $j[0].running) -and ($j[0].token -match '16 chars'))
    Check 'enabled on localhost:8814: running, address 127.0.0.1, the link shown' ($j[1].running -and $j[1].address -eq '127.0.0.1' -and $j[1].port -eq 8814 -and $j[1].url -eq 'http://127.0.0.1:8814/?t=<token>')
    Check 'clients / desks counts are there' ($j[1].clients -eq 0 -and $j[1].desks -eq 0)
    Check '"new token" (two clicks): another token, still serving' ($j[2].token -ne $j[1].token -and $j[2].running)
    Check 'bind tailscale without a Tailscale address: the error, nothing listens' ((-not $j[3].running) -and ($j[3].error -match 'no Tailscale address'))
    Check 'bind all: a test refuses to bind anything but 127.0.0.1:8811-8819' ((-not $j[4].running) -and ($ph[4].Groups[2].Value -match '0\.0\.0\.0:8788'))
    Check 'switched off again: nothing listens' ((-not $j[5].enabled) -and (-not $j[5].running))
  }
  Check 'the first click only asks' ($log -match '(?s)n-shell-phone-ask\.png.*call saveSettings \[\{"phone":\{"bind":"localhost","enabled":true,"newToken":true')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# (in the first window of these runs the sidebar's first tile row is at y 65 and the second at y 122: `click 100 122`
# selects the other tile, `dbl 100 65` the first again. A click selects and never places and a double-click places
# (30-tiles.js), so taking a tile back from another window is a double-click on it.)
# ---------------------------------------------------------------- 3. more than one window
if (Want 'windows') {
  '== windows: Open in a new window, a tile dragged out, every sidebar marks who holds what, closing one'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; text echo one; key enter; wait 300; click 60 800; wait 1400; text echo two; key enter; wait 400; rzone tile sel; shot shell-win-menu; menu Open in a new window; wait 1500; dump windows; win 1 text echo typed-in-window-two; win 1 key enter; wait 600; win 1 dump screen; win 1 shot shell-win-w1; shot shell-win-w0; " +
    "dump tiles; downzone tile sel; move -60 300; up -60 300; wait 1500; dump windows; win 2 shot shell-win-w2; win 1 shot shell-win-w1-emptied; " +
    "win 2 dump layout; click 100 122; wait 400; dbl 100 65; wait 600; dump windows; shot shell-win-w0-took-it-back; win 2 shot shell-win-w2-evicted; " +
    "win 1 close; wait 800; dump windows; dump tiles"
  $log = Run 'windows' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the menu opens a second window holding the tile, full' ($log -match 'window opened: w1 holding (\S+) at -?\d+,-?\d+, 2 windows')
  $w = [regex]::Matches($log, '(?m)^windows (\d) \(deck clients (\d)\)')
  Check 'two windows = two clients of the one deck' ($w.Count -ge 1 -and $w[0].Groups[1].Value -eq '2' -and $w[0].Groups[2].Value -eq '2')
  Check 'the deck says which window holds the tile (inWindow 1, shownBy win:1)' ($log -match 'inWindow 1 shownBy \["win:1"\]')
  Check 'the second window is its own terminal: what was typed there ran there' ($log -match '(?s)screen \S+ 91x38.*typed-in-window-two')
  Check 'a tile dragged out of the window opens a third (window:open at the drop point)' ($log -match 'window opened: w2 holding \S+ at -?\d+,\d+, 3 windows')
  Check 'one home per tile: the window that had it lost it (layout:evict)' ($log -match '(?s)windows 3.*window w1 inited 1 \S+ selected\s+layout \{\} shown \[\]')
  Check 'a double-click on it in the first window takes it back (the third is evicted)' ($log -match '(?s)windows 3.*windows 3 \(deck clients 3\)\s+window w0 primary inited 1 \S+ selected (\S+) layout \{"\1":\[1,2,3,4\]\} shown \[\1\].*?window w2 inited 1 \S+ selected\s+layout \{\} shown \[\]')
  # A6 (25-layout.js paintWindowTitle): a window beside the first that no single tile fills says it is one; the first never does
  Check 'a second window''s title: "<product> . auxiliary [n]"; the first window''s never' (($log -match "(?m)^window w2 inited 1 [^\r\n]* title '[^'\r\n]*\u00B7 auxiliary \[\d+\] \u2014 local'") -and ($log -notmatch "(?m)^window w0 primary [^\r\n]*auxiliary"))
  Check 'closing one window leaves the others and every session' (($w.Count -ge 4) -and ($w[$w.Count - 1].Groups[1].Value -eq '2') -and (([regex]::Matches($log, "(?m)^tile \S+ shell 'cmd' status \S+ pinned 0 exited 0")).Count -ge 4))
  Check 'scene == whole frame in every shot, in every window' (NoMismatch $log)
}

if (Want 'realwin') {
  '== realwin: the same with REAL windows (parked off every screen, never activated): a second HWND, its own target'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; text echo one; key enter; wait 300; click 60 800; wait 1400; rzone tile sel; menu Open in a new window; wait 1800; dump windows; win 1 text echo real-window-two; win 1 key enter; wait 700; win 1 dump screen; win 1 shot shell-realwin-w1; shot shell-realwin-w0; win 1 close; wait 800; dump windows"
  $log = Run 'realwin' $do $st $hm '' -WindowShot
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'a second real window opened as a second client' ($log -match '(?m)^windows 2 \(deck clients 2\)')
  Check 'its terminal is its own' ($log -match '(?s)screen \S+ \d+x\d+.*real-window-two')
  Check 'closing it leaves the first window and both sessions' ($log -match '(?s)windows 1 \(deck clients 1\)')
}

# ---------------------------------------------------------------- 4. restart: relaunch, hand-over, the windows come back
if (Want 'restart') {
  '== restart: the deck restarts itself (relaunch + wait for the old one), tiles, layout and the second window restored'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $png2 = Shot 'restart-after'
  Remove-Item $png2, "$png2.log.txt", "$png2.error.txt" -ErrorAction SilentlyContinue
  # relaunch.json in the deck's own folder says what a restart starts (main.js's file shape). A test may only name this exe.
  $args2 = @('--local', '--verify-scene', '--persist-shells', '--state-dir', $st, '--home', $hm, '--after', '3500', '--size', '1400x900', '--shell', 'cmd.exe', '--shot', $png2,
    '--do', 'wait 800; dump windows; dump tiles; win 1 shot shell-restart-after-w1; shot shell-restart-after-w0; life lock')
  [IO.File]::WriteAllText((Join-Path $st 'relaunch.json'), (@{ command = $exe; args = $args2 } | ConvertTo-Json))
  $do = "click 60 800; wait 1400; text echo one; key enter; wait 300; click 60 800; wait 1400; text echo two; key enter; wait 400; rzone tile sel; menu Open in a new window; wait 1500; zone tile title:cmd; wait 500; dump windows; life spec; shot shell-restart-before-w0; win 1 shot shell-restart-before-w1; call restartNow []; wait 4000"
  $t0 = Get-Date
  $log = Run 'restart' $do $st $hm '--persist-shells'
  $first = $script:pids[-1]
  Check 'the first deck left after restartNow (exit 0, before its script ended)' (($log -match '(?m)^exit 0') -and (((Get-Date) - $t0).TotalSeconds -lt 25))
  Check 'it started its relaunch with --wait-pid <its own pid>' ($log -match "relaunch started: .*--wait-pid $first")
  $ok = Wait-File $png2 40
  Check 'the relaunched deck came up and took its shot' $ok
  Start-Sleep -Milliseconds 800
  $log2 = if (Test-Path "$png2.log.txt") { Get-Content "$png2.log.txt" -Raw -Encoding UTF8 } else { '' }
  $ids = [regex]::Matches($log, "(?m)^window w1 inited 1 \S+ selected (\S+) layout (\{.*?\})") | Select-Object -Last 1
  Check 'it restored the second window with its layout (R7)' ($ids -and ($log2 -match [regex]::Escape("window restored: w1 layout " + $ids.Groups[2].Value)))
  Check 'two windows again, the same tile in the second' ($ids -and ($log2 -match '(?m)^windows 2 \(deck clients 2\)') -and ($log2 -match ('window w1 inited 1 \S+ selected ' + $ids.Groups[1].Value + ' layout ' + [regex]::Escape($ids.Groups[2].Value))))
  Check 'both terminals are back as fresh shells under their ids (--persist-shells)' (([regex]::Matches($log2, "(?m)^tile \S+ shell 'cmd' status \S+ pinned 0 exited 0")).Count -eq 2)
  Check 'the new deck holds the single-instance lock the old one gave up' ($log2 -match 'single instance: lock held 1')
  Check 'scene == whole frame after the restart' (NoMismatch $log2)
  # without relaunch.json a test starts nothing (it would run its own script again, for ever): it says what a real run would start
  $st3 = New-Temp 'st'
  $log3 = Run 'restart-dry' 'wait 300; life spec; call restartNow []; wait 3000' $st3 $hm
  Check 'no relaunch.json: a test logs the command line (this exe, its own arguments, --wait-pid) and starts nothing' (($log3 -match ('relaunch \(not started in a test\): .*' + [regex]::Escape($DeckEdition.Exe) + '"? --local .* --wait-pid \d+')) -and ($log3 -match '(?m)^exit 0'))
}

# ---------------------------------------------------------------- 5. single instance
if (Want 'single') {
  '== single: a second launch on the same folder leaves, and the first is told to come forward'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $p = Run 'single-first' 'wait 300; life lock; wait 7000; life lock' $st $hm -NoWait
  Start-Sleep -Milliseconds 2500
  $log2 = Run 'single-second' 'wait 300' $st $hm
  $p.WaitForExit(40000) | Out-Null
  $log1 = Get-Content ((Shot 'single-first') + '.log.txt') -Raw -Encoding UTF8
  Check 'the second launch exits with 8 and starts no deck' (($log2 -match '(?m)^exit 8') -and ($log2 -match 'another deck holds this folder') -and ($log2 -match 'told to come forward'))
  Check 'the first one hears it (second-instance)' ($log1 -match 'second-instance: the first window comes forward')
  Check 'the first one keeps the lock and its hub the whole time' (([regex]::Matches($log1, 'single instance: lock held 1, a second launch finds the hub 1')).Count -eq 2)
  $st2 = New-Temp 'st'
  $log3 = Run 'single-other' 'wait 200; life lock' $st2 $hm
  Check 'another folder is another deck: it starts' (($log3 -match '(?m)^exit 0') -and ($log3 -match 'lock held 1'))
}

# ---------------------------------------------------------------- 6. the notifier
if (Want 'notify') {
  '== notify: toasts are recorded, never shown; a click brings up the window that holds the tile; the flash'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; click 60 800; wait 1400; rzone tile sel; menu Open in a new window; wait 1500; wait 300; dump windows; win 1 toast waiting; toast flash 1; toast click; wait 300; click 100 122; wait 400; toast done; toast dump; toast click; wait 300; dump windows; call saveSettings [{'notify':{'sound':false}}]; wait 400; toast waiting; toast dump"
  $log = Run 'notify' $do $st $hm
  Check 'a toast reaches the notifier with the deck''s words' (($log -match "toast \[waiting\] tile \S+ silent 0 'test . cmd' / 'waiting for you'") -and ($log -match "toast \[done\] tile \S+ silent 0 '.*' / 'done after 42 s'"))
  Check 'nothing was shown for real' ($log -match 'toasts 2, flashes 1, real toasts shown 0')
  Check 'the flash names the window' ($log -match '(?m)^flash window 1')
  $m = [regex]::Match($log, "toast \[waiting\] tile (\S+) ")
  $w1 = [regex]::Match($log, '(?m)^window w1 inited 1 \S+ selected (\S+) ')
  Check 'a click on a toast of the tile in window 2 brings THAT window up, on that tile' ($m.Success -and $w1.Success -and ($m.Groups[1].Value -eq $w1.Groups[1].Value) -and ($log -match ("toast click -> window w1 comes up on tile " + $m.Groups[1].Value)))
  Check 'a click on a toast of a tile no window holds brings the first window up' ($log -match 'toast click -> window w0 comes up on tile')
  Check 'notify.sound off -> a silent toast' ($log -match "toast \[waiting\] tile \S+ silent 1")
}

# ---------------------------------------------------------------- 7. window state, keys, the version
if (Want 'state') {
  '== state: minimised / focused reach the deck (shownBy), a key anywhere in the window is "office", deck.version'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; dump windows; dump presence; tap f9; tap f9; wait 2300; dump presence; wm min; wait 2300; dump windows; wm restore; wait 2300; dump windows; focus off; wait 300; focus on; wait 300"
  $log = Run 'state' $do $st $hm
  Check 'on screen: the tile is shown by win:0' ($log -match 'shownBy \["win:0"\]')
  Check 'minimised: the deck knows the window shows nothing (shownBy [])' ($log -match '(?s)windowState w0 visible 0 focused 1.*shownBy \[\]')
  Check 'restored: shown again' ($log -match '(?s)windowState w0 visible 1 focused 1.*shownBy \["win:0"\]')
  Check 'focus lost and regained are reported' ($log -match '(?s)windowState w0 visible 1 focused 0.*windowState w0 visible 1 focused 1')
  Check 'a key that reaches no tile (F9) still says the user is at this PC' ($log -match '(?s)deck-state\.json where "office" lastInputFrom null.*deck-state\.json where "office" lastInputFrom "office"')
  Check 'deck-state.json carries the native deck''s version' ($log -match ('"version":"' + [regex]::Escape(([IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\..\VERSION'))).Trim()) + '-native"'))
}

# ---------------------------------------------------------------- 8. the update offer
if (Want 'update') {
  '== update: the exe changed on disk (its fingerprint) -> the deck offers the restart'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $log = Run 'update' 'click 60 800; wait 1200; dump restart; life bump; wait 32000; dump restart; shot shell-update-offer; zone restart later; wait 600; dump restart' $st $hm
  Check 'no offer while the exe is what it was at boot' ($log -match '(?m)^restart \{.*"update":null')
  Check 'a changed fingerprint is offered as an update naming the exe' ($log -match ('(?s)fingerprint now reads.*restart \{.*"update":\{[^}]*' + [regex]::Escape($DeckEdition.Exe) + ''))
  Check '"Later" puts the offer away' ($log -match '(?s)call updateLater.*restart \{.*"update":null')
  Check 'scene == whole frame' (NoMismatch $log)
  # the self-update's steps go to the exe's own log (<state>\local\deck.log), not only a test's: a check by hand against a
  # test folder whose signature is no good (CLAUDE_DECK_UPDATE_FROM), and an update applied at start (an .old beside the exe)
  $st = New-Temp 'st'; $from = New-Temp 'upd'
  [IO.File]::WriteAllText((Join-Path $from 'SHA256SUMS'), ('0' * 64) + "  $($DeckEdition.Exe)`n")
  [IO.File]::WriteAllText((Join-Path $from 'SHA256SUMS.asc'), "-----BEGIN PGP SIGNATURE-----`nnot a signature`n-----END PGP SIGNATURE-----`n")
  $old = "$exe.old"; [IO.File]::WriteAllText($old, 'the exe before the update (a stand-in)')
  # ...and the edition's published Claude models, fetched with the same look (update.hpp fetchModels): only ids are taken
  [IO.File]::WriteAllText((Join-Path $from 'models.json'), '{"claude":["claude-opus-5-7","not an id <b>","claude-mythos-5-2"]}')
  $env:CLAUDE_DECK_UPDATE_FROM = $from
  $log = Run 'update-log' 'click 60 800; wait 800; tap ctrl+shift+P; wait 300; text Check for updates; wait 200; tap enter; wait 6000' $st $hm
  $env:CLAUDE_DECK_UPDATE_FROM = $null
  $dl = Get-Content (Join-Path $st 'local\deck.log') -Raw -ErrorAction SilentlyContinue
  Check 'update log: a bad signature is a line of the deck''s own log' ($dl -match '\[update\] (signature check FAILED|no gpg on this machine)')
  Check 'update log: an update applied at start is a line of it (the .old beside the exe removed)' (($dl -match '\[update\] applied at start') -and -not (Test-Path $old))
  $mj = Get-Content (Join-Path $st 'local\models.json') -Raw -ErrorAction SilentlyContinue
  Check 'the published model list came with the check: the deck keeps its two ids and says which rows are new' (($log -match 'call publishedModels \[\["claude-opus-5-7","not an id <b>","claude-mythos-5-2"\]\]') -and ($dl -match '\[models\] the published list names 2 models: new in the Model menu: Opus 5\.7, Mythos 5\.2') -and ($mj -match '"claude-opus-5-7"') -and ($mj -match '"claude-mythos-5-2"') -and ($mj -notmatch 'not an id'))
}

# ---------------------------------------------------------------- 9. the ask feed in local mode: the honest empty state
if (Want 'asks') {
  '== asks: local mode has no ask feed yet (lib/asks.js is the core''s): the tile and the pane say "nothing waiting"'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $log = Run 'asks' 'click 60 800; wait 1200; ask open all; wait 500; ask dump; shot shell-asks-open; ask close; dump zones' $st $hm
  Check 'the asks tile is there and reads nothing waiting (no fake count)' ($log -match 'zone asks')
  Check 'no ask call is made to a deck that would refuse it' ($log -notmatch 'call ask(Draft|Log|Done|Clear)')
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 9b. a tap of Shift alone is another zoom key; the zoom key after the asks
if (Want 'shifttap') {
  '== shifttap: Settings > Layout "A tap of Shift alone zooms" (core/input/shifttap.hpp), and what the zoom key does after the asks (2026-12-09)'
  # one letter per `dump`: Z = a pane is zoomed, - = the grid
  $zooms = { param($t) (@([regex]::Matches($t, '(?m)^selected \S*  focusInTerminal \d.*  zoom ([\w-]*)\s*$') | ForEach-Object { if ($_.Groups[1].Value) { 'Z' } else { '-' } }) -join '') }
  $taps = { param($t) [regex]::Matches($t, 'a tap of Shift \(held \d+ ms\): the zoom key').Count }
  $opens = { param($t) (@([regex]::Matches($t, "(?m)^ask pane: mode '[^']*' open (\d)") | ForEach-Object { $_.Groups[1].Value }) -join '') }
  $sels = { param($t) (@([regex]::Matches($t, ' tile selected (\d) pick ') | ForEach-Object { $_.Groups[1].Value }) -join '') }
  $start = 'click 60 800; wait 1200; tap alt+1; wait 300; '
  $on = "call saveSettings [{'shiftTapZoom':true}]; wait 800; "

  # off, as it is until the user turns it on: a tap does nothing, F6 is the zoom key as ever
  $log0 = Run 'shifttap-off' ($start + 'tap shiftkey; wait 200; dump; tap f6; wait 200; dump; zone tool settings-btn; wait 600; dump settings') (New-Temp 'st') (New-Temp 'home')
  Check 'off by default: a tap of Shift zooms nothing, F6 zooms' ((& $zooms $log0) -eq '-Z' -and (& $taps $log0) -eq 0)
  Check 'the setting is in the panel, off, and Save sends it' ($log0 -match 'settings payload .*"shiftTapZoom":false')
  Check 'off: the key is known to the script (no NO KEY)' ($log0 -notmatch 'NO KEY')

  # on: the tap, and every guard
  $log1 = Run 'shifttap' ($start + $on +
    'tap shiftkey; wait 200; dump; tap shiftkey; wait 200; dump; ' +                                  # Z -   a tap zooms, a tap takes it back
    'key shiftkey; wait 450; keyup shiftkey; wait 150; dump; ' +                                      # -     held too long
    'now key shiftkey | key a | keyup a | keyup shiftkey; wait 150; dump; ' +                         # -     a capital letter (`now`: no pause between the steps, or the hold alone would be too long)
    'now key shiftkey | click 700 400 | keyup shiftkey; wait 150; dump; ' +                           # -     Shift+click
    'now key shiftkey | wheel 700 400 -120 | keyup shiftkey; wait 150; dump; ' +                      # -     Shift+wheel
    'now key ctrl+shiftkey | keyup ctrl+shiftkey; wait 150; dump; ' +                                 # -     Ctrl+Shift
    'now key shiftkey | focus off | focus on | keyup shiftkey; wait 150; dump; ' +                    # -     the keyboard went elsewhere
    'keyup shiftkey; wait 150; dump; ' +                                                              # -     a release with no press
    'now key shiftkey | keyup shiftkey | key end | keyup end; wait 150; dump; ' +                     # -     a key right behind the release (NumLock: Windows' own Shift-up before a numpad key)
    'zone tool settings-btn; wait 600; tap shiftkey; wait 200; dump; dump settings; zone tool settings-btn; wait 400; ' +   # -   a panel is open
    'tap f6; wait 200; dump; tap shiftkey; wait 200; dump') (New-Temp 'st') (New-Temp 'home')         # Z -   F6 zooms, the tap takes it back
  Check 'on: a tap zooms and a tap takes it back; held, a capital, a click, the wheel, Ctrl, lost focus, a lone release, a key right behind the release and an open panel do nothing; F6 and the tap are one key' ((& $zooms $log1) -eq 'Z----------Z-')
  Check 'on: exactly the three taps that acted are in the log' ((& $taps $log1) -eq 3)
  Check 'on: the panel shows it ticked' ($log1 -match 'settings payload .*"shiftTapZoom":true')
  Check 'on: scene == whole frame' ((NoMismatch $log0) -and (NoMismatch $log1))
  # a walk (F12) is a preview until a key that is not a step: the tap commits it as F6 does, so a later Esc undoes nothing
  $sel = { param($t) @([regex]::Matches($t, '(?m)^selected (\S*)  focusInTerminal') | ForEach-Object { $_.Groups[1].Value }) }
  $logW = Run 'shifttap-walk' ('click 60 800; wait 1200; click 60 800; wait 1200; tap alt+1; wait 300; ' + $on + 'dump; tap f12; wait 200; dump; tap shiftkey; wait 200; tap esc; wait 200; dump') (New-Temp 'st') (New-Temp 'home')
  $w = & $sel $logW
  Check 'a walk, then a tap: the walk is committed first (Esc afterwards does not go back to where it started)' ($w.Count -eq 3 -and $w[0] -ne $w[1] -and $w[2] -eq $w[1] -and (& $taps $logW) -eq 1)

  # the zoom key and the asks: the key closes any ask screen; it opens the asks again only while the asks tile is the
  # selection; and the asks tile stops being the selection when the keys go to the session (a click in its pane, Enter)
  $log2 = Run 'shifttap-asks' ($start + $on + 'tap f6; wait 200; ' +
    'zone asks -; wait 600; ask dump; dump; ' +                     # 1  the asks open over the zoomed session; the tile is the selection
    'tap f6; wait 300; ask dump; dump; ' +                          # 2  the zoom key closes them; the zoom under them is as it was
    'tap f6; wait 300; ask dump; dump; ' +                          # 3  the tile is still the selection: the key opens them again
    'tap shiftkey; wait 300; ask dump; dump; ' +                    # 4  a tap of Shift is the same key: closed
    'click 700 400; wait 200; ask dump; dump; ' +                   # 5  a click in the session's pane: the tile is no longer the selection
    'tap f6; wait 300; ask dump; dump; ' +                          # 6  now the key is the zoom's: the grid is back, no asks
    'tap f6; wait 200; zone asks -; wait 600; tap f6; wait 300; tap enter; wait 200; ask dump; dump; ' +   # 7  zoomed, asks, closed, then Enter hands the keys to the session
    'tap f6; wait 300; ask dump; dump') (New-Temp 'st') (New-Temp 'home')                                  # 8  the grid again
  Check 'asks: the zoom key closes the ask screen and, while the asks tile is the selection, opens it again' ((& $opens $log2).StartsWith('1010'))
  Check 'asks: a click in the session, or Enter, ends the asks tile''s selection' ((& $sels $log2) -eq '11110000')
  Check 'asks: after that the zoom key is the zoom''s (the grid comes back; the asks stay shut)' ((& $opens $log2) -eq '10100000' -and (& $zooms $log2) -eq 'ZZZZZ-Z-')
  Check 'asks: scene == whole frame' (NoMismatch $log2)

  # the zoom key twice in quick succession (core/input/zoomtwice.hpp; 2026-12-28): when the first press went from
  # one thing that fills the terminal area to another, the second goes to the grid. A test's presses are 5 s apart
  # (every check above) until it says `zoomgap`.
  $twice = { param($t) [regex]::Matches($t, 'the zoom key twice in quick succession: back to the grid').Count }
  $log3 = Run 'zoom-twice' ($start + 'tap f6; wait 200; zone asks -; wait 600; ask dump; dump; ' +   # 1  zoomed, the asks open over it
    'tap f6; wait 300; ask dump; dump; ' +                          # 2  the key, slowly, closes the asks onto the zoomed session (right behind the click that opened them it would be a pair: asks-twice)
    'zoomgap 300; tap f6; wait 300; ask dump; dump; ' +             # 3  a second press right behind it: the grid (a slow one opens the asks again)
    'tap f6; wait 300; ask dump; dump; ' +                          # 4  the pair is used up: the asks tile is the selection, the asks open (over the grid)
    'tap f6; wait 300; ask dump; dump; ' +                          # 5  closed onto the grid: no pair
    'zoomgap 5000; click 700 400; wait 200; tap f6; wait 200; zone asks -; wait 600; tap f6; wait 300; ask dump; dump; ' +   # 6  zoomed again, the asks opened and closed slowly: the zoomed session, the asks tile selected
    'tap f6; wait 300; ask dump; dump; ' +                          # 7  a slow press opens the asks over the zoomed session
    'zoomgap 300; tap f6; wait 300; ask dump; dump; ' +             # 8  a quick one behind it: the grid, not the zoomed session
    'tap f6; wait 300; ask dump; dump') (New-Temp 'st') (New-Temp 'home')   # 9  and the next is a press of its own: the asks
  Check 'twice: a quick second press after the asks closed onto a zoomed session goes to the grid' ((& $opens $log3).StartsWith('10010') -and (& $zooms $log3).StartsWith('ZZ---'))
  Check 'twice: a quick second press after the asks opened over a zoomed session goes to the grid too' ((& $opens $log3) -eq '100100101' -and (& $zooms $log3) -eq 'ZZ---ZZ--')
  Check 'twice: it happened twice, and the log says so' ((& $twice $log3) -eq 2 -and (& $twice $log2) -eq 0)
  Check 'twice: scene == whole frame' (NoMismatch $log3)

  # the same rule for a click on the asks tile and for the asks key, F7 (0.9.18; 2026-12-30): a second one right
  # behind one that went from one thing that fills the terminal area to another goes to the grid, not back
  $twiceClick = { param($t) [regex]::Matches($t, 'a click on the asks tile twice in quick succession: back to the grid').Count }
  $twiceAsks = { param($t) [regex]::Matches($t, 'the asks key twice in quick succession: back to the grid').Count }
  $log4 = Run 'asks-twice' ($start + 'tap f6; wait 200; zone asks -; wait 600; ask dump; dump; ' +   # 1  zoomed, a click on the asks tile opens the asks over it
    'zoomgap 300; zone asks -; wait 400; ask dump; dump; ' +        # 2  a second click right behind it: the grid (a slow one shuts the asks onto the zoomed session)
    'zoomgap 5000; click 700 400; wait 200; tap f6; wait 200; zone asks -; wait 600; zone asks -; wait 400; ask dump; dump; ' +   # 3  zoomed again, the asks opened and shut slowly by clicks: the zoomed session
    'zoomgap 300; zone asks -; wait 400; ask dump; dump; ' +        # 4  a quick click behind the one that shut them: the grid, not the asks again
    'zoomgap 5000; click 700 400; wait 200; tap f6; wait 200; zone asks -; wait 600; ask dump; dump; ' +   # 5  zoomed, the asks open, their tile the selection
    'tap f7; wait 400; ask dump; dump; ' +                          # 6  the asks key, slowly: it shuts the asks onto the zoomed session
    'zoomgap 300; tap f7; wait 400; ask dump; dump; ' +             # 7  the asks key right behind it: the grid, not the asks again
    'tap f7; wait 400; ask dump; dump; ' +                          # 8  the pair is used up: the asks open (over the grid)
    'zoomgap 5000; tap f7; wait 400; click 700 400; wait 200; tap f6; wait 200; zone asks -; wait 600; tap f7; wait 400; ask dump; dump; ' +   # 9  shut; zoomed; a click opens the asks, the asks key shuts them slowly: the zoomed session
    'zoomgap 300; tap f6; wait 300; ask dump; dump') (New-Temp 'st') (New-Temp 'home')   # 10 the zoom key right behind the asks key: the grid (one pair for the three)
  Check 'asks twice: a quick second click on the asks tile, after one opened the asks over a zoomed session, goes to the grid' ((& $opens $log4).StartsWith('10') -and (& $zooms $log4).StartsWith('Z-'))
  Check 'asks twice: a quick click after one that shut the asks onto a zoomed session goes to the grid, not to the asks again' ((& $opens $log4).StartsWith('1000') -and (& $zooms $log4).StartsWith('Z-Z-') -and (& $twiceClick $log4) -eq 2)
  Check 'asks twice: the asks key (F7) the same: slowly it shuts the asks onto the zoomed session, a quick second one goes to the grid' ((& $opens $log4).StartsWith('1000100') -and (& $zooms $log4).StartsWith('Z-Z-ZZ-') -and (& $twiceAsks $log4) -eq 1)
  Check 'asks twice: the pair is used up: the next asks key opens the asks' ((& $opens $log4).StartsWith('10001001') -and (& $zooms $log4).StartsWith('Z-Z-ZZ--'))
  Check 'asks twice: one pair for the three: the zoom key right behind the asks key goes to the grid' ((& $opens $log4) -eq '1000100100' -and (& $zooms $log4) -eq 'Z-Z-ZZ--Z-' -and (& $twice $log4) -eq 1)
  Check 'asks twice: the keys are known to the script, and scene == whole frame' ($log4 -notmatch 'NO KEY' -and $log4 -notmatch 'NO ZONE' -and (NoMismatch $log4))
}

# ---------------------------------------------------------------- 10. with the Claude launch on (HOST-NOTES.md edit 6)
if (Want 'claude') {
  '== claude: --allow-claude draws the account buttons and Move as available; a test still starts nothing'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $log = Run 'claude-on' ("click 60 800; wait 1200; move 700 450; shot shell-claude-on-buttons; zone new-acct -; wait 300; dump state; zone tool moveall-btn; wait 400; shot shell-claude-on-move; dump state; " +
    # Move every session lists the Gemini accounts when there are two (2026-12-09), and "as" only the same provider's
    "fakeset agyAccounts [{'id':'gm','label':'gm'},{'id':'work','label':'gm-w'}]; wait 300; ozone move-select from; wait 250; shot shell-claude-on-gmove1; dump ozones; menu gm-w; wait 250; " +
    "ozone move-select to; wait 250; shot shell-claude-on-gmove2; dump ozones; key esc; wait 100") $st $hm '--allow-claude'
  Check 'an account button is live: it asks for a Claude session (which a test blocks)' ($log -match 'BLOCKED newTile \[\{"account"')
  Check 'nothing says "switched off"' ($log -notmatch 'switched off')
  $gm1 = & { $i = $log.IndexOf('n-shell-claude-on-gmove1.png'); $j = $log.IndexOf('n-shell-claude-on-gmove2.png'); if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $gm2 = & { $j = $log.IndexOf('n-shell-claude-on-gmove2.png'); if ($j -lt 0) { '' } else { $log.Substring($j) } }
  if (-not $publicEdition) {
    Check 'move every session: with two Gemini accounts the list has both, with their tile counts, after the Claude accounts' ($gm1 -match '(?m)^  gm \(0\) ' -and $gm1 -match '(?m)^  gm-w \(0\) ' -and @([regex]::Matches($gm1, '(?m)^  \S.* \(\d+\) ')).Count -ge 3)
    Check '...and with a Gemini account on top, "as" lists only the Gemini accounts' ($gm2 -match '(?m)^ctx \[[^\]]*\]\r?\n  gm \[x\] [^\r\n]*\r?\n  gm-w [^\r\n]*\r?\nmoveall ' -and $gm2 -match ' from g:work to g:gm ')
  }
  Check 'scene == whole frame' (NoMismatch $log)
  $log0 = Run 'claude-off' "click 60 800; wait 1200; move 700 450; shot shell-claude-off-buttons" (New-Temp 'st') $hm '--no-claude'
  $a = [IO.File]::ReadAllBytes((Shot 'claude-on-buttons')); $b = [IO.File]::ReadAllBytes((Shot 'claude-off-buttons'))
  Check 'the picture differs from --no-claude (the buttons are no longer dimmed)' (-not [Linq.Enumerable]::SequenceEqual($a, $b))
}

# ---------------------------------------------------------------- 10b. Gemini (agy) tiles, and every provider's accounts handled the same way
# CLAUDE_DECK_AGY names the agy the deck finds: an empty file here (found: nothing ever runs it, a test's newTile for a
# Gemini tile is blocked and no Gemini tile means no usage poll), a missing one there (absent: the deck as before agy).
# Providers (2026-12-07; core/deck/providers.hpp): one new-session square per account of every provider, ONE account
# table in Settings with a provider on each row, and Settings > Providers under it (the strip lists say "Kept out of").
if (Want 'agy') {
  '== agy / providers: a square per account of every provider; ONE account table; Settings > Providers only shows Gemini while agy is found'
  $hm = New-Temp 'home'; $agyDir = New-Temp 'agy'; $fakeAgy = Join-Path $agyDir 'agy.exe'; [IO.File]::WriteAllText($fakeAgy, '')
  $settingsTop = 'zone tool settings-btn; wait 600'
  $savedAgy = $env:CLAUDE_DECK_AGY
  try {
    $env:CLAUDE_DECK_AGY = $fakeAgy
    $log = Run 'agy-on' ("click 60 800; wait 1200; move 700 450; shot shell-agy-square; dump zones; zone new-agy gm; wait 300; $settingsTop; shot shell-agy-settings; dump ozones; hozone set-btn acct-rm:0; hozone set-btn acct-rm:1; hozone edit set:acct:0:kw; hozone edit set:acct:1:kw; hozone edit set:acct:1:dir; hozone edit set:acct:1:label; hozone set-btn acct-login:1; hozone edit set:set-claude-strip; hozone edit set:set-agy-strip; sscroll set-check set-agy-on; wait 250; ozone set-check set-agy-on; wait 100; dump settings; wheel 300 400 6000; wait 250; " +
      "ozone set-btn acct-add; wait 150; dump ozones; hozone set-btn acct-prov:2; ozone set-btn acct-prov:2; wait 150; shot shell-agy-newrow; dump ozones; ozone edit set:acct:2:dir; text D:\agy2; ozone edit set:acct:2:label; text g2; ozone edit set:acct:1:label; text x; wait 100; dump settings; " +
      "ozone set-btn acct-login:1; wait 300; " +
      "call saveSettings [{'agy':{'label':'gx','accounts':[{'id':'work','label':'gw','home':'D:/agy-work'}]}}]; wait 900; move 700 450; shot shell-agy-two; dump zones; zone new-agy work; wait 300; $settingsTop; wait 200; shot shell-agy-table2; dump ozones; hozone set-btn acct-rm:2; hozone edit set:acct:2:dir; dump settings; " +
      "hozone set-btn acct-up:0; hozone set-btn acct-down:2; ozone set-btn acct-down:0; wait 150; shot shell-agy-moved; dump ozones; dump settings") (New-Temp 'st') $hm '--allow-claude'
    $logN = Run 'agy-noclaude' "click 60 800; wait 1200; move 700 450; dump zones; zone new-agy gm; wait 300" (New-Temp 'st') $hm '--no-claude'
    $env:CLAUDE_DECK_AGY = Join-Path $agyDir 'missing.exe'
    $log0 = Run 'agy-off' "click 60 800; wait 1200; move 700 450; shot shell-agy-off; dump zones; zone new-agy gm; wait 300; $settingsTop; shot shell-agy-off-settings; dump ozones; hozone set-check set-agy-on; hozone edit set:set-claude-strip; ozone set-btn acct-add; wait 150; dump ozones; hozone set-btn acct-prov:1; dump settings" (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_AGY = $savedAgy }
  # the log between two pictures
  $seg = { param($t, $a, $b) $i = $t.IndexOf("n-shell-agy-$a.png"); $j = if ($b) { $t.IndexOf("n-shell-agy-$b.png") } else { $t.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $t.Substring($i, $j - $i) } }
  $s1 = & $seg $log 'settings' 'newrow'; $s2 = & $seg $log 'newrow' 'two'; $s3 = & $seg $log 'two' 'table2'; $s4 = & $seg $log 'table2' 'moved'; $s5 = & $seg $log 'moved' $null
  # (2026-12-08, no main account: Gemini's install in your own home is a row like the others, id gm; its square names it)
  Check 'found: the gm square is drawn after the account squares, under its row''s id' ($log -match '(?m)^zone new-agy gm ' -and $log -notmatch '(?m)^zone new-agy agy')
  Check 'found: it asks the deck for a Gemini tile on that account (which a test blocks)' ($log -match 'BLOCKED newTile \[\{"agyAccount":"gm","kind":"agy"\}\]')
  Check 'the account table has a provider on every row: the Claude account, then Gemini''s row - a row like the others (its x, its command and folder boxes)' (
    $s1 -match '(?m)^  box acct-prov 0:claude ' -and $s1 -match '(?m)^  box acct-prov 1:gemini ' -and $s1 -notmatch ':fixed' -and $s1 -notmatch 'NO ZONE: hozone set-btn acct-rm:0' -and $s1 -notmatch 'NO ZONE: hozone set-btn acct-rm:1' -and
    $s1 -notmatch 'NO ZONE: hozone edit set:acct:0:kw' -and $s1 -notmatch 'NO ZONE: hozone edit set:acct:1:kw' -and $s1 -notmatch 'NO ZONE: hozone edit set:acct:1:dir' -and $s1 -notmatch 'NO ZONE: hozone edit set:acct:1:label')
  Check '...Gemini''s row has "sign in"; a click on it asks for a Gemini session on that account' ($s1 -notmatch 'NO ZONE: hozone set-btn acct-login:1' -and ([regex]::Matches($log, 'BLOCKED newTile \[\{"agyAccount":"gm","kind":"agy"\}\]')).Count -ge 2)
  # (2026-12-09, what each account sees is rules: the two strip boxes are rows of the rules table under the accounts)
  Check 'Settings > Providers: Gemini''s block; the two strip boxes are gone (their names are rows of the rules table), and Save sends no list - the table instead (enabled unticked here)' (
    $s1 -match 'NO ZONE: hozone edit set:set-claude-strip' -and $s1 -match 'NO ZONE: hozone edit set:set-agy-strip' -and $s1 -match '(?m)^  check set-agy-on 1' -and
    $s1 -match 'settings payload .*"agy":\{"accounts":\[\{"exe":"","home":"","id":"gm","label":"gm"\}\],"cwd":"","enabled":false,"fullScreen":true,"listed":true,"remoteControl":false\}' -and $s1 -notmatch 'settings payload .*"claude":\{"stripEnv"' -and
    $s1 -match 'settings payload \{"accountLabels":\{"claude:claude":"","gemini:gm":""\},.*"accountRules":\[\{"kind":"variable","name":"SLACK_MCP_TOKEN","note":"","way":"hide","who":"provider gemini"\},')
  Check '+ add account: a new row picks its provider (a button, Claude first); a click makes it a Gemini row' ($s1 -notmatch 'NO ZONE: hozone set-btn acct-prov:2' -and $s1 -match '(?m)^  box acct-prov 2:claude ' -and $s2 -match '(?m)^  box acct-prov 2:gemini ')
  Check 'the new Gemini row and the first row''s new label go out inside settings.agy (a new row''s id from its label), every Gemini account a row, never as a Claude account' (
    $s2 -match 'settings payload .*"agy":\{"accounts":\[\{"exe":"","home":"","id":"gm","label":"gmx"\},\{"exe":"","home":"D:\\\\agy2","id":"g2","label":"g2"\}\],"cwd":"","enabled":false,"fullScreen":true,"listed":true')
  Check '...and the rows'' places go out with them (the squares follow the table)' ($s2 -match 'settings payload \{"accountLabels":\{[^}]*\},"accountOrder":\[\{"key":"claude","provider":"claude"\},\{"key":"gm","provider":"gemini"\},\{"key":"g2","provider":"gemini"\}\]')
  Check 'a second Gemini account saved (the way a view of an earlier build sends it): it has its own square, after the first, which keeps its row and takes the label sent' ($s3 -match '(?m)^zone new-agy gm ' -and $s3 -match '(?m)^zone new-agy work ')
  Check '...and its square asks for a Gemini tile on THAT account' ($log -match 'BLOCKED newTile \[\{"agyAccount":"work","kind":"agy"\}\]')
  Check '...and its own row in the table, removable, with its folder box' ($s4 -match '(?m)^  box acct-prov 2:gemini ' -and $s4 -notmatch 'NO ZONE: hozone set-btn acct-rm:2' -and $s4 -notmatch 'NO ZONE: hozone edit set:acct:2:dir' -and $s4 -match 'settings payload .*"accounts":\[\{"exe":"","home":"","id":"gm","label":"gx"\},\{"exe":"","home":"D:/agy-work","id":"work","label":"gw"\}\]')
  Check 'every row has its place: up / down on the rows that can move that way; a click moves the row at once and the order goes out with Save' (
    $s4 -notmatch 'NO ZONE: hozone set-btn acct-rm:2' -and $s4 -match 'NO ZONE: hozone set-btn acct-up:0' -and $s4 -match 'NO ZONE: hozone set-btn acct-down:2' -and $log -match '(?m)^account order: gemini:gm claude:claude gemini:work' -and
    $s5 -match '(?m)^  box acct-prov 0:gemini ' -and $s5 -match '(?m)^  box acct-prov 1:claude ' -and $s5 -match 'settings payload \{"accountLabels":\{[^}]*\},"accountOrder":\[\{"key":"gm","provider":"gemini"\},\{"key":"claude","provider":"claude"\},\{"key":"work","provider":"gemini"\}\]')
  Check 'found, Claude off (--no-claude): no gm square (agyOption needs the Claude launch)' ($logN -match 'NO ZONE: zone new-agy gm' -and $logN -notmatch '(?m)^zone new-agy')
  Check 'absent: no gm square' ($log0 -match 'NO ZONE: zone new-agy gm' -and $log0 -notmatch '(?m)^zone new-agy')
  Check 'absent: no Gemini block, no Gemini row, a new row is a Claude row with nothing to pick; Save would send no agy and no list (the rules table goes out)' (
    $log0 -match 'NO ZONE: hozone set-check set-agy-on' -and $log0 -notmatch '(?m)^  box acct-prov \d+:gemini' -and $log0 -match 'NO ZONE: hozone set-btn acct-prov:1' -and $log0 -match '(?m)^  box acct-prov 1:claude ' -and $log0 -match 'NO ZONE: hozone edit set:set-claude-strip' -and
    $log0 -match 'settings payload ' -and $log0 -notmatch 'settings payload .*"agy":\{' -and $log0 -notmatch 'settings payload .*"claude":\{"stripEnv"' -and $log0 -match 'settings payload .*"accountRules":\[')
  Check 'nothing tried to start a session (only the shell tile the script opens)' (($log + $logN + $log0) -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|cloud))')
  Check 'scene == whole frame' ((NoMismatch $log) -and (NoMismatch $logN) -and (NoMismatch $log0))
}

# ---------------------------------------------------------------- 10b5. Codex and Grok accounts (2026-12-17; docs/PROVIDERS.md)
# Two Codex and two Grok accounts in settings.json (fake programs, as above): a square each, their rows in Settings >
# Accounts (folder, label, remote control), what Save sends, a Codex tile's move buttons, a Grok square's menu.
if (Want 'accounts') {
  '== accounts: a square per Codex and Grok account; their rows in Settings > Accounts; remote control per row; the move buttons'
  $hm = New-Temp 'home'; $d = New-Temp 'agents'; $fakeCx = Join-Path $d 'codex.exe'; $fakeGk = Join-Path $d 'grok.exe'; $fakeCl = Join-Path $d 'claude.exe'
  [IO.File]::WriteAllText($fakeCx, ''); [IO.File]::WriteAllText($fakeGk, ''); [IO.File]::WriteAllText($fakeCl, '')   # (a Claude found: its one row first)
  $work = Join-Path $d 'cx-work'; $lab = Join-Path $d 'gk-lab'
  $st = New-Temp 'st'
  $seed = @{ codexAccounts = @(@{ id = 'codex'; label = 'cx'; home = '' }, @{ id = 'work'; label = 'cw'; home = $work }); grokAccounts = @(@{ id = 'grok'; label = 'gk'; home = '' }, @{ id = 'lab'; label = 'gl'; home = $lab }) }
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null   # (the local deck's own state folder)
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), (ConvertTo-Json -Depth 6 -Compress $seed))
  $settingsTop = 'zone tool settings-btn; wait 600'
  $savedCx = $env:CLAUDE_DECK_CODEX; $savedGk = $env:CLAUDE_DECK_GROK; $savedCl = $env:CLAUDE_DECK_CLAUDE
  try {
    $env:CLAUDE_DECK_CODEX = $fakeCx; $env:CLAUDE_DECK_GROK = $fakeGk; $env:CLAUDE_DECK_CLAUDE = $fakeCl
    $log = Run 'accounts' ("click 60 800; wait 1200; move 700 450; shot shell-accounts-squares; dump zones; zone new-codex work; wait 300; zone new-grok lab; wait 300; rzone new-grok lab; wait 200; dump ozones; key Escape; wait 150; " +
      "faketile kind 'codex'; faketile codexAccount 'codex'; faketile codexState 'idle'; wait 200; dump zones; dump tips; shot shell-accounts-tile; " +
      "$settingsTop; shot shell-accounts-settings; dump ozones; ozone set-btn acct-rc:0; ozone set-btn acct-rc:4; wait 100; dump ozones; dump settings; ozone set-btn acct-login:2; wait 300") $st $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CODEX = $savedCx; $env:CLAUDE_DECK_GROK = $savedGk; $env:CLAUDE_DECK_CLAUDE = $savedCl }
  Check 'a square per Codex account and per Grok account, each under its account''s id' ($log -match '(?m)^zone new-codex codex ' -and $log -match '(?m)^zone new-codex work ' -and $log -match '(?m)^zone new-grok grok ' -and $log -match '(?m)^zone new-grok lab ')
  Check 'a click on one asks for a tile on THAT account (which a test blocks)' ($log -match 'BLOCKED newTile \[\{"codexAccount":"work","kind":"codex"\}\]' -and $log -match 'BLOCKED newTile \[\{"grokAccount":"lab","kind":"grok"\}\]')
  Check 'a Grok square''s menu: a new session without remote control (no "with": Grok has no start option for it)' ($log -match 'without remote control' -and $log -notmatch 'session with remote control')
  Check 'a Codex tile on one account has a move button to the other ("Move this Codex session to cw")' ($log -match "(?m)^zone tile-action \S+ \(open:work\)" -and $log -match "Move this Codex session to cw")
  Check 'Settings > Accounts: a row per Codex and Grok account after the Claude one, each with its provider' (
    $log -match '(?m)^  box acct-prov 1:codex ' -and $log -match '(?m)^  box acct-prov 2:codex ' -and $log -match '(?m)^  box acct-prov 3:grok ' -and $log -match '(?m)^  box acct-prov 4:grok ')
  Check '...no command box for them (one program for every account), a folder box, "sign in" on a saved row' ($log -match 'NO ZONE: hozone edit set:acct:2:kw' -or $log -notmatch '(?m)^  ozone edit set:acct:2:kw')
  Check 'remote control per row: a click cycles it (Claude on, Grok off) and Save sends settings.accountRemote; Codex''s row has none to pick' (
    $log -match 'settings payload .*"accountRemote":\{"claude:claude":"on","grok:lab":"off"\}' -and $log -notmatch 'set-btn acct-rc:1')
  Check 'Save sends the Codex and Grok rows as settings.codexAccounts / grokAccounts, and their places in accountOrder' (
    $log -match 'settings payload .*"codexAccounts":\[\{"home":"","id":"codex","label":"cx"\},\{"home":"[^"]*cx-work","id":"work","label":"cw"\}\]' -and $log -match 'settings payload .*"grokAccounts":\[' -and $log -match '"accountOrder":\[[^\]]*\{"key":"work","provider":"codex"\}')
  Check '"sign in" on a Codex row asks for a new session of THAT account' (([regex]::Matches($log, 'BLOCKED newTile \[\{"codexAccount":"work","kind":"codex"\}\]')).Count -ge 2)
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 10b2a. who is signed in, and a long email (2026-12-22)
# 2026-12-22: "I have signed in and none of them reflect that" (a Codex, Gemini or Grok row said only "sign in") and
# "clipping here" (an account's long email widened the who column and pushed every row's last buttons out of the panel).
# The Claude account here has no label, so its square shows the whole email: one square wider than half the line, and the
# squares then wrap by their own widths as they always have (never one equal square to a line).
if (Want 'signedrows') {
  '== signedrows: a signed-in Codex row says who; a long email leaves every row inside the panel, and its wide square does not put one square on each line'
  $hm = New-Temp 'home'; $d = New-Temp 'agents'; $fakeCx = Join-Path $d 'codex.exe'; $fakeGk = Join-Path $d 'grok.exe'; $fakeCl = Join-Path $d 'claude.exe'
  [IO.File]::WriteAllText($fakeCx, ''); [IO.File]::WriteAllText($fakeGk, ''); [IO.File]::WriteAllText($fakeCl, '')
  $work = Join-Path $d 'cx-work'; $lab = Join-Path $d 'gk-lab'
  $st = New-Temp 'st'
  $seed = @{ codexAccounts = @(@{ id = 'codex'; label = 'cx'; home = '' }, @{ id = 'work'; label = 'cw'; home = $work }); grokAccounts = @(@{ id = 'grok'; label = 'gk'; home = '' }, @{ id = 'lab'; label = 'gl'; home = $lab }) }
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), (ConvertTo-Json -Depth 6 -Compress $seed))
  $longMail = 'a.rather.long.first.and.last.name@a-long-company-name.example.com'
  [IO.File]::WriteAllText((Join-Path $hm '.claude.json'), ('{"oauthAccount":{"emailAddress":"' + $longMail + '"}}'))
  New-Item -ItemType Directory -Force $work | Out-Null; [IO.File]::WriteAllText((Join-Path $work 'auth.json'), '{"email":"pat.codex@example.com"}')   # (a made-up sign-in file: a name, no secret)
  $savedCx = $env:CLAUDE_DECK_CODEX; $savedGk = $env:CLAUDE_DECK_GROK; $savedCl = $env:CLAUDE_DECK_CLAUDE
  try {
    $env:CLAUDE_DECK_CODEX = $fakeCx; $env:CLAUDE_DECK_GROK = $fakeGk; $env:CLAUDE_DECK_CLAUDE = $fakeCl
    $log = Run 'signedrows' 'wait 1200; move 700 450; shot shell-signedrows-squares; dump zones; zone tool settings-btn; wait 600; shot shell-signedrows-settings; dump ozones' $st $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CODEX = $savedCx; $env:CLAUDE_DECK_GROK = $savedGk; $env:CLAUDE_DECK_CLAUDE = $savedCl }
  Check 'a Codex row whose folder is signed in says who (the name in its sign-in file); the other Codex row, not signed in, says nothing' (
    $log -match '(?m)^  box acct-signed 2:pat\.codex@example\.com ' -and $log -notmatch '(?m)^  box acct-signed 1:')
  $ends = @([regex]::Matches($log, '(?m)^  box acct-end (\d+) \[([\d.]+),[\d.]+ ([\d.]+)x') | ForEach-Object { [double]$_.Groups[2].Value + [double]$_.Groups[3].Value })
  # the panel's inner right edge: its own right end less the 14 of its margin (586 in a panel 600 wide, 886 in one 900 wide)
  $pm = [regex]::Match($log, '(?m)^settings \[([\d.-]+),[\d.-]+ ([\d.]+)x'); $inner = if ($pm.Success) { [double]$pm.Groups[1].Value + [double]$pm.Groups[2].Value - 14 } else { 0 }
  "  rows' right ends: $(($ends | Select-Object -First 5) -join ', ') (the panel's inner right edge is $inner)"
  Check 'with a long email on the Claude row, every row''s last button still ends inside the panel (the who column gives way)' ($inner -gt 300 -and $ends.Count -ge 5 -and @($ends | Where-Object { $_ -gt ($inner + 1) }).Count -eq 0)
  $sq = @([regex]::Matches($log, '(?m)^zone new-(?:acct|codex|grok) \S+ \[(\d+),(\d+) (\d+)x') | ForEach-Object { [pscustomobject]@{ Y = [int]$_.Groups[2].Value; W = [int]$_.Groups[3].Value } })
  $lines = @($sq | Group-Object Y | Sort-Object { [int]$_.Name })
  "  squares per line: $(($lines | ForEach-Object { $_.Count }) -join ',')"
  Check 'a square wider than half the line (the whole email) takes a line by its own width; the four short ones share the next line (not one square to a line)' (
    $sq.Count -eq 5 -and $lines.Count -eq 2 -and $lines[0].Count -eq 1 -and $lines[1].Count -eq 4)
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 10b2b. the squares in even lines (2026-12-22)
# the user, with 8 squares drawn as 7 on a line and one stretched across the width under them: "4 on the first line, sized as
# now, 3 on the second line, sized as the 4 line, but with more spacing between them"; "if they have an absurd number, it
# can add more lines". Seven Codex accounts with long labels + one Grok + the Claude row = 9 squares that cannot share a line.
if (Want 'squares') {
  '== squares: more squares than fit on one line are drawn in even lines, all the same width, a shorter line spread out'
  $hm = New-Temp 'home'; $d = New-Temp 'agents'; $fakeCx = Join-Path $d 'codex.exe'; $fakeGk = Join-Path $d 'grok.exe'; $fakeCl = Join-Path $d 'claude.exe'
  [IO.File]::WriteAllText($fakeCx, ''); [IO.File]::WriteAllText($fakeGk, ''); [IO.File]::WriteAllText($fakeCl, '')
  $st = New-Temp 'st'
  $cx = @(@{ id = 'codex'; label = 'codexone'; home = '' }); foreach ($i in 2..7) { $cx += @{ id = "c$i"; label = "codex00$i"; home = (Join-Path $d "cx$i") } }
  $seed = @{ codexAccounts = $cx; grokAccounts = @(@{ id = 'grok'; label = 'grokgrok'; home = '' }) }
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), (ConvertTo-Json -Depth 6 -Compress $seed))
  $savedCx = $env:CLAUDE_DECK_CODEX; $savedGk = $env:CLAUDE_DECK_GROK; $savedCl = $env:CLAUDE_DECK_CLAUDE
  try {
    $env:CLAUDE_DECK_CODEX = $fakeCx; $env:CLAUDE_DECK_GROK = $fakeGk; $env:CLAUDE_DECK_CLAUDE = $fakeCl
    $log = Run 'squares' 'click 60 800; wait 1200; move 700 450; shot shell-squares-lines; dump zones' $st $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CODEX = $savedCx; $env:CLAUDE_DECK_GROK = $savedGk; $env:CLAUDE_DECK_CLAUDE = $savedCl }
  $sq = @([regex]::Matches($log, '(?m)^zone new-(?:acct|agy|codex|grok) \S+ \[(-?\d+),(-?\d+) (\d+)x(\d+)\]') | ForEach-Object { [pscustomobject]@{ x = [int]$_.Groups[1].Value; y = [int]$_.Groups[2].Value; w = [int]$_.Groups[3].Value } })
  $lines = @($sq | Group-Object y | Sort-Object { [int]$_.Name })
  $counts = @($lines | ForEach-Object { $_.Count })
  $widths = @($sq | ForEach-Object { $_.w } | Sort-Object -Unique)
  "  squares per line: $($counts -join ','); widths: $($widths -join ',')"
  Check 'nine squares that cannot share a line: every one is drawn' ($sq.Count -eq 9)
  Check '...in even lines, the larger part first (no line with one stretched square)' ($lines.Count -ge 2 -and ($counts | Measure-Object -Maximum).Maximum - ($counts | Measure-Object -Minimum).Minimum -le 1 -and $counts[0] -ge $counts[-1])
  Check '...every square the same width (a pixel of rounding apart at most)' ($widths.Count -ge 1 -and $widths[-1] - $widths[0] -le 1)
  $short = @($lines | Where-Object { $_.Count -lt $counts[0] -and $_.Count -gt 1 })
  $full = $lines[0].Group | Sort-Object x
  $spread = $true; foreach ($l in $short) { $g = $l.Group | Sort-Object x; if ([math]::Abs($g[0].x - $full[0].x) -gt 1 -or [math]::Abs(($g[-1].x + $g[-1].w) - ($full[-1].x + $full[-1].w)) -gt 2) { $spread = $false } }
  Check '...a shorter line starts and ends where the full line does (its squares spread over the whole width)' $spread
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 10b3. Codex tiles (2026-12-16; core/deck/codex.hpp)
# CLAUDE_DECK_CODEX names the codex the deck finds: an empty file here (found: nothing ever runs it, a test's newTile for
# a Codex tile is blocked), a missing one there (absent: the deck as before Codex tiles).
if (Want 'codex') {
  '== codex: its square only while codex is found and sessions may start; its block in Settings > Providers; what Save sends'
  $hm = New-Temp 'home'; $cxDir = New-Temp 'codex'; $fakeCx = Join-Path $cxDir 'codex.exe'; [IO.File]::WriteAllText($fakeCx, '')
  $settingsTop = 'zone tool settings-btn; wait 600'
  $savedCx = $env:CLAUDE_DECK_CODEX
  $cxFill = '\e[2J\e[H' + (('x' * 100) + '\r\n') * 60
  try {
    $env:CLAUDE_DECK_CODEX = $fakeCx
    $log = Run 'codex-on' ("click 60 800; wait 1200; move 700 450; shot shell-codex-square; dump zones; zone new-codex codex; wait 300; $settingsTop; shot shell-codex-settings; dump ozones; " +
      "sscroll set-check set-codex-on; wait 250; hozone set-check set-codex-on; hozone edit set:set-codex-cwd; hozone edit set:set-codex-profile; hozone edit set:set-codex-strip; ozone edit set:set-codex-profile; text vine; wait 100; dump settings; " +
      "call saveSettings [{'codex':{'label':'cdx','profile':'vine'}}]; wait 900; move 700 450; shot shell-codex-label; dump zones; zone tool settings-btn; wait 400; " +
      "faketile kind 'codex'; faketile codexState 'busy'; faketile title 'Compose E1M8'; wait 150; shot shell-codex-tile; " +
      # what it says of its person and its jobs (meta codexQuestion / codexTasks, 2026-12-16): pictures, looked at
      "faketile codexQuestion 'Which scope?'; wait 150; shot shell-codex-asked; faketile codexState 'waiting'; wait 150; shot shell-codex-waiting; faketile codexQuestion null; faketile codexTasks ['18562']; faketile codexState 'idle'; faketile codexUsage {'session':{'used':50,'resetsAt':null},'week':{'used':12,'resetsAt':null}}; faketile context 74; faketile codexContext {'used':74,'tokens':191000,'window':258400,'level':'yellow'}; wait 600; shot shell-codex-job; dump zones; faketile codexTasks []; faketile codexState 'busy'; wait 100; " +
      "feed $cxFill; wait 300; dbl 700 200; wait 200; dump selection; shot shell-codex-copysel; rzone tile sel; wait 150; dump ozones; shot shell-codex-menu; menu Prompts; wait 150; dump ozones") (New-Temp 'st') $hm '--allow-claude'
    $logN = Run 'codex-noclaude' "click 60 800; wait 1200; move 700 450; dump zones; zone new-codex codex; wait 300" (New-Temp 'st') $hm '--no-claude'
    # Past has a Codex session of the (fake) disk: filtered to Codex's, picked, it asks for a tile that resumes it
    $hmP = New-Temp 'home'; $cxS = '01a28089-0000-7000-8000-00000000000a'; $day = Join-Path $hmP '.codex\sessions\2026\12\16'; New-Item -ItemType Directory -Force $day | Out-Null
    [IO.File]::WriteAllText((Join-Path $day "rollout-2026-12-16T16-02-56-$cxS.jsonl"), '{"timestamp":"2026-12-16T21:02:56Z","type":"session_meta","payload":{"id":"' + $cxS + '","cwd":"C:\\x","source":"cli"}}' + "`n")
    [IO.File]::WriteAllText((Join-Path $hmP '.codex\session_index.jsonl'), '{"id":"' + $cxS + '","thread_name":"a past Codex session"}' + "`n")
    $logP = Run 'codex-past' "click 60 800; wait 1200; zone past; wait 700; text codex; wait 200; shot shell-codex-past-list; dump ozones; ozone pull-row 0; wait 200; shot shell-codex-past-ask; ozone pull-yes 0; wait 300" (New-Temp 'st') $hmP '--allow-claude'
    $env:CLAUDE_DECK_CODEX = Join-Path $cxDir 'missing.exe'
    $log0 = Run 'codex-off' "click 60 800; wait 1200; move 700 450; dump zones; zone new-codex codex; wait 300; $settingsTop; dump ozones; hozone set-check set-codex-on; hozone edit set:set-codex-profile; dump settings" (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CODEX = $savedCx }
  Check 'found: the cx square is drawn (its zone new-codex, id codex)' ($log -match '(?m)^zone new-codex codex ')
  Check 'found: a click asks the deck for a Codex tile on its account (which a test blocks)' ($log -match 'BLOCKED newTile \[\{"codexAccount":"codex","kind":"codex"\}\]')
  Check 'Settings > Providers has Codex''s block: its switch (on), its folder, its profile and its kept-out list' (
    $log -notmatch 'NO ZONE: hozone set-check set-codex-on' -and $log -notmatch 'NO ZONE: hozone edit set:set-codex-cwd' -and $log -notmatch 'NO ZONE: hozone edit set:set-codex-profile' -and $log -notmatch 'NO ZONE: hozone edit set:set-codex-strip' -and $log -match '(?m)^  check set-codex-on 1')
  Check '...and Save would send it: enabled, the folder, the profile typed, the list as text' ($log -match 'settings payload .*"codex":\{"cwd":"","enabled":true,"profile":"vine","stripEnv":"SLACK_MCP_TOKEN, FLOOR_DB_URL, SSOT_DB_URL, GV_SHARED_SECRET, PLAN_PROD_WEBAPP_TOKEN, PLAN_PROD_WEBAPP_URL"\}')
  $after = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-codex-label.png')))
  Check 'a label saved in Settings: the square stays (its word is drawn from the deck''s meta)' ($after -match '(?m)^zone new-codex codex ')
  $menu = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-codex-tile.png')))
  Check 'a Codex tile: a selection is copied as it is made (copy on select, as in a terminal or Gemini tile; 2026-12-16)' (([regex]::Matches($menu, 'copy on select: \d+ chars')).Count -eq 1)
  # Pause, Prepare for compaction and End session with Codex's own texts (core/deck/codex_prompts.hpp), in both editions
  $cxRows = @('Prepare for compaction \(sub\)', 'End session', 'Prompts \(sub\)', 'Pause \(sub\)', 'Pause until restart \(sub\)', 'Resume \(sub\)' | Where-Object { $menu -match "(?m)^  $_ " })
  Check 'a Codex tile''s menu has Special prompt, Prepare for compaction, End session and (under Prompts) Pause / Pause until restart / Resume - and not what is not built for it (Connect)' (
    $menu -match '(?m)^ctx ' -and $menu -match 'Special prompt' -and $cxRows.Count -eq 6 -and $menu -notmatch 'Connect with')
  Check 'a Codex tile''s menu has its own Model (release 41: codex -m, typed) and no Effort (Codex takes one only through -c, deprecated)' ($menu -match '(?m)^  Model \(sub\)' -and $menu -notmatch '(?m)^  Effort')
  Check 'Past lists a Codex session, "codex" typed in its box finds it, and Open here asks for a tile that resumes it' ($logP -match ('BLOCKED newTile \[\{"account":"codex","cwd":"C:\\\\x","kind":"codex","sessionId":"' + $cxS + '"\}\]'))
  Check 'found, Claude off (--no-claude): no cx square (codexOption needs a deck that may start sessions)' ($logN -match 'NO ZONE: zone new-codex codex' -and $logN -notmatch '(?m)^zone new-codex')
  Check 'absent: no cx square, no Codex block in Settings, and Save would send no codex' ($log0 -match 'NO ZONE: zone new-codex codex' -and $log0 -notmatch '(?m)^zone new-codex' -and $log0 -match 'NO ZONE: hozone set-check set-codex-on' -and
    $log0 -match 'NO ZONE: hozone edit set:set-codex-profile' -and $log0 -match 'settings payload ' -and $log0 -notmatch 'settings payload .*"codex":\{')
  Check 'nothing tried to start a session (only the shell tile the script opens)' (($log + $logN + $log0) -notmatch '(?m)^call newTile \[\{"(account|codexAccount|kind":"(claude|agy|codex|cloud))')
  Check 'scene == whole frame' ((NoMismatch $log) -and (NoMismatch $logN) -and (NoMismatch $log0))
}

# ---------------------------------------------------------------- 10b3b. New-line keys and Codex's question as buttons (2026-12-17)
# feat/keys-and-questions: Shift+Enter by the selected tile's kind and settings.newlineKeys (core/input/newline.hpp; the
# shell's own half - the "\ then Enter" is the core's, core/test/deck/keys_scenarios.cpp), the boxes in Settings >
# Providers under each found program, and a question Codex asked with its options as buttons on its tile (meta
# codexQuestion / codexOptions / codexAnswer; the click is the deck's codexAnswer, which refuses the test's shell tile).
# Codex and Grok are found as fake files (as the codex and grok groups do); nothing is ever started but the shell tile.
if (Want 'keys') {
  '== keys: Shift+Enter by kind and box; the boxes in Settings > Providers; a Codex question''s options as buttons'
  $hm = New-Temp 'home'; $kDir = New-Temp 'keys'; $fakeCx = Join-Path $kDir 'codex.exe'; $fakeGk = Join-Path $kDir 'grok.exe'; $fakeCl = Join-Path $kDir 'claude.exe'; $fakeAg = Join-Path $kDir 'agy.exe'
  foreach ($f in @($fakeCx, $fakeGk, $fakeCl, $fakeAg)) { [IO.File]::WriteAllText($f, '') }
  $gkHome = New-Temp 'grokhome'; [IO.File]::WriteAllText((Join-Path $gkHome 'config.toml'), "[claude_compat]`nimported = true`n")
  $savedCx = $env:CLAUDE_DECK_CODEX; $savedGk = $env:CLAUDE_DECK_GROK; $savedGkHome = $env:GROK_HOME; $savedCl = $env:CLAUDE_DECK_CLAUDE; $savedAg = $env:CLAUDE_DECK_AGY
  try {
    $env:CLAUDE_DECK_CODEX = $fakeCx; $env:CLAUDE_DECK_GROK = $fakeGk; $env:GROK_HOME = $gkHome; $env:CLAUDE_DECK_CLAUDE = $fakeCl; $env:CLAUDE_DECK_AGY = $fakeAg
    # 1. Shift+Enter: a shell tile, then the same tile as Codex would show it (its kind), with the box on and off
    $logK = Run 'keys-shift' ("click 60 800; wait 1200; key shift+enter; wait 100; faketile kind 'codex'; key shift+enter; wait 100; " +
      "fakeset settings.newlineKeys {'codex':{'shiftEnter':false}}; wait 100; key shift+enter; wait 100; key alt+enter; wait 100; " +
      "faketile kind 'grok'; key shift+enter; wait 100; faketile kind 'shell'; key shift+enter; wait 100") (New-Temp 'st') $hm '--allow-claude'
    # 2. Settings > Providers: each found program's boxes; one switched off and what Save would send
    $logS = Run 'keys-settings-run' ("click 60 800; wait 1200; zone tool settings-btn; wait 600; " +
      "sscroll set-check set-nl-shift:claude; wait 300; shot shell-keys-settings-claude; hozone set-check set-nl-shift:claude; hozone set-check set-nl-bs:claude; " +
      "sscroll set-check set-nl-shift:agy; wait 300; shot shell-keys-settings-gemini; hozone set-check set-nl-shift:agy; hozone set-check set-nl-bs:agy; " +
      "sscroll set-check set-nl-shift:codex; wait 300; shot shell-keys-settings; dump ozones; hozone set-check set-nl-shift:codex; hozone set-check set-nl-bs:codex; hozone set-check set-nl-shift:grok; hozone set-check set-nl-bs:grok; " +
      "ozone set-check set-nl-bs:codex; ozone set-check set-nl-shift:grok; wait 100; dump settings; " +
      "call saveSettings [{'newlineKeys':{'codex':{'backslashEnter':false}}}]; wait 600; zone tool settings-btn; wait 300; zone tool settings-btn; wait 600; sscroll set-check set-nl-shift:codex; wait 300; dump settings") (New-Temp 'st') $hm '--allow-claude'
    # 3. a question Codex asked: its options as buttons (one row that wraps), a click, a waiting answer, two questions
    $logQ = Run 'keys-ask-run' ("click 60 800; wait 1200; faketile kind 'codex'; faketile codexState 'busy'; faketile title 'Compose E1M8'; " +
      "faketile codexQuestion 'Which scope should the change cover, and should the tests move with it?'; faketile codexOptions ['This project only','Everything in the repo','Only the files I named, nothing else'];  wait 200; move 700 450; shot shell-keys-ask; dump zones; " +
      "hzone cx-answer sel 1; wait 100; shot shell-keys-ask-hover; zone cx-answer sel 1; wait 600; dump screen; " +
      "faketile codexAnswer {'text':'Everything in the repo','note':'the session is busy'}; wait 200; move 700 450; shot shell-keys-ask-queued; " +
      "faketile codexAnswer null; faketile codexState 'idle'; faketile codexOptions []; faketile codexQuestion 'Which scope? (and 1 more question)'; wait 200; shot shell-keys-ask-two; dump zones; " +
      "faketile codexQuestion null; wait 200; dump zones") (New-Temp 'st') $hm '--allow-claude'
    $logN = Run 'keys-ask-many-run' ("click 60 800; wait 1200; faketile kind 'codex'; faketile codexState 'busy'; faketile title 'Renderer swap'; faketile codexQuestion 'Keep the old renderer as a fallback?'; faketile codexOptions ['Yes, keep it','No, remove it','Keep it until the next release','Ask me later','Only on Windows']; wait 200; move 700 450; shot shell-keys-ask-many; dump zones") (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CODEX = $savedCx; $env:CLAUDE_DECK_GROK = $savedGk; $env:GROK_HOME = $savedGkHome; $env:CLAUDE_DECK_CLAUDE = $savedCl; $env:CLAUDE_DECK_AGY = $savedAg }
  $ins = @([regex]::Matches($logK, '(?m)^input \S+ (.*)$') | ForEach-Object { $_.Groups[1].Value.Trim() })
  Check 'Shift+Enter: a shell tile, ESC CR; a Codex tile with no setting, ESC CR (as always)' ($ins.Count -ge 2 -and $ins[0] -eq '\e\x0d' -and $ins[1] -eq '\e\x0d')
  Check 'Shift+Enter: Codex''s box off - a plain Enter; Alt+Enter is still ESC CR (xterm''s)' ($ins.Count -ge 4 -and $ins[2] -eq '\x0d' -and $ins[3] -eq '\e\x0d')
  Check 'Shift+Enter: another kind (Grok) keeps its own box (on): ESC CR; a terminal tile keeps ESC CR whatever Codex''s box says' ($ins.Count -eq 6 -and $ins[4] -eq '\e\x0d' -and $ins[5] -eq '\e\x0d')
  Check 'Settings > Providers: Claude, Gemini, Codex and Grok each have "Shift+Enter makes a new line"; Codex and Grok "\ then Enter" too; Claude and Gemini a sentence, no box' (
    $logS -notmatch 'NO ZONE: hozone set-check set-nl-shift:claude' -and $logS -match 'NO ZONE: hozone set-check set-nl-bs:claude' -and
    $logS -notmatch 'NO ZONE: hozone set-check set-nl-shift:agy' -and $logS -match 'NO ZONE: hozone set-check set-nl-bs:agy' -and
    $logS -notmatch 'NO ZONE: hozone set-check set-nl-shift:codex' -and $logS -notmatch 'NO ZONE: hozone set-check set-nl-bs:codex' -and
    $logS -notmatch 'NO ZONE: hozone set-check set-nl-shift:grok' -and $logS -notmatch 'NO ZONE: hozone set-check set-nl-bs:grok')
  Check '...all on by default; switched off, Save sends them for the kinds shown (no \ box for Claude or Gemini)' ($logS -match 'settings payload .*"newlineKeys":\{"agy":\{"shiftEnter":true\},"claude":\{"shiftEnter":true\},"codex":\{"backslashEnter":false,"shiftEnter":true\},"grok":\{"backslashEnter":true,"shiftEnter":false\}\}')
  Check '...and a saved setting comes back into the boxes' ($logS -match '(?s)saveSettings.*settings payload .*"codex":\{"backslashEnter":false,"shiftEnter":true\}')
  $first = $logQ.Substring(0, [Math]::Max(0, $logQ.IndexOf('n-shell-keys-ask-hover.png')))
  Check 'a Codex question: its three options are buttons on the tile (zone cx-answer, index 0..2)' ($first -match '(?m)^zone cx-answer \S+ \(0\) ' -and $first -match '(?m)^zone cx-answer \S+ \(1\) ' -and $first -match '(?m)^zone cx-answer \S+ \(2\) ')
  Check '...a click asks the deck for that option (codexAnswer [id, 1]); the deck refuses a shell tile and its pane says so' ($logQ -match 'call codexAnswer \["[^"]+",1\]' -and $logQ -match 'no such Codex session')
  $afterTwo = $logQ.Substring([Math]::Max(0, $logQ.IndexOf('n-shell-keys-ask-two.png')))
  Check 'two questions in one call (no options): the text, no buttons; the question gone: nothing' ($logQ.IndexOf('n-shell-keys-ask-two.png') -gt 0 -and [regex]::Matches($afterTwo, '(?m)^zone cx-answer ').Count -eq 0)
  $rowsY = @([regex]::Matches($logN, '(?m)^zone cx-answer \S+ \(\d\) \[\d+,(\d+) ') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
  Check 'five options: the row wraps (two lines of buttons) and every option is still a button' ([regex]::Matches($logN, '(?m)^zone cx-answer ').Count -eq 5 -and $rowsY.Count -ge 2)
  Check 'nothing tried to start a session (only the shell tile the script opens)' (($logK + $logS + $logQ + $logN) -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|codex|grok|cloud))')
  Check 'scene == whole frame' ((NoMismatch $logK) -and (NoMismatch $logS) -and (NoMismatch $logQ) -and (NoMismatch $logN))
}

# ---------------------------------------------------------------- 10b4. Grok tiles (2026-12-17; core/deck/grok.hpp)
# CLAUDE_DECK_GROK names the grok the deck finds, as CLAUDE_DECK_CODEX does for Codex: an empty file here (found:
# nothing ever runs it, a test's newTile for a Grok tile is blocked), a missing one there (absent). GROK_HOME is a
# scratch folder of the test's own (its config.toml says [claude_compat] imported = true, and the test home has no
# ~/.claude/settings.json: the deck's fence would let it start), so this PC's ~/.grok is never read or written.
# NOT RUN by the session that wrote it (2026-12-17): another run had the suite.
if (Want 'grok') {
  '== grok: its square only while grok is found and sessions may start; its block in Settings > Providers; what Save sends; its tile, menu and Past'
  $hm = New-Temp 'home'; $gkDir = New-Temp 'grok'; $fakeGk = Join-Path $gkDir 'grok.exe'; [IO.File]::WriteAllText($fakeGk, '')
  $gkHome = New-Temp 'grokhome'; [IO.File]::WriteAllText((Join-Path $gkHome 'config.toml'), "[claude_compat]`nimported = true`n")
  $settingsTop = 'zone tool settings-btn; wait 600'
  $savedGk = $env:CLAUDE_DECK_GROK; $savedGkHome = $env:GROK_HOME
  $gkFill = '\e[2J\e[H' + (('x' * 100) + '\r\n') * 60
  try {
    $env:CLAUDE_DECK_GROK = $fakeGk; $env:GROK_HOME = $gkHome
    $log = Run 'grok-on' ("click 60 800; wait 1200; move 700 450; shot shell-grok-square; dump zones; zone new-grok grok; wait 300; $settingsTop; shot shell-grok-settings; dump ozones; " +
      "sscroll set-check set-grok-on; wait 250; hozone set-check set-grok-on; hozone edit set:set-grok-cwd; hozone edit set:set-grok-model; hozone edit set:set-grok-strip; ozone edit set:set-grok-model; text grok-4.5; wait 100; dump settings; " +
      "call saveSettings [{'grok':{'label':'gx','model':'grok-4.5'}}]; wait 900; move 700 450; shot shell-grok-label; dump zones; zone tool settings-btn; wait 400; " +
      "faketile kind 'grok'; faketile grokState 'busy'; faketile title 'Sketch a level'; wait 150; shot shell-grok-tile; " +
      # what it says it waits for (meta grokWaitingFor), its first-run screens (grokState setup), its jobs (grokTasks) and its context bar alone (grokContext): pictures, looked at
      "faketile grokState 'waiting'; faketile grokWaitingFor 'permission'; wait 150; shot shell-grok-permission; faketile grokWaitingFor 'question'; wait 150; shot shell-grok-question; faketile grokWaitingFor 'plan'; wait 150; shot shell-grok-plan; " +
      "faketile grokWaitingFor null; faketile grokState 'setup'; wait 150; shot shell-grok-setup; faketile grokState 'idle'; faketile grokTasks ['7f3c']; faketile context 74; faketile grokContext {'used':74,'tokens':95000,'window':128000,'level':'yellow'}; wait 600; shot shell-grok-job; dump zones; faketile grokTasks []; faketile grokState 'busy'; wait 100; " +
      "feed $gkFill; wait 300; dbl 700 200; wait 200; dump selection; shot shell-grok-copysel; rzone tile sel; wait 150; dump ozones; shot shell-grok-menu; menu Prompts; wait 150; dump ozones") (New-Temp 'st') $hm '--allow-claude'
    $logN = Run 'grok-noclaude' "click 60 800; wait 1200; move 700 450; dump zones; zone new-grok grok; wait 300" (New-Temp 'st') $hm '--no-claude'
    # Past has a Grok session of the (fake) disk, shaped as Grok writes it (sessions\<cwd percent-encoded>\<id>\summary.json;
    # cg/xai-grok-config/src/paths.rs encode_cwd_dirname, cg/xai-grok-shell/src/session/persistence.rs Summary): filtered to Grok's, picked, it asks for a tile that resumes it
    $hmP = New-Temp 'home'; $gkHomeP = New-Temp 'grokhome'; $gkS = '01a28089-0000-7000-8000-00000000000b'
    $sDir = Join-Path $gkHomeP ('sessions\C%3A%5Cx\' + $gkS); New-Item -ItemType Directory -Force $sDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $sDir 'summary.json'), '{"info":{"id":"' + $gkS + '","cwd":"C:\\x"},"session_summary":"","created_at":"2026-12-17T10:00:00.000Z","updated_at":"2026-12-17T10:05:00.000Z","num_messages":4,"num_chat_messages":4,"current_model_id":"grok-4.5","last_active_at":"2026-12-17T10:05:00.000Z","generated_title":"a past Grok session"}')
    $env:GROK_HOME = $gkHomeP
    $logP = Run 'grok-past' "click 60 800; wait 1200; zone past; wait 700; text grok; wait 200; shot shell-grok-past-list; dump ozones; ozone pull-row 0; wait 200; shot shell-grok-past-ask; ozone pull-yes 0; wait 300" (New-Temp 'st') $hmP '--allow-claude'
    $env:CLAUDE_DECK_GROK = Join-Path $gkDir 'missing.exe'; $env:GROK_HOME = $gkHome
    $log0 = Run 'grok-off' "click 60 800; wait 1200; move 700 450; dump zones; zone new-grok grok; wait 300; $settingsTop; dump ozones; hozone set-check set-grok-on; hozone edit set:set-grok-model; dump settings" (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_GROK = $savedGk; $env:GROK_HOME = $savedGkHome }
  Check 'found: the gk square is drawn (its zone new-grok, id grok)' ($log -match '(?m)^zone new-grok grok ')
  Check 'found: a click asks the deck for a Grok tile on its account (which a test blocks)' ($log -match 'BLOCKED newTile \[\{"grokAccount":"grok","kind":"grok"\}\]')
  Check 'Settings > Providers has Grok''s block: its switch (on), its folder, its model and its kept-out list' (
    $log -notmatch 'NO ZONE: hozone set-check set-grok-on' -and $log -notmatch 'NO ZONE: hozone edit set:set-grok-cwd' -and $log -notmatch 'NO ZONE: hozone edit set:set-grok-model' -and $log -notmatch 'NO ZONE: hozone edit set:set-grok-strip' -and $log -match '(?m)^  check set-grok-on 1')
  Check '...and Save would send it: enabled, the folder, the model typed, the list as text (Codex''s names by default)' ($log -match 'settings payload .*"grok":\{"cwd":"","enabled":true,"model":"grok-4.5","stripEnv":"SLACK_MCP_TOKEN, FLOOR_DB_URL, SSOT_DB_URL, GV_SHARED_SECRET, PLAN_PROD_WEBAPP_TOKEN, PLAN_PROD_WEBAPP_URL"\}')
  $after = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-grok-label.png')))
  Check 'a label saved in Settings: the square stays (its word is drawn from the deck''s meta)' ($after -match '(?m)^zone new-grok grok ')
  $menu = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-grok-tile.png')))
  Check 'a Grok tile: a selection is copied as it is made (copy on select: never a Ctrl+C, which can cancel a Grok turn)' (([regex]::Matches($menu, 'copy on select: \d+ chars')).Count -eq 1)
  # Pause, Prepare for compaction and End session with Grok's own texts (the grok.* prompt ids), in both editions
  $gkRows = @('Prepare for compaction \(sub\)', 'End session', 'Prompts \(sub\)', 'Pause \(sub\)', 'Pause until restart \(sub\)', 'Resume \(sub\)' | Where-Object { $menu -match "(?m)^  $_ " })
  Check 'a Grok tile''s menu has Special prompt, Prepare for compaction, End session and (under Prompts) Pause / Pause until restart / Resume - and not what is not built for it (Connect)' (
    $menu -match '(?m)^ctx ' -and $menu -match 'Special prompt' -and $gkRows.Count -eq 6 -and $menu -notmatch 'Connect with')
  Check 'a Grok tile''s menu has its own Model (grok -m, typed) and Effort (grok --reasoning-effort; release 41)' ($menu -match '(?m)^  Model \(sub\)' -and $menu -match '(?m)^  Effort \(sub\)')
  Check 'Past lists a Grok session (its summary.json), "grok" typed in its box finds it, and Open here asks for a tile that resumes it in its folder' ($logP -match ('BLOCKED newTile \[\{"account":"[^"]*","cwd":"C:\\\\x","kind":"grok","sessionId":"' + $gkS + '"\}\]'))
  Check 'found, Claude off (--no-claude): no gk square (grokOption needs a deck that may start sessions)' ($logN -match 'NO ZONE: zone new-grok grok' -and $logN -notmatch '(?m)^zone new-grok')
  Check 'absent: no gk square, no Grok block in Settings, and Save would send no grok' ($log0 -match 'NO ZONE: zone new-grok grok' -and $log0 -notmatch '(?m)^zone new-grok' -and $log0 -match 'NO ZONE: hozone set-check set-grok-on' -and
    $log0 -match 'NO ZONE: hozone edit set:set-grok-model' -and $log0 -match 'settings payload ' -and $log0 -notmatch 'settings payload .*"grok":\{')
  Check 'nothing tried to start a session (only the shell tile the script opens)' (($log + $logN + $logP + $log0) -notmatch '(?m)^call newTile \[\{"(account|grokAccount|kind":"(claude|agy|codex|grok|cloud))')
  Check 'nothing was made in the test''s Grok home but what the test wrote (the deck never writes Grok''s configuration or its sessions)' (
    @(Get-ChildItem -Recurse -Force $gkHome | Where-Object { -not $_.PSIsContainer }).Count -eq 1 -and @(Get-ChildItem -Recurse -Force $gkHomeP | Where-Object { -not $_.PSIsContainer }).Count -eq 1)
  Check 'scene == whole frame' ((NoMismatch $log) -and (NoMismatch $logN) -and (NoMismatch $logP) -and (NoMismatch $log0))
}

# ---------------------------------------------------------------- 10b5. any AI (release 41, 2026-12-17): a computer with no Claude
# CLAUDE_DECK_CLAUDE names a Claude that is not there (the deck's own search is never asked: the test's word is taken as
# it is), as the suite does for agy, Codex and Grok. What the deck offers then, what Settings says, and each effort
# level's own look (Settings > Tiles; core/deck/rules.hpp effortLook) on fake Claude tiles.
if (Want 'anyai') {
  '== anyai: no Claude on the computer - no Claude square, palette row or move-all; the line of what was found; Settings > Providers says where it looked; each effort level''s own look'
  $hm = New-Temp 'home'; $none = New-Temp 'noclaude'
  $savedCl = $env:CLAUDE_DECK_CLAUDE; $savedAgy = $env:CLAUDE_DECK_AGY
  $agyDir = New-Temp 'agy'; $fakeAgy = Join-Path $agyDir 'agy.exe'; [IO.File]::WriteAllText($fakeAgy, '')
  $settingsTop = 'zone tool settings-btn; wait 600'
  try {
    $env:CLAUDE_DECK_CLAUDE = Join-Path $none 'claude.exe'
    # 1. nothing at all: no square, one line saying so, no asks tile, Settings without Claude's own and without Asks
    $log = Run 'anyai-none' ("wait 1200; move 700 450; shot shell-anyai-none-sidebar; dump zones; dump tips; key ctrl+shift+p; wait 300; dump ozones; key esc; wait 200; " +
      "$settingsTop; shot shell-anyai-none-settings; sscroll edit set:set-prog-claude; wait 250; shot shell-anyai-none-providers; hozone edit set:set-prog-claude; sscroll edit set:set-prog-agy; wait 250; hozone edit set:set-prog-agy; sscroll edit set:set-prog-grok; wait 250; hozone edit set:set-prog-codex; hozone edit set:set-prog-grok; " +
      "sscroll set-check set-autotrust; sscroll set-check set-hib-enabled; sscroll set-check set-ask-pages; ozone edit set:set-prog-codex; text D:/nope/codex.exe; wait 100; dump settings; wheel 300 400 -6000; wait 200; shot shell-anyai-none-settings-end; zone tool settings-btn; wait 300; " +
      "zone new-tile; wait 1200; dump tiles") (New-Temp 'st') $hm '--allow-claude'
    # 2. only Gemini: its square, the line, the asks tile (Gemini sessions use ask pages), Claude's own settings still hidden
    $env:CLAUDE_DECK_AGY = $fakeAgy
    $logG = Run 'anyai-gemini' ("wait 1200; move 700 450; shot shell-anyai-gemini-sidebar; dump zones; dump tips; $settingsTop; sscroll set-check set-agy-on; wait 250; shot shell-anyai-gemini-settings; hozone set-check set-agy-on; sscroll set-check set-autotrust; sscroll set-check set-ask-pages; wait 250; hozone set-check set-ask-pages; dump settings") (New-Temp 'st') $hm '--allow-claude'
    # 3. Claude there (an empty file the deck is told of: nothing runs it): its square, no line for it; the effort rows and their looks
    $clDir = New-Temp 'claude'; $fakeCl = Join-Path $clDir 'claude.exe'; [IO.File]::WriteAllText($fakeCl, ''); $env:CLAUDE_DECK_CLAUDE = $fakeCl
    $env:CLAUDE_DECK_AGY = $savedAgy
    $tiles = ''
    foreach ($e in @('low', 'medium', 'high', 'xhigh', 'max', 'turbo')) { $tiles += "zone new-tile; wait 1300; faketile kind 'claude'; faketile effort '$e'; faketile title 'effort $e'; faketile status 'idle'; " }
    $look = "{'low':{'show':'none'},'medium':{'show':'both','color':'#22c55e'},'xhigh':{'color':'#f59e0b'},'max':{'show':'both','motion':false},'high':{'show':'tag','color':'#38bdf8'}}"
    $logE = Run 'anyai-effort' ("wait 1200; move 700 450; dump zones; $tiles wait 300; fakeset settings.effortStyle 'color'; wait 300; shot shell-anyai-effort-built-in; " +
      "fakeset settings.effortLook $look; wait 400; shot shell-anyai-effort-own; dump tips; " +
      "$settingsTop; sscroll set-select set-effort; wait 250; shot shell-anyai-effort-rows; dump ozones; hozone set-select set-effort; hozone set-select eff-show:max; hozone set-color eff:max; hozone set-check eff-motion:max; hozone set-btn eff-reset:max; " +
      "call saveSettings [{'effortLook':$look}]; wait 600; zone tool settings-btn; wait 300; $settingsTop; sscroll set-select set-effort; wait 250; shot shell-anyai-effort-rows-set; dump settings; ozone set-btn eff-reset:medium; wait 150; dump settings") (New-Temp 'st') $hm '--allow-claude'
    # 4. a Codex and a Grok tile with pages of their own (row 3.3): the ask mark on each, filed under its session
    $askFake = "fakeset asks [{'sessionId':'gk-s1','name':'q','account':'grok','rounds':[{'id':'ask_q_8cc87e28_r1_1217-1411_f97b','round':1,'total':1,'answered':0,'items':[{'qid':'Q1','title':'Color'}]}]},{'sessionId':'cx-s1','name':'c','account':'codex','rounds':[{'id':'ask_c_9dd98f39_r1_1217-1412_a1b2','round':1,'total':2,'answered':0,'items':[{'qid':'Q1','title':'A'},{'qid':'Q2','title':'B'}]}]}]; "
    $logA = Run 'anyai-asks' ("wait 1200; zone new-tile; wait 1300; faketile kind 'grok'; faketile grokSession 'gk-s1'; faketile title 'grok asks'; zone new-tile; wait 1300; faketile kind 'codex'; faketile codexSession 'cx-s1'; faketile title 'codex asks'; " +
      $askFake + "wait 400; move 700 450; shot shell-anyai-asks; dump tips") (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_CLAUDE = $savedCl; $env:CLAUDE_DECK_AGY = $savedAgy }
  Check 'asks (row 3.3): a Grok tile and a Codex tile each wear the ask mark of their own session''s page' (
    $logA -match "(?m)^tip tile \S+ '1 question waiting on an ask page \(F7\)'" -and $logA -match "(?m)^tip tile \S+ '2 questions waiting on an ask page \(F7\)'")
  Check 'asks (row 3.3): the asks tile finds their tiles (no "outside the deck" on their rows)' ($logA -match "(?m)^tip asks gk-s1 'q . grok'" -and $logA -match "(?m)^tip asks cx-s1 'c . codex'" -and $logA -notmatch 'runs outside the deck')
  Check 'no claude: the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'no claude: no Claude square, no Gemini, Codex or Grok square (none found)' ($log -notmatch '(?m)^zone new-(acct|agy|codex|grok) ')
  Check 'no claude: the new-session tile says what it found - nothing - and what to do' ($log -match "(?m)^tip programs line 'No AI program found \(Claude, Gemini, Codex, Grok\)")
  Check 'no claude: no move-all button, no asks tile' ($log -notmatch '(?m)^zone tool moveall-btn' -and $log -notmatch '(?m)^zone asks ')
  Check 'no claude: the palette has no "New Claude session" and no "Move every session"' ($log -match '(?m)^palette ' -and $log -notmatch 'New Claude session' -and $log -notmatch 'Move every session')
  Check 'no claude: Settings > Providers has a program box for each of the four, and none of Claude''s own settings, and no Asks' (
    $log -notmatch 'NO ZONE: hozone edit set:set-prog-(claude|agy|codex|grok)' -and $log -match 'NO SETTING: set-check set-autotrust' -and $log -match 'NO SETTING: set-check set-hib-enabled' -and $log -match 'NO SETTING: set-check set-ask-pages')
  Check 'no claude: Save would send the path typed for Codex' ($log -match 'settings payload .*"programs":\{"agy":"","claude":"","codex":"D:/nope/codex.exe","grok":""\}')
  Check 'no claude: a new terminal still opens' ($log -match 'call newTile \[\{"kind":"shell"\}\]')
  Check 'gemini only: its square, and the line names what was found and what was not' ($logG -match '(?m)^zone new-agy ' -and $logG -notmatch '(?m)^zone new-acct ' -and $logG -match "(?m)^tip programs line 'Found: Gemini\. Not found: Claude, Codex, Grok")
  Check 'gemini only: the asks tile and Settings > Asks are there (Gemini sessions use ask pages); Claude''s own settings are not' ($logG -match '(?m)^zone asks ' -and $logG -notmatch 'NO ZONE: hozone set-check set-ask-pages' -and $logG -match 'NO SETTING: set-check set-autotrust' -and $logG -notmatch 'NO ZONE: hozone set-check set-agy-on')
  Check 'claude there: its square, and the line names only what is missing' ($logE -match '(?m)^zone new-acct ' -and $logE -match "(?m)^tip programs line 'Found: Claude\. Not found: Gemini, Codex, Grok")
  $own = $logE.Substring([Math]::Max(0, $logE.IndexOf('n-shell-anyai-effort-own.png')))
  Check 'effort look: low shown as nothing (no tag), high as a tag; a word no row names (turbo) looks as high does' (
    $own -notmatch "tip tile \S+ 'effort level of the last answer'.*effort low" -and ([regex]::Matches($own, "(?m)^tip tile \S+ 'effort level of the last answer'")).Count -ge 3)
  Check 'effort rows: one row per level - shown as, its colour, max''s motion and a built-in button - drawn in Settings > Tiles' (
    $logE -notmatch 'NO ZONE: hozone set-select eff-show:max' -and $logE -notmatch 'NO ZONE: hozone set-color eff:max' -and $logE -notmatch 'NO ZONE: hozone set-check eff-motion:max' -and $logE -notmatch 'NO ZONE: hozone set-btn eff-reset:max')
  Check 'effort rows: Save sends each level as set (cleaned by the deck)' ($logE -match 'settings payload .*"effortLook":\{"high":\{"color":"#38bdf8","motion":true,"show":"tag"\},"low":\{"color":"","motion":true,"show":"none"\},"max":\{"color":"","motion":false,"show":"both"\},"medium":\{"color":"#22c55e","motion":true,"show":"both"\}')
  Check 'effort rows: "built-in" puts a row back' ($logE -match 'settings payload .*"medium":\{"color":"","motion":true,"show":""\}')
  Check 'nothing tried to start a session (only the shell tiles the scripts open)' (($log + $logG + $logE) -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|codex|grok|cloud))')
  Check 'no claude: nothing of Claude''s was made in the test''s home (no keyword file, no .claude)' (-not (Test-Path (Join-Path $hm '.claude-code-account-aliases')) -and -not (Test-Path (Join-Path $hm '.claude')))
  Check 'scene == whole frame' ((NoMismatch $log) -and (NoMismatch $logG) -and (NoMismatch $logE))
}

# ---------------------------------------------------------------- 10b4. the deck's skills (2026-12-16; core/deck/skills.hpp, deck_skills.cpp)
# Every deck here runs on a scratch state folder, so its button must install NOTHING; the home is a temp one all the same,
# and CODEX_HOME is cleared. The skills shown are this checkout's own (--assets).
if (Want 'skills') {
  '== skills: Settings > Providers > Deck skills - a line for each kind of session, the button, and no install from a scratch deck'
  $hm = New-Temp 'home'; $u8 = New-Object Text.UTF8Encoding $false
  foreach ($d in '.claude-aa\skills\prep-compact', '.claude-bb', '.codex') { New-Item -ItemType Directory -Force (Join-Path $hm $d) | Out-Null }
  [IO.File]::WriteAllText((Join-Path $hm '.claude-aa\skills\prep-compact\SKILL.md'), 'a skill of the person''s own', $u8)
  [IO.File]::WriteAllText((Join-Path $hm '.claude-code-account-aliases'), "alias claudeaa='CLAUDE_CONFIG_DIR=`"`$HOME/.claude-aa`" claude'`nalias claudebb='CLAUDE_CONFIG_DIR=`"`$HOME/.claude-bb`" claude'`n", $u8)
  $setOf = { param($n) $d = Join-Path $root $n; if (Test-Path -LiteralPath $d) { @([IO.Directory]::GetDirectories($d) | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'SKILL.md') }).Count } else { 0 } }
  $nc = & $setOf 'skills'; $nx = & $setOf 'skills-codex'
  $savedHome = $env:CODEX_HOME
  try {
    $env:CODEX_HOME = $null
    # (a tall window: the block is below the accounts, the rules and Claude's own, and a zone is there only where it is drawn)
    $log = Run 'skills' ("wait 1500; zone tool settings-btn; wait 1500; sscroll set-btn skills-install; wait 300; dump ozones; hozone set-btn skills-install; wait 100; shot shell-skills; " +
      "ozone set-btn skills-install; wait 900; dump ozones; shot shell-skills-said") (New-Temp 'st') $hm "--assets `"$root`"" -Size '1400x1500'
  } finally { $env:CODEX_HOME = $savedHome }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'Settings asks the deck what is installed (deckSkills)' ($log -match '(?m)^.*call deckSkills \[\]')
  Check "Claude's line: two accounts, one skill there, and that one is not the deck's copy" ($log -match "(?m)^  skills Claude: 1 of $(2 * $nc) installed \($nc skills, 2 accounts\), 1 of them not the deck's copy")
  Check "Codex's line where its home folder is; none for a Gemini that is not on this PC" ($(if ($nx) { $log -match "(?m)^  skills Codex: 0 of $nx installed " } else { $log -notmatch '(?m)^  skills Codex' }) -and $log -notmatch '(?m)^  skills Gemini')
  Check 'the commands'' line' ($log -match '(?m)^  skills Commands in ~/\.local/bin: 0 of 4 installed')
  Check 'the button is there, and a click asks the deck (installDeckSkills)' ($log -notmatch 'NO ZONE: hozone set-btn skills-install' -and $log -match 'call installDeckSkills \[\]')
  Check '...which a deck on a scratch state folder refuses, in words under the button' ($log -match '(?m)^  skills said Not installed: this deck runs on a scratch state folder')
  Check 'nothing was written into any account, ~/.codex or ~/.local/bin' (-not (Test-Path (Join-Path $hm '.claude-bb\skills')) -and -not (Test-Path (Join-Path $hm '.codex\skills')) -and -not (Test-Path (Join-Path $hm '.local\bin')) -and
    @([IO.Directory]::GetFiles((Join-Path $hm '.claude-aa\skills'), '*', 'AllDirectories')).Count -eq 1)
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 10b5. skill drafts (0.9.12; core/deck/skilldrafts.hpp, deck_skilldrafts.cpp)
# A skill a Codex session wrote into its start folder's .flight-deck\skill-drafts is listed under Deck skills in the deck's
# own words, read with "Read it" (a test opens no window: the shell logs what it would open), and only then offered for
# Install. Every deck here runs on a scratch state folder, so Install and Discard must change NOTHING. No Codex runs: the
# drafts lie in Codex's standard start folder (<home>\codex) of a temp home, and CODEX_HOME is cleared.
if (Want 'drafts') {
  '== drafts: Settings > Providers > Deck skills - a session''s draft skill is listed, read first, and never installed from a scratch deck'
  $hm = New-Temp 'home'; $u8 = New-Object Text.UTF8Encoding $false
  $dd = Join-Path $hm 'codex\.flight-deck\skill-drafts'
  foreach ($d in '.codex\skills', 'codex\.flight-deck\skill-drafts\night-notes', 'codex\.flight-deck\skill-drafts\prep-compact', 'codex\.flight-deck\skill-drafts\untitled') { New-Item -ItemType Directory -Force (Join-Path $hm $d) | Out-Null }
  $top = { param($n) "---`nname: $n`ndescription: `"What it is for.`"`n---`n`nWrite the night's notes into the work file.`n" }
  [IO.File]::WriteAllText((Join-Path $dd 'night-notes\SKILL.md'), (& $top 'night-notes'), $u8)
  [IO.File]::WriteAllText((Join-Path $dd 'prep-compact\SKILL.md'), (& $top 'prep-compact'), $u8)
  [IO.File]::WriteAllText((Join-Path $dd 'untitled\SKILL.md'), "Only words, no block at its top.`n", $u8)
  $savedHome = $env:CODEX_HOME
  try {
    $env:CODEX_HOME = $null
    $log = Run 'drafts' ("wait 1500; zone tool settings-btn; wait 1500; fakeset skillDrafts 3; wait 900; sscroll set-btn draft-read:0; wait 300; dump ozones; hozone set-btn draft-install:0; wait 100; shot shell-drafts; " +
      "ozone set-btn draft-read:0; wait 900; dump ozones; sscroll set-btn draft-install:0; wait 200; shot shell-drafts-read; " +
      "ozone set-btn draft-install:0; wait 900; dump ozones; ozone set-btn draft-discard:2; wait 900; dump ozones") (New-Temp 'st') $hm "--assets `"$root`"" -Size '1400x1500'
  } finally { $env:CODEX_HOME = $savedHome }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the draft is listed in the deck''s words: its name, the kind, that it is new' ($log -match '(?m)^  draft night-notes \(Codex\): a new skill, 1 file, \d+ bytes\s*$')
  Check 'a draft with one of the deck''s own names cannot be installed, and the line says why' ($log -match '(?m)^  draft prep-compact \(Codex\): cannot be installed: the deck ships a skill of this name')
  Check 'a draft without a name and a description at its top cannot either' ($log -match '(?m)^  draft untitled \(Codex\): cannot be installed: its SKILL\.md does not start with a name and a description')
  Check 'before Read it there is no Install button' ($log -match 'NO ZONE: hozone set-btn draft-install:0')
  Check 'Read it asks the deck for the text (skillDraftRead) and the shell opens it (a test only says so)' ($log -match 'call skillDraftRead \[\{' -and $log -match 'open draft text codex-night-notes\.txt \(\d+ bytes\)')
  Check '...and the draft is then marked read, with Install offered' ($log -match '(?m)^  draft night-notes \(Codex\): a new skill.*\[read\]' -and $log -notmatch 'NO ZONE: ozone set-btn draft-install:0')
  Check 'Install asks the deck (skillDraftInstall), which a deck on a scratch state folder refuses in words' ($log -match 'call skillDraftInstall \[\{' -and $log -match '(?m)^  draft said Not done: this deck runs on a scratch state folder')
  Check 'Discard asks the deck too (skillDraftDiscard), refused the same way' ($log -match 'call skillDraftDiscard \[\{')
  Check 'nothing was installed and no draft was removed' (@([IO.Directory]::GetFileSystemEntries((Join-Path $hm '.codex\skills'))).Count -eq 0 -and (Test-Path (Join-Path $dd 'night-notes\SKILL.md')) -and (Test-Path (Join-Path $dd 'untitled\SKILL.md')))
  Check 'scene == whole frame in every shot' (NoMismatch $log)
  # 0.9.14: the list was read once, when Settings opened; now the number of drafts moving while it is open asks for it again
  Check 'the number of drafts moved while Settings was open: the list is asked for again' (([regex]::Matches($log, 'call deckSkills \[\]')).Count -ge 2)
  # 0.9.14: a tile whose session left a draft wears a mark in the sidebar's row (a made-up Codex tile, told by the deck that one waits)
  $logm = Run 'drafts-mark' "click 60 800; wait 1200; faketile kind 'codex'; faketile title 'north'; wait 250; dump zones; faketile skillDrafts 1; wait 300; dump zones; dump tips; shot shell-drafts-mark" (New-Temp 'st') (New-Temp 'home')
  Check 'the mark''s run ended cleanly' ($logm -match '(?m)^exit 0')
  Check 'a tile whose session left a draft wears a mark in its row, only once the deck says so' (([regex]::Matches($logm, '(?m)^zone tile \S+ \(draft\) ')).Count -eq 1)
  Check '...and the mark''s tooltip says where to read the draft' ($logm -match "(?m)^tip tile \S+ \(draft\) 'A skill draft from this session waits for you: Settings > Providers > Deck skills'")
  Check 'scene == whole frame (the mark)' (NoMismatch $logm)
}

# ---------------------------------------------------------------- 10b1. a usage bar's tip over the whole bar, and between two bars (0.9.16)
# 2026-12-29: "mouse over yellow bar ... mouse over grey part; it should display when user mouses over either the
# filled in or grey part". A bar is 4 px high with 3 px to the next: the pointer's band is 7 px now, as on the Mac.
if (Want 'bartip') {
  '== bartip: a tile''s usage bars show their tip over the grey rest too, and in the gap between two bars'
  $usage = "{'acc1':{'state':'ok','at':1798579000000,'session':{'used':12,'resetsAt':'2026-12-29T23:00:00Z'},'week':{'used':79,'resetsAt':'2026-12-31T05:00:00Z'}}}"
  $setup = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'bar-s1'; faketile status 'idle'; faketile account 'acc1'; fakeset usage $usage; wait 600; "
  $log = Run 'bartip' ($setup + "dump zones; dump tips") (New-Temp 'st') (New-Temp 'home')
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  $bands = @([regex]::Matches($log, '(?m)^zone tile \S+ \[(\d+),(\d+) (\d+)x7\]'))
  Check 'each of the two bars has a band 7 high for the pointer: the bar''s 4 px and half the gap on either side' ($bands.Count -eq 2)
  Check 'their tips name the bar and its percent' ($log -match "(?m)^tip tile \S+ 'Session \(5 h\): 12%'" -and $log -match "(?m)^tip tile \S+ 'Week: 79%'")
  if ($bands.Count -eq 2) {
    $x = [int]$bands[0].Groups[1].Value; $w = [int]$bands[0].Groups[3].Value; $y0 = [int]$bands[0].Groups[2].Value; $y1 = [int]$bands[1].Groups[2].Value
    $probe = ''; for ($y = $y0 + 1; $y -le $y1 + 5; $y++) { $probe += "dump tipwhere $($x + $w - 3) $y; " }
    $probe += "dump tipwhere $($x + 3) $($y1 + 3); dump tipwhere $($x + $w - 3) $($y1 + 3); dump tipwhere $($x + $w - 3) $($y0 - 6)"
    $log2 = Run 'bartip-at' ($setup + $probe) (New-Temp 'st') (New-Temp 'home')
    $tw = @([regex]::Matches($log2, "(?m)^tipwhere [\d.]+,[\d.]+ '([^']*)'") | ForEach-Object { $_.Groups[1].Value })
    $n = $y1 + 5 - $y0
    Check 'at the bars'' grey right end every row from the first bar down to the second gives a tip: none is dead, the gap included' ($tw.Count -eq $n + 3 -and @($tw[0..($n - 1)] | Where-Object { $_ -notmatch '^(Session \(5 h\): 12%|Week: 79%)$' }).Count -eq 0)
    Check '...the first bar''s, then the second''s' ((@($tw[0..($n - 1)]) -join '|') -match '^(Session \(5 h\): 12%\|)+(Week: 79%\|)*Week: 79%$')
    Check 'the week bar says the same over its filled part and over its grey rest' ($tw.Count -eq $n + 3 -and $tw[$n] -eq 'Week: 79%' -and $tw[$n + 1] -eq 'Week: 79%')
    Check 'above the bars there is no bar''s tip' ($tw.Count -eq $n + 3 -and $tw[$n + 2] -notmatch 'Session|Week')
  }
}

# ---------------------------------------------------------------- 10b1a. Settings lists the deck's triggers (0.9.17)
# 2026-12-28, of the parked projects: "The list of triggers in Settings". Terminal > Triggers: a row per trigger
# with the deck's own line (core/deck/deck_more.cpp triggersView), Turn on / Turn off, Remove, a box to add one. Live:
# each button is a call to the deck, nothing waits for Save, and the list follows the deck's triggers while it is open.
if (Want 'triggers') {
  '== triggers: Settings > Terminal > Triggers - the list, a new one, on and off, removed; it follows the deck'
  $st = New-Temp 'st'
  $log = Run 'triggers' ("click 60 800; wait 1200; zone tool settings-btn; wait 800; sscroll edit set:trig-new; wait 300; shot shell-trig-open; dump ozones; hozone set-btn trig-add; hozone edit set:trig-new; " +
    "ozone set-btn trig-add; wait 200; shot shell-trig-noname; dump ozones; " +
    "ozone edit set:trig-new; text bad name!; ozone set-btn trig-add; wait 700; shot shell-trig-badname; dump ozones; " +
    "ozone edit set:trig-new; key ctrl+a; text build_green; key enter; wait 800; sscroll edit set:trig-new; wait 300; shot shell-trig-added; hozone set-btn trig-on:build_green; hozone set-btn trig-off:build_green; hozone set-btn trig-del:build_green; dump ozones; " +
    "ozone set-btn trig-on:build_green; wait 800; shot shell-trig-on; hozone set-btn trig-on:build_green; hozone set-btn trig-off:build_green; hozone set-btn trig-del:build_green; dump ozones; " +
    "call triggerSet ['from_call',true]; wait 1000; sscroll edit set:trig-new; wait 300; shot shell-trig-followed; hozone set-btn trig-off:from_call; dump ozones; " +
    "ozone edit set:trig-new; text build_green; ozone set-btn trig-add; wait 300; shot shell-trig-twice; dump ozones; " +
    "ozone set-btn trig-off:build_green; wait 800; shot shell-trig-off; hozone set-btn trig-on:build_green; hozone set-btn trig-off:build_green; hozone set-btn trig-del:build_green; dump ozones; " +
    "ozone set-btn trig-del:build_green; wait 800; shot shell-trig-removed; hozone set-btn trig-on:build_green; hozone set-btn trig-off:build_green; hozone set-btn trig-del:build_green; dump ozones; ozone set-btn cancel; wait 300") $st (New-Temp 'home') -Size '1400x1500'
  $seg = { param($t, $a, $b) $i = $t.IndexOf("shell-trig-$a.png"); $j = if ($b) { $t.IndexOf("shell-trig-$b.png") } else { $t.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $t.Substring($i, $j - $i) } }
  $t1 = & $seg $log 'open' 'noname'; $t2 = & $seg $log 'noname' 'badname'; $t3 = & $seg $log 'badname' 'added'; $t4 = & $seg $log 'added' 'on'
  $t5 = & $seg $log 'on' 'followed'; $t6 = & $seg $log 'followed' 'twice'; $t7 = & $seg $log 'twice' 'off'; $t8 = & $seg $log 'off' 'removed'; $t9 = & $seg $log 'removed' $null
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'Settings asks the deck for its triggers when it opens' ($log -match '(?m)^call triggersView \[\]')
  Check 'no trigger yet: the block is there with its box and its Add button, and no row' ($t1 -match '(?m)^  triggers 0\r?$' -and $t1 -match "(?m)^  trigger box ''" -and $t1 -notmatch 'NO ZONE: hozone set-btn trig-add' -and $t1 -notmatch 'NO ZONE: hozone edit set:trig-new' -and $t1 -notmatch '(?m)^  trigger \S+ (on|off) ')
  Check 'Add with nothing typed asks for a name; neither that nor a name already in the list asks the deck (two triggerDeclare in all)' ($t2 -match '(?m)^  triggers said Type a name for it first\.' -and ([regex]::Matches($log, '(?m)^call triggerDeclare ')).Count -eq 2)
  Check 'a name the deck refuses: said under the box in plain words, the box keeps what was typed' ($log -match '(?m)^call triggerDeclare \["bad name!"\]' -and $t3 -match "(?m)^  triggers said Not added: a trigger's name is letters, digits, \. _ and - only, 64 at most\." -and $t3 -match "(?m)^  trigger box 'bad name!'" -and $t3 -match '(?m)^  triggers 0\r?$')
  Check 'Enter in the box adds it: the row with the deck''s line, off; the box is empty again' ($log -match '(?m)^call triggerDeclare \["build_green"\]' -and $t4 -match '(?m)^  trigger build_green off \| Off; never turned on\. No prompt waits for it\.' -and $t4 -match "(?m)^  trigger box ''" -and $t4 -notmatch '(?m)^  triggers said ')
  Check '...with Turn on and Remove on its row' ($t4 -match '(?m)^  box trig build_green:off ' -and $t4 -notmatch 'NO ZONE: hozone set-btn trig-on:build_green' -and $t4 -notmatch 'NO ZONE: hozone set-btn trig-del:build_green' -and $t4 -match 'NO ZONE: hozone set-btn trig-off:build_green')
  Check 'Turn on: at once, with no Save; the line says since when and that it was this deck' ($log -match '(?m)^call triggerSet \["build_green",true\]' -and $t5 -match '(?m)^  trigger build_green on \| On since \d\d:\d\d, turned on at this deck\. No prompt waits for it\.' -and $t5 -match '(?m)^  box trig build_green:on ' -and $t5 -notmatch 'NO ZONE: hozone set-btn trig-off:build_green' -and $t5 -match 'NO ZONE: hozone set-btn trig-on:build_green')
  Check 'a trigger set elsewhere while Settings is open shows by itself (the list follows the deck)' ($t6 -match '(?m)^  triggers 2\r?$' -and $t6 -match '(?m)^  trigger from_call on \| On since \d\d:\d\d, turned on at this deck\.' -and $t6 -notmatch 'NO ZONE: hozone set-btn trig-off:from_call')
  Check 'a name that is in the list is not added twice' ($t7 -match '(?m)^  triggers said build_green is already in the list\.' -and $t7 -match '(?m)^  triggers 2\r?$')
  Check 'Turn off: off again, and the line says when it was last on' ($log -match '(?m)^call triggerSet \["build_green",false\]' -and $t8 -match '(?m)^  trigger build_green off \| Off; last turned on \d\d:\d\d\. No prompt waits for it\.' -and $t8 -notmatch 'NO ZONE: hozone set-btn trig-on:build_green')
  Check 'Remove: the row is gone, and the panel says so' ($log -match '(?m)^call triggerRemove \["build_green"\]' -and $t9 -match '(?m)^  triggers said Removed build_green\.' -and $t9 -match '(?m)^  triggers 1\r?$' -and $t9 -notmatch '(?m)^  trigger build_green ' -and $t9 -match 'NO ZONE: hozone set-btn trig-on:build_green' -and $t9 -match 'NO ZONE: hozone set-btn trig-del:build_green')
  $tj = $null; try { $tj = Get-Content -Raw (Join-Path $st 'local\triggers.json') | ConvertFrom-Json } catch {}
  Check 'the deck''s own file has what the panel did, with nothing saved from the panel (Cancel)' ($tj -and $tj.triggers.from_call.value -eq $true -and -not $tj.triggers.build_green -and $log -notmatch 'call saveSettings')
}

# ---------------------------------------------------------------- 10b2. what each account sees: the rules table (settings.hpp; core/deck/deck_rules.cpp)
if (Want 'rules') {
  '== rules: Settings > Accounts > What each account sees - labels and "why" per account, the rules table, what Save sends'
  $hm = New-Temp 'home'; $agyDir = New-Temp 'agy'; $fakeAgy = Join-Path $agyDir 'agy.exe'; [IO.File]::WriteAllText($fakeAgy, '')
  $savedAgy = $env:CLAUDE_DECK_AGY
  try {
    $env:CLAUDE_DECK_AGY = $fakeAgy
    $log = Run 'rules' ("click 60 800; wait 1200; zone tool settings-btn; wait 600; shot shell-rules-open; dump ozones; " +
      "hozone edit set:acct:0:labels; hozone edit set:acct:1:labels; hozone set-btn acct-why:0; hozone set-btn acct-why:1; hozone set-btn rule-kind:0; hozone edit set:rule:0:name; hozone set-btn rule-way:0; hozone edit set:rule:0:who; hozone edit set:rule:0:note; hozone set-btn rule-rm:5; hozone set-btn rule-add; " +
      "ozone set-btn acct-why:1; wait 150; shot shell-rules-why; dump ozones; ozone set-btn acct-why:1; wait 100; " +
      "ozone edit set:acct:0:labels; text Company; ozone set-btn rule-add; wait 150; ozone edit set:rule:6:name; text KEEP_X; ozone edit set:rule:6:who; text label company; ozone set-btn rule-way:6; wait 80; " +
      "ozone set-btn rule-add; wait 150; ozone set-btn rule-kind:7; wait 80; ozone set-btn rule-kind:7; wait 80; ozone set-btn rule-feat:7; wait 80; ozone edit set:rule:7:who; text provider gemini; ozone edit set:rule:7:note; text no sends; " +
      "ozone set-btn rule-rm:0; wait 150; move 700 450; shot shell-rules-table; dump ozones; dump settings; " +
      "call saveSettings [{'accountLabels':{'claude:claude':'Company'},'accountRules':[{'kind':'feature','name':'send','way':'hide','who':'label company','note':''}]}]; wait 900; zone tool settings-btn; wait 300; zone tool settings-btn; wait 600; shot shell-rules-saved; dump ozones; dump settings") (New-Temp 'st') $hm '--allow-claude'
  } finally { $env:CLAUDE_DECK_AGY = $savedAgy }
  $seg = { param($t, $a, $b) $i = $t.IndexOf("n-shell-rules-$a.png"); $j = if ($b) { $t.IndexOf("n-shell-rules-$b.png") } else { $t.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $t.Substring($i, $j - $i) } }
  $r1 = & $seg $log 'open' 'why'; $r2 = & $seg $log 'why' 'table'; $r3 = & $seg $log 'table' 'saved'; $r4 = & $seg $log 'saved' $null
  Check 'under the accounts: a labels box and "why" for each saved account' ($r1 -match '(?m)^  box acct-labels claude:claude ' -and $r1 -match '(?m)^  box acct-labels gemini:gm ' -and $r1 -notmatch 'NO ZONE: hozone edit set:acct:0:labels' -and $r1 -notmatch 'NO ZONE: hozone edit set:acct:1:labels' -and $r1 -notmatch 'NO ZONE: hozone set-btn acct-why:0' -and $r1 -notmatch 'NO ZONE: hozone set-btn acct-why:1')
  Check 'the rules table opens with Gemini''s list of an earlier release: six rows, each "variable <name> hidden from", with its boxes, its buttons and its x' (
    ([regex]::Matches($r1, '(?m)^  box rule-row \d+:variable:hide:')).Count -eq 6 -and $r1 -match '(?m)^  box rule-row 0:variable:hide:SLACK_MCP_TOKEN ' -and $r1 -notmatch 'NO ZONE: hozone set-btn rule-kind:0' -and $r1 -notmatch 'NO ZONE: hozone edit set:rule:0:name' -and
    $r1 -notmatch 'NO ZONE: hozone set-btn rule-way:0' -and $r1 -notmatch 'NO ZONE: hozone edit set:rule:0:who' -and $r1 -notmatch 'NO ZONE: hozone edit set:rule:0:note' -and $r1 -notmatch 'NO ZONE: hozone set-btn rule-rm:5' -and $r1 -notmatch 'NO ZONE: hozone set-btn rule-add')
  Check '"why" on the Gemini account opens its view under its row (and the rows below move down); a second click shuts it' ($r2 -match '(?m)^  box acct-why gemini:gm ' -and $r1 -notmatch '(?m)^  box acct-why ' -and $r3 -notmatch '(?m)^  box acct-why ')
  Check 'a label typed, a rule added on it (its way flipped to "kept to"), a feature rule (two clicks on the kind, one on the feature), the first row removed: the table shows them' (
    $r3 -match '(?m)^  box rule-row 0:variable:hide:FLOOR_DB_URL ' -and $r3 -match '(?m)^  box rule-row 5:variable:keep:KEEP_X ' -and $r3 -match '(?m)^  box rule-row 6:feature:hide:send ' -and $r3 -notmatch '(?m)^  box rule-row 7:')
  Check '...and Save would send the table as typed and the labels by account' (
    $r3 -match 'settings payload \{"accountLabels":\{"claude:claude":"Company","gemini:gm":""\},' -and $r3 -match '"accountRules":\[\{"kind":"variable","name":"FLOOR_DB_URL","note":"","way":"hide","who":"provider gemini"\},' -and
    $r3 -match '\{"kind":"variable","name":"KEEP_X","note":"","way":"keep","who":"label company"\},\{"kind":"feature","name":"send","note":"no sends","way":"hide","who":"provider gemini"\}\]')
  Check 'a table saved by the deck comes back clean: the one feature row, the label in lower case' ($r4 -match '(?m)^  box rule-row 0:feature:hide:send ' -and $r4 -notmatch '(?m)^  box rule-row 1:' -and $r4 -match 'settings payload \{"accountLabels":\{"claude:claude":"company","gemini:gm":""\},' -and $r4 -match '"accountRules":\[\{"kind":"feature","name":"send","note":"","way":"hide","who":"label company"\}\]')
  Check 'nothing tried to start a session (only the shell tile the script opens)' ($log -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|cloud))')
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 10c. the Ctrl+C guard (20-terminals.js COPY_GUARD_MS)
# ---------------------------------------------------------------- 10b5. release 41, feat/agent-links: who owns the mouse is the
# program's modes (row 2.4), "copy a selection even when the program does not" (2026-12-17), and the view's side of
# rows 3.7 (a Gemini, Codex or Grok tile's sleep and wake buttons) and 3.5 (Connect on a Codex or Grok tile). A shell tile
# stands in for each program: the test writes the modes a full-screen program switches on (alternate screen, mouse
# tracking 1002 + SGR 1006) into its pane and says which kind it is (faketile); nothing runs a real program.
if (Want 'agentui') {
  '== agentui: a drag the program took - copied by the deck only when the program did not; Ctrl+Home to a program that tracks the mouse; sleep / wake and Connect on Gemini, Codex and Grok tiles'
  $fs = '\e[?1049h\e[?1002h\e[?1006h\e[2J\e[H' + ((1..30 | ForEach-Object { "row $_ " + ('word' * 16) + '\r\n' }) -join '')   # (each row its own: a scroll shows)
  $drag = 'down 640 200; move 760 200; move 900 230; up 900 230; wait 700'
  $tb = "{'sleep':{'on':true,'label':''},'wake':{'on':true,'label':''}}"
  $log = Run 'agentui' ("click 60 800; wait 1500; faketile kind 'agy'; wait 150; feed $fs; wait 300; " +
    # 1. a drag the program did not copy: the deck copies it; a Ctrl+C right after is held back once
    "$drag; dump selection; key ctrl+c; wait 200; shot shell-agentui-copied; " +
    # 2. a program that copies (another program's copy moves the clipboard): left to it
    "down 640 260; move 900 260; up 900 260; clipset its own copy; wait 700; " +
    # 3. the screen scrolls under the drag: nothing copied
    "down 640 300; move 900 300; feed \e[2S; up 900 300; wait 700; " +
    # 4. a click and a double click: never a copy
    "down 640 320; up 640 320; wait 700; dbl 640 320; wait 700; " +
    # 5. Codex, Grok and (since 0.9.2, 2026-12-18) Claude tiles: on by default; the palette's row for the Claude tile
    "faketile kind 'codex'; wait 150; feed $fs; wait 200; $drag; faketile kind 'grok'; wait 150; feed $fs; wait 200; $drag; " +
    "faketile kind 'claude'; wait 150; feed $fs; wait 200; $drag; key ctrl+shift+p; wait 300; dump ozones; key esc; wait 200; " +
    # 6. Ctrl+Home with the program tracking the mouse on the MAIN screen: the program's key, not the deck's scroll
    "faketile kind 'grok'; wait 150; feed \e[?1049l\e[?1002h\e[?1006h; wait 200; key ctrl+home; wait 200; " +
    # 7. Settings > Tiles: the four boxes, this PC's own; Save keeps a change in config.json
    "zone tool settings-btn; wait 600; sscroll set-check set-copyany-agy; wait 250; hozone set-check set-copyany-claude; hozone set-check set-copyany-agy; ozone set-check set-copyany-codex; wait 100; ozone set-btn save; wait 600; key esc; wait 300; " +
    # 8. a Codex tile: Connect in its menu (meta links), its sleep button once its session is on disk (meta sleepable), wake while asleep
    "faketile kind 'codex'; faketile status 'shell'; faketile links [{'id':'abc123','other':'zz','otherTitle':'The other one','channel':'deck','by':'user','purpose':''}]; faketile sleepable false; fakeset settings.tileButtons $tb; wait 300; shot shell-agentui-nosleep; dump zones; " +
    "faketile sleepable true; wait 300; shot shell-agentui-sleep; dump zones; rzone tile sel; wait 200; dump ozones; key esc; " +
    "faketile status 'asleep'; faketile asleep true; wait 300; shot shell-agentui-wake; dump zones") (New-Temp 'st') (New-Temp 'home')
  $seg = { param($from, $to) $a = $log.IndexOf($from); $b = if ($to) { $log.IndexOf($to) } else { $log.Length }; if ($a -lt 0) { '' } else { $log.Substring($a, [Math]::Max(0, $b - $a)) } }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'a drag the program took and did not copy: the deck copies the dragged range (it made no selection of its own)' ($log -match 'program drag: copied by the deck: \d+ chars')
  Check '...and a Ctrl+C right after it is held back once (a Ctrl+C too many cancels a Grok turn, ends a Gemini session)' ($log -match 'ctrl\+c not sent: just copied' -and $log -notmatch 'input \S+ \\x03')
  Check 'a program that copied it (the clipboard moved): never overwritten' ($log -match 'program drag: the clipboard changed: the program copied it')
  Check 'the screen scrolled under the drag: nothing copied' ($log -match 'program drag: the screen changed under the drag: nothing copied')
  Check 'a click and a double click: never a copy (six drags in all, a line each)' (([regex]::Matches($log, 'program drag: ')).Count -eq 6)
  Check 'Codex, Grok and Claude tiles: copied as Gemini''s (0.9.2: a Claude tile is on by default on Windows)' (([regex]::Matches($log, 'program drag: copied by the deck: \d+ chars')).Count -eq 4 -and $log -notmatch 'program drag: not copied by the deck \(off for this kind\)')
  Check 'the palette has the row for the selected tile''s kind (Claude Code: on, "turn off")' ($log -match 'Copy a selection even when Claude Code does not: turn off')
  Check 'Ctrl+Home with the program tracking the mouse on the main screen: the key goes to it' ($log -match 'input \S+ \\e\[1;5H')
  Check 'Settings > Tiles: the four boxes; Save keeps the change in config.json, this PC''s own' ($log -notmatch 'NO ZONE: hozone set-check set-copyany-claude' -and $log -notmatch 'NO SETTING: set-check set-copyany-agy' -and $log -match 'copy when the program does not kept: \{[^}]*"codex":false')
  $ns = & $seg 'n-shell-agentui-nosleep.png' 'n-shell-agentui-sleep.png'; $sl = & $seg 'n-shell-agentui-sleep.png' 'n-shell-agentui-wake.png'; $wk = & $seg 'n-shell-agentui-wake.png' $null
  Check 'a Codex tile: no sleep button until the deck says its session is on disk (sleepable), then one' ($ns -notmatch '(?m)^zone tile-action \S+ \(sleep\)' -and $sl -match '(?m)^zone tile-action \S+ \(sleep\)')
  Check 'a Codex tile: its connections in its menu (Disconnect, as on a Claude or Gemini tile)' ($sl -match 'Disconnect The other one')
  Check 'asleep: its wake button' ($wk -match '(?m)^zone tile-action \S+ \(wake\)')
  Check 'scene == whole frame' (NoMismatch $log)

  # a PC where somebody set the Claude box by hand keeps it: off stays off
  $stOff = New-Temp 'st'; [IO.File]::WriteAllText((Join-Path $stOff 'config.json'), '{"mode":"local","copyWhenProgramDoesNot":{"claude":false}}')
  $log = Run 'agentui-claudeoff' ("click 60 800; wait 1500; faketile kind 'claude'; wait 150; feed $fs; wait 300; $drag; key ctrl+shift+p; wait 300; dump ozones; key esc") $stOff (New-Temp 'home')
  Check 'a Claude box set to off by hand stays off: the drag is left to Claude Code, the palette offers "turn on"' ($log -match 'program drag: not copied by the deck \(off for this kind\)' -and $log -notmatch 'program drag: copied by the deck' -and $log -match 'Copy a selection even when Claude Code does not: turn on')

  # 0.9.2 (2026-12-19: "there might be an issue copying on selection when there are many active sessions open in
  # multiple windows"): a session that goes on printing keeps its copy (the text is the release's), a clipboard another
  # program holds is tried again, a check that comes late still copies, and a copy that could not be made says so
  $log = Run 'agentui-busy' ("click 60 800; wait 1500; faketile kind 'agy'; wait 150; feed $fs; wait 300; clipset before; " +
    # 1. the session prints right after the release (the screen scrolls): what was dragged over is copied all the same
    "down 640 200; move 900 200; up 900 200; feed \e[2S; wait 700; dump clipboard; " +
    # 2. another program holds the clipboard for three tries: copied after them
    "feed $fs; wait 200; clipbusy 3; down 640 260; move 900 260; up 900 260; wait 1000; dump clipboard; " +
    # 3. the window's thread is held for 0.9 s right after the release, and the session prints meanwhile: still copied
    "feed $fs; wait 200; down 640 300; move 900 300; up 900 300; feed \e[2S; stall 900; wait 300; dump clipboard; " +
    # 4. held through every try: not copied, and it says so
    "feed $fs; wait 200; clipbusy 99; down 640 230; move 900 230; up 900 230; wait 2600; dump clipboard; clipbusy 0; " +
    # 5. the text is on the clipboard the moment the button is let go (a paste right then has it), not 0.4 s later
    "feed $fs; wait 200; clipset old text; down 640 200; move 900 200; up 900 200; dump clipboard; wait 700") (New-Temp 'st') (New-Temp 'home')
  $clips = @([regex]::Matches($log, "(?ms)^clipboard '(.*?)'\r?$") | ForEach-Object { $_.Groups[1].Value })
  Check 'busy: the run ended cleanly, five drags' ($log -match '(?m)^exit 0' -and ([regex]::Matches($log, 'program drag: copied by the deck: \d+ chars')).Count -eq 5 -and $clips.Count -eq 5)
  Check 'busy: the session printed right after the release: the dragged text is copied (as it stood at the release)' ($clips[0] -match '^(word)+$' -and $log -notmatch 'the screen changed under the drag')
  Check 'busy: a clipboard held by another program is tried again, and the copy lands' ($log -match 'copy: the clipboard is held by another program: trying again' -and $log -match 'copy: on the clipboard after 3 more tries' -and $clips[1] -match '^(word)+$')
  Check 'busy: a check that comes late (the window''s thread was held) still copies' ($log -match 'program drag: copied by the deck: \d+ chars \(the check came late\)' -and $clips[2] -match '^(word)+$')
  Check 'busy: held through every try: nothing copied, the clipboard keeps the last copy, the log says so' ($log -match 'copy: given up: the clipboard was held through every try' -and $clips[3] -eq $clips[2])
  Check 'busy: the dragged text is on the clipboard at once, at the release (the user: "it says copied but the paste gives the old text")' ($clips[4] -match '^(word)+$')
}

# ---------------------------------------------------------------- 10b6. 0.9.2: a program's own copy (OSC 52) is put on the
# clipboard by the deck at once (2026-12-18: "it says #### chars copied but I can't paste it": Claude Code says so
# and then starts a helper program to reach the clipboard, a second or more on a loaded PC). Only shortly after a key or
# a button of the person's in that pane, never from a replay, never a read; config.json programCopy false = off.
if (Want 'programcopy') {
  '== programcopy: a program''s copy (OSC 52) lands on the clipboard at once - after the person''s key, never from a replay or unasked'
  $w = { param($b64) '\e]52\sc\s' + $b64 + '\a' }
  $hello = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("hello`nworld"))
  $uni = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(([string][char]0xE9) + ' ok'))
  $log = Run 'programcopy' ("click 60 800; wait 1500; clipset before; " +
    # 1. nobody pressed anything in this pane: output alone never reaches the clipboard
    "feed $(& $w $hello); wait 150; dump clipboard; " +
    # 2. after a key of the person's: copied at once, line feeds as CR LF, the note
    "text a; wait 100; feed $(& $w $hello); wait 150; dump clipboard; shot shell-programcopy; " +
    # 3. a replay of old output: never
    "clipset kept; refeed $(& $w $uni); wait 150; dump clipboard; " +
    # 4. a READ of the clipboard is never answered; another selection than the clipboard is not the clipboard's
    "feed \e]52\sc\s?\a; feed \e]52\sp\s$uni\a; wait 150; dump clipboard; " +
    # 5. split over two reads, and text that is not ASCII
    "feed \e]52\sc\s$($uni.Substring(0, 3)); feed $($uni.Substring(3))\a; wait 150; dump clipboard") (New-Temp 'st') (New-Temp 'home')
  $clips = @([regex]::Matches($log, "(?ms)^clipboard '(.*?)'\r?$") | ForEach-Object { $_.Groups[1].Value })   # (the text as it is: a line end inside it is a real one)
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'output nobody asked for (no key, no button in that pane): not copied, and the log says why' ($clips[0] -eq 'before' -and $log -match 'program copy: nobody pressed a key or a button in this pane just before: not copied')
  Check 'after the person''s key: the program''s copy is on the clipboard at once, line feeds as CR LF' (($clips[1] -replace "`r", '') -eq "hello`nworld" -and $log -match 'program copy: copied 12 chars')   # (12 = the 10 letters and CR LF: the log's own line ends may differ)
  Check 'a replay of old output: never copied' ($clips[2] -eq 'kept' -and $log -match 'program copy: in a replay of old output: not copied')
  Check 'a read of the clipboard is never answered (nothing typed back), another selection is not the clipboard' ($clips[3] -eq 'kept' -and $log -notmatch 'input \S+ \\e\]52')
  Check 'a copy split over two reads, with a letter that is not ASCII' ($clips[4] -eq (([string][char]0xE9) + ' ok'))
  Check 'five looks at the clipboard' ($clips.Count -eq 5)
  Check 'scene == whole frame' (NoMismatch $log)

  $st2 = New-Temp 'st'; [IO.File]::WriteAllText((Join-Path $st2 'config.json'), '{"mode":"local","programCopy":false}')
  $log = Run 'programcopy-off' ("click 60 800; wait 1500; clipset before; text a; wait 100; feed $(& $w $hello); wait 150; dump clipboard") $st2 (New-Temp 'home')
  Check 'config.json programCopy false: left to the program, as before' ($log -match "(?m)^clipboard 'before'" -and $log -match 'program copy: off \(config.json programCopy\): left to the program')
}

# ---------------------------------------------------------------- 10b7. 0.9.2: the debug port (windows/src/debugport.hpp; the user
# 2026-12-19: "an easier --debug way to start the native decks that adds the debug port, it does not run this way by default
# but it should be available"). --debug <port>: plain HTTP on 127.0.0.1, this computer only, never for a web page's request.
if (Want 'debugport') {
  '== debugport: --debug opens the debug port on 127.0.0.1 (what the deck is, what the window knows, a call, the driver''s steps); without it nothing listens'
  $port = 9777; $w = 0
  while ((Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) -and $w -lt 90) { Start-Sleep -Seconds 3; $w += 3 }
  $base = "http://127.0.0.1:$port"
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $p = Run 'debugport' 'click 60 800; wait 1500; text echo a-tile-for-the-port; key enter; wait 14000' $st $hm "--debug $port" -NoWait
  $ver = $null; for ($i = 0; $i -lt 40 -and -not $ver; $i++) { Start-Sleep -Milliseconds 250; try { $ver = Invoke-RestMethod -Uri "$base/json/version" -TimeoutSec 3 } catch { } }
  Start-Sleep -Milliseconds 2500                         # (the script's own new tile is there now)
  $all = $null; try { $all = Invoke-RestMethod -Uri "$base/json" -TimeoutSec 5 } catch { }
  $tid = if ($all -and $all.meta.tiles) { @($all.meta.tiles)[0].id } else { '' }
  $call = $null; try { $call = Invoke-RestMethod -Method Post -Uri "$base/call" -ContentType 'application/json' -Body (@{ fn = 'renameTile'; args = @($tid, 'renamed through the port') } | ConvertTo-Json -Compress) -TimeoutSec 10 } catch { }
  $bad = $null; try { $bad = Invoke-RestMethod -Method Post -Uri "$base/call" -ContentType 'application/json' -Body '{"fn":"noSuchCallAtAll","args":[]}' -TimeoutSec 10 } catch { }
  Start-Sleep -Milliseconds 600
  $shotPath = Join-Path $st 'port-shot.png'
  $do = ''; try { $do = (Invoke-WebRequest -UseBasicParsing -Method Post -Uri "$base/do" -Body "dump tiles; wait 200`ndump windows" -TimeoutSec 20).Content } catch { }
  $origin = 0; try { Invoke-WebRequest -UseBasicParsing -Uri "$base/json/version" -Headers @{ Origin = 'http://example.com' } -TimeoutSec 5 | Out-Null; $origin = 200 } catch { $origin = [int]$_.Exception.Response.StatusCode }
  $nope = 0; try { Invoke-WebRequest -UseBasicParsing -Uri "$base/nothing-here" -TimeoutSec 5 | Out-Null; $nope = 200 } catch { $nope = [int]$_.Exception.Response.StatusCode }
  $bound = @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress })
  $p.WaitForExit(40000) | Out-Null
  $log = if (Test-Path ((Shot 'debugport') + '.log.txt')) { Get-Content ((Shot 'debugport') + '.log.txt') -Raw -Encoding UTF8 } else { '' }
  Check '--debug 9777: the log says where it listens' ($log -match 'debug port: listening on 127\.0\.0\.1:9777')
  Check '...on 127.0.0.1 only' ($bound.Count -ge 1 -and @($bound | Where-Object { $_ -ne '127.0.0.1' }).Count -eq 0)
  Check 'GET /json/version: the product, its version, the edition, local, the routes' ($ver -and $ver.product -eq $DeckEdition.Product -and $ver.version -and $ver.mode -eq 'local' -and $ver.shell -eq 'windows' -and @($ver.routes).Count -eq 4 -and $ver.edition -eq $(if ($publicEdition) { 'public' } else { 'private' }))
  Check 'GET /json: what the window knows (the tiles, the settings, its own layout)' ($all -and @($all.meta.tiles).Count -eq 1 -and $tid -and $all.window.selected -eq $tid -and $all.meta.settings)
  Check 'POST /call: a call of the deck''s own table is made and answered' ($call -and $call.ok -eq $true)
  Check '...and a call the deck does not have is answered as refused, with its reason' ($bad -and $bad.ok -eq $false -and $bad.error)
  Check 'POST /do: the driver''s steps, a step a line or split by ";": what they said comes back (the renamed tile, the windows)' ($do -match 'renamed through the port' -and $do -match '(?m)^windows? ')
  Check 'a request a web page could have made (it carries an Origin) is refused' ($origin -eq 403)
  Check 'anything else: 404' ($nope -eq 404)
  Check 'the run ended cleanly' ($p.HasExited -and $p.ExitCode -eq 0)
  # without --debug nothing listens
  $p2 = Run 'debugport-off' 'wait 3500' (New-Temp 'st') (New-Temp 'home') -NoWait
  Start-Sleep -Milliseconds 2000
  $none = -not (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) -and -not (Get-NetTCPConnection -LocalPort 9334 -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -eq $p2.Id })
  $p2.WaitForExit(30000) | Out-Null
  Check 'without --debug: no debug port' $none
  # the palette opens it for this run, and closes it again (no restart): config.json debugPort = the port that row opens
  $st3 = New-Temp 'st'; [IO.File]::WriteAllText((Join-Path $st3 'config.json'), '{"mode":"local","debugPort":9777}')
  $p3 = Run 'debugport-palette' 'wait 1200; key ctrl+shift+p; wait 300; dump ozones; text Debug port; wait 300; key enter; wait 6000; key ctrl+shift+p; wait 300; text Debug port; wait 300; dump ozones; key enter; wait 5000' $st3 (New-Temp 'home') -NoWait
  $v3 = $null; for ($i = 0; $i -lt 40 -and -not $v3; $i++) { Start-Sleep -Milliseconds 250; try { $v3 = Invoke-RestMethod -Uri "$base/json/version" -TimeoutSec 3 } catch { } }
  $closed = $false; for ($i = 0; $i -lt 45 -and -not $closed -and -not $p3.HasExited; $i++) { Start-Sleep -Milliseconds 250; $closed = -not (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) }
  $alive = -not $p3.HasExited
  $p3.WaitForExit(40000) | Out-Null
  $log = if (Test-Path ((Shot 'debugport-palette') + '.log.txt')) { Get-Content ((Shot 'debugport-palette') + '.log.txt') -Raw -Encoding UTF8 } else { '' }
  Check 'the palette: "Debug port: open for this run" opens it (no restart), and it answers' ($log -match 'Debug port: open for this run' -and $log -match 'debug port: listening on 127\.0\.0\.1:9777' -and $v3 -and $v3.port -eq 9777)
  Check '...and "Debug port: close" closes it while the deck goes on running' ($log -match 'Debug port: close' -and $log -match 'debug port: closed from the palette' -and $closed -and $alive)
  # the command-line launcher: written on a click into <home>\.local\bin; a file of that name that is not the deck's stays
  $hm4 = New-Temp 'home'; $ln = [IO.Path]::GetFileNameWithoutExtension($DeckEdition.Exe).ToLower() + '.cmd'
  $pick = 'key ctrl+shift+p; wait 300; text command-line launcher; wait 300; key enter; wait 500'
  $log = Run 'launcher' "wait 1200; $pick" (New-Temp 'st') $hm4
  $lf = Join-Path $hm4 ".local\bin\$ln"
  $lt = if (Test-Path $lf) { Get-Content $lf -Raw } else { '' }
  Check 'the palette: "Install the command-line launcher" writes it into .local\bin of the home folder, starting this exe with what follows' ($log -match 'launcher: written' -and $lt -match 'start "" "[^"]+\.exe" %\*' -and $lt.Contains($exe))
  $hm5 = New-Temp 'home'; New-Item -ItemType Directory -Force (Join-Path $hm5 '.local\bin') | Out-Null; [IO.File]::WriteAllText((Join-Path $hm5 ".local\bin\$ln"), "@echo somebody else's`r`n")
  $log = Run 'launcher-kept' "wait 1200; $pick" (New-Temp 'st') $hm5
  Check '...a file of that name that is not the deck''s is left alone' ($log -match 'launcher: left alone' -and (Get-Content (Join-Path $hm5 ".local\bin\$ln") -Raw) -match 'somebody else')
}

if (Want 'copyguard') {
  '== copyguard: Ctrl+C copies a selection; the next press (nothing selected, within 3 s) is not sent; the one after is the interrupt'
  $fill = '\e[2J\e[H' + (('x' * 100) + '\r\n') * 60
  $log = Run 'copyguard' "click 60 800; wait 1500; feed $fill; wait 300; dbl 700 200; wait 200; dump selection; key ctrl+c; wait 100; key ctrl+c; wait 100; key ctrl+c; wait 300" (New-Temp 'st') (New-Temp 'home')
  Check 'the first press copies the selection and sends nothing' ($log -match 'copy \(ctrl\+c, nothing sent\) \d+ chars')
  Check 'the second press, nothing selected just after a copy, is not sent (once)' (([regex]::Matches($log, 'ctrl\+c not sent: just copied')).Count -eq 1)
  Check 'scene == whole frame' (NoMismatch $log)
  # copy on select on the LOCAL deck (2026-12-08: "select to copy doesn't work in a gemini pane"): every tile that is
  # not a Claude session, as the Electron deck does (20-terminals.js copyOnSelectKind)
  Check 'a terminal tile: the double click itself copies the word (copy on select)' (([regex]::Matches($log, 'copy on select: \d+ chars')).Count -eq 1)
  $log = Run 'copyselect' "click 60 800; wait 1500; feed $fill; wait 300; faketile kind 'agy'; wait 150; dbl 700 200; wait 200; dump selection; shot shell-copysel-agy; faketile kind 'claude'; wait 150; dbl 700 260; wait 200; dump selection; shot shell-copysel-claude" (New-Temp 'st') (New-Temp 'home')
  $ag = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-copysel-agy.png'))); $cl = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-copysel-agy.png')))
  Check 'a Gemini tile: a selection is copied as it is made' ($log -match '(?m)^exit 0' -and ([regex]::Matches($ag, 'copy on select: \d+ chars')).Count -eq 1)
  Check 'a Claude tile: left as it was (selected, not copied: Claude Code copies on release itself)' ($cl -match 'n-shell-copysel-claude\.png' -and ([regex]::Matches($cl, 'copy on select: \d+ chars')).Count -eq 0)
  Check 'scene == whole frame' (NoMismatch $log)
}

# ---------------------------------------------------------------- 11. a tile leaving `starting`, a sleeping tile
if (Want 'tiles') {
  '== tiles: the pane size is said again when a tile leaves starting; no terminal reply or report for a sleeping tile'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1500; faketile status 'starting'; wait 200; faketile status 'idle'; wait 300; feed \e[6n; wait 200; faketile asleep true; wait 200; feed \e[6n; wait 200; focus off; focus on; wait 200; faketile asleep false; wait 200; feed \e[6n; wait 200"
  $log = Run 'tiles' $do $st $hm
  Check 'leaving starting: the pane''s size is sent to the deck again' ($log -match '(?m)^resize \S+ 126x48 \(left starting\)')
  Check 'awake: the terminal answers a cursor query' (([regex]::Matches($log, '(?m)^reply \S+ \\e\[\d+;\d+R')).Count -eq 2)
  Check 'asleep: the answer is NOT sent (it would wake the session)' (([regex]::Matches($log, 'reply NOT sent for \S+: the tile is asleep')).Count -eq 1)
  # 14b (2026-11-23): exactly one answerer per session, named by the core deck in meta `answerer`; this window (the
  # office) answers unless it names a remote desk or the phone
  $do = "click 60 800; wait 1500; faketile answerer 'office'; feed \e[6n; wait 200; faketile answerer 'remote'; feed \e[6n; wait 200; faketile answerer 'phone'; feed \e[6n; wait 200; faketile answerer 'office'; feed \e[6n; wait 200"
  $log = Run 'tiles-answerer' $do (New-Temp 'st') (New-Temp 'home')
  Check 'answerer office: this window answers the query' (([regex]::Matches($log, '(?m)^reply \S+ \\e\[\d+;\d+R')).Count -eq 2)
  Check 'answerer remote / phone: it does not (the remote desk or the phone does)' (([regex]::Matches($log, 'reply NOT sent for \S+: the deck names (remote|phone)')).Count -eq 2)
}

# ---------------------------------------------------------------- 1b. what a new session takes of the grid (settings.newSessionPane, 0.9.18)
# `click 60 800` asks for a shell tile (the only kind a test starts). A 2 x 2 grid with the first tile on cell 1 leaves
# cells 2, 3 and 4 free. "one" (and nothing saved, the default): cell 2, and the next new tile cell 3. "fill": the
# first free cell and the free cell under it, as one pane. "none": no pane, the tile is in the sidebar and what is on show stays.
# The choice comes from the deck's own settings.json in the scratch state folder, or from a save while the deck runs.
if (Want 'newpane') {
  '== newpane: a new session fills the free cells, takes one, or stays a tile in the sidebar (settings.newSessionPane)'
  $hm = New-Temp 'home'
  $seeded = { param([string]$mode) $s = New-Temp 'st'; $loc = Join-Path $s 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
    $j = if ($mode) { '{"grid":{"rows":2,"cols":2},"newSessionPane":"' + $mode + '"}' } else { '{"grid":{"rows":2,"cols":2}}' }
    [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), $j); $s }
  # each `dump layout` of a run: the cells of every placed tile, sorted ("1", "2,4"), and how many tiles are on show
  $lays = { param([string]$log) @([regex]::Matches($log, '(?m)^layout (\{.*?\}) shown (\[.*?\])') | ForEach-Object {
      $o = $_.Groups[1].Value | ConvertFrom-Json; $sets = @($o.PSObject.Properties | ForEach-Object { ($_.Value -join ',') } | Sort-Object)
      [pscustomobject]@{ cells = ($sets -join ' | '); shown = $_.Groups[2].Value } }) }
  $two = 'click 60 800; wait 1400; tap alt+1; wait 400; dump layout; click 60 800; wait 1600; dump layout; '
  # 1. nothing saved (the default): one free cell, the first; the next new tile finds the one after it
  $log = Run 'newpane-one' ($two + 'click 60 800; wait 1600; dump layout; dump tiles; zone tool settings-btn; wait 600; sscroll set-select set-newpane; wait 250; hozone set-select set-newpane; dump settings') (& $seeded '') $hm
  $l = @(& $lays $log)
  Check 'nothing saved: the first tile is on cell 1, the new one takes cell 2 only' ($l.Count -eq 3 -and $l[0].cells -eq '1' -and $l[1].cells -eq '1 | 2')
  Check '...and the next new tile takes cell 3' ($l.Count -eq 3 -and $l[2].cells -eq '1 | 2 | 3' -and $log -match "(?m)^window .*  tiles 3\b")
  Check 'Settings has the box "A new session takes", and it reads "one"' ($log -notmatch 'NO ZONE: (sscroll|hozone) set-select set-newpane' -and $log -match 'settings payload .*"newSessionPane":"one"')
  # 2. every free cell it can (how it was before 0.9.18), from settings.json
  $log = Run 'newpane-fill' ($two + 'dump tiles; zone tool settings-btn; wait 600; dump settings') (& $seeded 'fill') $hm
  $l = @(& $lays $log)
  Check '"fill" in settings.json: the new tile takes the free cells 2 and 4 as one pane' ($l.Count -eq 2 -and $l[0].cells -eq '1' -and $l[1].cells -eq '1 | 2,4' -and $log -match "(?m)^window .*  tiles 2\b")
  Check '...and Settings reads "fill"' ($log -match 'settings payload .*"newSessionPane":"fill"')
  # 3. no pane, said while the deck runs (a save): the tile is in the sidebar, the layout and what is on show stay
  $log = Run 'newpane-none' ("click 60 800; wait 1400; tap alt+1; wait 400; call saveSettings [{'newSessionPane':'none'}]; wait 700; dump layout; click 60 800; wait 1600; dump layout; dump tiles; shot shell-newpane-none") (& $seeded '') $hm
  $l = @(& $lays $log)
  Check '"none", saved while the deck runs: the new tile takes no pane (the layout is as it was) and it is a tile in the sidebar' ($l.Count -eq 2 -and $l[0].cells -eq '1' -and $l[1].cells -eq '1' -and $log -match "(?m)^window .*  tiles 2\b" -and ([regex]::Matches($log, 'stays in the sidebar \(settings\.newSessionPane none\)')).Count -eq 1)
  Check '...and what is on show stays' ($l.Count -eq 2 -and $l[0].shown -eq $l[1].shown -and $l[0].shown -match '^\["[^",]+"\]$')
  # 4. no pane, with no grid laid out: the first session shows (nothing was on show), the second leaves it on show
  $log = Run 'newpane-none-single' 'click 60 800; wait 1400; dump layout; click 60 800; wait 1600; dump layout; dump tiles' (& $seeded 'none') $hm
  $l = @(& $lays $log)
  Check '"none" with nothing on show: the first session shows, as always' ($l.Count -eq 2 -and $l[0].shown -match '^\["[^",]+"\]$')
  Check '...the second is a tile in the sidebar: the first stays on show, no pane is laid out' ($l.Count -eq 2 -and $l[1].shown -eq $l[0].shown -and $l[1].cells -eq '' -and $log -match "(?m)^window .*  tiles 2\b" -and ([regex]::Matches($log, 'stays in the sidebar')).Count -eq 1)
  Check 'nothing tried to start a session (only shell tiles)' ($log -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|codex|grok|cloud))')
}

# ---------------------------------------------------------------- 11b. zoomed, a sidebar tile is double-clicked (0.9.19)
# 2026-12-30: "somehow double clicking a tile stoped zooming, but it says the zoom text at the top anyway". A tile
# with no pane in this window was refused with the "Zoomed" note. Now it takes the first free cell under the zoom and the
# zoom moves to it; with no free cell it is refused as before. (A grid of 1 x 2; "none": new tiles start in the sidebar.)
if (Want 'zoomdbl') {
  '== zoomdbl: zoomed, a double-click on a sidebar tile with no pane takes the first free cell and the zoom'
  $hm = New-Temp 'home'; $s = New-Temp 'st'; $loc = Join-Path $s 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), '{"grid":{"rows":1,"cols":2},"newSessionPane":"none"}')
  $lays = { param([string]$log) @([regex]::Matches($log, '(?m)^layout (\{.*?\}) shown (\[.*?\])') | ForEach-Object {
      $o = $_.Groups[1].Value | ConvertFrom-Json; $sets = @($o.PSObject.Properties | ForEach-Object { ($_.Value -join ',') } | Sort-Object)
      [pscustomobject]@{ cells = ($sets -join ' | '); shown = $_.Groups[2].Value } }) }
  $sel = { param([string]$log) @([regex]::Matches($log, '(?m)^selected (\S*)  focusInTerminal \d.*  zoom ([\w-]*)\s*$') | ForEach-Object { [pscustomobject]@{ sel = $_.Groups[1].Value; zoom = $_.Groups[2].Value } }) }
  $log = Run 'zoomdbl' ('click 60 800; wait 1400; tap alt+1; wait 400; click 60 800; wait 1600; click 60 800; wait 1600; ' +   # three tiles: the first on cell 1, two in the sidebar
    'click 700 400; wait 200; tap f6; wait 300; dump layout; dump; ' +          # 1  the first is zoomed
    'dzone tile nth:2; wait 500; dump layout; dump; shot shell-zoomdbl-took; ' +   # 2  the second, double-clicked: cell 2, and the zoom
    'dzone tile nth:1; wait 500; dump layout; dump; shot shell-zoomdbl-full; ' +   # 3  the third (a new tile goes on top of the list): no cell is free: refused, the note
    'tap f6; wait 300; dump layout; dump; ' +                                   # 4  the grid is back: both panes
    'dzone tile nth:1; wait 500; dump layout; dump; dump tiles') $s $hm          # 5  not zoomed: a double-click places as it always did
  $l = @(& $lays $log); $z = @(& $sel $log)
  Check 'the first tile is zoomed; the other two have no pane' ($l.Count -eq 5 -and $z.Count -eq 5 -and $l[0].cells -eq '1' -and $z[0].zoom -and $z[0].zoom -eq $z[0].sel -and $log -match "(?m)^window .*  tiles 3\b")
  Check 'zoomed, a double-click on a tile with no pane: it takes the free cell 2' ($l.Count -eq 5 -and $l[1].cells -eq '1 | 2' -and ([regex]::Matches($log, 'zoomed: \S+ takes cell 2 and the zoom')).Count -eq 1)
  Check '...and the zoom moves to it: it is the selection and it fills the window' ($z.Count -eq 5 -and $z[1].zoom -and $z[1].zoom -eq $z[1].sel -and $z[1].zoom -ne $z[0].zoom -and $log -match ('(?m)^resize ' + $z[1].zoom + ' 1\d\dx'))   # (a pane of the 1 x 2 grid is about 60 columns wide)
  Check 'no cell free: the double-click is refused, the grid and the zoom stay' ($l.Count -eq 5 -and $l[2].cells -eq '1 | 2' -and $l[2].shown -eq $l[1].shown -and $z[2].zoom -eq $z[1].zoom -and ([regex]::Matches($log, 'zoomed: no free cell for ')).Count -eq 1)
  Check 'the zoom key brings the grid back with both panes' ($l.Count -eq 5 -and $l[3].cells -eq '1 | 2' -and -not $z[3].zoom)
  Check 'not zoomed, a double-click places as before: it takes the pane selected before it' ($l.Count -eq 5 -and $l[4].cells -eq '1 | 2' -and $l[4].shown -ne $l[3].shown -and -not $z[4].zoom)
  Check 'zoomdbl: scene == whole frame' (NoMismatch $log)
  Check 'zoomdbl: no zone was missing, nothing tried to start a session' ($log -notmatch 'NO ZONE' -and $log -notmatch '(?m)^call newTile \[\{"(account|kind":"(claude|agy|codex|grok|cloud))')
}

# ---------------------------------------------------------------- 12. the ask feed in local mode (the core's, HOST-NOTES.md)
# ASK_PAGE_STATE_DIR / ASK_PAGE_DOWNLOADS name TEMP folders (never the real ~/.local/state/ask-pages): a synthetic
# session file with one waiting page (a copy of a web-test fixture page). The app's own ask pane shows it, answers
# it, and Done saves the answers file beside the page. Then the same with another deck's fresh heartbeat in
# deck.json: this deck is a GUEST, the page shows read-only, nothing shared is written.
if (Want 'askfeed') {
  '== askfeed: the core''s ask feed reaches the app''s ask pane in local mode (the WEB pane, --ask-pane web: the fallback); a guest shows the pages read-only'
  $pageId = 'ask_bug-queue_aaaaaaaa_r1_1118-1935_c233'; $sid = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
  function New-AskFolders {
    $w = New-Temp 'ask'; $askDir = Join-Path $w 'ask-state'; $pages = Join-Path $w 'pages'; $dl = Join-Path $w 'dl'
    New-Item -ItemType Directory -Force $askDir, $pages, $dl | Out-Null
    Copy-Item (Join-Path $root "windows\web-test\fixtures\$pageId.html") (Join-Path $pages "$pageId.html")
    $state = @{ session_id = $sid; session_name = 'bug-queue'; account = ''; answers = @{}; rounds = @(@{ id = $pageId; round = 1; status = 'open'; created = (Get-Date).AddMinutes(-5).ToString('o'); title = 'T'
      page = (Join-Path $pages "$pageId.html"); items = @(@{ qid = 'Q1'; key = 'r1-Q1'; title = 'Apollo release' }, @{ qid = 'Q2'; key = 'r1-Q2'; title = 'second' }) }) }
    [IO.File]::WriteAllText((Join-Path $askDir "$sid.json"), ($state | ConvertTo-Json -Depth 8 -Compress))
    @{ askDir = $askDir; pages = $pages; dl = $dl }
  }
  $do = "wait 1500; dump zones; ask open all; wait 4000; ask dump; wait 200; ask in 0 document.querySelectorAll('.card')[0].querySelector('[data-pick]'); wait 1200; ask dump; wait 200; ask host document.querySelector('section.ap-sess .ap-done'); wait 2000; ask dump; wait 200; shot shell-askfeed; ask close; wait 600; toast ask $sid; toast click; wait 2000; ask dump"
  try {
    # ---- this deck serves the pages
    $f = New-AskFolders
    $env:ASK_PAGE_STATE_DIR = $f.askDir; $env:ASK_PAGE_DOWNLOADS = $f.dl
    $log = Run 'askfeed' $do (New-Temp 'st') (New-Temp 'home') '--ask-pane web' -WindowShot
    Check 'the asks tile counts the page (meta.asks from the core''s feed)' ($log -match "ask pane: mode 'all' open 1 title 'Asks . 1 session waiting'")
    Check 'the page loaded in the pane from its file (served from memory at the made-up origin), and said ready' ($log -match 'call askDraftGet \["' + $pageId + '"\]' -and $log -match '"frames":\[\d{2,}\]')
    Check 'an answer picked on the page reached the deck as a draft' ($log -match 'fire askDraft \["' + $pageId + '",\{"answered":1')
    Check 'Done was sent, and the answers file is beside the page (a temp folder)' ($log -match 'call askDone \["' + $sid + '"' -and (Test-Path (Join-Path $f.pages "$pageId.answers.json")))
    Check 'the section reads Sent' ($log -match '"done":"Sent","doneOff":true')
    Check 'a clicked ask toast is routed by the core (asks:open) and opens that session''s questions' ($log -match 'toast click -> window w\d+ comes up on tile  \(an ask toast: session ' + $sid + '\) \(routed by the core\)' -and $log -match "ask pane: mode '$sid' open 1")
    Check 'deck.json was this deck''s and went with it' (-not (Test-Path (Join-Path $f.askDir 'deck.json')))
    # ---- another deck's fresh heartbeat is there first: a guest
    $g = New-AskFolders
    $foreign = '{"kind":"claude-deck-asks","pid":1,"at":"' + [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') + '","shows_pages":true}'
    [IO.File]::WriteAllText((Join-Path $g.askDir 'deck.json'), $foreign)
    $env:ASK_PAGE_STATE_DIR = $g.askDir; $env:ASK_PAGE_DOWNLOADS = $g.dl
    $log = Run 'askfeed-guest' $do (New-Temp 'st') (New-Temp 'home') '--ask-pane web' -WindowShot
    Check 'guest: the page still shows' ($log -match '"frames":\[\d{2,}\]')
    Check 'guest: the pane says so in plain words (the bar and the section''s line), Done is off' ($log -match "hint '.*read-only: another deck is serving the ask pages'" -and $log -match '"doneOff":true,"flash":"Read-only here: another deck is serving the ask pages')
    Check 'guest: no draft, no Done, no answers file' ($log -notmatch 'fire askDraft' -and $log -notmatch 'call askDone' -and -not (Test-Path (Join-Path $g.pages "$pageId.answers.json")))
    Check 'guest: the other deck''s deck.json is untouched, byte for byte' ((Test-Path (Join-Path $g.askDir 'deck.json')) -and ([IO.File]::ReadAllText((Join-Path $g.askDir 'deck.json')) -eq $foreign))
    # ---- an OLDER ask page's own Done is a download (main.js hookAskDownloads): `ask_<id>.answers.json` is saved in the
    # first Downloads folder, with no dialog; any other download from an ask page is cancelled
    $h = New-AskFolders
    $env:ASK_PAGE_STATE_DIR = $h.askDir; $env:ASK_PAGE_DOWNLOADS = $h.dl
    $older = 'ask_test-older_00000000_r1_1119-1700_abcd.answers.json'
    $mk = { param($id, $name) "ask eval 0 (a=document.createElement('a'),a.id='$id',a.textContent='$id',a.href='data:application/json,{}',a.download='$name',document.body.prepend(a),'made')" }
    $dlDo = "wait 1500; ask open all; wait 4000; " + (& $mk 'dl1' $older) + "; wait 300; ask in 0 document.getElementById('dl1'); wait 2500; " + (& $mk 'dl2' 'other.txt') + "; wait 300; ask in 0 document.getElementById('dl2'); wait 2500; ask dump"
    $log = Run 'askfeed-dl' $dlDo (New-Temp 'st') (New-Temp 'home') '--ask-pane web' -WindowShot
    Check 'an older page''s own Done: its answers file is saved in the Downloads folder, no dialog' ($log -match ('ask page download ' + [regex]::Escape($older) + ' -> ') -and (Test-Path (Join-Path $h.dl $older)))
    Check '...any other download from an ask page is cancelled' ($log -match 'ask page download other\.txt -> cancelled' -and -not (Test-Path (Join-Path $h.dl 'other.txt')))
  } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null }
}

# ---------------------------------------------------------------- 12a2. session launch pages (2026-12-24; core/deck/launchpages.hpp)
# A page as the overnight-ask skill's launch_page.py registers it: one record in the launch pages' folder
# (LAUNCH_PAGE_STATE_DIR, a temp one), its run folder with an ASK.md per session. The deck lists it in the asks tile and
# the ask pane (native) draws a row per session. Start is the app's own new-tile call, which a test never sends
# (BLOCKED, logged): what a Start makes is the core suite's (scenario "launch pages").
if (Want 'launch') {
  '== launch: a session launch page in the asks tile and the ask pane - its rows, Copy ask, Copy rename, Show the ask, the tick, Start, Dismiss'
  $u8 = New-Object Text.UTF8Encoding $false
  $w = New-Temp 'launch'; $ldir = Join-Path $w 'launch-pages'; $run = Join-Path $w 'TOP RUN 9'; $askDir = Join-Path $w 'ask-state'; $dl = Join-Path $w 'dl'
  New-Item -ItemType Directory -Force $ldir, (Join-Path $run '0'), (Join-Path $run '1'), (Join-Path $run '2'), $askDir, $dl | Out-Null
  [IO.File]::WriteAllText((Join-Path $run '0\ASK.md'), "I want you to act as TOP9 0 Control.`r`nDo the control work.`r`n", $u8)
  [IO.File]::WriteAllText((Join-Path $run '1\ASK.md'), "Audit what the others push.`n", $u8)
  $hm = New-Temp 'home'
  New-Item -ItemType Directory -Force (Join-Path $hm '.claude-aa') | Out-Null
  [IO.File]::WriteAllText((Join-Path $hm '.claude-code-account-aliases'), "alias claudeaa='CLAUDE_CONFIG_DIR=`"`$HOME/.claude-aa`" claude'`n", $u8)
  $lid = 'lp-aaaa1111bbbb'
  $rec = @{ v = 1; id = $lid; run = $run; title = 'TOP RUN 9 (12-24)'; page = (Join-Path $run 'LAUNCH.html'); built = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 120000)
    sessions = @(@{ order = 1; dir = '0'; tile = 'TOP9 0 Control'; account = '.claude-aa'; model = 'Opus 5.5, high'; does = 'the control work of the run' },
                 @{ order = 2; dir = '1'; tile = 'TOP9 1 Auditor'; account = 'claudeaa'; model = 'Mystery 9'; does = 'audits what the others push' },
                 @{ order = 3; dir = '2'; tile = 'TOP9 2 Nobody'; account = '.claude-zz'; model = ''; does = 'its account is not in this deck' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$lid.json"), ($rec | ConvertTo-Json -Depth 6 -Compress), $u8)
  $st = New-Temp 'st'
  $do = "wait 2500; dump zones; zone asks launch:$lid; wait 900; ask dump; ask native; shot shell-launch-open; " +
    "ask nclick ui launch-dismiss 0; wait 300; ask native; ask nclick ui launch-start-all 0; wait 300; ask native; shot shell-launch-sure; " +
    "ask nclick ui launch-copy-rename 1; wait 300; dump clipboard; ask nclick ui launch-copy-ask 0; wait 900; dump clipboard; ask native; " +
    "ask nclick ui launch-show 1; wait 900; ask native; shot shell-launch-shown; ask nclick ui launch-copy-ask 2; wait 900; ask native; " +
    "ask nclick ui launch-start 0; wait 600; ask native; ask nclick ui launch-start 2; wait 300; " +
    "ask nclick ui launch-start-all 0; wait 300; ask nclick ui launch-start-all 0; wait 900; ask native; " +
    "ask nclick ui launch-tick 0; wait 4600; ask native; dump zones; shot shell-launch-ticked; " +
    "ask nclick ui launch-tick 2; wait 1500; ask native; ask nclick ui launch-tick 1; wait 1500; ask dump; dump zones"
  try {
    $env:ASK_PAGE_STATE_DIR = $askDir; $env:ASK_PAGE_DOWNLOADS = $dl; $env:LAUNCH_PAGE_STATE_DIR = $ldir
    $log = Run 'launch' $do $st $hm '--allow-claude' -WindowShot
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'the asks tile has a row for the page' ($log -match ('(?m)^zone asks launch:' + $lid + ' '))
    Check 'a click on the row opens that page alone in the ask pane' ($log -match "ask pane: mode 'launch:$lid' open 1 title 'Start sessions . TOP RUN 9 \(12-24\)'")
    Check 'the pane draws a row per session: its name, its account and model, and whether it can be started' ($log -match '"name":"Start sessions: TOP RUN 9 \(12-24\)"' -and $log -match '"count":"0 of 3 started"' -and
      $log -match '"canStart":true,"dir":"0","shown":false,"started":false,"state":"","tile":"TOP9 0 Control","who":"claudeaa . Opus 5\.5, high"' -and $log -match '"canStart":true,"dir":"1","shown":false,"started":false,"state":"","tile":"TOP9 1 Auditor","who":"claudeaa . Mystery 9"' -and
      $log -match '"canStart":false,"dir":"2","shown":false,"started":false,"state":"No account in this deck''s Settings is kept in \.claude-zz[^"]*","tile":"TOP9 2 Nobody","who":"\.claude-zz"')
    Check 'Copy rename puts the row''s /rename line on the clipboard' ($log -match "(?m)^clipboard '/rename TOP9 1 Auditor'\s*$")
    Check 'Copy ask asks the deck for the ASK.md as it is now and puts it on the clipboard (one kind of line end)' ($log -match ('call launchAsk \["' + $lid + '","0"\]') -and $log -match "(?m)^clipboard 'I want you to act as TOP9 0 Control\.\r?\nDo the control work\.'\s*$" -and $log -match '"flash":"The ask of \\"TOP9 0 Control\\" is on the clipboard \(57 characters\)\."')
    Check 'Show the ask shows it under its row' ($log -match '"ask":"Audit what the others push\.","canStart":true,"dir":"1","shown":true')
    Check 'a row with no ASK.md: the pane says where it looked' ($log -match '"flash":"there is no ASK\.md at [^"]*TOP RUN 9[^"]*2[^"]*ASK\.md"')
    Check 'Start sends the deck the row and nothing else (a test never starts a session: BLOCKED)' ($log -match ('BLOCKED newTile \[\{"kind":"claude","launch":\{"dir":"0","id":"' + $lid + '"\}\}\]') -and $log -notmatch '"dir":"2"\}\}\]')
    Check 'Dismiss asks once more, and another button takes the question back (nothing was dismissed)' ($log -match '"dismiss":"Sure\? Dismiss"' -and $log -match '"dismiss":"Dismiss"' -and $log -notmatch 'launchDismiss')
    Check 'Start all counts the rows that can be started, asks once more, then starts them through the same path as Start' ($log -match '"all":"Start all \(2\)"' -and $log -match '"all":"Sure\? Start 2 sessions"' -and
      ([regex]::Matches($log, 'BLOCKED newTile \[\{"kind":"claude","launch":\{"dir":"0","id":"' + $lid + '"\}\}\]')).Count -eq 2)
    Check 'a tick by hand: the row is started' ($log -match ('call launchTick \["' + $lid + '","0",true\]') -and $log -match '"count":"1 of 3 started"' -and $log -match '"canStart":false,"dir":"0","shown":false,"started":true,"state":"Ticked by hand ')
    Check 'a ticked row whose account is not in this deck says that it was ticked, nothing about the account' ($log -match '"dir":"2","shown":false,"started":true,"state":"Ticked by hand ')
    Check 'every row ticked: the page leaves the list and the pane closes, saying so' ($log -match "(?s)call launchTick \[`"$lid`",`"1`",true\].*ask pane: mode '' open 0" -and $log -notmatch ('(?s)call launchTick \["' + $lid + '","1",true\].*\nzone asks launch:'))
    Check 'the marks are in the deck''s own file; the registry and the run folder are not written' ((Test-Path (Join-Path $st 'local\launch-pages.json')) -and ((Get-Content (Join-Path $st 'local\launch-pages.json') -Raw) -match '"how": ?"hand"') -and (@(Get-ChildItem $ldir).Count -eq 1) -and -not (Test-Path (Join-Path $run 'LAUNCH.html')))
    # ---- the same page in the WEB pane (config.json askPane "web"): the host document draws the deck's own rows, and
    # every button goes the same way as in the native pane
    $st2 = New-Temp 'st'
    $sel = "[...document.querySelectorAll('.ap-launch')].map(s => [s.querySelector('.ap-name').textContent, s.querySelector('.ap-count').textContent, s.querySelector('.ap-dismiss').textContent, s.querySelector('.ap-all').textContent, s.querySelectorAll('.ap-lnrow').length, s.querySelectorAll('.ap-start:not(:disabled)').length])"
    $doW = "wait 2500; zone asks launch:$lid; wait 3500; ask eval - JSON.stringify($sel); wait 300; ask host document.querySelector('.ap-launch .ap-dismiss'); wait 600; ask eval - JSON.stringify($sel); wait 300; " +
      "ask host document.querySelectorAll('.ap-launch .ap-cren')[1]; wait 700; dump clipboard; ask eval - JSON.stringify($sel); wait 300; ask host document.querySelector('.ap-launch .ap-start'); wait 900; ask dump"
    $logW = Run 'launch-web' $doW $st2 $hm '--allow-claude --ask-pane web' -WindowShot
    Check 'the web pane: the run ended cleanly' ($logW -match '(?m)^exit 0')
    Check 'the web pane draws the page: its name, its count, Dismiss, Start all, a row per session, Start on the two it can start' ($logW -match 'ask eval [^\n]*Start sessions: TOP RUN 9 \(12-24\)[^\n]*0 of 3 started[^\n]*Dismiss[^\n]*Start all \(2\)[^\n]*,3,2\]')
    Check 'the web pane: Dismiss asks once more, and another button takes the question back' ($logW -match 'ask eval [^\n]*Sure\? Dismiss' -and $logW -notmatch 'launchDismiss' -and ([regex]::Matches($logW, 'ask eval [^\n]*0 of 3 started[^\n]{0,12}Dismiss')).Count -ge 2)
    Check 'the web pane: Copy rename puts the /rename line on the clipboard' ($logW -match "(?m)^clipboard '/rename TOP9 1 Auditor'\s*$")
    Check 'the web pane: Start sends the deck the row (BLOCKED in a test)' ($logW -match ('BLOCKED newTile \[\{"kind":"claude","launch":\{"dir":"0","id":"' + $lid + '"\}\}\]'))
  } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null; $env:LAUNCH_PAGE_STATE_DIR = $null }
}

# ---------------------------------------------------------------- 12a3. a page of text for sessions that already run (2026-12-28; launchpages.hpp "send")
# The same registry, a record that says kind "send": "Send to sessions: <title>", its note for the person under the name,
# and on each row which session the deck found for it. A test deck has no session (its tiles are cmd.exe), so every row
# here says that it found none and Send is off: what Send types into a session is the core suite's (scenario "send pages").
if (Want 'sendpage') {
  '== sendpage: a page of text for sessions that already run - its name and note, a row that finds no session, Copy text, Show the text, the tick'
  $u8 = New-Object Text.UTF8Encoding $false
  $w = New-Temp 'sendpage'; $ldir = Join-Path $w 'launch-pages'; $run = Join-Path $w 'NIGHT 4'; $askDir = Join-Path $w 'ask-state'; $dl = Join-Path $w 'dl'
  New-Item -ItemType Directory -Force $ldir, (Join-Path $run '1'), (Join-Path $run '2'), (Join-Path $run '3'), $askDir, $dl | Out-Null
  [IO.File]::WriteAllText((Join-Path $run '1\ASK.md'), "Stop at the next step.`r`n", $u8)
  [IO.File]::WriteAllText((Join-Path $run '2\ASK.md'), "Pack the lower shelf.`n", $u8)        # (0.9.15: the rows approved ahead, below)
  [IO.File]::WriteAllText((Join-Path $run '3\ASK.md'), "Count the top shelf first.`n", $u8)
  $hm = New-Temp 'home'
  $sid = 'lp-5e5e2222cccc'
  $rec = @{ v = 1; id = $sid; kind = 'send'; run = $run; title = 'Night 4 moved'; note = "Paste now: the change is tonight.`nThe second row first."; built = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 120000)
    sessions = @(@{ order = 1; dir = '1'; tile = 'NT 1 Night check'; does = 'checks the night'; account = '.claude-aa' },
                 @{ order = 2; dir = '2'; tile = 'NT 2 Builds'; session = 'abcd1234'; does = 'builds' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$sid.json"), ($rec | ConvertTo-Json -Depth 6 -Compress), $u8)
  $st = New-Temp 'st'
  # (0.9.14) a second page, made by a session (the record's "by"), one row of it sent by that session already: the
  # mark is the deck's own, seeded here as the deck would have written it
  $sid2 = 'lp-5e5e3333dddd'
  $rec2 = @{ v = 1; id = $sid2; kind = 'send'; by = 'aaaa1111-bbbb-cccc'; run = $run; title = 'Shelf count moved'; built = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 90000)
    sessions = @(@{ order = 1; dir = '1'; tile = 'SC 1 Counter'; does = 'counts' }, @{ order = 2; dir = '2'; tile = 'SC 2 Packer'; does = 'packs' }, @{ order = 3; dir = '3'; tile = 'SC 3 Checker'; does = 'checks' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$sid2.json"), ($rec2 | ConvertTo-Json -Depth 6 -Compress), $u8)
  New-Item -ItemType Directory -Force (Join-Path $st 'local') | Out-Null
  # (0.9.15) ...and its second row approved ahead, for a text that is not the file's text any more: the deck's own
  # record of an approval is the time and a fingerprint of the text, so one of another text is seeded here
  $marks = @{ v = 1; pages = @{ $sid2 = @{ started = @{ '1' = @{ at = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 60000); how = 'sent'; tile = ''; by = 'Shelf planner' } }
    approved = @{ '2' = @{ at = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 30000); hash = ('0' * 64) } } } } }
  [IO.File]::WriteAllText((Join-Path $st 'local\launch-pages.json'), ($marks | ConvertTo-Json -Depth 8 -Compress), $u8)
  $do = "wait 2500; dump zones; zone asks launch:$sid; wait 900; ask dump; ask native; shot shell-send-open; " +
    "ask nclick ui launch-copy-rename 0; wait 200; ask nclick ui launch-start 0; wait 400; ask nclick ui launch-start-all 0; wait 300; " +
    "ask nclick ui launch-copy-ask 0; wait 900; dump clipboard; ask native; ask nclick ui launch-show 0; wait 900; ask native; shot shell-send-shown; " +
    "ask nclick ui launch-tick 0; wait 900; ask native; ask nclick ui launch-tick 1; wait 1500; ask dump; dump zones; " +
    "zone asks launch:$sid2; wait 4500; ask native; " +
    # (0.9.15) Approve: off until the row's text is on show; then the third row approved, taken back, and the second approved again
    "ask nclick ui launch-approve 1; wait 500; ask nclick ui launch-show 2; wait 900; ask native; ask nclick ui launch-approve 1; wait 1500; ask native; shot shell-send-approved; " +
    "ask nclick ui launch-approve 1; wait 1500; ask native; ask nclick ui launch-show 1; wait 900; ask nclick ui launch-approve 0; wait 1500; ask native"
  try {
    $env:ASK_PAGE_STATE_DIR = $askDir; $env:ASK_PAGE_DOWNLOADS = $dl; $env:LAUNCH_PAGE_STATE_DIR = $ldir
    $log = Run 'sendpage' $do $st $hm '--allow-claude' -WindowShot
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'the asks tile has a row for the page' ($log -match ('(?m)^zone asks launch:' + $sid + ' '))
    Check 'a click on the row opens that page alone: "Send to sessions" in the bar' ($log -match "ask pane: mode 'launch:$sid' open 1 title 'Send to sessions . Night 4 moved'")
    Check 'the pane draws its name, its note for the person as it was written, and its count in "sent"; no Send all with nothing to send' ($log -match '"name":"Send to sessions: Night 4 moved"' -and $log -match '"note":"Paste now: the change is tonight\.\\nThe second row first\."' -and
      $log -match '"count":"0 of 2 sent"' -and $log -match '"all":""')
    Check 'a row whose name no session has says so, and Send is off; an id no session has likewise (no account line)' (
      $log -match '"canStart":false,"dir":"1","shown":false,"started":false,"state":"No session in this deck is named \\"NT 1 Night check\\": Send is off, Copy text still works","tile":"NT 1 Night check","who":""' -and
      $log -match '"canStart":false,"dir":"2","shown":false,"started":false,"state":"No session in this deck has an id that starts with \\"abcd1234\\": Send is off, Copy text still works","tile":"NT 2 Builds","who":""')
    Check 'the buttons are Send, Copy text and Show the text; there is no Copy rename' ($log -match '"words":\{"approve":"","canApprove":false,"copy":"Copy text","rename":false,"show":"Show the text","start":"Send"\}' -and $log -match 'ask nclick: NO SUCH TARGET ui launch-copy-rename 0')
    Check 'Send on a row with no session sends nothing, and nothing is ever started from such a page' ($log -notmatch 'launchSend' -and $log -notmatch 'newTile')
    Check 'Copy text asks the deck for the file as it is now and puts it on the clipboard' ($log -match ('call launchAsk \["' + $sid + '","1"\]') -and $log -match "(?m)^clipboard 'Stop at the next step\.'\s*$" -and $log -match '"flash":"The text for \\"NT 1 Night check\\" is on the clipboard \(22 characters\)\."')
    Check 'Show the text shows it under its row' ($log -match '"ask":"Stop at the next step\.","canStart":false,"dir":"1","shown":true' -and $log -match '"show":"Hide the text"')
    Check 'a tick by hand: the row counts as sent' ($log -match ('call launchTick \["' + $sid + '","1",true\]') -and $log -match '"count":"1 of 2 sent"' -and $log -match '"canStart":false,"dir":"1","shown":true,"started":true,"state":"Ticked by hand ')
    Check 'every row ticked: the page leaves the list and the pane closes, saying every row is sent' ($log -match "(?s)call launchTick \[`"$sid`",`"2`",true\].*ask pane: mode '' open 0" -and $log -match 'is off the list: every row of it is sent, or it was dismissed' -and
      $log -notmatch ('(?s)call launchTick \["' + $sid + '","2",true\].*\nzone asks launch:' + $sid + ' '))
    Check 'the marks are in the deck''s own file; the registry and the run folder are not written' ((Test-Path (Join-Path $st 'local\launch-pages.json')) -and ((Get-Content (Join-Path $st 'local\launch-pages.json') -Raw) -match '"how": ?"hand"') -and (@(Get-ChildItem $ldir).Count -eq 2) -and -not (Test-Path (Join-Path $run 'LAUNCH.html')))
    Check 'a row that the page''s own session sent says so, with that session''s name, and counts as sent (0.9.14)' ($log -match '"count":"1 of 3 sent"' -and
      $log -match '"started":true,"state":"Sent by its session \\"Shelf planner\\", marked as that session''s, ' -and ((Get-Content (Join-Path $st 'local\launch-pages.json') -Raw) -match '"by": ?"Shelf planner"'))
    # ---- 0.9.15: a row approved ahead (the second page names its maker, so its rows offer Approve; the first does not)
    $apFile = Get-Content (Join-Path $st 'local\launch-pages.json') -Raw
    $apShow = 'call launchAsk \["' + $sid2 + '","3"\]'; $apOn = 'call launchApprove \["' + $sid2 + '","3",true,"Count the top shelf first\."\]'
    $apOff = 'call launchApprove \["' + $sid2 + '","3",false,""\]'; $apAgain = 'call launchApprove \["' + $sid2 + '","2",true,"Pack the lower shelf\."\]'
    Check 'approve: an approval kept for another text is void once the deck has looked at the file: the row says so, and the button asks again' (
      $log -match '"dir":"2","shown":false,"started":false,"state":"The text changed after you approved it \([^"]+\): the approval is void\. Read it and approve again, or send it yourself"' -and
      $log -match '"words":\{"approve":"Approve again","canApprove":false,')
    Check 'approve: a row that is sent has no Approve; one that is not has it, off until its text is on show' ($log -match '"words":\{"approve":"Approve","canApprove":false,' -and
      $log -notmatch ('(?s)call launchApprove.*' + $apShow) -and $log -match ('(?s)' + $apShow + '.*"words":\{"approve":"Approve","canApprove":true,.*' + $apOn))
    Check 'approve: Approve is a deck call with the page, the row, true and the text the pane shows; nothing is sent' (
      $log -match ('(?s)' + $apShow + '.*' + $apOn + '.*' + $apOff) -and $log -notmatch 'call launchSend')
    Check 'approve: the row says when it was approved and what its session may do; the page says its session was not told (none is open in a test deck)' (
      $log -match ('(?s)' + $apOn + '.*you approved this text [^"]+: its session may send it as yours".*' + $apOff) -and $log -match ('(?s)' + $apOn + '.*"words":\{"approve":"Approved [^"]+","canApprove":true,.*' + $apOff) -and
      $log -match '"flash":"Approved for \\"SC 3 Checker\\" \(26 characters\): the page''s session may send exactly this text as yours\. It was not told: it is not open in this deck\."')
    Check 'approve: a press on a standing approval takes it back' ($log -match ('(?s)' + $apOn + '.*' + $apOff + '.*' + $apAgain) -and
      $log -match ('(?s)' + $apOff + '.*"flash":"The approval of the text for \\"SC 3 Checker\\" was taken back\.".*' + $apAgain))
    Check 'approve: the void row approved again, with its text on show: the approval stands' ($log -match ('(?s)' + $apOff + '.*' + $apAgain) -and
      $log -match ('(?s)' + $apAgain + '.*"dir":"2","shown":true,"started":false,"state":"No session in this deck is named \\"SC 2 Packer\\": Send is off, Copy text still works .{1,3} you approved this text [^"]+: its session may send it as yours"'))
    Check 'approve: the deck keeps the time and a fingerprint of the text, never the text; the row taken back is gone from the file' (($apFile -match '"approved": ?\{\s*"2": ?\{') -and
      ($apFile -match '"hash": ?"[0-9a-f]{64}"') -and ($apFile -notmatch ('"hash": ?"' + ('0' * 64) + '"')) -and ($apFile -notmatch 'Pack the lower shelf') -and ($apFile -notmatch '"3": ?\{\s*"at"'))
    # ---- the same page in the WEB pane
    $st2 = New-Temp 'st'
    $sel = "[...document.querySelectorAll('.ap-launch')].map(s => [s.querySelector('.ap-name').textContent, s.querySelector('.ap-lnote').textContent, s.querySelector('.ap-count').textContent, s.querySelector('.ap-all').hidden, [...s.querySelectorAll('.ap-lnrow')].map(r => [r.querySelector('.ap-start').textContent, r.querySelector('.ap-start').disabled, r.querySelector('.ap-cask').textContent, r.querySelector('.ap-cren').hidden, r.querySelector('.ap-show').textContent, r.querySelector('.ap-state').textContent])])"
    $sec2 = "[...document.querySelectorAll('.ap-launch')].find(s => s.querySelector('.ap-name').textContent.includes('Shelf count'))"
    $selA = "[...$sec2.querySelectorAll('.ap-lnrow')].map(r => ['R', r.querySelector('.ap-appr').hidden, r.querySelector('.ap-appr').textContent.slice(0, 8), r.querySelector('.ap-appr').disabled])"
    $doW = "wait 2500; zone asks launch:$sid; wait 3500; ask eval - JSON.stringify($sel); wait 300; ask host document.querySelector('.ap-launch .ap-start'); wait 500; ask host document.querySelector('.ap-launch .ap-cask'); wait 900; dump clipboard; ask dump; " +
      "zone asks launch:$sid2; wait 3500; ask eval - JSON.stringify($selA); wait 300; ask host $sec2.querySelectorAll('.ap-show')[2]; wait 1200; ask host $sec2.querySelectorAll('.ap-appr')[2]; wait 2000; ask eval - JSON.stringify($selA)"
    $logW = Run 'sendpage-web' $doW $st2 $hm '--allow-claude --ask-pane web' -WindowShot
    Check 'the web pane: the run ended cleanly' ($logW -match '(?m)^exit 0')
    Check 'the web pane draws the page: its name, its note, its count, and on each row Send (off), Copy text, no rename, Show the text, why no session' (
      $logW -match 'ask eval [^\n]*Send to sessions: Night 4 moved[^\n]*Paste now: the change is tonight\.[^\n]*The second row first\.[^\n]*0 of 2 sent[^\n]*Send[^\n]{1,6}true[^\n]{1,6}Copy text[^\n]{1,6}true[^\n]{1,6}Show the text[^\n]{1,8}No session in this deck is named')
    Check 'the web pane: Send on a row with no session sends nothing; Copy text puts the text on the clipboard' ($logW -notmatch 'launchSend' -and $logW -notmatch 'newTile' -and $logW -match "(?m)^clipboard 'Stop at the next step\.'\s*$")
    Check 'the web pane: a page that names its maker has Approve on each row, off until the text is on show' ($logW -match 'ask eval [^\n]*R[^\n]{1,4}false[^\n]{1,4}Approve[^\n]{1,4}true[^\n]{1,10}R[^\n]{1,4}false[^\n]{1,4}Approve[^\n]{1,4}true[^\n]{1,10}R[^\n]{1,4}false[^\n]{1,4}Approve[^\n]{1,4}true')
    Check 'the web pane: with its text on show a row is approved: the deck call carries the text, and the button says when' ($logW -match ('call launchApprove \["' + $sid2 + '","3",true,"Count the top shelf first\."\]') -and
      $logW -match 'ask eval [^\n]*R[^\n]{1,4}false[^\n]{1,4}Approve[^\n]{1,4}true[^\n]{1,10}R[^\n]{1,4}false[^\n]{1,4}Approve[^\n]{1,4}true[^\n]{1,10}R[^\n]{1,4}false[^\n]{1,4}Approved[^\n]{1,4}false')
  } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null; $env:LAUNCH_PAGE_STATE_DIR = $null }
}

# ---------------------------------------------------------------- 12a3b. a page whose button runs commands (2027-01-01; core/deck/runpage.hpp)
# The commands are real and run in a real terminal tile of the test deck: they only write into the test's own folder.
if (Want 'runpage') {
  '== runpage: commands a session wrote - the red look, every command in full, a tick for each, one press runs exactly these in a tile of their own'
  $u8 = New-Object Text.UTF8Encoding $false
  $w = New-Temp 'runpage'; $ldir = Join-Path $w 'launch-pages'; $run = Join-Path $w 'RUN 1'; $made = Join-Path $w 'made here'; $askDir = Join-Path $w 'ask-state'; $dl = Join-Path $w 'dl'
  New-Item -ItemType Directory -Force $ldir, (Join-Path $run '1'), (Join-Path $run '2'), (Join-Path $run 'x'), $made, $askDir, $dl | Out-Null
  [IO.File]::WriteAllText((Join-Path $run '1\COMMAND.txt'), "New-Item -ItemType Directory -Path 'one two' | Out-Null`r`nSet-Content -LiteralPath 'one two\a.txt' -Value `"it's `"`"one`"`"`"`r`n", $u8)
  [IO.File]::WriteAllText((Join-Path $run '2\COMMAND.txt'), "Set-Content -LiteralPath 'b.txt' -Value 'two'", $u8)
  [IO.File]::WriteAllText((Join-Path $run 'x\COMMAND.txt'), "Write-Output 'a$([char]0x202E)b'", $u8)
  $hm = New-Temp 'home'; $st = New-Temp 'st'
  $rid = 'lp-aaaa1111bbbb'; $rid2 = 'lp-aaaa2222cccc'; $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $rec = @{ v = 1; id = $rid; kind = 'run'; run = $run; title = 'Move the shelf photos'; why = 'its rules keep it out of that folder'; cwd = $made; built = ($now - 120000)
    sessions = @(@{ dir = '1'; tile = 'Make the new folder'; does = 'the photos go there'; changes = 'adds one folder with one file'; undo = 'yes: delete the folder'; checked = 'nothing of that name is there' },
                 @{ dir = '2'; tile = 'Write the list'; does = 'the list of the photos'; changes = 'adds one file'; undo = 'yes'; checked = 'nothing of that name is there' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$rid.json"), ($rec | ConvertTo-Json -Depth 6 -Compress), $u8)
  $rec2 = @{ v = 1; id = $rid2; kind = 'run'; run = $run; title = 'One with a hidden character'; built = ($now - 180000); sessions = @(@{ dir = 'x'; tile = 'Write a word'; changes = 'nothing'; undo = 'nothing to undo'; checked = 'the word' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$rid2.json"), ($rec2 | ConvertTo-Json -Depth 6 -Compress), $u8)
  $do = "wait 2500; dump zones; shot shell-run-tile; zone asks launch:$rid2; wait 1200; ask native; ask nclick ui launch-tick 0; ask nclick ui launch-run 0; wait 400; " +
    "zone asks launch:$rid; wait 1200; ask native; ask dump; shot shell-run-open; ask nclick ui launch-run 0; wait 500; ask nclick ui launch-tick 0; wait 300; ask nclick ui launch-run 0; wait 500; ask native; " +
    "ask nclick ui launch-tick 1; wait 300; ask native; shot shell-run-read; ask nclick ui launch-run 0; wait 9000; shot shell-run-ran; dump zones; ask dump"
  try {
    $env:ASK_PAGE_STATE_DIR = $askDir; $env:ASK_PAGE_DOWNLOADS = $dl; $env:LAUNCH_PAGE_STATE_DIR = $ldir
    $log = Run 'runpage' $do $st $hm '' -WindowShot
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'the asks tile has a row for each page' ($log -match ('(?m)^zone asks launch:' + $rid + ' ') -and $log -match ('(?m)^zone asks launch:' + $rid2 + ' '))
    Check 'the page opens alone, and the bar says what it is' ($log -match "ask pane: mode 'launch:$rid' open 1 title 'Run commands . Move the shelf photos'")
    Check 'it has the look for commands nothing has checked, and says so in words' ($log -match '"band":"WRITTEN BY A SESSION\. NOTHING HAS CHECKED THESE COMMANDS\."[^\n]*"calm":false')
    Check 'the folder the commands start in stands on the page' ($log -match 'Each one starts in the folder [^"\n]*made here')
    Check 'every command stands there in full, with what it changes, whether it can be undone and what was checked' ($log -match 'Set-Content -LiteralPath ''one two\\\\a\.txt'' -Value' -and $log -match '"Changes:","adds one folder with one file"' -and $log -match '"Can it be undone:","yes: delete the folder"' -and $log -match '"The session says it checked:","nothing of that name is there"')
    Check 'a command with a character nobody sees: said on the page, never run' ($log -match 'Cannot be run: the command of row x is refused: it holds a character that cannot be seen \(U\+202E\)' -and $log -notmatch ('call runStart \["' + $rid2))
    Check 'Run is off until every command is ticked as read' ($log -match '"canRun":false[^\n]*"count":"0 of 2 read"' -and $log -match '"canRun":false[^\n]*"count":"1 of 2 read"' -and $log -match '"canRun":true[^\n]*"count":"2 of 2 read"' -and ([regex]::Matches($log, 'call runStart ')).Count -eq 1)
    Check 'the press carries the fingerprint of what was on show and the rows that were read' ($log -match ('call runStart \["' + $rid + '","[0-9a-f]{64}",\["1","2"\]\]'))
    Check 'the commands ran, in the folder the page names, exactly as they stood' ((Test-Path (Join-Path $made 'one two\a.txt')) -and ((Get-Content (Join-Path $made 'one two\a.txt') -Raw).Trim() -eq "it's `"one`"") -and ((Get-Content (Join-Path $made 'b.txt') -Raw).Trim() -eq 'two'))
    Check 'every row done: the page leaves the list, and its tile stands in front with the result, no restart on it' ($log -match '(?s)call runStart.*\nzone tile-close [0-9a-f-]{36} ' -and $log -notmatch 'zone tile-action [0-9a-f-]{36} \(restart\)' -and $log -match "(?s)call runStart.*ask pane: mode '' open 0 " -and $log -notmatch ('(?s)call runStart.*\nzone asks launch:' + $rid + ' '))
    Check 'the deck keeps what became of it, and says it in its log' ((Get-Content (Join-Path $st 'local\launch-pages.json') -Raw) -match '"state": ?"done"')
    # ---- the same pages in the WEB pane
    $st2 = New-Temp 'st'; Remove-Item -LiteralPath (Join-Path $made 'b.txt')
    $sel = "[...document.querySelectorAll('.ap-run')].map(s => [s.className, s.querySelector('.ap-rband').textContent, getComputedStyle(s.querySelector('.ap-rstripe')).display, s.querySelector('.ap-rgo').disabled, s.querySelectorAll('pre').length, s.querySelector('pre').textContent])"
    $doW = "wait 2500; zone asks launch:$rid; wait 3500; ask eval - JSON.stringify($sel); wait 300; ask host document.querySelector('.ap-run .ap-rgo'); wait 400; ask host document.querySelectorAll('.ap-run .ap-rread')[0]; wait 500; ask host document.querySelectorAll('.ap-run .ap-rread')[1]; wait 500; ask eval - JSON.stringify($sel); wait 300; shot shell-run-web"
    $logW = Run 'runpage-web' $doW $st2 $hm '--ask-pane web' -WindowShot
    Check 'the web pane: the run ended cleanly' ($logW -match '(?m)^exit 0')
    Check 'the web pane: the same red page, its commands in full, Run off until both are ticked, then on' ($logW -match '(?s)ask eval [^\n]*ap-run any[^\n]*WRITTEN BY A SESSION[^\n]*block[^\n]{1,4}true[^\n]{1,4}2[^\n]*one two.*ask eval [^\n]*ap-run any[^\n]*block[^\n]{1,4}false' -and $logW -notmatch 'call runStart')
    # ---- the clean-up tool's page: the calm look. Its session has no record on this PC, so the tool itself removes nothing and says so
    Remove-Item -LiteralPath (Join-Path $ldir "$rid.json"), (Join-Path $ldir "$rid2.json")
    $cid = 'lp-aaaa3333dddd'; $gone = Join-Path $made 'one two'
    $cbody = (@{ session = '11111111-aaaa-4aaa-8aaa-000000000001'; claude_pid = 0; rows = @(@{ item = @{ kind = 'folder'; path = $gone; need = 'no'; why = 'made for a try' }; what = $gone; size = '18 bytes'; commands = @("cmd /c rmdir /s /q `"$gone`""); safe = 'only this session wrote in it, no program, link or other session uses it'; rule = 'the automatic check said no' }) } | ConvertTo-Json -Depth 6)
    $csha = -join ([Security.Cryptography.SHA256]::Create().ComputeHash($u8.GetBytes($cbody)) | ForEach-Object { $_.ToString('x2') }); $csha = $csha.Substring(0, 16)
    $cfile = Join-Path $run "page-$csha.json"; [IO.File]::WriteAllText($cfile, $cbody, $u8)
    $rec3 = @{ v = 1; id = $cid; kind = 'run'; tool = 'clean-up'; run = $run; file = $cfile; sha = $csha; title = '1 thing a session made'; note = 'The work is saved. A rule stops the session from removing the last things it made itself.'; built = ($now - 60000); sessions = @(@{ dir = '1'; tile = $gone }) }
    [IO.File]::WriteAllText((Join-Path $ldir "$cid.json"), ($rec3 | ConvertTo-Json -Depth 6 -Compress), $u8)
    $st3 = New-Temp 'st'
    $logC = Run 'runpage-calm' "wait 2500; zone asks launch:$cid; wait 1200; ask native; ask dump; shot shell-run-calm; ask nclick ui launch-run 0; wait 9000; dump zones; shot shell-run-calm-ran; zone asks launch:$cid; wait 900; ask native" $st3 $hm '' -WindowShot
    Check 'the clean-up page: the calm look, no warning, nothing to tick, its own title' ($logC -match "title 'Clean up . 1 thing a session made'" -and $logC -match '"calm":true,"canRun":true' -and $logC -notmatch 'NOTHING HAS CHECKED' -and $logC -match '"Why it is safe:"' -and $logC -match '"tickLabel":""')
    Check 'the clean-up page: the deck runs its own copy of the tool, which finds no record of that session and removes nothing' ($logC -match 'call runStart ' -and (Test-Path (Join-Path $gone 'a.txt')) -and $logC -match 'not all of it was done: its tile says which' -and (Get-Content (Join-Path $st3 'local\deck.log') -Raw) -match 'look cleanup')
  } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null; $env:LAUNCH_PAGE_STATE_DIR = $null }
}

# ---------------------------------------------------------------- 12a4. a start row for a session that is not Claude's (2026-12-28; the record's "ai")
# A row for a Grok session and a row of a kind the deck does not know: the deck's own reason stands on the row, Start is
# off, Copy ask works, and there is no Copy rename where the program has no /rename. What Start opens for a Gemini row
# is the core suite's (scenario "launch pages, other kinds"): whether Gemini or Codex is installed differs by computer.
if (Want 'launchkinds') {
  '== launchkinds: start rows for sessions that are not Claude''s - the deck''s reason on the row, Start off, no Copy rename'
  $u8 = New-Object Text.UTF8Encoding $false
  $w = New-Temp 'launchkinds'; $ldir = Join-Path $w 'launch-pages'; $run = Join-Path $w 'SHELF RUN 3'; $askDir = Join-Path $w 'ask-state'; $dl = Join-Path $w 'dl'
  New-Item -ItemType Directory -Force $ldir, (Join-Path $run '6'), (Join-Path $run '7'), $askDir, $dl | Out-Null
  [IO.File]::WriteAllText((Join-Path $run '6\ASK.md'), "Count the shelf.`n", $u8)
  $hm = New-Temp 'home'
  $kid = 'lp-dddd2222eeee'
  $rec = @{ v = 1; id = $kid; run = $run; title = 'SHELF RUN 3'; built = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 120000)
    sessions = @(@{ order = 1; dir = '6'; tile = 'SHELF3 6 Grok'; ai = 'grok'; does = 'counts' },
                 @{ order = 2; dir = '7'; tile = 'SHELF3 7 Other'; ai = 'Parrot' }) }
  [IO.File]::WriteAllText((Join-Path $ldir "$kid.json"), ($rec | ConvertTo-Json -Depth 6 -Compress), $u8)
  $st = New-Temp 'st'
  $do = "wait 2500; dump zones; zone asks launch:$kid; wait 900; ask native; shot shell-launchkinds-open; " +
    "ask nclick ui launch-start 0; wait 400; ask nclick ui launch-copy-rename 0; wait 200; ask nclick ui launch-copy-ask 0; wait 900; dump clipboard; ask native"
  try {
    $env:ASK_PAGE_STATE_DIR = $askDir; $env:ASK_PAGE_DOWNLOADS = $dl; $env:LAUNCH_PAGE_STATE_DIR = $ldir
    $log = Run 'launchkinds' $do $st $hm '--allow-claude' -WindowShot
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'the page is listed and opens as a Start sessions page' ($log -match ('(?m)^zone asks launch:' + $kid + ' ') -and $log -match '"name":"Start sessions: SHELF RUN 3"' -and $log -match '"count":"0 of 2 started"')
    Check 'a Grok row whose program is not on this computer says so, and Start is off (0.9.14: a Grok row is started like the others)' (
      $log -match '"canStart":false,"dir":"6","shown":false,"started":false,"state":"Grok is not installed on this computer: Start is off, Copy ask still works","tile":"SHELF3 6 Grok"')
    Check 'a row of a kind the deck does not know says so by its word, and Start is off' (
      $log -match '"canStart":false,"dir":"7","shown":false,"started":false,"state":"The row is for \\"parrot\\", which is no kind of session this deck starts: Start is off, Copy ask still works","tile":"SHELF3 7 Other"')
    Check 'such rows have no Copy rename (a pasted /rename would be read as a prompt there)' ($log -match '"words":\{"approve":"","canApprove":false,"copy":"Copy ask","rename":false,"show":"Show the ask","start":"Start"\}' -and $log -match 'ask nclick: NO SUCH TARGET ui launch-copy-rename 0')
    Check 'Start on such a row starts nothing; Copy ask still puts the ask on the clipboard' ($log -notmatch 'newTile' -and $log -match "(?m)^clipboard 'Count the shelf\.'\s*$")
  } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null; $env:LAUNCH_PAGE_STATE_DIR = $null }
}

# ---------------------------------------------------------------- 12b. the NATIVE ask pane (askcards.hpp, the default): a REAL page
# The deck's board (core/deck/board.hpp) in the ask pane: the asks tile's row, the lines newest first with who wrote each,
# a line written from the pane (Enter posts), a reply. A scratch deck with a board file put there; no session is started.
if (Want 'board') {
  '== board: the asks tile has the board''s row; the pane shows its lines; a line and a reply are written from the pane'
  $u8 = New-Object Text.UTF8Encoding $false
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  New-Item -ItemType Directory -Force (Join-Path $st 'local') | Out-Null
  $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $seed = @{ v = 1; next = 3; seen = @{}; hinted = @{}
    lines = @(@{ n = 1; at = ($nowMs - 600000); text = 'starting the job density refactor'; tile = 'gone-tile-1'; title = 'density refactor'; account = 'claudeaa'; kind = 'claude'; session = 's1' },
              @{ n = 2; at = ($nowMs - 300000); text = 'stop, that one is mine'; tile = 'gone-tile-2'; title = 'the other one'; account = 'claudeaa'; kind = 'codex'; session = 's2'; replyTo = 1 }) }
  [IO.File]::WriteAllText((Join-Path $st 'local\board.json'), ($seed | ConvertTo-Json -Depth 6 -Compress), $u8)
  $do = "wait 2500; dump zones; zone asks board; wait 900; ask dump; ask native; shot shell-board-open; ask nclick bbox; wait 300; text hello from the pane; wait 300; ask native; key enter; wait 1200; ask native; " +
    "ask nclick ui board-reply 2; wait 400; ask native; text and an answer; wait 300; ask nclick ui board-post 0; wait 1200; ask native; shot shell-board-posted; ask nclick ui board-post 0; wait 500; ask native; " +
    "ask nclick bbox; wait 300; text all hands; wait 300; ask nclick ui board-post-all 0; wait 1200; ask native; zone asks board; wait 500; ask dump"
  # (0.9.13) another program holds the board's record open to read for the whole run, as a session reading or watching it
  # does: until 0.9.12 every row was lost while it did (the deck wrote the file back whole and asked for it alone)
  $rec = Join-Path $st 'local\board-log.jsonl'
  $held = [IO.File]::Open($rec, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  try { $log = Run 'board' $do $st $hm '--no-claude' -WindowShot } finally { $held.Close() }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  $recText = if (Test-Path $rec) { [IO.File]::ReadAllText($rec) } else { '' }
  $deckLog = if (Test-Path (Join-Path $st 'local\deck.log')) { [IO.File]::ReadAllText((Join-Path $st 'local\deck.log')) } else { '' }
  Check 'the record is written while another program holds it open to read: both lines are rows of it, none is lost' (($recText -match '"ev":"post","id":"b-0003"') -and ($recText -match '"ev":"reply","id":"b-0004"') -and ($recText -notmatch '"ev":"lost"') -and ($deckLog -notmatch 'could not be written'))
  Check 'the asks tile has a row for the board' ($log -match '(?m)^zone asks board ')
  Check 'a click on the row opens the board alone in the ask pane' ($log -match "ask pane: mode 'board' open 1 title 'Board . 2 lines'")
  Check 'the pane shows the lines newest first: who wrote each, its account, what it answers' ($log -match '"lines":\[\{"id":"b-0002","meta":"codex [^"]*claudeaa [^"]*reply to b-0001","open":false,"replyTo":"b-0001","text":"stop, that one is mine","who":"the other one"\},\{"id":"b-0001","meta":"claudeaa [^"]*","open":false,"replyTo":"","text":"starting the job density refactor","who":"density refactor"\}\]')
  Check 'typing goes into the board''s box' ($log -match '"board":\{"box":"hello from the pane"')
  Check 'Enter posts it as the person''s own line; the box is emptied and the pane says its id' ($log -match 'call boardPost \["hello from the pane",null\]' -and $log -match '"board":\{"box":"","flash":"b-0003 is on the board\.","lines":\[\{"id":"b-0003","meta":"[^"]*","open":false,"replyTo":"","text":"hello from the pane","who":"You"\}')
  Check 'Reply on a line makes the box an answer to it' ($log -match '"board":\{"box":"","flash":"[^"]*","lines":\[[^\]]*\],"meta":"[^"]*","replyTo":"b-0001"\}')
  Check 'the answer is posted as a reply to that line' ($log -match 'call boardPost \["and an answer","b-0001"\]' -and $log -match '"flash":"b-0004 is on the board\. The deck types it to the session that wrote b-0001, if that session is still here\.","lines":\[\{"id":"b-0004","meta":"[^"]*reply to b-0001","open":false,"replyTo":"b-0001","text":"and an answer","who":"You"\}')
  Check 'Post with an empty box posts nothing and says so' ($log -match '"flash":"Nothing typed\."' -and ([regex]::Matches($log, 'call boardPost ')).Count -eq 3)
  Check 'To every session (0.9.14) posts the line with the word for all, and the pane says how many sessions it was typed to' ($log -match 'call boardPost \["all hands",null,true\]' -and
    $log -match '"flash":"b-0005 is on the board, for every session: typed now to the 0 that are working, to the others when they next work\."')
  Check 'a second click on the board''s row closes the pane' ($log -match "(?s)Nothing typed.*ask pane: mode '' open 0")
  # an empty board has no row in the asks tile (every tile of the sidebar stays where it was); the palette opens it
  $st0 = New-Temp 'st'
  $log0 = Run 'board-empty' 'wait 2500; dump zones; tap ctrl+shift+P; wait 300; text Open the board; wait 200; tap enter; wait 900; ask dump; ask native; shot shell-board-empty' $st0 $hm '--no-claude' -WindowShot
  Check 'an empty board: no row in the asks tile' (($log0 -match '(?m)^exit 0') -and ($log0 -notmatch '(?m)^zone asks board '))
  Check 'an empty board: the palette''s "Open the board" opens it, and it says nothing is on it yet' ($log0 -match "ask pane: mode 'board' open 1 title 'Board . nothing on it yet'")
  Check 'the board is the deck''s own file, the person''s lines marked as theirs' ((Test-Path (Join-Path $st 'local\board.json')) -and ((Get-Content (Join-Path $st 'local\board.json') -Raw) -match '"user": ?true') -and ((Get-Content (Join-Path $st 'local\board.json') -Raw) -match '"next": ?6'))
}

# ---------------------------------------------------------------- summary pages (the summarize-ask skill; built with the SHIPPED page tool, skills/ask-page)
# Two sessions: one with a summary alone (nothing waits), one with a summary that has a question of its own beside a page of
# questions. The mark, the count, the pane's words; a comment, then Dismiss (which asks once more, for the comment is not
# sent); Done with only one of the two pages touched leaves the other open.
if (Want 'summaries') {
  '== summaries: a summary page in the native pane - no count, "i", Dismiss, comments; Done leaves an untouched page open'
  $py = Get-Command python -ErrorAction SilentlyContinue
  if (-not $py) { '  SKIPPED: no python here' }
  else {
    $tool = Join-Path $root 'skills\ask-page\scripts\ask_page.py'; $u8 = New-Object Text.UTF8Encoding $false
    $w = New-Temp 'summ'; foreach ($d in 'state', 'pages', 'dl', 'appdata') { New-Item -ItemType Directory -Force (Join-Path $w $d) | Out-Null }
    [IO.File]::WriteAllText((Join-Path $w 'settings.json'), '{"theme_default":"dark"}')
    [IO.File]::WriteAllText((Join-Path $w 'one.txt'), "KIND summary`nTITLE Summary since your message of 1:14 PM`nSUMMARY`n- The first half is done.`nNOTE What I built`nThe page tool makes the new page.`n| part | state |`n|---|---|`n| tool | done |`n| pane | next |`nNOTE How I read your words`nI took **soon** to mean this week.`nNOTE Left for tomorrow`nplain`n- the guide`nFYI`n- Nothing was sent.`n", $u8)
    [IO.File]::WriteAllText((Join-Path $w 'two.txt'), "KIND summary`nTITLE Summary since your message of 2:00 PM`nNOTE What changed`nThe list is sorted by day now.`nQ send it`nThe note is written and checked, and nobody has it yet.`na*) today -- they see it now`nb) tomorrow -- after a second look`n? Send it today or tomorrow?`n", $u8)
    [IO.File]::WriteAllText((Join-Path $w 'ask.txt'), "Q the colour`nThe button is grey now, and it is hard to see on the dark screen.`na*) blue -- as the other buttons`nb) green -- as the ticks`n? Which colour should the button be?`n", $u8)
    $env2 = @{ ASK_PAGE_STATE_DIR = (Join-Path $w 'state'); ASK_PAGE_PAGES_DIR = (Join-Path $w 'pages'); ASK_PAGE_DOWNLOADS = (Join-Path $w 'dl'); ASK_PAGE_SETTINGS = (Join-Path $w 'settings.json'); ASK_PAGE_ACCOUNT = 'fixture'
      APPDATA = (Join-Path $w 'appdata'); PYTHONIOENCODING = 'utf-8'; ASK_PAGE_OK_WARNINGS = '1'; TERM_PROGRAM = $null; ASK_PAGE_SESSION_ID = ''; ASK_PAGE_SESSION_NAME = '' }
    $keep = @{}; foreach ($n in $env2.Keys) { $keep[$n] = [Environment]::GetEnvironmentVariable($n) }
    $s1 = 'cccccccc-dddd-4eee-8fff-000000000011'; $s2 = 'dddddddd-dddd-4eee-8fff-000000000012'; $ids = @{}
    try {
      foreach ($n in $env2.Keys) { [Environment]::SetEnvironmentVariable($n, $env2[$n]) }
      foreach ($x in @(@($s2, 'asker', 'two'), @($s2, 'asker', 'ask'), @($s1, 'reader', 'one'))) {   # the newest is first in the pane: the reader
        $env:ASK_PAGE_SESSION_ID = $x[0]; $env:ASK_PAGE_SESSION_NAME = $x[1]
        $o = & $py.Source $tool build (Join-Path $w "$($x[2]).txt") --no-open 2>&1 | Out-String
        $ids[$x[2]] = if ($o -match '(?m)^id: (\S+)') { $Matches[1] } else { $o }
      }
      Check 'the shipped page tool built two summaries and a page of questions' (@($ids.Values | Where-Object { $_ -match '^ask_' }).Count -eq 3)
      $f1 = Get-ChildItem (Join-Path $w 'pages') -Recurse -Filter "$($ids.one).html" | Select-Object -First 1
      $st = New-Temp 'st'; $hm = New-Temp 'home'
      $log = Run 'summaries' ("wait 1800; shot shell-summaries-tile; ask open all; wait 1500; ask dump; ask native; shot shell-summaries-open; " +
        "ask nclick box 0 C1; text the pane comes first; wait 500; ask native; ask nclick ui dismiss 0; wait 400; ask native; shot shell-summaries-sure; ask nclick ui dismiss 0; wait 1500; ask dump; ask native; shot shell-summaries-dismissed; " +
        "ask nclick pick 0 Q1 a; wait 500; ask nclick ui done 0; wait 1500; ask dump; ask native; shot shell-summaries-done") $st $hm '' -After 600
      $nat = @($log -split "`n" | Where-Object { $_ -match 'ask native: ' })   # (`ask dump` prints one too) 0, 1 open; 2 typed; 3 sure; 4, 5 dismissed; 6, 7 done
      Check 'the bar: one session waits, one has a summary to read' ($log -match "title 'Asks . 1 session waiting . 1 summary to read'")
      Check 'a summary alone: the mark "i", no question counted, a Dismiss button beside Done' ($nat[0] -match '"kind":"summary","text":"i"' -and $nat[0] -match '"count":"a summary: comments are optional"' -and $nat[0] -match '"dismiss":\{[^}]*"text":"Dismiss"')
      Check 'its comment areas read optional, and the extra "Read, nothing to add" card is there only for a deck with no Dismiss' ($nat[0] -match '"qid":"C1","state":"optional"')
      Check 'a comment is kept as a draft and counted as none answered' ($log -match ('fire askDraft \["' + [regex]::Escape($ids.one) + '",\{"answered":0,"drafted":1'))
      Check 'Dismiss with a comment that is not sent asks once more' ($nat[3] -match '"text":"Sure\? 1 comment not sent"')
      Check '...then the summary is put away: its answers file says dismissed, nothing answered' ($log -match ('call askDismiss \["' + $s1 + '"\]') -and (Get-Content (Join-Path $f1.DirectoryName "$($ids.one).answers.json") -Raw) -match '"dismissed":\s*true')
      Check '...and its section is gone at once' ($nat.Count -ge 6 -and $nat[5] -notmatch [regex]::Escape($ids.one))
      Check 'Done with one of two pages touched: only that page is sent' ($log -match ('call askDone \["' + $s2 + '"') -and @(Get-ChildItem (Join-Path $w 'pages') -Recurse -Filter '*.answers.json').Count -eq 2)
      Check 'scene == whole frame' (NoMismatch $log)
    } finally { foreach ($n in $keep.Keys) { [Environment]::SetEnvironmentVariable($n, $keep[$n]) } }
  }
}

# A page built by the REAL ask_page.py (the ask-page skill, only read) from its own sample spec, in a TEMP skill state
# (ASK_PAGE_STATE_DIR / _PAGES_DIR / _DOWNLOADS / _SETTINGS, APPDATA: never the real ones). The app's own ask pane
# draws its cards (no web view), takes clicks and typing through the window's own handlers (`ask nclick`, `text`,
# `tap tab`), saves the drafts through the deck (askDraft), Done writes the answers file beside the page, and the
# skill's own `ask_page.py read` takes it. A second run on the same deck state shows the drafts again; a guest shows
# the page read-only. Skipped (one line) when python or the skill is not on this box.
if (Want 'askcards') {
  '== askcards: the native ask pane on a real ask page: cards, picks, typing, Tab, drafts, Done, the skill reads the file; a guest is read-only'
  $skill = Join-Path $env:USERPROFILE '.claude-skill-sources\ask-page\skills\ask-page'
  $py = Get-Command python -ErrorAction SilentlyContinue
  if (-not $py -or -not (Test-Path (Join-Path $skill 'scripts\ask_page.py'))) { '  SKIPPED: no python or no ask-page skill here' }
  else {
    # Q1's option b as the skill's own fixture words it (the skill is not part of this tree; its text is its own)
    $q1b = ((Get-Content (Join-Path $skill 'tests\fixtures\spec5.json') -Raw -Encoding UTF8 | ConvertFrom-Json).items[0].options[1].label)
    $q1bRx = [regex]::Escape($q1b)
    $sid = 'cccccccc-dddd-4eee-8fff-000000000001'
    function New-SkillPage {
      $w = New-Temp 'skill'
      foreach ($d in 'state', 'pages', 'dl', 'appdata') { New-Item -ItemType Directory -Force (Join-Path $w $d) | Out-Null }
      [IO.File]::WriteAllText((Join-Path $w 'settings.json'), '{"theme_default":"dark"}')
      $e = @{ ASK_PAGE_STATE_DIR = (Join-Path $w 'state'); ASK_PAGE_PAGES_DIR = (Join-Path $w 'pages'); ASK_PAGE_DOWNLOADS = (Join-Path $w 'dl'); ASK_PAGE_SETTINGS = (Join-Path $w 'settings.json')
        ASK_PAGE_SESSION_ID = $sid; ASK_PAGE_SESSION_NAME = 'native-cards'; ASK_PAGE_ACCOUNT = 'fixture'; APPDATA = (Join-Path $w 'appdata'); PYTHONIOENCODING = 'utf-8'
        # (2026-12-08: since its PR #7 the skill refuses a build that has warnings, exit 3, and its own fixture has one - "item 4: one pass"; this is its switch for that)
        ASK_PAGE_OK_WARNINGS = '1' }
      @{ dir = $w; env = $e }
    }
    function Invoke-Skill($k, [string[]]$skArgs) {
      $keep = @{}; foreach ($n in $k.env.Keys) { $keep[$n] = [Environment]::GetEnvironmentVariable($n); [Environment]::SetEnvironmentVariable($n, $k.env[$n]) }
      $keepTerm = $env:TERM_PROGRAM; $env:TERM_PROGRAM = $null
      try { $o = & $py.Source (Join-Path $skill 'scripts\ask_page.py') @skArgs 2>&1 | Out-String; @{ code = $LASTEXITCODE; out = $o } }
      finally { foreach ($n in $keep.Keys) { [Environment]::SetEnvironmentVariable($n, $keep[$n]) }; $env:TERM_PROGRAM = $keepTerm }
    }
    $k = New-SkillPage
    $b = Invoke-Skill $k @('build', (Join-Path $skill 'tests\fixtures\spec5.json'), '--no-open', '--no-carry')
    $pageId = if ($b.out -match '(?m)^id: (\S+)') { $Matches[1] } else { '' }
    Check 'the skill built a page in its TEMP state' ($b.code -eq 0 -and $pageId)
    $pageFile = Get-ChildItem (Join-Path $k.dir 'pages') -Recurse -Filter "$pageId.html" | Select-Object -First 1
    $env:ASK_PAGE_STATE_DIR = $k.env.ASK_PAGE_STATE_DIR; $env:ASK_PAGE_DOWNLOADS = $k.env.ASK_PAGE_DOWNLOADS
    try {
      $st = New-Temp 'st'; $hm = New-Temp 'home'
      # run 1: picks, typing, Tab to the next box, Copy; no Done (the drafts must survive the run)
      $do = "wait 1500; ask open all; wait 1200; ask native; shot shell-askcards-open; ask nclick pick 0 Q1 b; wait 200; ask nclick pick 0 Q2 r:later; wait 200; ask nclick pick 0 Q5 r:both; wait 200; ask nclick box 0 Q3; text the Zebra needs a new head; tap tab; text Plan Saturday, but short; wait 300; ask native; shot shell-askcards-drafted; tap esc; wait 200; ask native; ask dump; ask nclick copy 0 Q3; wait 300; ask native; tap esc; wait 400; ask dump"
      $log = Run 'askcards' $do $st $hm '' -After 600
      Check 'the native pane is the default (no --ask-pane)' ($log -match 'ask pane: native \(askcards\.hpp\)')
      Check 'its page loaded from the file and drew 5 cards (no web view made)' ($log -match ('ask native: .*"key":"ask:' + [regex]::Escape($pageId) + '".*"st":"ready"') -and ([regex]::Matches(($log -split "`n" | Where-Object { $_ -match '^.*ask native: ' } | Select-Object -First 1), '"qid":"Q\d"').Count -eq 5) -and $log -match 'ask web: state \d+ \(2 = ready\) made 0')
      Check 'it asked the deck for its drafts (askDraftGet), as the web pane does' ($log -match ('call askDraftGet \["' + [regex]::Escape($pageId) + '"\]'))
      Check 'a click on option b of Q1: checked, its label in the box' ($log -match ('"checked":\["b"\],"qid":"Q1","state":"answered","text":"' + $q1bRx + '"'))
      Check 'Later on Q2: the state chip says later' ($log -match '"checked":\["r:later"\],"qid":"Q2","state":"later","text":"later"')
      Check 'typed into the Q3 box (a click on it gave it the keys)' ($log -match '"checked":\[\],"qid":"Q3","state":"answered","text":"the Zebra needs a new head"')
      Check 'Tab took the keys to the next box (Q4), typing went there' ($log -match '"checked":\[\],"qid":"Q4","state":"answered","text":"Plan Saturday, but short"')
      Check 'Both on Q5: its words in the box' ($log -match '"checked":\["r:both"\],"qid":"Q5","state":"answered","text":"both"')
      Check 'every change went to the deck as a draft (askDraft, the page''s own counts)' ($log -match ('fire askDraft \["' + [regex]::Escape($pageId) + '",\{"answered":4,"drafted":5,"later":1,'))
      Check 'Copy on a card: its line on the clipboard' ($log -match 'Copied: Q3 \(label printer\): the Zebra needs a new head')
      Check 'Esc in a box leaves it (the pane stays open), a second Esc closes the pane' ($log -match '(?s)"focus":"ask:[^"]*\|Q4".*?"focus":null.*?ask pane: mode ''all'' open 1.*ask pane: mode '''' open 0')
      # run 2: the same deck state: the drafts come back; then Done
      $do2 = "wait 1500; ask open all; wait 1200; ask native; ask nclick ui done 0; wait 2000; ask dump; ask open all; wait 600; ask native; shot shell-askcards-done"
      $log2 = Run 'askcards-2' $do2 $st $hm '' -After 600
      Check 'the drafts came back from the deck in a new run (the same S the Electron deck keeps)' ($log2 -match ('"checked":\["b"\],"qid":"Q1","state":"answered","text":"' + $q1bRx + '"') -and $log2 -match '"checked":\[\],"qid":"Q4","state":"answered","text":"Plan Saturday, but short"')
      $ans = Join-Path $pageFile.DirectoryName "$pageId.answers.json"
      Check 'Done: askDone went to the deck, the answers file is beside the page' ($log2 -match ('call askDone \["' + $sid + '"') -and (Test-Path $ans))
      Check 'the section reads Sent; the page is read-only now' ($log2 -match '"done":\{"disabled":true,"text":"Sent"' -and $log2 -match '"locked":true')
      $r = Invoke-Skill $k @('read', $pageId)
      $state = Get-Content (Join-Path $k.env.ASK_PAGE_STATE_DIR "$sid.json") -Raw -Encoding UTF8 | ConvertFrom-Json
      $q1 = $state.answers.'r1-Q1'; $q2 = $state.answers.'r1-Q2'; $q4 = $state.answers.'r1-Q4'
      Check 'the skill''s own `ask_page.py read` takes the file, no warning' ($r.code -eq 0 -and $r.out -match '(?m)^file: ' -and $r.out -notmatch 'WARNING')
      Check '...and records each answer as the pane gave it' ($q1.status -eq 'answered' -and $q1.choice -eq 'b' -and $q1.answer -eq $q1b -and $q2.status -eq 'later' -and $q2.reply -eq 'later' -and $q4.choice -eq 'a' -and $q4.answer -eq 'Plan Saturday, but short')
      # a guest (another deck's fresh heartbeat): the page is drawn read-only, nothing is written
      $g = New-SkillPage
      $gb = Invoke-Skill $g @('build', (Join-Path $skill 'tests\fixtures\spec5.json'), '--no-open', '--no-carry')
      $gid = if ($gb.out -match '(?m)^id: (\S+)') { $Matches[1] } else { '' }
      $foreign = '{"kind":"claude-deck-asks","pid":1,"at":"' + [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') + '","shows_pages":true}'
      [IO.File]::WriteAllText((Join-Path $g.env.ASK_PAGE_STATE_DIR 'deck.json'), $foreign)
      $env:ASK_PAGE_STATE_DIR = $g.env.ASK_PAGE_STATE_DIR; $env:ASK_PAGE_DOWNLOADS = $g.env.ASK_PAGE_DOWNLOADS
      $log3 = Run 'askcards-guest' "wait 1500; ask open all; wait 1200; ask nclick pick 0 Q1 a; wait 300; ask nclick box 0 Q2; text nope; wait 400; ask native; ask dump; shot shell-askcards-guest" (New-Temp 'st') (New-Temp 'home') '' -After 600
      Check 'guest: drawn read-only (locked), a click and typing change nothing, no draft is sent' ($log3 -match ('"key":"ask:' + [regex]::Escape($gid) + '".*"locked":true') -and $log3 -match '"checked":\[\],"qid":"Q1","state":"open","text":""' -and $log3 -match '"checked":\[\],"qid":"Q2","state":"open","text":""' -and $log3 -notmatch 'fire askDraft')
      Check 'guest: the section says why, Done is off' ($log3 -match '"flash":"Read-only here: another deck is serving the ask pages' -and $log3 -match '"done":\{"disabled":true')
      # a card's code block has a Copy of its own (2026-12-26: a card's line he had to paste into another tile had none)
      $c = New-SkillPage
      $fence = ([string][char]96) * 3
      $cspec = Join-Path $c.dir 'code-spec.txt'
      [IO.File]::WriteAllText($cspec, (@('SUMMARY', '- one card with a line to paste', '', 'Q the line to paste', 'Paste this in the other tile:', $fence, 'apply on production, dry run first: a.sql, b.sql', $fence, 'a*) I paste it -- it runs', 'b) Leave it -- nothing runs', '? Should it run?', '') -join "`n"))
      $cb = Invoke-Skill $c @('build', $cspec, '--no-open', '--no-carry')
      $env:ASK_PAGE_STATE_DIR = $c.env.ASK_PAGE_STATE_DIR; $env:ASK_PAGE_DOWNLOADS = $c.env.ASK_PAGE_DOWNLOADS
      $log4 = Run 'askcards-code' "wait 1500; ask open all; wait 1200; clipset old text; ask nclick code 0; wait 400; dump clipboard; ask native; shot shell-askcards-codecopied; ask nclick code 1; wait 5600; ask native; shot shell-askcards-code-after" (New-Temp 'st') (New-Temp 'home') '' -After 600
      Check 'a code block in a card has a Copy of its own: a click puts the block on the clipboard, as it is' ($cb.code -eq 0 -and $log4 -match "(?ms)^clipboard 'apply on production, dry run first: a\.sql, b\.sql\s*'" -and $log4 -match 'ask nclick code 0 at \d+,\d+')
      Check '...one button a block (the card has one block: no second)' ($log4 -match 'ask nclick: NO SUCH TARGET code 1')
      $nat4 = @([regex]::Matches($log4, '(?m)^.*ask native: .*$') | ForEach-Object { $_.Value })
      Check '...the button reads Copied for a moment, then Copy again' ($nat4.Count -eq 2 -and $nat4[0] -match '"codeCopied":true' -and $nat4[1] -match '"codeCopied":false')
      Check 'scene == whole frame (the native pane drawn by the scene as by a whole frame)' ((NoMismatch $log) -and (NoMismatch $log2) -and (NoMismatch $log3) -and (NoMismatch $log4))
    } finally { $env:ASK_PAGE_STATE_DIR = $null; $env:ASK_PAGE_DOWNLOADS = $null }
  }
}

# ---------------------------------------------------------------- 13. the office as a kind of screen: the driver claim, the refusal note, the pages
if (Want 'office') {
  '== office: local mode is kind `office` under the driver claim; input:refused is said in the pane; Settings -> Phone says when the pages are missing'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $log = Run 'office-old' "click 60 800; wait 1400; dump drive; event input:refused {'id':'x','reason':'phone'}; wait 150; shot shell-office-old-note; event input:refused {'id':'x','reason':'phone-attached'}; wait 100; dump state" $st $hm
  Check 'claim off (the default): the old words, the three-state button' ($log -match 'drive words old driver auto look plain')
  Check 'input:refused `phone` is said in the pane, in main''s words' ($log -match "input refused \(phone\): note 'The phone is driving, so typing here is ignored\. Click the green phone button at the bottom of the sidebar to switch to desk\.'")
  Check 'input:refused `phone-attached` likewise' ($log -match "input refused \(phone-attached\): note 'The phone is driving this session \(it is open on the phone\), so typing here is ignored\. Close it on the phone, or set the driver to desk with the phone button at the bottom of the sidebar\.'")
  $st = New-Temp 'st'; $empty = New-Temp 'noassets'
  $do = "click 60 800; wait 1400; dump drive; zone tool drive-btn; wait 400; dump drive; shot shell-office-claim-mine; event input:refused {'id':'x','reason':'remote-showing'}; wait 100; shot shell-office-claim-note; event input:refused {'id':'x','reason':'remote'}; zone tool drive-btn; wait 400; dump drive; call setDriver ['remote']; wait 400; dump drive; call setDriver ['phone']; wait 300; dump drive; zone tool settings-btn; wait 600; dump phone; wheel 300 400 -6000; wait 200; wheel 300 400 -6000; wait 200; shot shell-office-pages-missing"
  $log = Run 'office-claim' $do $st $hm ('--driver-claim --assets "' + $empty + '"')
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'with the claim the deck speaks the new words (sizeBy office)' ($log -match 'drive words new driver auto look auto' -and $log -match 'sizeBy "office"')
  Check 'auto: the tip names this PC as the office deck' ($log -match 'drive tip Auto: a phone attached to a session drives its size, else a remote desk showing it, else this PC \(the office deck\)\. Click to drive from here\.')
  Check 'ONE click claims the size for the OFFICE (setDriver office), the button is "mine"' ($log -match 'call setDriver \["office"\]' -and $log -match 'drive words new driver office look mine')
  Check 'its tip: Sizes follow this PC ... click to give it back' ($log -match 'drive tip Sizes follow: this PC \(the office deck\)\. The phone and a remote desk show its size\. Click to let whoever is looking drive \(auto\)\.')
  Check 'a click on its own claim releases to auto' ($log -match '(?s)call setDriver \["office"\].*call setDriver \["auto"\]')
  Check 'the remote desk''s claim reads "other" here, and one click would take it back' ($log -match 'drive words new driver remote look other' -and $log -match 'drive tip Sizes follow: the remote desk\. That is for the sessions it shows: there the office deck shows its size and cannot type\. The office deck sizes the rest\. Click to drive from here\.')
  Check 'the phone''s claim: the office mirrors (mirror set, sizeBy phone)' ($log -match 'drive tile \S+ sizeBy "phone" mirror \{"cols":\d+,"rows":\d+\}')
  Check 'input:refused `remote-showing` / `remote` in the branch''s words' (($log -match "input refused \(remote-showing\): note 'The remote desk is driving this session \(it is on screen there\), so typing here is ignored\. Hide it there, or: Click the driver button at the bottom of the sidebar to drive from this PC\.'") -and ($log -match "input refused \(remote\): note 'The remote desk is driving this session, so typing here is ignored\. Click the driver button"))
  Check 'phoneStatus.assets is missing, with the folder that was tried' ($log -match '"assetRoot":"[^"]*cdn-shell-noassets-[^"]*","assets":"missing"')
  Check 'Settings -> Phone says so, naming the folder' ($log -match "settings phone-assets 'The pages are not beside the exe \(renderer\\phone\\index\.html\): looked in \S*cdn-shell-noassets-")
  # no --assets: an exe in windows\build of a checkout finds the checkout's pages; any other exe looks beside itself ONLY
  $st = New-Temp 'st'
  $log = Run 'office-assets' 'wait 300; dump phone; ask link https://example.com/a?b=1; ask link file:///C:/Windows/win.ini; ask link file:///C:/Windows/notepad.exe; ask link javascript:alert(1); wait 300' $st $hm
  Check 'a link on an ask page goes through the deck (askOpenLink): http(s) to the browser (a test only logs it)' ($log -match 'call askOpenLink \["https://example\.com/a\?b=1"\]' -and $log -match '(?m)^OPEN https://example\.com/a\?b=1')
  Check 'a file link opens in its own program; something that would RUN is only shown in its folder; anything else is dropped' ($log -match '(?m)^OPEN PATH C:\\Windows\\win\.ini' -and $log -match '(?m)^SHOW IN FOLDER explorer\.exe /select,"C:\\Windows\\notepad\.exe"' -and $log -notmatch '(?m)^OPEN.*javascript')
  if ((Split-Path -Parent $exe) -match '\\windows\\build$') { Check 'no --assets, the exe in windows\build: the checkout''s pages are found' ($log -match '"assets":"ok"') }
  else { Check 'no --assets, an exe outside a checkout: its own folder is the one tried' ($log -match ('"assetRoot":"' + [regex]::Escape((Split-Path -Parent $exe).Replace('\', '\\')) + '"')) }
  $lone = New-Temp 'lone'; $deep = Join-Path $lone 'a\b'; New-Item -ItemType Directory -Force $deep | Out-Null
  New-Item -ItemType Directory -Force (Join-Path $lone 'renderer\phone') | Out-Null; Set-Content -Path (Join-Path $lone 'renderer\phone\index.html') -Value '<!doctype html><p>a page ABOVE the exe' -Encoding ascii
  Copy-Item $exe (Join-Path $deep $DeckEdition.Exe)
  $st = New-Temp 'st'; $png = Shot 'office-lone'; Remove-Item $png, "$png.log.txt" -ErrorAction SilentlyContinue
  $p = Start-Process -FilePath (Join-Path $deep $DeckEdition.Exe) -ArgumentList "--local --state-dir `"$st`" --home `"$hm`" --fonts-dir none --after 600 --shell cmd.exe --shot `"$png`" --do `"wait 300; dump phone`"" -Wait -PassThru
  Keep-Proc $p
  $log = if (Test-Path "$png.log.txt") { Get-Content "$png.log.txt" -Raw -Encoding UTF8 } else { '' }
  Check 'an exe copied elsewhere never climbs: a renderer\ two folders above it is NOT served (assets missing, its own folder tried)' ($p.ExitCode -eq 0 -and $log -match '"assets":"missing"' -and $log -match ('"assetRoot":"' + [regex]::Escape($deep.Replace('\', '\\')) + '"'))
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 14. --register / --unregister
if (Want 'register') {
  '== register: the Start-menu shortcut with the AppUserModelID, written and removed by the exe itself - in a TEMP folder, never the real Start menu'
  . (Join-Path $root 'windows\package\ShortcutTools.ps1')
  $sc = New-Temp 'shortcuts'; $lnk = Join-Path $sc $DeckShortcutName
  function Reg([string]$a) { $p = Start-Process -FilePath $exe -ArgumentList $a -Wait -PassThru; Keep-Proc $p; $p.ExitCode }
  $before = @(Get-Process -Name $DeckEdition.ExeBase -ErrorAction SilentlyContinue).Count
  $code = Reg "--register --shortcut-dir `"$sc`" --shortcut-args `"--local`""
  Check '--register exits 0 and says "created"' ($code -eq 0 -and (Get-Content (Join-Path $sc 'register.log') -Raw) -match 'register: created')
  $r = if (Test-Path $lnk) { Read-DeckShortcut $lnk } else { $null }
  Check 'the shortcut is there, points at this exe, with --local' ($r -and (Test-SamePath $r.Target $exe) -and $r.Arguments -eq '--local')
  Check 'it carries notify.hpp''s AppUserModelID' ($r -and $r.AppId -eq $DeckAppId)
  $code = Reg "--register --shortcut-dir `"$sc`""
  $r = Read-DeckShortcut $lnk
  Check 'again without --shortcut-args: updated, the arguments kept' ($code -eq 0 -and (Get-Content (Join-Path $sc 'register.log') -Raw) -match 'register: updated' -and $r.Arguments -eq '--local')
  $code = Reg "--unregister --shortcut-dir `"$sc`""
  Check '--unregister removes it (exit 0)' ($code -eq 0 -and -not (Test-Path $lnk) -and (Get-Content (Join-Path $sc 'register.log') -Raw) -match 'unregister: removed')
  $code = Reg "--unregister --shortcut-dir `"$sc`""
  Check '--unregister with nothing there: exit 0, "absent"' ($code -eq 0 -and (Get-Content (Join-Path $sc 'register.log') -Raw) -match 'unregister: absent')
  # a shortcut the user pointed at something else: stamped, never re-pointed, never removed
  $other = Join-Path $env:WINDIR 'System32\notepad.exe'
  Write-DeckShortcut $lnk $other '--mine'
  $code = Reg "--register --shortcut-dir `"$sc`" --shortcut-args `"--local`""
  $r = Read-DeckShortcut $lnk
  Check 'a shortcut pointing elsewhere keeps its target and arguments (stamped only)' ($code -eq 0 -and (Test-SamePath $r.Target $other) -and $r.Arguments -eq '--mine' -and $r.AppId -eq $DeckAppId)
  $code = Reg "--unregister --shortcut-dir `"$sc`""
  Check '... and --unregister leaves it (exit 2, "foreign")' ($code -eq 2 -and (Test-Path $lnk))
  Check 'neither mode left a state folder, a window or a process' ((@(Get-ChildItem $sc -Force).Count -eq 2) -and (@(Get-Process -Name $DeckEdition.ExeBase -ErrorAction SilentlyContinue).Count -eq $before))
}

# ---------------------------------------------------------------- 15. a window the CORE asks for, the newer toast kinds, the first window's place
if (Want 'corewindow') {
  '== corewindow: Lifecycle::openWindow (the on-call''s desk with no free cell) makes a window for a client the core registered; desk / memory toasts'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; life deskwindow; wait 1200; dump windows; win 1 text echo in-the-desk-window; win 1 key enter; wait 500; win 1 dump screen; win 1 shot shell-corewindow-w1; toast desk; toast click; wait 200; toast memory; toast dump; win 1 close; wait 600; dump windows; dump tiles"
  $log = Run 'corewindow' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the core registered the client, the shell made its window (inactive), through core::Lifecycle' ($log -match 'window opened by the deck for client \d+ \(inactive\)' -and $log -match 'desk window: client \d+ registered by the core, the shell made its window, 2 windows')
  Check 'that window is a client of the deck holding the tile (inWindow 1, shownBy win:1)' ($log -match 'windows 2 \(deck clients 2\)' -and $log -match 'inWindow 1 shownBy \["win:1"\]')
  Check 'it is a terminal of its own: typed there, ran there' ($log -match '(?s)screen \S+ \d+x\d+.*in-the-desk-window')
  Check 'a `desk` toast is recorded and its click is routed by the core to the window holding the tile' ($log -match "toast \[desk\] tile \S+ silent 0" -and $log -match 'toast click -> window w1 comes up on tile \S+ \(routed by the core\)')
  Check 'a `memory` toast is recorded; nothing was shown for real' ($log -match "toast \[memory\]" -and $log -match 'toasts 2, flashes 0, real toasts shown 0')
  Check 'closing it leaves the session running in the first window''s list' ($log -match '(?s)windows 1 \(deck clients 1\).*tile \S+ shell ''cmd'' status \S+ pinned 0 exited 0')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
  # the first window's place: the deck's own record (tiles.json windows[0].bounds, what main.js keeps) before config.json's
  $st = New-Temp 'st'; New-Item -ItemType Directory -Force (Join-Path $st 'local') | Out-Null
  [IO.File]::WriteAllText((Join-Path $st 'local\tiles.json'), '{"tiles":[],"groups":[],"windows":[{"bounds":{"x":111,"y":222,"width":1333,"height":777,"maximized":false},"layout":{}}]}')
  [IO.File]::WriteAllText((Join-Path $st 'config.json'), '{"mode":"local","window":[5,6,905,706,false]}')
  $log = Run 'place' 'wait 200' $st $hm
  Check 'tiles.json windows[0].bounds is the first window''s place, over config.json''s' ($log -match 'first window: the deck''s saved place \{"height":777,"maximized":false,"width":1333,"x":111,"y":222\} \(tiles\.json\) is used, not config\.json''s \{"height":700,"maximized":false,"width":900,"x":5,"y":6\}')
  $st = New-Temp 'st'; [IO.File]::WriteAllText((Join-Path $st 'config.json'), '{"mode":"local","window":[5,6,905,706,false]}')
  $log = Run 'place2' 'wait 200' $st $hm
  Check 'without one, config.json''s place stands' ($log -match 'first window: config\.json''s place \{"height":700,"maximized":false,"width":900,"x":5,"y":6\} \(tiles\.json has none\)')
}

# ---------------------------------------------------------------- 16. an input method composing in a terminal
if (Want 'ime') {
  '== ime: the composing text is drawn in the grid at the cursor (xterm''s composition view); what is committed is typed'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; text echo; ime comp nihon; wait 100; shot shell-ime-a-composing; ime comp NIHONGO; wait 100; shot shell-ime-b-converted; ime commit NIHONGO; wait 400; shot shell-ime-c-committed; ime end; dump screen; zone tool search-btn; wait 200; ime comp zz; wait 100"
  $log = Run 'ime' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the composing text is taken at the cursor, and replaced as the input method converts it' ($log -match "ime composing 'nihon' at \d+,\d+" -and $log -match "ime composing 'NIHONGO' at")
  Check 'nothing is typed while composing' ($log -notmatch '(?s)ime composing ''nihon''.*input \S+ n.*ime commit')
  Check 'the commit is typed character by character and the composition view goes' ($log -match "(?s)ime commit 'NIHONGO'.*input \S+ N.*input \S+ O.*ime composing ''")
  Check 'the committed text reached the shell' ($log -match '(?s)screen .*echoNIHONGO')
  Check 'a text box of the deck keeps Windows'' own composition window' ($log -match 'ime: no terminal has the keys')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
  $a = Shot 'x'; $dir = Split-Path -Parent $a
  Check 'the composition view changed the picture, and went again' ((Test-Path (Join-Path $dir 'n-shell-ime-a-composing.png')) -and ((Get-FileHash (Join-Path $dir 'n-shell-ime-a-composing.png')).Hash -ne (Get-FileHash (Join-Path $dir 'n-shell-ime-c-committed.png')).Hash))
}

# ---------------------------------------------------------------- 17. the css transitions
if (Want 'trans') {
  '== trans: the pin''s 120 ms fade, the Settings panel''s 160 ms rise, the group chevron, on the transition clock; off = they jump'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; trans dump; hzone tile-pin sel; shot shell-trans-off-pin; move 700 400; trans 1000; wait 50; trans dump; hzone tile-pin sel; trans dump; shot shell-trans-pin-0; trans 1060; shot shell-trans-pin-60; trans 1120; shot shell-trans-pin-120; trans dump; trans 2000; zone tool settings-btn; wait 500; trans dump; shot shell-trans-set-0; trans 2080; trans dump; shot shell-trans-set-80; trans 2160; trans dump; shot shell-trans-set-160; ozone set-btn cancel; wait 200; trans 3000; fakeset settings.animations false; wait 100; hzone tile-pin sel; trans dump; trans off; trans dump"
  $log = Run 'trans' $do $st $hm
  $t = [regex]::Matches($log, 'trans: on (\d) clock (\d+) ms, sidebar transitions under way (\d), settings rise ([\d.]+), timer wanted (\d)')
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'nine readings' ($t.Count -eq 9)
  if ($t.Count -eq 9) {
    Check 'a test''s transitions are off until a script sets the clock' ($t[0].Groups[1].Value -eq '0')
    Check 'clock set, nothing changing: nothing under way, no timer wanted' ($t[1].Groups[1].Value -eq '1' -and $t[1].Groups[3].Value -eq '0' -and $t[1].Groups[5].Value -eq '0')
    Check 'the pointer reaches the pin: a transition is under way and the timer is wanted' ($t[2].Groups[3].Value -eq '1' -and $t[2].Groups[5].Value -eq '1')
    Check '120 ms later it has settled' ($t[3].Groups[3].Value -eq '0' -and $t[3].Groups[5].Value -eq '0')
    Check 'Settings opens: the rise starts at 0' ([double]$t[4].Groups[4].Value -eq 0 -and $t[4].Groups[5].Value -eq '1')
    Check 'half way (80 ms, ease-out) it is past half' ([double]$t[5].Groups[4].Value -gt 0.5 -and [double]$t[5].Groups[4].Value -lt 1)
    Check '160 ms: there' ([double]$t[6].Groups[4].Value -eq 1 -and $t[6].Groups[5].Value -eq '0')
    Check 'Settings -> Animations off: no transition (it jumps)' ($t[7].Groups[1].Value -eq '0' -and $t[7].Groups[3].Value -eq '0')
  }
  $dir = Split-Path -Parent (Shot 'x'); $h = @{}; foreach ($n in 'off-pin', 'pin-0', 'pin-60', 'pin-120', 'set-0', 'set-80', 'set-160') { $f = Join-Path $dir "n-shell-trans-$n.png"; $h[$n] = if (Test-Path $f) { (Get-FileHash $f).Hash } else { $n } }
  Check 'the pin fades in: three different pictures, the last one equal to the jump' ($h['pin-0'] -ne $h['pin-60'] -and $h['pin-60'] -ne $h['pin-120'] -and $h['pin-120'] -eq $h['off-pin'])
  Check 'the panel rises: three different pictures' ($h['set-0'] -ne $h['set-80'] -and $h['set-80'] -ne $h['set-160'])
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 18. the special prompt form: the time box, the known triggers
if (Want 'holdform') {
  '== holdform: the time box takes and shows what a datetime-local box does; the known triggers are listed under the trigger box'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $calDay = (Get-Date).AddMonths(1).ToString('yyyy-MM') + '-15'   # the calendar's next month, the 15th
  $do = "stamp 11/19/2030, 03:15 PM; stamp 11/19/2030 03:15 PM; stamp 2030-11-19T15:15; stamp 2030-11-19 15:15; stamp 02/30/2030, 01:00 PM; stamp 11/19/2030, 13:15 PM; stamp 11/19/2030, 03:15; stamp 2030-11-19T15:15:30; stamp 2030-11-19T03:15 PM; stamp garbage; stamp 09:00 AM; stamp 17:00; stamp 12:00 AM; stamp 12:30 PM; stamp 24:00; stamp 9:5; " +
    "click 60 800; wait 1400; faketile kind 'claude'; fakeset triggers [{'name':'ci_green','set':false},{'name':'migration_ok','set':true},{'name':'deploy_done','set':false}]; wait 100; rzone tile sel; menu Special prompt; wait 200; zone hold sel kind:triggered; wait 100; zone edit hold-trig; wait 100; shot shell-hold-trig-all; dump ozones; text mig; wait 100; shot shell-hold-trig-typed; dump ozones; ozone holdtrig migration_ok; wait 100; shot shell-hold-trig-picked; dump ozones; zone edit hold-text; text run the checks; zone hold sel add; wait 200; zone hold sel kind:timed; wait 100; shot shell-hold-timed; zone hold sel cal; wait 100; shot shell-hold-cal; dump ozones; ozone holdpop next; wait 100; ozone holdpop $calDay; wait 100; dump ozones; zone edit hold-time; key ctrl+a; text 01/01/2020, 01:00 AM; zone hold sel add; wait 100; dump state; shot shell-hold-passed"
  $log = Run 'holdform' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'what the box shows (MM/DD/YYYY, hh:mm AM) is taken, with or without the comma' (([regex]::Matches($log, "stamp '11/19/2030,? 03:15 PM' -> 11/19/2030, 03:15 PM \((\d+)\)")).Count -eq 2)
  Check 'the value format (YYYY-MM-DDTHH:MM) is taken and means the same minute' ($log -match "stamp '2030-11-19T15:15' -> 11/19/2030, 03:15 PM" -and $log -match "stamp '2030-11-19 15:15' -> 11/19/2030, 03:15 PM")
  Check 'what the browser''s box could not hold is no value: a day that does not exist, 13 PM, no AM/PM, seconds, words' (([regex]::Matches($log, "stamp '(02/30/2030, 01:00 PM|11/19/2030, 13:15 PM|11/19/2030, 03:15|2030-11-19T15:15:30|2030-11-19T03:15 PM|garbage)' -> no value")).Count -eq 6)
  Check 'times of day: 09:00 AM = 540, 17:00 = 1020, 12:00 AM = 0, 12:30 PM = 750; 24:00 and 9:5 are none' ($log -match "'09:00 AM' -> no value; as a time of day: 540" -and $log -match "'17:00' .* time of day: 1020" -and $log -match "'12:00 AM' .* time of day: 0" -and $log -match "'12:30 PM' .* time of day: 750" -and $log -match "'24:00' .* time of day: -1" -and $log -match "'9:5' .* time of day: -1")
  Check 'the trigger box drops its list of the three known triggers while it has the focus' ($log -match '(?s)popup 2.*holdtrig ci_green .*holdtrig migration_ok .*holdtrig deploy_done ')
  Check 'typing narrows the list' ($log -match '(?s)n-shell-hold-trig-typed\.png.*holdtrig migration_ok' -and $log -notmatch '(?s)n-shell-hold-trig-typed\.png.*holdtrig ci_green')
  Check 'a click on a name fills the box and puts the list away' ($log -match "hold trigger picked migration_ok" -and $log -match "trigger 'migration_ok' popup 0")
  Check 'the calendar icon opens a month; next month, a day: that date in the box, its time kept' ($log -match 'hold calendar open \d+-\d+' -and $log -match ('hold calendar picked ' + $calDay + ' -> \d\d/15/\d{4}, \d\d:\d\d [AP]M') -and $log -match 'holdpop prev ' -and $log -match 'holdpop next ')
  Check 'a click on a name fills the box, and Add sends it (holdAdd ... trigger)' ($log -match 'call holdAdd \["\S+",\{"kind":"triggered","text":"run the checks","trigger":"migration_ok"\}\]')
  Check 'a time that has passed is refused in the form, as in Electron' ($log -notmatch '"kind":"timed"')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 19b. Prepare for compaction (PR #85, 2026-12-02)
if (Want 'prepcompact') {
  '== prepcompact: the tile menu''s "Prepare for compaction" submenu, and what a pick sends (35-groups.js prepCompactItems)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; faketile kind 'claude'; wait 100; rzone tile sel; wait 150; shot shell-prep-menu; dump ozones; menu Prepare for compaction; wait 200; shot shell-prep-sub; dump ozones; menu Park; wait 700; rzone tile sel; wait 150; menu Prepare for compaction; wait 200; menu Continue; wait 700; " +
    "rzone tile sel; wait 150; menu End session; wait 700; faketile status 'busy'; wait 150; rzone tile sel; wait 150; menu End session; wait 700; " +
    # a Gemini tile has both rows too, and gets its OWN plain texts (2026-12-09; core/deck/gemini_prompts.hpp), never a slash command
    "faketile kind 'agy'; faketile status 'idle'; wait 150; rzone tile sel; wait 150; shot shell-prep-agy; dump ozones; menu Prepare for compaction; wait 200; menu Quick; wait 700; rzone tile sel; wait 150; menu End session; wait 700; " +
    "faketile status 'busy'; wait 150; rzone tile sel; wait 150; menu End session; wait 700; " +
    "faketile kind 'shell'; wait 100; rzone tile sel; wait 150; shot shell-prep-shell; dump ozones; key escape; wait 100"
  $log = Run 'prepcompact' $do $st $hm
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-prep-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-prep-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  $m = & $seg 'menu' 'sub'
  Check 'a Claude tile''s menu: Special prompt, then Prepare for compaction (a submenu), End session beside it (2026-12-08), then Prompts' ($m -match '(?s)\n  Special prompt\S*[^\n]*\n  Prepare for compaction \(sub\)[^\n]*\n  End session[^\n]*\n  Prompts \(sub\)')
  $sub = & $seg 'sub' 'shell'
  Check 'its submenu: Continue, Park, Desk, Quick' ($sub -match '(?s)\n  Continue[^\n]*\n  Park[^\n]*\n  Desk[^\n]*\n  Quick')
  Check 'Park: the skill with that variant goes first, as a Next-turn special prompt' ($log -match 'call holdAdd \["\S+",\{"kind":"next","text":"/prep-compact park"\}\]')
  Check 'Continue: the skill with that variant goes first too (the carry-on makes it three prompts for Continue, Desk and Quick, two for Park: the shared list prepCompactTexts; the deck refuses a fake tile after the first, so the rest cannot be seen here)' ($log -match 'call holdAdd \["\S+",\{"kind":"next","text":"/prep-compact continue"\}\]')
  $calls = @([regex]::Matches($log, 'call holdAdd \["\S+",\{"kind":"next","text":"([^"]*)"\}\]') | ForEach-Object { $_.Groups[1].Value })
  Check 'the /compact line goes only after the deck took the first (here the deck refuses it - the tile is a terminal underneath - so it is not sent)' (@($calls | Where-Object { $_ -like '/compact Lead*' -or $_ -like 'Carry on:*' }).Count -eq 0 -or ($calls.Count -ge 2 -and $calls[1] -like '/compact Lead the summary with the CHECKPOINT block*'))
  Check 'End session on an idle session: /end-session as ONE Next-turn special prompt (the skill; nothing follows it)' (@([regex]::Matches($log, 'call holdAdd \["\S+",\{"kind":"next","text":"/end-session"\}\]')).Count -eq 1)
  Check 'End session on a busy session: the plain words, typed (a slash command is not expanded mid-turn)' ($log -match 'call holdAdd \["\S+",\{"kind":"typed","text":"Asked while you are working: run the end-session skill now \(the same as /end-session\)\. Do what it says, then end your turn\."\}\]')
  if (-not $publicEdition) {
    $g = & $seg 'agy' 'shell'
    Check 'a Gemini tile''s menu has Prepare for compaction (a submenu) and End session too' ($g -match '(?s)\n  Special prompt\S*[^\n]*\n  Prepare for compaction \(sub\)[^\n]*\n  End session[^\n]*\n')
    Check 'Gemini, Quick: its own plain text goes first, held for its next turn (no slash command)' ($g -match 'call holdAdd \["\S+",\{"kind":"next","text":"PREPARE FOR COMPACTION \(quick\): this conversation is about to be compacted' -and $g -notmatch '"text":"/prep-compact')
    Check 'Gemini, End session: its own text, one prompt, held for its next turn whether it is idle or busy' (@([regex]::Matches($g, 'call holdAdd \["\S+",\{"kind":"next","text":"END SESSION \(fast close\): the user is closing this Gemini tile now')).Count -eq 2 -and $g -notmatch '"kind":"typed"' -and $g -notmatch '"text":"/end-session"')
  }
  Check 'a terminal tile''s menu has no such row' ((& $seg 'shell' $null) -match '(?m)^ctx ' -and (& $seg 'shell' $null) -notmatch 'Prepare for compaction' -and (& $seg 'shell' $null) -notmatch 'End session')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 20. the tile strip and the keyboard menu (2026-11-23)
# sleep / close are icons with their tooltips, a move is "-> <account>", no "special" on the strip (the tile menu has it,
# and a Prompts submenu); Shift+F10 and the Menu key open the selected tile's menu, the arrows walk it.
# The tile-buttons setting (Settings -> Tiles -> Tile buttons, lib/tilebuttons.js) as a deck sends it: every button, on
# unless it is sleep or special (the core's defaults), with $over's [on, label] in place of a button's own.
function TbJson([hashtable]$over = @{}) {
  $ids = 'move', 'refresh', 'close', 'sleep', 'special', 'wake', 'resume', 'bringHere', 'restart', 'reload', 'browser', 'retry'
  $parts = foreach ($id in $ids) { $on = -not ($id -in 'sleep', 'special'); $lab = ''; if ($over.ContainsKey($id)) { $on = $over[$id][0]; $lab = $over[$id][1] }; "'$id':{'on':$("$on".ToLower()),'label':'$lab'}" }
  '{' + ($parts -join ',') + '}'
}
if (Want 'strip') {
  '== strip: icons, "-> <account>", no special; the tile menu from the keyboard, Up / Down / Right / Left / Esc'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  # sleep is off in the deck's own defaults since the tile buttons became a setting (2026-12-03): on here, to see its icon
  $do = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'strip-s1'; faketile status 'idle'; fakeset settings.tileButtons $(TbJson @{ sleep = @($true, '') }); wait 300; dump zones; dump tips; shot shell-strip; " +
    "key shift+f10; wait 150; shot shell-kmenu-a; dump ozones; key down; wait 80; shot shell-kmenu-b; dump ozones; menu Prompts; wait 150; shot shell-kmenu-c; dump ozones; " +
    "key down; wait 80; shot shell-kmenu-d; dump ozones; key left; wait 150; shot shell-kmenu-e; dump ozones; key right; wait 150; shot shell-kmenu-f; dump ozones; " +
    "key esc; wait 80; shot shell-kmenu-g; dump ozones; key apps; wait 150; shot shell-kmenu-h; dump ozones; key esc; wait 80; key f10; wait 80; dump ozones"
  $log = Run 'strip' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the strip: sleep and close, as icons with their tooltips Sleep / Close' ($log -match "(?m)^tip tile-action \S+ \(sleep\) 'Sleep'" -and $log -match "(?m)^tip tile-close \S+ 'Close'")
  Check 'the strip: a move button with the tooltip "Move to <account>"' ($log -match "(?m)^tip tile-action \S+ \(open:\S+\) 'Move to ")
  Check 'the strip: no special' ($log -notmatch '(?m)^zone tile-action \S+ \(special\)')
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-kmenu-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-kmenu-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $a = & $seg 'a' 'b'; $b = & $seg 'b' 'c'; $c = & $seg 'c' 'd'; $d = & $seg 'd' 'e'; $e = & $seg 'e' 'f'; $f = & $seg 'f' 'g'; $g = & $seg 'g' 'h'; $h = & $seg 'h' ''
  $rows = { param($t) @([regex]::Matches($t, '(?m)^  (.+?)( \(sub\))?( \(lit\))? \[\d') | ForEach-Object { $_.Groups[1].Value + $(if ($_.Groups[2].Success) { ' >' } else { '' }) + $(if ($_.Groups[3].Success) { ' *' } else { '' }) }) }
  $ra = & $rows $a; $rb = & $rows $b
  Check 'Shift+F10: the selected tile''s menu, its first row lit' ($a -match '(?m)^ctx ' -and $ra.Count -gt 3 -and $ra[0] -match ' \*$')
  Check 'the menu has Special prompt..., and Prompts and Make... as submenus, one under the other' (($ra -join '|') -match 'Special prompt' -and ($ra -join '|') -match 'Prompts >\|Make\S* >')
  Check 'Down: the second row lit' ($rb.Count -gt 1 -and $rb[1] -match ' \*$' -and $rb[0] -notmatch ' \*$')
  Check 'a click on Prompts: its submenu - Pause, Pause until restart, Resume (each a submenu of the reasons), nothing about roles' ($c -match '(?m)^  Pause \(sub\) \[' -and $c -match '(?m)^  Pause until restart \(sub\)' -and $c -match '(?m)^  Resume \(sub\)' -and $c -notmatch '(?m)^  (Auditor|Chat|QB|Set as child)')
  Check 'Down in the submenu: its first row lit' ($d -match '(?m)^  Pause \(sub\) \(lit\)')
  Check 'Left: back to the menu, Prompts lit' ($e -match '(?m)^  Prompts \(sub\) \(lit\)' -and $e -match '(?m)^  Rename')
  Check 'Right on Prompts: the submenu, its first row lit' ($f -match '(?m)^  Pause \(sub\) \(lit\)')
  Check 'Esc closes it' ($g -notmatch '(?m)^ctx ')
  Check 'the Menu key opens it too' ($h -match '(?m)^ctx ' -and $h -match '(?m)^  Rename')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 20b. the tile buttons are a setting (2026-12-03)
# Settings -> Tiles -> Tile buttons: a folding section, a row per button (a checkbox, the deck's name for it, what it shows,
# a box for words of the user's own: blank by default, at most 24). The strip shows the ticked ones in those words; the
# deck's defaults (the core's) have sleep and special off. Special opens the hold form, as the tile menu's does.
if (Want 'tilebuttons') {
  '== tilebuttons: the strip follows Settings -> Tiles -> Tile buttons; the folding section, its rows, a 24-character box'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $mine = TbJson @{ sleep = @($true, 'nap'); special = @($true, ''); refresh = @($true, 'restart it now please') }
  $none = TbJson @{ move = @($false, ''); refresh = @($false, ''); close = @($false, '') }
  $do = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'tb-s1'; faketile status 'idle'; wait 300; dump zones; shot shell-tb-default; " +
    "fakeset settings.tileButtons $mine; wait 300; dump zones; dump tips; shot shell-tb-mine; zone tile-action sel special; wait 200; dump ozones; " +
    "fakeset settings.tileButtons $none; wait 300; dump zones; shot shell-tb-none; " +
    "zone tool settings-btn; wait 600; sscroll set-fold set-tb; wait 250; dump settings; hozone set-check tb-on:sleep; ozone set-fold set-tb; wait 200; shot shell-tb-settings; dump ozones; " +
    "ozone set-check tb-on:sleep; wait 100; ozone set-check tb-on:close; wait 100; ozone edit set:tb-label:refresh; text 1234567890123456789012345678; wait 100; dump settings; " +
    "ozone set-fold set-tb; wait 200; hozone set-check tb-on:sleep"
  $log = Run 'tilebuttons' $do $st $hm
  $cut = { param($a, $b) $i = if ($a) { $log.IndexOf("n-shell-tb-$a.png") } else { 0 }; $j = if ($b) { $log.IndexOf("n-shell-tb-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $d = & $cut '' 'default'; $m = & $cut 'default' 'mine'; $n = & $cut 'mine' 'none'; $setA = & $cut 'none' 'settings'; $setB = & $cut 'settings' ''
  $w = { param($t, $pat) $x = [regex]::Match($t, "(?m)^zone $pat \[-?\d+,-?\d+ (\d+)x\d+\]"); if ($x.Success) { [int]$x.Groups[1].Value } else { -1 } }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the deck''s defaults: a move, refresh and the close icon; no sleep, no special' ($d -match '(?m)^zone tile-action \S+ \(open:' -and $d -match '(?m)^zone tile-action \S+ \(refresh\)' -and $d -match '(?m)^zone tile-close ' -and $d -notmatch '\(sleep\)' -and $d -notmatch '\(special\)')
  Check 'sleep and special ticked: both on the strip; sleep in its words ("nap", wider than the 25px icon), its tooltip still Sleep' ((& $w $m 'tile-action \S+ \(sleep\)') -gt 25 -and $m -match "(?m)^tip tile-action \S+ \(sleep\) 'Sleep'" -and $m -match '(?m)^zone tile-action \S+ \(special\)')
  Check 'refresh in the user''s words: wider than its own word' ((& $w $m 'tile-action \S+ \(refresh\)') -gt (& $w $d 'tile-action \S+ \(refresh\)'))
  Check 'special opens the hold form (the tile menu''s Special prompt)' ($log -match '(?m)^hold form next ')
  Check 'move, refresh and close unticked: none on the strip' ($n -notmatch '\(open:' -and $n -notmatch '\(refresh\)' -and $n -notmatch '(?m)^zone tile-close ')
  Check 'Settings: Save sends tileButtons, the deck''s own values (its defaults: sleep and special off, the rest on, every label blank)' ($setA -match 'settings payload .*"tileButtons":\{' -and $setA -match '"sleep":\{"label":"","on":false\}' -and $setA -match '"special":\{"label":"","on":false\}' -and $setA -match '"move":\{"label":"","on":true\}')
  Check 'Settings: the section is folded until its summary is clicked' ($setA -match 'NO ZONE: hozone set-check tb-on:sleep' -and $log -notmatch 'NO ZONE: ozone set-fold set-tb')
  Check 'Settings: opened, a row per button: twelve checkboxes and twelve boxes' (([regex]::Matches($setB, '(?m)^  check tb-on:\S+ [01]')).Count -eq 12 -and ([regex]::Matches($setB, "(?m)^  edit tb-label:\S+ '")).Count -eq 12)
  Check 'Settings: a tick and words go out as tileButtons; the box takes 24 characters, no more' ($setB -match '"sleep":\{"label":"","on":true\}' -and $setB -match '"close":\{"label":"","on":false\}' -and $setB -match '"refresh":\{"label":"123456789012345678901234","on":true\}')
  Check 'Settings: the boxes start blank (no words of the user''s own yet)' ($setB -match "(?m)^  edit tb-label:sleep ''")
  Check 'Settings: folded again, the rows are gone' (([regex]::Matches($log, 'NO ZONE: hozone set-check tb-on:sleep')).Count -eq 2)
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 20d. connected sessions: Connect with…, Disconnect, the mark (2026-12-03)
# Two tiles read as Claude tiles (faketile) whose meta carries `links` (core/deck/links.hpp linksView; the key's presence = this
# deck has Connect): the tile menu's "Connect with…" lists the other one, its "what for?" box answers on Enter even when empty,
# and the choice goes to the deck as connectTiles (the deck refuses it here: they are shell tiles underneath; core/test/deck
# testLinks runs the whole connection on fake seams). A link: the ⇄ mark (⇄ 2 for two), its tooltip naming the other side,
# "Disconnect <name>" (one) or "Connected (n)" (more) -> disconnectLink. No `links`: no Connect. Settings -> the
# sessionsMayConnect checkbox (on by default) and the deck saves it.
if (Want 'links') {
  '== links: Connect with... / Disconnect in the tile menu, the mark and its tooltip, the Settings checkbox'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $one = "[{'id':'abc123','other':'`$tile(alpha)','otherTitle':'alpha','channel':'deck','by':'user','purpose':'compare notes'}]"
  $two = "[{'id':'abc123','other':'`$tile(alpha)','otherTitle':'alpha','channel':'deck','by':'user','purpose':''},{'id':'def456','other':'gone-tile','otherTitle':'charlie','channel':'native','by':'me','purpose':''}]"
  $do = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'ln-s1'; faketile status 'idle'; faketile title 'alpha'; faketile links []; wait 200; " +
    "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'ln-s2'; faketile status 'idle'; faketile title 'bravo'; faketile links []; wait 300; dump zones; shot shell-link-none; " +
    "rzone tile sel; wait 150; shot shell-link-menu; dump ozones; menu From a list; wait 150; shot shell-link-sub; dump ozones; menu alpha; wait 150; key enter; wait 600; " +
    "rzone tile sel; wait 150; menu From a list; wait 150; menu alpha; wait 150; text compare notes; key enter; wait 600; " +
    "faketile links $one; wait 300; shot shell-link-one; dump zones; dump tips; rzone tile sel; wait 150; shot shell-link-menu1; dump ozones; menu Disconnect alpha; wait 600; " +
    "faketile links $two; wait 300; shot shell-link-two; dump zones; dump tips; rzone tile sel; wait 150; shot shell-link-menu2; dump ozones; menu Connected; wait 150; shot shell-link-menu2b; dump ozones; key esc; wait 80; key esc; wait 80; " +
    "faketile links null; wait 300; rzone tile sel; wait 150; shot shell-link-nolinks; dump ozones; key esc; wait 80; " +
    "zone tool settings-btn; wait 600; sscroll set-check set-sessions-connect; wait 250; shot shell-link-set1; dump ozones; ozone set-check set-sessions-connect; wait 100; shot shell-link-set2; dump ozones; dump settings; ozone set-btn cancel; wait 200; " +
    "call saveSettings [{'sessionsMayConnect':false}]; wait 1000"
  $log = Run 'links' $do $st $hm
  $cut = { param($a, $b) $i = if ($a) { $log.IndexOf("n-shell-link-$a.png") } else { 0 }; $j = if ($b) { $log.IndexOf("n-shell-link-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $none = & $cut '' 'none'; $menu = & $cut 'menu' 'sub'; $sub = & $cut 'sub' 'one'; $one1 = & $cut 'one' 'menu1'; $m1 = & $cut 'menu1' 'two'; $two1 = & $cut 'two' 'menu2'
  $m2 = & $cut 'menu2' 'menu2b'; $m2b = & $cut 'menu2b' 'nolinks'; $nol = & $cut 'nolinks' 'set1'; $set1 = & $cut 'set1' 'set2'; $set2 = & $cut 'set2' ''
  $arrow = [string][char]0x21c4
  $lw = { param($t) $x = [regex]::Match($t, '(?m)^zone tile \S+ \(link\) \[-?[\d.]+,-?[\d.]+ ([\d.]+)x'); if ($x.Success) { [double]$x.Groups[1].Value } else { -1 } }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'no link: no mark' ($none -notmatch '(?m)^zone tile \S+ \(link\) ')
  Check 'the tile menu: "Connect with... (click a tile)" starts picking, "From a list..." is the submenu' ($menu -match '(?m)^  Connect with\S* \(click a tile\) ' -and $menu -notmatch '(?m)^  Connect with\S* \(click a tile\) \(sub\)' -and $menu -match '(?m)^  From a list\S* \(sub\) ')
  Check '...listing the other Claude tile, not itself' ($sub -match '(?m)^  alpha ' -and $sub -notmatch '(?m)^  bravo ')
  Check 'Enter on an empty "what for?" box: connectTiles with no purpose' ($log -match '(?m)^call connectTiles \["[^"]+","[^"]+",""\]')
  Check 'words in it: connectTiles with them' ($log -match '(?m)^call connectTiles \["[^"]+","[^"]+","compare notes"\]')
  Check 'a link: the mark on line 1, its tooltip naming the other side' ((& $lw $one1) -gt 0 -and $one1 -match "(?m)^tip tile \S+ \(link\) 'connected with alpha'")
  Check 'one link: "Disconnect alpha" in the menu; alpha is no longer offered to connect' ($m1 -match '(?m)^  Disconnect alpha ' -and $m1 -notmatch '(?m)^  Connect with')
  Check 'Disconnect: disconnectLink with the link''s id' ($log -match '(?m)^call disconnectLink \["abc123"\]')
  Check ('two links: "' + $arrow + ' 2" (wider), the tooltip names both (the gone tile by its last title)') ($two1 -match "(?m)^tip tile \S+ \(link\) 'connected with alpha, charlie'" -and (& $lw $two1) -gt (& $lw $one1))
  Check '...and "Connected (2)" a submenu of both Disconnects' ($m2 -match '(?m)^  Connected \(2\) \(sub\) ' -and $m2b -match '(?m)^  Disconnect alpha ' -and $m2b -match '(?m)^  Disconnect charlie ')
  Check 'no `links` from the deck: no Connect in the menu' ($nol -match '(?m)^ctx ' -and $nol -notmatch '(?m)^  (Connect|Disconnect|Connected)')
  Check 'Settings: "Sessions may connect themselves to another session", on by default' ($set1 -match '(?m)^  check set-sessions-connect 1')
  Check 'a click on it: off, and Save would send sessionsMayConnect false' ($set2 -match '(?m)^  check set-sessions-connect 0' -and $set2 -match 'settings payload .*"sessionsMayConnect":false' -and $log -notmatch 'NO ZONE')
  $sj = Get-Content (Join-Path $st 'local\settings.json') -Raw -ErrorAction SilentlyContinue
  Check 'the deck keeps it (saveSettings -> settings.json)' ($log -match "call saveSettings \[\{`"sessionsMayConnect`":false\}\]" -and $sj -match '"sessionsMayConnect":\s*false')
  Check 'no menu row missed (no NO MENU ROW)' ($log -notmatch 'NO MENU ROW')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 20e. connect by clicking a tile (2026-12-07: "can I click the tile instead of the list?")
# "Connect with... (click a tile)" starts PICKING: the tiles it can connect with are lit (`dump zones` ends with
# "pick from <id> lit <ids>"; the same rule as the list: other live Claude tiles not yet linked), the rest dimmed; the hint is
# the pane note. A click on a lit tile asks "what for?" and sends connectTiles, and does not select it. Esc, a click on empty
# space, on a tile that cannot be connected or on the one it started from cancels. The list stays under "From a list...".
if (Want 'pick') {
  '== pick: connect by clicking a tile (lit / dimmed tiles, "what for?", connectTiles, Esc and stray clicks cancel, the list still works)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $lk = "[{'id':'abc123','other':'`$tile(bravo)','otherTitle':'bravo','channel':'deck','by':'user','purpose':''}]"
  $mk = { param($n) "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'pk-s$n'; faketile status 'idle'; faketile title '$n'; faketile links []; wait 250; " }
  $do = (& $mk 'alpha').Replace('wait 1400', 'wait 1400') + (& $mk 'bravo').Replace('click 60 800; wait 1400; ', 'click 60 800; wait 600; ') + (& $mk 'charlie').Replace('click 60 800; wait 1400; ', 'click 60 800; wait 600; ') +
    "zone tile title:alpha; wait 200; faketile links $lk; wait 250; " +
    # from charlie (no links): alpha and bravo are lit
    "zone tile title:charlie; wait 200; rzone tile sel; wait 150; menu Connect with; wait 250; dump zones; dump state; shot shell-pick-a; " +
    # a lit tile: asks, Enter sends; the selection stays on charlie
    "zone tile title:alpha; wait 300; dump zones; dump ozones; text by click; key enter; wait 500; dump zones; " +
    # Esc cancels
    "rzone tile sel; wait 150; menu Connect with; wait 250; key esc; wait 200; dump zones; dump state; " +
    # a click on empty space cancels (nothing selected or sent)
    "rzone tile sel; wait 150; menu Connect with; wait 250; click 700 500; wait 200; dump zones; " +
    # the tile it started from cancels; so does opening another menu
    "rzone tile sel; wait 150; menu Connect with; wait 250; zone tile title:charlie; wait 200; dump zones; " +
    "rzone tile sel; wait 150; menu Connect with; wait 250; rzone tile sel; wait 200; dump zones; dump ozones; key esc; wait 100; " +
    # from alpha (linked with bravo): only charlie is lit; bravo is dimmed and a click on it cancels
    "zone tile title:alpha; wait 200; rzone tile sel; wait 150; menu Connect with; wait 250; dump zones; shot shell-pick-b; zone tile title:bravo; wait 250; dump zones; dump ozones; " +
    # the list is still there
    "rzone tile sel; wait 150; menu From a list; wait 250; dump ozones; menu charlie; wait 250; text from list; key enter; wait 500; dump zones; " +
    # a PANE counts as its tile (2026-12-09): alpha is selected, so its pane is the one on show; picking from charlie's
    # menu, a click in that pane asks and connects with alpha, and Enter sends
    "rzone tile title:charlie; wait 150; menu Connect with; wait 250; dump state; click 700 500; wait 300; dump zones; dump ozones; text by pane; key enter; wait 500; dump zones; " +
    # a GEMINI tile (2026-12-09: its menu had no Connect with...): from delta the three Claude tiles are lit, and from
    # charlie delta is lit with alpha and bravo
    "click 60 800; wait 600; faketile kind 'agy'; faketile status 'idle'; faketile title 'delta'; faketile links []; wait 250; " +
    "rzone tile sel; wait 150; menu Connect with; wait 250; dump zones; key esc; wait 150; " +
    "zone tile title:charlie; wait 200; rzone tile sel; wait 150; menu Connect with; wait 250; dump zones; key esc; wait 100; " +
    # a connected Gemini tile wears the link mark as a Claude tile does
    "zone tile title:delta; wait 200; faketile links [{'id':'def789','other':'`$tile(alpha)','otherTitle':'alpha','channel':'deck','by':'user','purpose':''}]; wait 300; dump zones; dump tips; " +
    # a Gemini tile's menu has the group rows (2026-12-09)
    "rzone tile sel; wait 200; shot shell-pick-gem; dump ozones; key esc; wait 100"
  $log = Run 'pick' $do $st $hm
  # every `dump zones` ends "selected <id>" and "pick off" | "pick from <id> lit <ids>": fifteen of them, in the order of the script above
  $zs = @([regex]::Matches($log, '(?m)^selected (\S+)\r?\npick (off|from (\S+) lit ([^\r\n]*))') | ForEach-Object { [pscustomobject]@{ Sel = $_.Groups[1].Value; Off = ($_.Groups[2].Value -eq 'off'); From = $_.Groups[3].Value; Lit = @($_.Groups[4].Value.Trim() -split ' ' | Where-Object { $_ }) } })
  $nConn = ([regex]::Matches($log, '(?m)^call connectTiles ')).Count
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'fifteen readings of the mode' ($zs.Count -eq 15)
  if ($zs.Count -eq 15) {
    Check 'the menu has "Connect with... (click a tile)" and "From a list..." (a submenu)' ($log -match '(?m)^  Connect with\S* \(click a tile\) \[' -and $log -match '(?m)^  From a list\S* \(sub\) ')
    Check 'picking from charlie: alpha and bravo are lit, charlie itself and nothing else is not' (-not $zs[0].Off -and $zs[0].From -eq $zs[0].Sel -and $zs[0].Lit.Count -eq 2 -and $zs[0].Lit -notcontains $zs[0].From)
    Check 'the hint is the pane note, naming the tile and Esc' ($log -match "note 'Click a tile or a pane to connect it with charlie . Esc cancels'")
    Check 'a click on a lit tile ends the mode, selects nothing (charlie stays selected) and asks "what for?"' ($zs[1].Off -and $zs[1].Sel -eq $zs[0].Sel -and $log -match '(?m)^ctx \[')
    Check 'Enter: connectTiles(charlie, alpha, "by click")' ($log -match ('(?m)^call connectTiles \["' + $zs[0].From + '","(' + (($zs[0].Lit | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')","by click"\]'))
    Check 'Esc cancels' ($zs[3].Off)
    Check 'a click on empty space cancels' ($zs[4].Off -and $zs[4].Sel -eq $zs[0].Sel)
    Check 'a click on the tile it started from cancels' ($zs[5].Off)
    Check 'opening another menu (a right click) cancels' ($zs[6].Off)
    Check 'from alpha (linked with bravo): only charlie is lit' (-not $zs[7].Off -and $zs[7].Lit.Count -eq 1 -and $zs[7].Lit[0] -eq $zs[0].From -and $zs[7].From -ne $zs[0].From)
    Check 'a click on the linked, dimmed bravo cancels and does not select it' ($zs[8].Off -and $zs[8].Sel -eq $zs[7].From)
    Check 'a click on the PANE of a lit tile picks it: the mode ends, the selection stays, and Enter sends connectTiles(charlie, alpha, "by pane")' ($zs[10].Off -and $zs[10].Sel -eq $zs[7].From -and $log -match ('(?m)^call connectTiles \["' + $zs[0].From + '","' + $zs[7].From + '","by pane"\]'))
    Check 'the list: "From a list..." lists charlie, picking it asks and sends connectTiles(alpha, charlie, "from list")' ($log -match ('(?m)^call connectTiles \["' + $zs[7].From + '","' + $zs[0].From + '","from list"\]') -and $zs[9].Off)
    Check 'only the three real connections were sent (no cancel connected anything)' ($nConn -eq 3)
    Check 'a Gemini tile''s menu has Connect with...: picking from delta, the three Claude tiles are lit' (-not $zs[12].Off -and $zs[12].From -eq $zs[12].Sel -and $zs[12].Lit.Count -eq 3 -and $zs[12].Lit -contains $zs[0].From -and $zs[12].Lit -contains $zs[7].From)
    Check 'a connected Gemini tile wears the link mark, its tooltip naming the other side' ($zs[14].Sel -eq $zs[12].From -and $log -match ('(?m)^zone tile ' + [regex]::Escape($zs[12].From) + ' \(link\) ') -and $log -match ('(?m)^tip tile ' + [regex]::Escape($zs[12].From) + " \(link\) 'connected with alpha'"))
    Check 'a Gemini tile''s menu has the group rows (New group...)' ((& { $i = $log.IndexOf('n-shell-pick-gem.png'); if ($i -lt 0) { '' } else { $log.Substring($i) } }) -match '(?m)^  New group\S* \[')
    Check 'from a Claude tile the Gemini tile is lit too: charlie can pick alpha, bravo and delta' (-not $zs[13].Off -and $zs[13].From -eq $zs[0].From -and $zs[13].Lit.Count -eq 3 -and $zs[13].Lit -contains $zs[12].From)
  }
  Check 'no menu row missed (no NO MENU ROW), no zone missed' ($log -notmatch 'NO MENU ROW' -and $log -notmatch 'NO ZONE')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- the sidebar's narrowest follows the tile strip
if (Want 'sbmin') {
  '== sbmin: a narrow drag stops where the widest tile strip fits at 11px (2026-11-23; a fixed 220 before); an account more, wider'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $a3 = "[{'id':'vv','label':'vv','abbr':'vv'},{'id':'ms','label':'ms','abbr':'ms'},{'id':'ts','label':'ts','abbr':'ts'}]"
  $a4 = $a3.TrimEnd(']') + ",{'id':'thirdacct','label':'thirdacct','abbr':'tw'}]"
  $drag = "downzone resizer; move 120 400; move 30 400; up 30 400; wait 200"
  $do = "click 60 800; wait 1400; fakeset accounts [{'id':'vv','label':'vv','abbr':'vv'}]; faketile kind 'claude'; faketile account 'vv'; faketile sessionId 'sbmin-s1'; faketile status 'idle'; wait 300; " +
    "$drag; dump sidebar; fakeset accounts $a3; wait 200; $drag; dump sidebar; dump zones; shot shell-sbmin-3; fakeset accounts $a4; wait 200; $drag; dump sidebar; dump zones; shot shell-sbmin-4"
  $log = Run 'sbmin' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  $sb = @([regex]::Matches($log, '(?m)^sidebar width ([\d.]+) min ([\d.]+) remembered ([\d.]+)') | ForEach-Object { , @([double]$_.Groups[1].Value, [double]$_.Groups[2].Value, [double]$_.Groups[3].Value) })
  Check 'three readings of the sidebar' ($sb.Count -eq 3)
  if ($sb.Count -eq 3) {
    "  (the narrowest: 1 account $($sb[0][1]), 3 (vv / ms / ts) $($sb[1][1]), + thirdacct $($sb[2][1]); was 220)"
    Check 'one account: the drag stops at the 160 floor (the title line)' ($sb[0][0] -eq 160 -and $sb[0][1] -eq 160 -and $sb[0][2] -eq 160)
    Check 'three accounts: it stops at the strip''s width, wider than the floor' ($sb[1][0] -eq $sb[1][1] -and $sb[1][2] -eq $sb[1][1] -and $sb[1][1] -gt 160)
    Check 'a long label more: it stops wider again' ($sb[2][0] -eq $sb[2][1] -and $sb[2][1] -gt $sb[1][1])
    # every button of the selected tile's strip whole and at 11px: the close icon 25 wide (11 + 2 x 6 + 2), its right edge inside the tile (the sidebar - 9)
    foreach ($i in 1, 2) {
      $seg = if ($i -eq 1) { $log.Substring(0, $log.IndexOf('n-shell-sbmin-3.png')) } else { $log.Substring($log.IndexOf('n-shell-sbmin-3.png')) }
      $z = [regex]::Matches($seg, '(?m)^zone (tile-action|tile-close) \S+(?: \((\S+)\))? \[(-?[\d.]+),(-?[\d.]+) ([\d.]+)x([\d.]+)\]')
      $close = @($z | Where-Object { $_.Groups[1].Value -eq 'tile-close' }) | Select-Object -Last 1
      $moves = @($z | Where-Object { $_.Groups[2].Value -like 'open:*' })
      $okClose = $close -and ([double]$close.Groups[5].Value -eq 25) -and ([double]$close.Groups[3].Value + 25 -le $sb[$i][0] - 9 + 0.6)
      Check "$(if ($i -eq 1) { 'three' } else { 'four' }) accounts: the strip whole at 11px (the close icon 25 wide, inside the tile; $($moves.Count) moves)" ($okClose -and $moves.Count -eq ($i + 1))
    }
  }
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 19. the dragged tile's picture outside the window
if (Want 'ghost') {
  '== ghost: a tile dragged out of the window carries its picture (a layered window in a real run; a test only renders the bitmap)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; downzone tile sel; move 400 300; dump ghost shell-ghost-inside; move -80 300; dump ghost shell-ghost-outside; up -80 300; wait 1200; dump windows"
  $log = Run 'ghost' $do $st $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the picture is rendered for the dragged tile' ($log -match 'ghost \d+x\d+ px for \S+, pointer inside the window, saved 1')
  Check 'outside the window the same picture; a test makes no window for it' ($log -match 'ghost \d+x\d+ px for \S+, pointer outside the window, saved 1 n-shell-ghost-outside\.png, window made 0')
  $f = Join-Path (Split-Path -Parent (Shot 'x')) 'n-shell-ghost-outside.png'
  Check 'the bitmap is a real picture (not empty)' ((Test-Path $f) -and (Get-Item $f).Length -gt 600)
  Check 'the drop outside still opens the window there' ($log -match 'window opened: w1 holding \S+ at -?\d+,\d+, 2 windows')
}

# ---------------------------------------------------------------- auditors and their children, Pause / Resume, through the exe's menus
# Three Claude tiles the deck restores from a seeded tiles.json; what it starts for each is windows/test/fakeclaude.cpp,
# a STAND-IN (never Claude: it writes the live record the deck reads, logs what is typed into it, and turns busy / idle
# as a session would), put at <fake home>\.local\bin\claude.exe and named in CLAUDE_DECK_CLAUDE too, so the real
# claude.exe is never what the deck finds (--allow-claude is on for this one run, the deck's newTile stays blocked).
# The run: the tile menu from the keyboard (Shift+F10 -> Make... -> Auditor -> the name box), "Set as child of"
# (its submenu), a file in the auditor's inbox typed into the child, Settings -> auditorAutoSend off -> the child's
# row "from auditor 1" with Send / x, both clicked; auto-send on again: a file waits while the child's turn runs;
# un-child (the auditor told "CHILD 1 left"), a second child, Pause and Resume from the Prompts submenu, un-make; then a run:
# Make... -> QB and Make... -> Chat with the same run's name (the deck joins the two), a child of the QB, un-make.
# ---------------------------------------------------------------- 20b. Model and Effort on a Claude tile's right-click menu (2026-11-24)
# Model and Effort submenus (full ids behind them), the tick on what the tile runs, "(this tile)" on an override, "Account default"
# first, none on a shell tile; the choice is the deck's `setTileModel` (core/deck/tilemodel.hpp), tested on its own in the core.
if (Want 'modelmenu') {
  '== modelmenu: Model / Effort in the tile menu (right-click only; none on a shell tile)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; rzone tile sel; wait 150; shot shell-modelmenu-shell; dump ozones; key esc; wait 80; " +
    "faketile kind 'claude'; faketile sessionId 'mm-s1'; faketile status 'idle'; faketile model 'claude-opus-5-5'; faketile effort 'high'; wait 300; " +
    "rzone tile sel; wait 150; shot shell-modelmenu-a; dump ozones; menu Model; wait 150; shot shell-modelmenu-b; dump ozones; key esc; wait 80; key esc; wait 80; " +
    "rzone tile sel; wait 150; menu Effort; wait 150; shot shell-modelmenu-c; dump ozones; key esc; wait 80; key esc; wait 80; " +
    "faketile modelPin 'claude-sonnet-5-5'; faketile effortPin 'medium'; faketile modelPending true; wait 300; shot shell-modelmenu-pending; " +
    "rzone tile sel; wait 150; menu Model; wait 150; shot shell-modelmenu-d; dump ozones; key esc; wait 80; key esc; wait 80; " +
    # a Gemini tile (2026-12-06): one Model submenu of agy's own ids, and "Other..."; since release 41 also an Effort submenu (agy --effort)
    "faketile kind 'agy'; faketile model null; faketile effort null; faketile modelPin null; faketile effortPin null; faketile modelPending false; wait 300; " +
    "rzone tile sel; wait 150; shot shell-modelmenu-g1; dump ozones; menu Model; wait 150; shot shell-modelmenu-g2; dump ozones; menu Gemini 4 Neon (High); wait 300; " +
    "rzone tile sel; wait 150; menu Model; wait 150; menu Other; wait 200; shot shell-modelmenu-g3; text gemini-4-carbon-low; key enter; wait 400; " +
    "faketile modelPin 'gemini-9-new-low'; faketile modelPending true; wait 300; dump tips; rzone tile sel; wait 150; shot shell-modelmenu-g4; dump ozones; menu Model; wait 150; shot shell-modelmenu-g5; dump ozones; key esc; wait 80; key esc; wait 80; " +
    # its own remote control (2026-12-11, the user's ask r34: "off by default, and a per-tile switch"): one row with a submenu
    "faketile agyRemote false; faketile agyRemoteOwn null; faketile modelPending false; wait 300; rzone tile sel; wait 150; shot shell-modelmenu-r1; dump ozones; menu Remote control; wait 150; shot shell-modelmenu-r2; dump ozones; menu On for this tile; wait 300; " +
    "faketile agyRemote true; faketile agyRemoteOwn true; wait 300; rzone tile sel; wait 150; shot shell-modelmenu-r3; dump ozones; menu Remote control; wait 150; shot shell-modelmenu-r4; dump ozones; key esc; wait 80; key esc; wait 80"
  $log = Run 'modelmenu' $do $st $hm
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-modelmenu-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-modelmenu-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $s0 = & $seg 'shell' 'a'; $a = & $seg 'a' 'b'; $b = & $seg 'b' 'c'; $c = & $seg 'c' 'pending'; $d = & $seg 'd' 'g1'
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'a shell tile''s menu has no Model or Effort' ($s0 -match '(?m)^ctx ' -and $s0 -notmatch '(?m)^  (Model|Effort)')
  Check 'a Claude tile''s menu has Model and Effort as submenus' ($a -match '(?m)^  Model \(sub\)' -and $a -match '(?m)^  Effort \(sub\)')
  Check 'Model: Account default, Opus 5.6, Opus 5.5 ticked (what it runs), Sonnet 5.6, Sonnet 5.5, Haiku 5.5, Fable 5.2' ($b -match '(?m)^  Account default \[' -and $b -match '(?m)^  Opus 5\.6 \[' -and $b -notmatch '(?m)^  Opus 5\.6 \[x\]' -and $b -match '(?m)^  Opus 5\.5 \[x\]' -and $b -match '(?m)^  Sonnet 5\.6 \[' -and $b -notmatch '(?m)^  Sonnet 5\.6 \[x\]' -and $b -match '(?m)^  Sonnet 5\.5 \[' -and $b -match '(?m)^  Haiku 5\.5 \[' -and $b -match '(?m)^  Fable 5\.2 \[' -and $b -notmatch '(?m)^  Account default \[x\]')
  Check 'Effort: Account default, low, medium, high ticked, xhigh, max' ($c -match '(?m)^  Account default \[' -and $c -match '(?m)^  low \[' -and $c -match '(?m)^  medium \[' -and $c -match '(?m)^  high \[x\]' -and $c -match '(?m)^  xhigh \[' -and $c -match '(?m)^  max \[')
  Check 'an override reads "Sonnet 5.5 (this tile)", ticked; the submenu says when it applies' ($d -match '(?m)^  Sonnet 5\.5 \(this tile\) \[x\]' -and $d -notmatch '(?m)^  Opus 5\.5 \[x\]' -and $d -match 'restarts this tile when it goes idle')
  Check 'the shots exist' ((Test-Path (Shot 'modelmenu-a')) -and (Test-Path (Shot 'modelmenu-b')) -and (Test-Path (Shot 'modelmenu-pending')))
  # the deck's OWN list (core/deck/tilemodel.hpp buildModels; 2026-12-24): the menu's rows are meta.models. Here the
  # person's rows from Settings: a row of their own, another name for an id, a row taken out (shown only where the tile has it)
  $st3 = New-Temp 'st'; New-Item -ItemType Directory -Force (Join-Path $st3 'local') | Out-Null
  [IO.File]::WriteAllText((Join-Path $st3 'local\settings.json'), '{"claudeModels":"Mine = my-model-1; -claude-haiku-5-5; Top = claude-opus-5-9"}')
  $do3 = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'mm-s3'; faketile status 'idle'; faketile model 'claude-opus-5-6'; wait 300; " +
    "rzone tile sel; wait 150; menu Model; wait 150; shot shell-modelmenu-own1; dump ozones; key esc; wait 80; key esc; wait 80; " +
    "faketile modelPin 'claude-haiku-5-5'; wait 300; rzone tile sel; wait 150; menu Model; wait 150; shot shell-modelmenu-own2; dump ozones; key esc; wait 80; key esc; wait 80; " +
    "zone tool settings-btn; wait 700; sscroll edit set:set-claude-models; wait 200; shot shell-modelmenu-own3; dump ozones; ozone edit set:set-claude-models; key ctrl+a; text fast = claude-haiku-5-5; wait 100; dump settings; ozone set-btn cancel; wait 200"
  $log3 = Run 'modelmenu-own' $do3 $st3 $hm
  $seg3 = { param($a, $b) $i = $log3.IndexOf("n-shell-modelmenu-$a.png"); $j = if ($b) { $log3.IndexOf("n-shell-modelmenu-$b.png") } else { $log3.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log3.Substring($i, $j - $i) } }
  $o1 = & $seg3 'own1' 'own2'; $o2 = & $seg3 'own2' 'own3'; $o3 = & $seg3 'own3' ''
  Check 'the deck''s own list: the run ended cleanly, the field found' (($log3 -match '(?m)^exit 0') -and ($log3 -notmatch 'NO SETTING|NO ZONE'))
  Check 'the deck''s own list: a row of the person''s own, an id under their name with its family, the built-in rows; what the tile runs is ticked' ($o1 -match '(?m)^  Mine \[' -and $o1 -match '(?m)^  Top \[' -and $o1 -match '(?m)^  Opus 5\.6 \[x\]' -and $o1 -match '(?m)^  Sonnet 5\.6 \[' -and $o1 -match '(?m)^  Fable 5\.2 \[')
  Check 'the deck''s own list: a row they took out is not in the menu' ($o1 -match '(?m)^  Opus 5\.5 \[' -and $o1 -notmatch '(?m)^  Haiku 5\.5')
  Check 'the deck''s own list: ...but a tile that has it shows it, as its own' ($o2 -match '(?m)^  Haiku 5\.5 \(this tile\) \[x\]')
  Check 'the deck''s own list: Settings shows the rows as typed, and what is typed is what Save sends (claudeModels)' ($o3 -match "(?m)^  edit set-claude-models 'Mine = my-model-1; -claude-haiku-5-5; Top = claude-opus-5-9'" -and $log3 -match '(?m)^settings payload .*"claudeModels":"fast = claude-haiku-5-5"')
  $g1 = & $seg 'g1' 'g2'; $g2 = & $seg 'g2' 'g3'; $g4 = & $seg 'g4' 'g5'; $g5 = & $seg 'g5' 'r1'
  $r1 = & $seg 'r1' 'r2'; $r2 = & $seg 'r2' 'r3'; $r3 = & $seg 'r3' 'r4'; $r4 = & $seg 'r4' ''
  Check 'a Gemini tile''s menu has Model and (release 41: agy --effort) Effort as submenus' ($g1 -match '(?m)^  Model \(sub\)' -and $g1 -match '(?m)^  Effort \(sub\)')
  Check 'its Model: agy''s default ticked, agy''s own ids by name (20), Other...' ($g2 -match "(?m)^  agy's default \[x\]" -and $g2 -match '(?m)^  Gemini 4 Neon \(High\) \[' -and $g2 -match '(?m)^  Gemini 4 Carbon \(Low\) \[' -and $g2 -match '(?m)^  Orchestrator \(Carbon\) \[' -and $g2 -match '(?m)^  Claude Sonnet 5\.5 \(High\) \[' -and $g2 -match '(?m)^  Other\S* \[' -and ([regex]::Matches($g2, '(?m)^  (Gemini 4|Orchestrator|Claude) [^\n]*\[')).Count -eq 20)
  Check 'a pick sends the id alone: setTileModel { model: gemini-4-neon-high }' ($log -match 'call setTileModel \["\S+",\{"model":"gemini-4-neon-high"\}\]')
  Check 'Other...: the id typed is sent the same way' ($log -match 'call setTileModel \["\S+",\{"model":"gemini-4-carbon-low"\}\]' -and (Test-Path (Shot 'modelmenu-g3')))
  Check 'a pin the list does not have: the row reads Model: <id>, and Other: <id> (this tile) is ticked; the submenu says a change is waiting' ($g4 -match '(?m)^  Model: gemini-9-new-low \(sub\)' -and $g5 -match '(?m)^  Other: gemini-9-new-low \(this tile\)\S* \[x\]' -and $g5 -notmatch "(?m)^  agy's default \[x\]" -and $g5 -match 'restarts this tile when it goes idle')
  Check 'a Gemini tile whose model change waits for idle wears the tag ("restart pending"), as a Claude tile does' ($log -match "(?m)^tip tile \S+ 'effort'")
  Check 'no row was missing in the Gemini part' ($log -notmatch 'NO MENU ROW')
  Check 'a Gemini tile''s menu has its own remote control: "Remote control: off", a submenu' ($r1 -match '(?m)^  Remote control: off \(sub\)')
  Check '...As in Settings (off) ticked, On for this tile, Off for this tile, and when it applies' ($r2 -match '(?m)^  As in Settings \(off\) \[x\]' -and $r2 -match '(?m)^  On for this tile \[' -and $r2 -notmatch '(?m)^  On for this tile \[x\]' -and $r2 -match '(?m)^  Off for this tile \[' -and $r2 -match 'restarts this tile at its next idle')
  Check '...a pick sends setTileModel { remoteControl: true }' ($log -match 'call setTileModel \["\S+",\{"remoteControl":true\}\]')
  Check '...a tile with its own value reads "Remote control: on (this tile)", On for this tile ticked' ($r3 -match '(?m)^  Remote control: on \(this tile\) \(sub\)' -and $r4 -match '(?m)^  On for this tile \[x\]' -and $r4 -notmatch '(?m)^  As in Settings \(off\) \[x\]')
}

# ---------------------------------------------------------------- 20f. the stall logger (windows/host/stall.hpp; 2026-12-07:
# the window went "Not Responding" for seconds and nothing said why). A watchdog thread pings the hub; a ping not
# answered for the threshold is logged to deck.log with the message the main thread is in, what it said it was doing
# (its marks) and its stack. `stall <ms>` makes the main thread sleep, as a blocked call would. A test asks for the
# logger with CLAUDE_DECK_STALL_MS (its threshold): the suites' own long steps do not turn it on.
if (Want 'stall') {
  '== stall: a main thread that stops answering is logged with what it was doing and its stack; a quick one is not'
  $hm = New-Temp 'home'
  $savedStall = $env:CLAUDE_DECK_STALL_MS
  try {
    $env:CLAUDE_DECK_STALL_MS = '400'
    $st = New-Temp 'st'
    $log = Run 'stall-a' 'click 60 800; wait 1500; stall 100; wait 700; dump stall; stall 1500; wait 900; dump stall; wait 21000; stall 3600; wait 900; dump stall' $st $hm -After 60000
    $deckLog = Join-Path $st 'local\deck.log'
    $file = if (Test-Path $deckLog) { Get-Content $deckLog -Raw } else { '' }
    $env:CLAUDE_DECK_STALL_MS = $null
    $logOff = Run 'stall-off' 'click 60 800; wait 1200; stall 1500; wait 900; dump stall' (New-Temp 'st') $hm
  } finally { $env:CLAUDE_DECK_STALL_MS = $savedStall }
  $dumps = @([regex]::Matches($log, '(?m)^stalls seen (\d+)') | ForEach-Object { [int]$_.Groups[1].Value })
  $lines = @([regex]::Matches($log, '(?m)^stall log: (.*)$') | ForEach-Object { $_.Groups[1].Value })
  $first = @($lines | Where-Object { $_ -match 'has not answered for' })
  Check 'a 100 ms pause under the threshold: nothing is logged' ($dumps.Count -eq 3 -and $dumps[0] -eq 0)
  Check 'a 1.5 s stall: one stall seen, logged with how long and how many messages were handled since' ($dumps[1] -eq 1 -and $first.Count -ge 1 -and $first[0] -match 'has not answered for 0\.[4-9] s \(\d+ messages? handled since the ping\)')
  Check '...with the message it is in and what it said it was doing (its mark, with the detail)' ($first[0] -match 'in message 0x[0-9a-f]{4}' -and $first[0] -match "doing: .*a test's sleep on the main thread 1500")
  Check '...and its stack: a frame of the exe as module+offset, and the sleep itself by its exported name' ($first[0] -match 'stack: .*(?:FlightDeck|ClaudeDeckNative)\+0x[0-9a-f]+' -and $first[0] -match '(KERNELBASE|kernel32|ntdll)!\w*(Sleep|Delay)\w*\+0x')
  Check 'when the main thread answers again that is logged, with how long the stall lasted' (@($lines | Where-Object { $_ -match 'answers again: the stall lasted 1\.[3-9] s' }).Count -ge 1)
  Check 'a long stall is logged again at 3 s, with its stack then' ($dumps[2] -eq 2 -and @($lines | Where-Object { $_ -match "still not answering after 3\.\d s .*a test's sleep on the main thread 3600.*stack: " }).Count -eq 1)
  Check 'the lines are in deck.log itself, each whole and stamped' ($file -match '(?m)^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \[stall\] the main thread has not answered for ' -and ([regex]::Matches($file, '\[stall\]')).Count -eq @($lines | Select-Object -Unique).Count)
  Check 'the deck went on after each stall (the run ended by itself, its picture taken)' ($log -match '(?m)^exit 0' -and (Test-Path (Shot 'stall-a')))
  Check 'a test that does not ask for the logger has none (no stall seen, nothing logged)' ($logOff -match '(?m)^stalls seen 0' -and $logOff -notmatch '(?m)^stall log: ')
  # the exe's own frames are named from the same link with its symbols kept (windows/build.ps1 writes <exe>.sym.exe;
  # windows/tools/stall-symbols.ps1 reads it with nm)
  $symExe = $exe -replace '\.exe$', '.sym.exe'
  if ((Test-Path $symExe) -and $first.Count) {
    $named = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\tools\stall-symbols.ps1') -Sym $symExe -Line $first[0] 2>&1 | Out-String)
    Check 'stall-symbols.ps1 names the exe''s frames from the build''s sym.exe: the script step that slept is among them' ($named -match '(?:FlightDeck|ClaudeDeckNative)\+0x[0-9a-f]+\s+\S+.*\+0x[0-9a-f]+' -and $named -match 'App::runStep\(')
  } else { Check 'the build kept its symbols beside the exe (windows/build.ps1: <exe>.sym.exe)' $false }
}

# ---------------------------------------------------------------- 20b2. cascading menus (2026-12-07)
# A row with a submenu, rested on for a moment (windows/src/app.cpp CTX_HOVER_MS 280), opens its submenu as a panel BESIDE the row
# and the menu it came from stays (dump ozones: the current panel as "ctx", each panel it opened from as "ctxp<k>", the open row
# marked "(open)"); a click opens at once; it nests; a final pick closes every level; Esc, a click outside close all; no room on the
# right: the panel opens to the left. hmenu = hover a row of any open panel, pmenu = click one.
if (Want 'cascade') {
  '== cascade: hover a submenu row -> a panel beside it, the parent stays; nesting; pick / Esc / outside close all; no room: to the left'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'cas-s0'; faketile status 'idle'; faketile auditor {'string':'auditor 1','children':[]}; " +
    "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'cas-s1'; faketile status 'idle'; faketile auditorMail [{'id':'m1','state':'hold','name':'t.md','from':'aud 1','firstLine':'x'}]; wait 300; " +
    "rzone tile sel; wait 150; shot shell-cascade-0; hmenu Prompts; wait 60; dump ozones; shot shell-cascade-a; " +
    "wait 450; shot shell-cascade-b; dump ozones; " +
    "hmenu Pause; wait 450; shot shell-cascade-c; dump ozones; " +
    "hmenu Make; wait 450; shot shell-cascade-m; dump ozones; hmenu Set as child; wait 450; shot shell-cascade-n; dump ozones; " +
    "hmenu Send t.md; wait 450; shot shell-cascade-d; dump ozones; " +
    "hmenu Rename; wait 450; shot shell-cascade-e; dump ozones; " +
    "pmenu Prompts; wait 60; shot shell-cascade-f; dump ozones; " +
    "pmenu Pause; wait 60; shot shell-cascade-g; dump ozones; " +
    "pmenu Deck restart; wait 200; shot shell-cascade-h; dump ozones; " +
    "rzone tile sel; wait 150; hmenu Prompts; wait 450; key esc; wait 80; shot shell-cascade-i; dump ozones; " +
    "rzone tile sel; wait 150; hmenu Prompts; wait 450; click 800 400; wait 100; shot shell-cascade-j; dump ozones; " +
    "size 440 800; wait 300; rzone tile sel; wait 150; hmenu Prompts; wait 450; shot shell-cascade-k; dump ozones; key esc; wait 80; " +
    "size 1400 900; wait 300; rzone tile sel; wait 150; hmenu Model; wait 450; hmenu Fill; wait 450; shot shell-cascade-l; dump ozones; key esc; wait 80"
  $log = Run 'cascade' $do $st $hm
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-cascade-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-cascade-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $a = & $seg "0" "a"; $b = & $seg "b" "c"; $c = & $seg 'c' 'm'; $mk = & $seg 'm' 'n'; $sc = & $seg 'n' 'd'; $d = & $seg 'd' 'e'; $e = & $seg 'e' 'f'; $f = & $seg 'f' 'g'; $g = & $seg 'g' 'h'; $h = & $seg 'h' 'i'; $i2 = & $seg 'i' 'j'; $j = & $seg 'j' 'k'; $k = & $seg 'k' 'l'; $l = & $seg 'l' ''
  $box = { param($t, $name) $x = [regex]::Match($t, "(?m)^$name \[(-?\d+),(-?\d+) (\d+)x(\d+)\]"); if ($x.Success) { @([int]$x.Groups[1].Value, [int]$x.Groups[2].Value, [int]$x.Groups[3].Value, [int]$x.Groups[4].Value) } else { $null } }
  $n = { param($t) ([regex]::Matches($t, '(?m)^ctxp?\d* \[')).Count }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'hovering Prompts: nothing opens at once (a brief wait)' ((& $n $a) -eq 1 -and $a -notmatch '(?m)^  Pause ')
  $pb = & $box $b 'ctxp0'; $cb = & $box $b 'ctx'
  Check 'after the wait: the submenu is a second panel, the parent still lists Rename, Prompts is marked open' ((& $n $b) -eq 2 -and $b -match '(?m)^ctxp0 ' -and $b -match '(?m)^  Rename ' -and $b -match '(?m)^  Prompts \(sub\) \(open\)' -and $b -match '(?m)^  Pause \(sub\)' -and $b -match '(?m)^  Resume \(sub\)')
  Check 'the submenu sits beside its row (right of the parent), inside the window' ($pb -and $cb -and $cb[0] -ge $pb[0] + $pb[2] - 8 -and $cb[0] -le $pb[0] + $pb[2] -and $cb[0] + $cb[2] -le 1400 -and $cb[1] + $cb[3] -le 900)
  Check 'Pause inside it: a third panel, the first two still listed (nesting)' ((& $n $c) -eq 3 -and $c -match '(?m)^  Deck restart ' -and $c -match '(?m)^  Wi-Fi drop ' -and $c -match '(?m)^  Resume \(sub\)' -and $c -match '(?m)^  Rename ' -and $c -match '(?m)^  Pause \(sub\) \(open\)' -and $c -match '(?m)^  Prompts \(sub\) \(open\)')
  Check 'moving to Make... in the first panel puts its panel in the place of both: Auditor, Chat, QB (4+ working sessions), Set as child of...' ((& $n $mk) -eq 2 -and $mk -match '(?m)^  Make\S* \(sub\) \(open\)' -and $mk -match '(?m)^  Set as child of\S* \(sub\)' -and $mk -notmatch '(?m)^  Pause ' -and $mk -match '(?m)^  Auditor ' -and $mk -match '(?m)^  Chat ' -and $mk -match '(?m)^  QB \(4\+ working sessions\) ' -and $mk -notmatch '(?m)^  Deck restart ')
  Check 'Set as child of... inside it: a third panel with the auditor' ((& $n $sc) -eq 3 -and $sc -match '(?m)^  auditor 1 ' -and $sc -match '(?m)^  Auditor ')
  Check 'moving to a plain row of the second panel closes only the third' ((& $n $d) -eq 2 -and $d -match '(?m)^  Rename ' -and $d -match '(?m)^  Auditor ' -and $d -cnotmatch '(?m)^  auditor 1 ')
  Check 'moving to a plain row of the first panel closes the submenu, the menu stays' ((& $n $e) -eq 1 -and $e -match '(?m)^  Rename ' -and $e -notmatch '(?m)^  Pause ')
  Check 'a click on a submenu row opens it at once, the parent stays' ((& $n $f) -eq 2 -and $f -match '(?m)^  Pause \(sub\)' -and $f -match '(?m)^  Rename ')
  Check 'a click on Pause opens its panel at once: three levels' ((& $n $g) -eq 3 -and $g -match '(?m)^  Deck restart ')
  Check 'picking a final option (Deck restart) closes every level and runs it' ((& $n $h) -eq 0 -and $log -match 'call (pause|setPause|pauseTile)\w*')
  Check 'Esc closes every level' ((& $n $i2) -eq 0)
  Check 'a click outside every level closes them all' ((& $n $j) -eq 0)
  $pk = & $box $k 'ctxp0'; $ck = & $box $k 'ctx'
  Check 'no room on the right: the submenu opens to the LEFT of the parent, inside the window' ($pk -and $ck -and $ck[0] + $ck[2] -le $pk[0] + 8 -and $ck[0] -ge 0)
  Check 'a submenu row in the middle of the menu, then a plain row (Fill the window): the submenu closes after the wait, the menu stays' ((& $n $l) -eq 1 -and $l -match '(?m)^  Fill the window ')
  Check 'every shot exists' ((Test-Path (Shot 'cascade-b')) -and (Test-Path (Shot 'cascade-c')) -and (Test-Path (Shot 'cascade-k')))
  Check 'no menu row was missing' ($log -notmatch 'NO MENU ROW')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- 20c. a move refused as DIVERGED: the strip in the tile (2026-11-27)
# The core deck's meta carries `diverged` for a tile whose move userswitch refused (core/deck/diverge.hpp); the sidebar draws
# the strip (sidebar.cpp divergedStrip): what each copy holds, when each was last active, three buttons with each side's size.
# The whole recovery - the fake userswitch's refusal, the tile started again on the source, each button's effect on the
# files - runs in the core's deck test (core/test/deck/deck_scenarios.cpp testDivergedMove, on fake seams). Here: the exe
# draws it and its clicks go to the deck as divergedChoice. No test may move or start a session, so Move anyway and Use the
# target's copy are BLOCKED in the log (App::blockedHere) and only Stay is sent.
if (Want 'diverged') {
  '== diverged: the strip of a refused move is drawn, its three buttons are zones, Stay is sent and the other two are blocked in a test'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $json = "{'sid':'dv-s1','shared':3,'source':{'account':'claude','label':'vv','only':4,'size':1536,'sizeText':'1.5 KB','last':'2026-11-27T20:06:25.765Z','lastText':'2026-11-27 20:06 UTC'}," +
    "'target':{'account':'claudeu','label':'ts','only':2,'size':935,'sizeText':'935 B','last':'2026-11-23T17:46:12.000Z','lastText':'2026-11-23 17:46 UTC'}}"
  $do = "click 60 800; wait 1400; shot shell-diverged-none; dump zones; " +
    "faketile kind 'claude'; faketile sessionId 'dv-s1'; faketile status 'idle'; faketile diverged $json; wait 400; shot shell-diverged-strip; dump zones; dump tips; " +
    "zone diverged - force; wait 200; zone diverged - target; wait 200; zone diverged - stay; wait 300; shot shell-diverged-clicked; " +
    "faketile diverged null; wait 300; shot shell-diverged-gone; dump zones"
  $log = Run 'diverged' $do $st $hm
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-diverged-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-diverged-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $s0 = & $seg 'none' 'strip'; $s1 = & $seg 'strip' 'clicked'; $s3 = & $seg 'gone' ''
  Check 'the run ended cleanly and the scene equals the frame' ($log -match '(?m)^exit 0' -and (NoMismatch $log))
  Check 'no strip without `diverged`: no diverged zone' ($s0 -notmatch '(?m)^zone diverged ')
  Check 'with it: the three buttons are zones: Move anyway (force), Use the copy (target), Stay (stay)' ($s1 -match '(?m)^zone diverged \S+ \(force\) ' -and $s1 -match '(?m)^zone diverged \S+ \(target\) ' -and $s1 -match '(?m)^zone diverged \S+ \(stay\) ')
  Check 'their tips name the accounts' ($s1 -match 'backs the ts copy up' -and $s1 -match 'Resume ts' -and $s1 -match 'keeps running on vv')
  Check 'Move anyway is blocked in a test (it would move a session)' ($log -match '(?m)^BLOCKED divergedChoice \["[^"]+","force"\]')
  Check 'Use the target''s copy is blocked in a test (it would start a session)' ($log -match '(?m)^BLOCKED divergedChoice \["[^"]+","target"\]')
  Check 'Stay is sent to the deck (it only closes the strip)' ($log -match '(?m)^call divergedChoice \["[^"]+","stay"\]')
  Check 'with `diverged` null the strip is gone again' ($s3 -notmatch '(?m)^zone diverged ')
  Check 'the shots exist, and the strip made the tile taller' ((Test-Path (Shot 'diverged-none')) -and (Test-Path (Shot 'diverged-strip')) -and ((Get-Item (Shot 'diverged-strip')).Length -ne (Get-Item (Shot 'diverged-none')).Length))
}

if (Want 'auditors') {
  '== auditors: make / child / inbox / Send / x / un-child / un-make and Pause / Resume, through the exe''s menus (a stand-in for claude.exe)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $fcb = New-Temp 'fc'
  $gbin = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') -Directory -Filter 'BrechtSanders.WinLibs*' -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'mingw64\bin' } | Where-Object { Test-Path (Join-Path $_ 'g++.exe') } | Select-Object -First 1
  $fake = Join-Path $hm '.local\bin\claude.exe'
  New-Item -ItemType Directory -Force (Split-Path $fake) | Out-Null
  if ($gbin) {
    $savedPath = $env:PATH; $env:PATH = "$gbin;$env:PATH"
    & (Join-Path $gbin 'g++.exe') -std=c++17 -O1 -static -static-libgcc -static-libstdc++ (Join-Path $PSScriptRoot 'fakeclaude.cpp') -o (Join-Path $fcb 'claude.exe')
    $env:PATH = $savedPath
    if (Test-Path (Join-Path $fcb 'claude.exe')) { Copy-Item (Join-Path $fcb 'claude.exe') $fake }
  }
  Check 'the stand-in claude.exe is built into the fake home' (Test-Path $fake)
  if (Test-Path $fake) {
    $A = 'a0000000-0000-4000-8000-00000000000a'; $C1 = 'c1000000-0000-4000-8000-0000000000c1'; $C2 = 'c2000000-0000-4000-8000-0000000000c2'
    $sA = '5a000000-0000-4000-8000-00000000005a'; $s1 = '51000000-0000-4000-8000-000000000051'; $s2 = '52000000-0000-4000-8000-000000000052'
    $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
    $now = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $tl = @(@($A, $sA, 'audit one'), @($C1, $s1, 'child one'), @($C2, $s2, 'child two')) | ForEach-Object { [ordered]@{ id = $_[0]; kind = 'claude'; account = 'claude'; sessionId = $_[1]; cwd = $hm; pinned = $false; createdAt = $now; title = $_[2] } }
    [IO.File]::WriteAllText((Join-Path $loc 'tiles.json'), (@{ tiles = @($tl) } | ConvertTo-Json -Depth 5))
    # (the public build holds every auditor file for Send unless auto-send is on: this walk is written for it on)
    [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), '{"refreshAfterRestore":false,"hibernate":{"enabled":false}' + $(if ($publicEdition) { ',"auditorAutoSend":true' } else { '' }) + '}')
    $inbox = Join-Path $loc "auditors\$A"; $typed = Join-Path $hm '.claude\fake-typed'
    $busy1 = Join-Path $typed "$s1.busy"
    $do = "wait 3500; shot shell-aud-0; dump auditors; " +
      # the keyboard path: Shift+F10, Down to Prompts, Down to Make..., Right (its submenu, Auditor lit), Enter, the name box's default, Enter
      "sel audit one; wait 200; key shift+f10; wait 150; shot shell-aud-1; dump ozones; key down; key down; key down; key down; key down; wait 80; shot shell-aud-2; dump ozones; " +
      "key down; wait 80; shot shell-aud-3; dump ozones; key right; wait 150; shot shell-aud-4; dump ozones; key enter; wait 200; shot shell-aud-5; dump ozones; " +
      "key enter; wait 1000; shot shell-aud-6; dump auditors; wait 4000; " +
      # the child: Make... -> Set as child of... (a submenu) -> auditor 1
      "sel child one; wait 200; key shift+f10; wait 150; key down; key down; key down; key down; key down; key down; key right; wait 150; shot shell-aud-7; dump ozones; key down; key down; key down; wait 80; shot shell-aud-8; dump ozones; " +
      "key right; wait 150; shot shell-aud-9; dump ozones; key enter; wait 1000; shot shell-aud-10; dump auditors; " +
      # (the test drops to-1.md into the inbox once the child is saved) typed into the child: its row says sent
      "wait 9000; shot shell-aud-11; dump auditors; dump zones; dump tips; " +
      # Settings: the auto-send checkbox (Save itself is never sent from a test: it rewrites the alias file first, which
      # a test may not; the panel is cancelled and the same value saved by the deck call Save ends with)
      "zone tool settings-btn; wait 600; wheel 300 400 -6000; wait 200; wheel 300 400 -6000; wait 200; sscroll set-check set-auditor-autosend; wait 250; shot shell-aud-set1; dump ozones; ozone set-check set-auditor-autosend; wait 100; shot shell-aud-set2; dump ozones; " +
      "ozone set-btn cancel; wait 200; call saveSettings [{'auditorAutoSend':false}]; wait 1000; " +
      # (the second file) waits on the child's tile: Send
      "wait 8000; shot shell-aud-12; dump auditors; dump zones; zone amail-send $C1; wait 5000; shot shell-aud-13; dump auditors; " +
      # (the third file) waits: x
      "wait 7000; shot shell-aud-14; dump auditors; zone amail-x $C1; wait 1500; shot shell-aud-15; dump auditors; " +
      # auto-send on again; (the fourth file, while the child's turn runs) typed once it is idle
      "call saveSettings [{'auditorAutoSend':true}]; wait 16000; shot shell-aud-16; dump auditors; " +
      # un-child (the mouse path): the name given back, the auditor told
      "sel auditor 1.1; wait 200; rzone tile sel; wait 150; menu Make; wait 150; shot shell-aud-17; dump ozones; menu Un-child; wait 1000; shot shell-aud-18; dump auditors; " +
      # a second child: auditor 1.2
      "sel child two; wait 200; rzone tile sel; wait 150; menu Make; wait 150; menu Set as child; wait 150; shot shell-aud-19; dump ozones; menu auditor 1; wait 1000; shot shell-aud-20; dump auditors; wait 6000; " +
      # Pause, then Resume, from its Prompts submenu
      # (each a submenu of the reasons, 2026-12-01: Pause -> Deck restart, then Resume -> After a deck restart)
      "rzone tile sel; wait 150; menu Prompts; wait 150; menu Pause; wait 150; shot shell-aud-21a; dump ozones; menu Deck restart; wait 3000; shot shell-aud-21; dump auditors; " +
      "rzone tile sel; wait 150; menu Prompts; wait 150; shot shell-aud-22; dump ozones; menu Resume; wait 150; shot shell-aud-22b; dump ozones; menu After a deck restart; wait 7000; shot shell-aud-23; dump auditors; " +
      # un-make: every name given back
      "sel $A; wait 200; rzone tile sel; wait 150; menu Make; wait 150; shot shell-aud-24; dump ozones; menu Un-make; wait 1000; shot shell-aud-25; dump auditors; " +
      # a run: child two its QB, audit one its chat (the box offers the QB's run), child one the QB's child
      "sel $C2; wait 200; rzone tile sel; wait 150; menu Make; wait 150; menu QB; wait 200; shot shell-aud-26; dump ozones; key ctrl+a; text ORDERS; key enter; wait 1000; shot shell-aud-27; dump auditors; " +
      "sel $A; wait 200; rzone tile sel; wait 150; menu Make; wait 150; menu Chat; wait 200; shot shell-aud-28; dump ozones; key enter; wait 1000; shot shell-aud-29; dump auditors; " +
      "sel $C1; wait 200; rzone tile sel; wait 150; menu Make; wait 150; menu Set as child; wait 150; shot shell-aud-30; dump ozones; menu ORDERS; wait 1000; shot shell-aud-31; dump auditors; " +
      "sel $C2; wait 200; rzone tile sel; wait 150; menu Make; wait 150; shot shell-aud-32; dump ozones; menu Un-make; wait 1000; shot shell-aud-33; dump auditors"
    $savedClaude = $env:CLAUDE_DECK_CLAUDE; $env:CLAUDE_DECK_CLAUDE = $fake
    try { $p = Run 'auditors' $do $st $hm '--allow-claude' -NoWait } finally { $env:CLAUDE_DECK_CLAUDE = $savedClaude }
    # the auditor's side: files into its inbox, each when the run is ready for it
    $phase = 0; $t0 = Get-Date; $heldInbox = $false; $heldTyped = $false; $tD = $null
    $count = { param($d) if (Test-Path $d) { @(Get-ChildItem $d -File -ErrorAction SilentlyContinue).Count } else { 0 } }
    $setText = { $f = Join-Path $loc 'settings.json'; if (Test-Path $f) { Get-Content $f -Raw } else { '' } }
    while (-not $p.HasExited -and ((Get-Date) - $t0).TotalSeconds -lt 170) {
      $tj = if (Test-Path (Join-Path $loc 'tiles.json')) { Get-Content (Join-Path $loc 'tiles.json') -Raw } else { '' }
      if ($phase -eq 0 -and $tj -match '"child"' -and (Test-Path $inbox)) { [IO.File]::WriteAllText((Join-Path $inbox 'to-1.md'), "Do the overnight run.`r`nAll of it.`r`n"); $phase = 1 }
      elseif ($phase -eq 1 -and (& $count (Join-Path $inbox 'sent')) -ge 1 -and (& $setText) -match '"auditorAutoSend":\s*false') { [IO.File]::WriteAllText((Join-Path $inbox 'to-1.md'), 'Second file, held for Send.'); $phase = 2 }
      elseif ($phase -eq 2 -and (& $count (Join-Path $inbox 'sent')) -ge 2) { [IO.File]::WriteAllText((Join-Path $inbox 'to-1.md'), 'Third file, to be dropped.'); $phase = 3 }
      elseif ($phase -eq 3 -and (& $count (Join-Path $inbox 'refused')) -ge 1 -and (& $setText) -match '"auditorAutoSend":\s*true') {
        [IO.File]::WriteAllText($busy1, 'held'); Start-Sleep -Milliseconds 600
        [IO.File]::WriteAllText((Join-Path $inbox 'to-1.md'), 'Fourth file, after the turn.'); $tD = Get-Date; $phase = 4 }
      elseif ($phase -eq 4 -and ((Get-Date) - $tD).TotalSeconds -ge 7) {
        $heldInbox = Test-Path (Join-Path $inbox 'to-1.md')
        $heldTyped = -not ((Get-Content (Join-Path $typed "$s1.txt") -Raw -ErrorAction SilentlyContinue) -match 'Fourth file')
        Remove-Item $busy1 -ErrorAction SilentlyContinue; $phase = 5 }
      Start-Sleep -Milliseconds 200
    }
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    $p.WaitForExit(10000) | Out-Null
    $log = "exit $($p.ExitCode)`n" + $(if (Test-Path ((Shot 'auditors') + '.log.txt')) { Get-Content ((Shot 'auditors') + '.log.txt') -Raw -Encoding UTF8 } else { '' })
    $seg = { param($a, $b) $i = $log.IndexOf("n-shell-aud-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-aud-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
    $tA = Get-Content (Join-Path $typed "$sA.txt") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue; if (-not $tA) { $tA = '' }
    $t1 = Get-Content (Join-Path $typed "$s1.txt") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue; if (-not $t1) { $t1 = '' }
    $t2 = Get-Content (Join-Path $typed "$s2.txt") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue; if (-not $t2) { $t2 = '' }
    # kept beside the shots for a look afterwards: what was typed into each stand-in, and the deck's own log
    [IO.File]::WriteAllText((Join-Path $outDir 'n-shell-aud-typed.txt'), "== auditor ($sA)`r`n$tA`r`n== child one ($s1)`r`n$t1`r`n== child two ($s2)`r`n$t2`r`n")
    Copy-Item (Join-Path $loc 'deck.log') (Join-Path $outDir 'n-shell-aud-deck.log') -ErrorAction SilentlyContinue
    foreach ($x in @($sA, $s1, $s2)) { Copy-Item (Join-Path $typed "$x.status") (Join-Path $outDir "n-shell-aud-status-$($x.Substring(0, 2)).txt") -ErrorAction SilentlyContinue }
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'the inbox side went through every step (5 phases)' ($phase -eq 5)
    Check 'the stand-in ran for each of the three tiles (its marker files), so no real claude.exe did' ((@($sA, $s1, $s2) | Where-Object { Test-Path (Join-Path $typed "$_.started") }).Count -eq 3)
    Check 'the three restored tiles are Claude tiles to the exe' (([regex]::Matches((& $seg '0' '1'), "(?m)^aud tile \S+ '(audit one|child one|child two)' kind claude")).Count -eq 3)
    $s = & $seg '1' '2'; Check 'Shift+F10: the tile menu, its first row lit' ($s -match '(?m)^ctx ' -and $s -match '(?m)^  Rename \(lit\)')
    $s = & $seg '2' '3'; Check 'Down x5: Prompts lit (a submenu; the sixth row since End session, 2026-12-08)' ($s -match '(?m)^  Prompts \(sub\) \(lit\)')
    $s = & $seg '3' '4'; Check 'Down: Make... lit, a line of its own under Prompts (a submenu)' ($s -match '(?m)^  Make\S* \(sub\) \(lit\)' -and $s -match '(?m)^  Prompts \(sub\) \[')
    $s = & $seg '4' '5'; Check 'Right: its submenu - Auditor lit, Chat, QB (4+ working sessions)' ($s -match '(?m)^  Auditor \(lit\)' -and $s -match '(?m)^  Chat ' -and $s -match '(?m)^  QB \(4\+ working sessions\) ')
    $s = & $seg '5' '6'; Check 'Enter: the name box, "auditor 1" in it' ($s -match '(?m)^  input "auditor 1"')
    $s = & $seg '6' '7'
    Check 'Enter: makeAuditor sent with "auditor 1"' ($log -match ('call makeAuditor \["' + $A + '","auditor 1"\]'))
    Check 'the auditor is "auditor 1": its title and its auditor field' ($s -match ("(?m)^aud tile $A 'auditor 1' kind claude \S+ \S+ auditor \{[^\n]*`"string`":`"auditor 1`""))
    $s = & $seg '7' '8'; Check 'the child''s Make...: the roles, and Set as child of... (a submenu)' ($s -match '(?m)^  Auditor \(lit\)' -and $s -match '(?m)^  Set as child of\S* \(sub\)')
    $s = & $seg '8' '9'; Check 'Down x3: Set as child of... lit' ($s -match '(?m)^  Set as child of\S* \(sub\) \(lit\)')
    $s = & $seg '9' '10'; Check 'Right: the auditors, auditor 1 lit' ($s -match '(?m)^  auditor 1 \(lit\)')
    $s = & $seg '10' '11'
    Check 'Enter: setAuditorChild sent' ($log -match ('call setAuditorChild \["' + $C1 + '","' + $A + '"\]'))
    Check 'the child is "auditor 1.1" (a string ending in a digit: <string>.<n>)' ($s -match "(?m)^aud tile $C1 'auditor 1\.1' kind claude [^\n]* child \{[^\n]*`"auditorName`":`"auditor 1`"[^\n]*`"n`":1")
    $audHead = if ($publicEdition) { 'AUDITOR: the user made this session an auditor in scroDeck, named "auditor 1"' } else { 'AUDITOR: the user made this session an auditor in the Claude Deck, named "auditor 1"' }
    Check 'the AUDITOR prompt was typed into the auditor, naming it (the deck by edition)' ($tA -match [regex]::Escape($audHead))
    Check 'the CHILD line was typed into the auditor (child 1 = its session, tile "child one")' ($tA -match ('CHILD 1: session ' + $s1 + ', tile "child one"'))
    $s = & $seg '11' 'set1'
    Check 'to-1.md typed into the child (auto-send on)' ($t1 -match 'Do the overnight run\.')
    Check 'the child''s row: from auditor 1, sent, its first line' ($s -match "(?m)^aud mail $C1 \S+ to-1\.md from 'auditor 1' state sent first 'Do the overnight run\.' sentAt yes")
    Check 'the row is drawn (its tooltip names the file)' ($s -match "(?m)^tip tile $C1 'to-1\.md: the deck types it as your own message'")
    Check 'a sent row has no Send / x' ($s -notmatch "(?m)^zone amail-(send|x) $C1")
    Check 'the file went to sent/, the log.md line written' ((& $count (Join-Path $inbox 'sent')) -ge 1 -and (Test-Path (Join-Path $inbox 'log.md')))
    $s = & $seg 'set1' 'set2'; Check 'Settings: the auto-send checkbox, on by default' ($s -match '(?m)^  check set-auditor-autosend 1')
    $s = & $seg 'set2' '12'; Check 'a click on it: off' ($s -match '(?m)^  check set-auditor-autosend 0' -and $log -notmatch 'NO ZONE')
    Check 'auditorAutoSend false saved (saveSettings)' ($log -match 'call saveSettings \[\{"auditorAutoSend":false\}\]')
    $s = & $seg '12' '13'
    Check 'auto-send off: the second file waits on the child''s tile (state hold)' ($s -match "(?m)^aud mail $C1 \S+ to-1\.md from 'auditor 1' state hold first 'Second file, held for Send\.'")
    Check 'its row has Send and x' ($s -match "(?m)^zone amail-send $C1 \(\S+\)" -and $s -match "(?m)^zone amail-x $C1 \(\S+\)")
    $s = & $seg '13' '14'
    Check 'Send: auditorSend sent, the file typed into the child, the row says sent' ($log -match 'call auditorSend \["\S+"\]' -and $t1 -match 'Second file, held for Send\.' -and $s -match "(?m)^aud mail $C1 \S+ to-1\.md from 'auditor 1' state sent first 'Second file")
    $s = & $seg '14' '15'; Check 'the third file waits (hold)' ($s -match "state hold first 'Third file")
    $s = & $seg '15' '16'
    $ref = @(Get-ChildItem (Join-Path $inbox 'refused') -File -ErrorAction SilentlyContinue)
    Check 'x: auditorDrop sent; the row gone; the file in refused/ with its note; never typed' ($log -match 'call auditorDrop \["\S+"\]' -and $s -notmatch "first 'Third file" -and $ref.Count -eq 1 -and ((Get-Content $ref[0].FullName -Raw) -match 'not sent: the user dropped it on the child tile') -and $t1 -notmatch 'Third file')
    Check 'auto-send on again (saveSettings)' ($log -match 'call saveSettings \[\{"auditorAutoSend":true\}\]')
    Check 'auto-send on, the child busy: the fourth file is NOT typed into the running turn (still in the inbox after 7 s)' ($heldInbox -and $heldTyped)
    $s = & $seg '16' '17'
    Check 'the child idle again: typed, the row says sent' ($t1 -match 'Fourth file, after the turn\.' -and $s -match "state sent first 'Fourth file")
    $s = & $seg '17' '18'; Check 'the child''s Make...: Un-child (child 1 of auditor 1)' ($s -match '(?m)^  Un-child \(child 1 of auditor 1\)')
    $s = & $seg '18' '19'
    Check 'Un-child: unchildTile sent; the name given back, no child field' ($log -match ('call unchildTile \["' + $C1 + '"\]') -and $s -match "(?m)^aud tile $C1 'child one' kind claude [^\n]* child - ")
    Check 'the auditor was told: CHILD 1 left: tile "child one" (un-childed)' ($tA -match 'CHILD 1 left: tile "child one" \(un-childed\)')
    $s = & $seg '19' '20'; Check 'Set as child of... from the mouse: its submenu lists auditor 1' ($s -match '(?m)^  auditor 1 ')
    $s = & $seg '20' '21'; Check 'a second child: "auditor 1.2"' ($s -match "(?m)^aud tile $C2 'auditor 1\.2' kind claude [^\n]*`"n`":2")
    Check 'its CHILD line typed into the auditor' ($tA -match ('CHILD 2: session ' + $s2 + ', tile "child two"'))
    $s = & $seg '21a' '21'; Check 'Prompts -> Pause: its submenu - Deck restart, PC restart, Account switch, Wi-Fi drop' ($s -match '(?m)^  Deck restart \[' -and $s -match '(?m)^  PC restart \[' -and $s -match '(?m)^  Account switch \[' -and $s -match '(?m)^  Wi-Fi drop \[')
    $s = & $seg '21' '22'
    Check 'Pause -> Deck restart: pauseTile sent with its reason; the PAUSE prompt typed (Esc first); the tile marked paused' ($log -match ('call pauseTile \["' + $C2 + '",\{"kind":"deck"\}\]') -and $t2 -match ('PAUSE: ' + [regex]::Escape($DeckEdition.The) + ' is about to restart') -and $s -match "(?m)^aud tile $C2 [^\n]* pause \{[^\n]*`"state`":`"pa")
    $s = & $seg '22' '22b'; Check 'Prompts after a Pause: Resume, no Pause' ($s -match '(?m)^  Resume ' -and $s -notmatch '(?m)^  Pause ')
    $s = & $seg '22b' '23'; Check 'Resume: its submenu - the four reasons, Deck restart (what it was paused for) ticked' ($s -match '(?m)^  After a deck restart \[x\]' -and $s -match '(?m)^  After a PC restart \[' -and $s -match '(?m)^  After an account switch \[' -and $s -match '(?m)^  After a Wi-Fi drop \[')
    $s = & $seg '23' '24'
    # (resuming -> done needs the session's RESUMED line in its transcript; the stand-in writes none)
    Check 'Resume -> After a deck restart: resumeTile sent; the RESUME prompt typed at its idle turn; the tile says resuming' ($log -match ('call resumeTile \["' + $C2 + '",\{"kind":"deck"\}\]') -and $t2 -match ('RESUME: ' + [regex]::Escape($DeckEdition.The) + ' restarted') -and $s -match "(?m)^aud tile $C2 [^\n]* pause \{[^\n]*`"state`":`"resuming`"")
    $s = & $seg '24' '25'; Check 'the auditor''s Make...: Rename auditor..., Un-make auditor (1 child)' ($s -match '(?m)^  Rename auditor' -and $s -match '(?m)^  Un-make auditor \(1 child\)')
    $s = & $seg '25' '26'
    Check 'Un-make: unmakeAuditor sent; every name given back, no auditor, no child' ($log -match ('call unmakeAuditor \["' + $A + '"\]') -and $s -match "(?m)^aud tile $A 'audit one' kind claude [^\n]* auditor - child - " -and $s -match "(?m)^aud tile $C2 'child two' kind claude [^\n]* auditor - child - ")
    # the run (2026-12-31): a middle dot sits between the run's name and the role ('.' below, the log is read as UTF-8)
    $s = & $seg '26' '27'; Check 'Make... -> QB: the name box, "Run 1" in it' ($s -match '(?m)^  input "Run 1"')
    $s = & $seg '27' '28'; Check 'ORDERS typed: makeAuditor sent with the role; the tile is "ORDERS . QB"' ($log -match ('call makeAuditor \["' + $C2 + '","ORDERS","qb"\]') -and $s -match "(?m)^aud tile $C2 'ORDERS . QB' kind claude [^\n]*`"role`":`"qb`"")
    $s = & $seg '28' '29'; Check 'Make... -> Chat: the box offers the run that has a QB and no chat' ($s -match '(?m)^  input "ORDERS"')
    $s = & $seg '29' '30'; Check 'the chat "ORDERS . Chat": the deck made the QB its child by itself' ($log -match ('call makeAuditor \["' + $A + '","ORDERS","chat"\]') -and $s -match "(?m)^aud tile $A 'ORDERS . Chat' kind claude [^\n]*`"role`":`"chat`"" -and $s -match "(?m)^aud tile $C2 'ORDERS . QB' kind claude [^\n]* child \{[^\n]*`"parent`":`"$A`"")
    $s = & $seg '30' '31'; Check 'another tile: Set as child of... lists the QB, not the chat' ($s -match '(?m)^  ORDERS . QB ' -and $s -notmatch '(?m)^  ORDERS . Chat ')
    $s = & $seg '31' '32'; Check 'the QB''s child: the run, its number, its own title' ($s -match "(?m)^aud tile $C1 'ORDERS . 1 child one' kind claude")
    $s = & $seg '32' '33'; Check 'the QB''s Make...: Rename QB..., Un-make QB (1 child), Un-child (child 1 of the chat)' ($s -match '(?m)^  Rename QB' -and $s -match '(?m)^  Un-make QB \(1 child\)' -and $s -match '(?m)^  Un-child \(child 1 of ORDERS . Chat\)')
    $s = & $seg '33' ''; Check 'Un-make QB: its child and its own name given back; the chat stays, with no child' ($s -match "(?m)^aud tile $C1 'child one' kind claude [^\n]* auditor - child - " -and $s -match "(?m)^aud tile $C2 'child two' kind claude [^\n]* auditor - child - " -and $s -match "(?m)^aud tile $A 'ORDERS . Chat' kind claude [^\n]*`"children`":\[\]")
    Check 'nothing refused by the deck along the way' ($log -notmatch 'NO MENU ROW|NO TILE|only a Claude session')
    Check 'scene == whole frame in every shot' (NoMismatch $log)
  }
}

# ---------------------------------------------------------------- a long transcript is read beside the main thread
# The stall logger's first real lines (2026-12-07, a start of 22 tiles): 5.1 s with the main thread in pollTail, reading
# every tile's whole transcript and parsing each line. Here four tiles come back asleep, each with a transcript of
# about 45 MB that ends in a pasted PAUSE and its PAUSED answer (a fact only the transcript holds: the tile must come
# up paused "by its prompt"). With the worker (windows/host/winwork: the default) the main thread never stops answering
# for a second, the tiles still learn what their transcripts say, and the deck log says how long each read took. The
# same start with CLAUDE_DECK_TAIL_INLINE=1 (all of it in place, as it was) is run beside it: the same facts, no worker
# named; its stalls are printed, not judged (that read happens before the logger watches). No Claude is started: an
# asleep tile has no process.
if (Want 'tail') {
  '== tail: four restored tiles with 40 MB transcripts: read on a worker thread, the main thread keeps answering'
  $hm = New-Temp 'home'
  $proj = Join-Path $hm '.claude\projects\C--x'; New-Item -ItemType Directory -Force $proj | Out-Null
  $as = { param($text) (@{ type = 'assistant'; timestamp = [DateTimeOffset]::UtcNow.AddMinutes(-30).ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); message = @{ role = 'assistant'; model = 'claude-fable-5-1'; content = @(@{ type = 'text'; text = $text }) } } | ConvertTo-Json -Compress -Depth 6) }
  # one record of about 7 KB made of many small values, as a real turn's is (one long string would parse in no time)
  $big = (@{ type = 'assistant'; timestamp = '2026-12-07T12:00:00.000Z'; message = @{ role = 'assistant'; model = 'claude-fable-5-1'; content = @(1..150 | ForEach-Object { @{ type = 'text'; text = 'lorem ipsum dolor sit amet' } }) } } | ConvertTo-Json -Compress -Depth 6) + "`n"
  $sb = New-Object Text.StringBuilder; for ($i = 0; $i -lt 6000; $i++) { [void]$sb.Append($big) }; $body = $sb.ToString()
  $tails = 1..4 | ForEach-Object { @{ id = "c$_" + '000000-0000-4000-8000-0000000000c' + $_; sid = "7$_" + '000000-0000-4000-8000-00000000007' + $_; title = "read off the transcript $_" } }
  $u = { param($text) (@{ type = 'user'; timestamp = [DateTimeOffset]::UtcNow.AddMinutes(-20).ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); cwd = 'C:\x'; origin = @{ kind = 'human' }; message = @{ role = 'user'; content = $text } } | ConvertTo-Json -Compress -Depth 5) }
  $pasted = "`n`n<pasted_content id=`"f150`">`nPAUSE: the Claude Deck is about to restart. Stop what you are doing now; start nothing new.`n</pasted_content>"
  $as19 = { param($text) (@{ type = 'assistant'; timestamp = [DateTimeOffset]::UtcNow.AddMinutes(-19).ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); message = @{ role = 'assistant'; model = 'claude-fable-5-1'; content = @(@{ type = 'text'; text = $text }) } } | ConvertTo-Json -Compress -Depth 6) }
  foreach ($t in $tails) { [IO.File]::WriteAllText((Join-Path $proj "$($t.sid).jsonl"), $body + (& $u $pasted) + "`n" + (& $as19 "Stopped.`nPAUSED t - C:\x.md") + "`n" + '{"type":"custom-title","customTitle":"' + $t.title + '"}' + "`n") }
  $mb = [int]((Get-Item (Join-Path $proj "$($tails[0].sid).jsonl")).Length / 1MB)
  $seed = {
    $st = New-Temp 'st'; $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
    $now = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $tl = $tails | ForEach-Object { [ordered]@{ id = $_.id; kind = 'claude'; account = 'claude'; sessionId = $_.sid; cwd = 'C:\x'; pinned = $false; createdAt = $now; asleep = $true; sleptAt = $now - 60000 } }
    [IO.File]::WriteAllText((Join-Path $loc 'tiles.json'), (@{ tiles = @($tl) } | ConvertTo-Json -Depth 5))
    [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), '{"refreshAfterRestore":false,"hibernate":{"enabled":true}}')
    $st }
  $savedStall = $env:CLAUDE_DECK_STALL_MS; $savedInline = $env:CLAUDE_DECK_TAIL_INLINE
  try {
    $env:CLAUDE_DECK_STALL_MS = '1000'; $env:CLAUDE_DECK_TAIL_INLINE = $null
    $stA = & $seed
    $log = Run 'tail-worker' 'wait 15000; dump stall; dump auditors' $stA $hm
    $deckLog = Get-Content (Join-Path $stA 'local\deck.log') -Raw -ErrorAction SilentlyContinue
    $env:CLAUDE_DECK_TAIL_INLINE = '1'
    $stB = & $seed
    $logIn = Run 'tail-inline' 'wait 15000; dump stall; dump auditors' $stB $hm
    $deckLogIn = Get-Content (Join-Path $stB 'local\deck.log') -Raw -ErrorAction SilentlyContinue
  } finally { $env:CLAUDE_DECK_STALL_MS = $savedStall; $env:CLAUDE_DECK_TAIL_INLINE = $savedInline }
  $seenA = if ($log -match '(?m)^stalls seen (\d+)') { [int]$Matches[1] } else { -1 }
  $seenB = if ($logIn -match '(?m)^stalls seen (\d+)') { [int]$Matches[1] } else { -1 }
  $lasted = @([regex]::Matches($logIn, 'the stall lasted (\d+\.\d) s') | ForEach-Object { $_.Groups[1].Value })
  "  (each transcript $mb MB; in place: $seenB stall(s) seen, lasting $($lasted -join ', ') s; on the worker: $seenA)"
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'on the worker: the main thread never stopped answering for a second (no stall seen, none logged)' ($seenA -eq 0 -and $log -notmatch '(?m)^stall log: ')
  $pausedBy = { param($l) ([regex]::Matches($l, "(?m)^aud tile \S+ 'read off the transcript [1-4]' kind claude [^\n]* pause \{`"by`":`"prompt`",`"state`":`"paused`"")).Count }
  Check 'on the worker: every tile learned what its transcript says (its title, and that a pasted PAUSE paused it)' ((& $pausedBy $log) -eq 4)
  Check '...and the deck log says how long each long read took, beside the main thread' (([regex]::Matches("$deckLog", '\[tail\] c\d{7}: \d+ MB of its transcript read beside the main thread, \d+(\.\d)? s after it was asked for')).Count -eq 4)
  Check 'in place (CLAUDE_DECK_TAIL_INLINE=1): the tiles learn the same, and no worker is named in the log' (((& $pausedBy $logIn) -eq 4) -and "$deckLogIn" -notmatch '\[tail\]')
  Check 'scene == whole frame in every shot' ((NoMismatch $log) -and (NoMismatch $logIn))
}

# ---------------------------------------------------------------- the pause mark: a PAUSE the deck did not type
if (Want 'pausemark') {
  '== pausemark: a PAUSE pasted into a session (read off its transcript) marks its tile until the next prompt; saved with the tile'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $P1 = 'b1000000-0000-4000-8000-0000000000b1'; $P2 = 'b2000000-0000-4000-8000-0000000000b2'; $P3 = 'b3000000-0000-4000-8000-0000000000b3'
  $q1 = '61000000-0000-4000-8000-000000000061'; $q2 = '62000000-0000-4000-8000-000000000062'; $q3 = '63000000-0000-4000-8000-000000000063'
  $proj = Join-Path $hm '.claude\projects\C--x'; New-Item -ItemType Directory -Force $proj | Out-Null
  $iso = { param($ago) [DateTimeOffset]::UtcNow.AddMinutes(-$ago).ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
  $u = { param($text, $ago) (@{ type = 'user'; timestamp = (& $iso $ago); cwd = 'C:\x'; origin = @{ kind = 'human' }; message = @{ role = 'user'; content = $text } } | ConvertTo-Json -Compress -Depth 5) }
  $as = { param($text, $ago) (@{ type = 'assistant'; timestamp = (& $iso $ago); message = @{ role = 'assistant'; model = 'claude-fable-5-1'; content = @(@{ type = 'text'; text = $text }) } } | ConvertTo-Json -Compress -Depth 6) }
  $pasted = "`n`n<pasted_content id=`"f150`">`nPAUSE: the Claude Deck is about to restart. Stop what you are doing now; start nothing new.`n</pasted_content>"
  # P1: the user pasted PAUSE, the session answered PAUSED; P2: PAUSE, then another prompt; P3: saved as paused by its prompt
  # at the last run, and a prompt came after it since (the next start clears it)
  [IO.File]::WriteAllText((Join-Path $proj "$q1.jsonl"), ((& $u 'start the export' 30), (& $as 'Working.' 29), (& $u $pasted 20), (& $as "Stopped the watcher.`nPAUSED t-1 - C:\x.md" 19), '{"type":"custom-title","customTitle":"pasted pause"}' -join "`n") + "`n")
  [IO.File]::WriteAllText((Join-Path $proj "$q2.jsonl"), ((& $u $pasted 20), (& $as 'PAUSED t-2 - C:\y.md' 19), (& $u 'never mind, carry on' 10), (& $as 'Carrying on.' 9), '{"type":"custom-title","customTitle":"paused then prompted"}' -join "`n") + "`n")
  [IO.File]::WriteAllText((Join-Path $proj "$q3.jsonl"), ((& $u $pasted 40), (& $as 'PAUSED t-3 - C:\z.md' 39), (& $u 'RESUME: go on' 5), (& $as 'RESUMED t-3' 4), '{"type":"custom-title","customTitle":"saved then resumed"}' -join "`n") + "`n")
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  $now = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $tl = @(@($P3, $q3, 'saved then resumed'), @($P1, $q1, 'pasted pause'), @($P2, $q2, 'paused then prompted')) | ForEach-Object {
    $o = [ordered]@{ id = $_[0]; kind = 'claude'; account = 'claude'; sessionId = $_[1]; cwd = 'C:\x'; pinned = $false; createdAt = $now; title = $_[2]; asleep = $true; sleptAt = $now - 60000 }
    if ($_[0] -eq $P3) { $o.pause = [ordered]@{ state = 'paused'; at = $now - 40 * 60000; untilRestart = $false; want = $false; by = 'prompt'; sid = $q3 } }
    $o }
  [IO.File]::WriteAllText((Join-Path $loc 'tiles.json'), (@{ tiles = @($tl) } | ConvertTo-Json -Depth 5))
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), '{"refreshAfterRestore":false,"hibernate":{"enabled":true}}')
  # then Settings: "Send RESUME after a restart to paused sessions" (on by default) - ticked off on the panel, the panel
  # cancelled (Save itself rewrites the alias file first, which a test may not) and the same value saved by the deck call
  # (the page is scrolled to the box by its name: a wheel to the page's end stopped reaching it when the Triggers list
  # made the page under it longer, 2026-12-30)
  $log = Run 'pausemark' ('wait 3500; shot shell-pausemark; dump auditors; zone tool settings-btn; wait 600; sscroll set-check set-resume-after-restart; wait 250; ' +
    'shot shell-pausemark-set1; dump ozones; ozone set-check set-resume-after-restart; wait 100; shot shell-pausemark-set2; dump ozones; ozone set-btn cancel; wait 200; ' +
    "call saveSettings [{'resumeAfterRestart':false}]; wait 1000") $st $hm
  $glyph = [string][char]0x2016
  $tj = if (Test-Path (Join-Path $loc 'tiles.json')) { Get-Content (Join-Path $loc 'tiles.json') -Raw } else { '' }
  $saved = $null; try { $saved = ($tj | ConvertFrom-Json).tiles } catch { }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  # (the first tile is the one on show at the start: the deck wakes it, and with no Claude launch in a test it ends; it is
  # P3, whose mark goes either way. The other two stay asleep: no process at all)
  Check 'the other two tiles came back asleep (no process: nothing was started)' (([regex]::Matches($log, "(?m)^aud tile \S+ '(pasted pause|paused then prompted)' kind claude status asleep")).Count -eq 2)
  Check 'a pasted PAUSE answered PAUSED: the tile is paused, by its prompt' ($log -match "(?m)^aud tile $P1 [^\n]* pause \{`"by`":`"prompt`",`"state`":`"paused`",`"untilRestart`":false,`"want`":false\}")
  Check ('...and its second line says "' + $glyph + ' paused"') ($log -match ("(?m)^aud tile $P1 [^\n]* words '" + [regex]::Escape($glyph + ' paused') + "'"))
  Check 'PAUSE, then another prompt: no mark' ($log -match "(?m)^aud tile $P2 [^\n]* pause - words ''")
  Check 'saved as paused at the last run, a RESUME after it since: cleared at this start' ($log -match "(?m)^aud tile $P3 [^\n]* pause - words ''")
  Check 'tiles.json keeps the mark (by prompt, its session id), and only that one' ($saved -and (@($saved | Where-Object { $_.pause }).Count -eq 1) -and (($saved | Where-Object { $_.id -eq $P1 }).pause.by -eq 'prompt') -and (($saved | Where-Object { $_.id -eq $P1 }).pause.sid -eq $q1))
  Check 'the deck log says it (seen once; the saved one cleared)' ((Get-Content (Join-Path $loc 'deck.log') -Raw -ErrorAction SilentlyContinue) -match ("$($P1.Substring(0, 8)): a PAUSE prompt in its transcript") -and (Get-Content (Join-Path $loc 'deck.log') -Raw -ErrorAction SilentlyContinue) -match ("$($P3.Substring(0, 8)): another prompt after the pause"))
  Check 'nothing typed, nothing started (no RESUME for a mark seen at this start: only the next start sends one)' ($log -notmatch 'call (newTile|wakeTile|resumeTile)' -and $log -notmatch 'BLOCKED')
  $i1 = $log.IndexOf('n-shell-pausemark-set1.png'); $i2 = $log.IndexOf('n-shell-pausemark-set2.png')
  $set1 = if ($i1 -ge 0 -and $i2 -gt $i1) { $log.Substring($i1, $i2 - $i1) } else { '' }; $set2 = if ($i2 -ge 0) { $log.Substring($i2) } else { '' }
  Check 'Settings: "Send RESUME after a restart to paused sessions", on by default' ($set1 -match '(?m)^  check set-resume-after-restart 1')
  Check 'a click on it: off (no NO ZONE)' ($set2 -match '(?m)^  check set-resume-after-restart 0' -and $log -notmatch 'NO ZONE')
  $sj = Get-Content (Join-Path $loc 'settings.json') -Raw -ErrorAction SilentlyContinue
  Check 'resumeAfterRestart false saved in settings.json (saveSettings)' ($log -match "call saveSettings \[\{`"resumeAfterRestart`":false\}\]" -and $sj -match '"resumeAfterRestart":\s*false')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

if (Want 'onedeck') {
  '== onedeck: one deck at a time - the guard and the marker (core/deck/onedeck.hpp; the shared folder a TEMP one)'
  $iso = { [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
  $me = (Get-Process -Id $PID).Path
  $mk = { param($dir, $live) $m = [ordered]@{ v = 1; deck = 'electron'; running = $true; pid = $PID; exe = $me; args = @(); stateDir = (New-Temp 'e-state'); startedAt = (& $iso); heartbeatAt = (& $iso); liveSessions = $live }
    [IO.File]::WriteAllText((Join-Path $dir 'active.json'), ($m | ConvertTo-Json)) }
  # 1. the other deck (here: this PowerShell, named as the Electron deck in the marker) runs with 4 sessions: blocked
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $sh = New-Temp 'shared'
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  $tiles = '{"tiles":[{"id":"t1","kind":"claude","account":"claude","sessionId":"5e550000-0000-4000-8000-000000000001","cwd":"C:\\x","title":"one","asleep":true,"sleptAt":1}],"windows":[{"bounds":null,"layout":{"t1":[0]}}]}'
  [IO.File]::WriteAllText((Join-Path $loc 'tiles.json'), $tiles)
  & $mk $sh 4
  $before = Get-Content (Join-Path $sh 'active.json') -Raw
  $env:CLAUDE_DECK_SHARED_DIR = $sh
  $log = Run 'onedeck-blocked' 'wait 200' $st $hm
  Check 'blocked: the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'blocked: it said so, in the strip''s words' ($log -match 'onedeck: blocked - The other deck is running with 4 sessions - quit it first \(the Electron deck runs \(pid \d+\) with 4 live sessions \(its marker\)\)')
  Check 'blocked: the marker is the other deck''s, untouched' ((Get-Content (Join-Path $sh 'active.json') -Raw) -eq $before)
  Check 'blocked: no shared layout' (-not (Test-Path (Join-Path $sh 'shared-layout.json')))
  Check 'blocked: its own tiles.json untouched; no running.json, settings.json, deck-state.json, onedeck.json' (((Get-Content (Join-Path $loc 'tiles.json') -Raw) -eq $tiles) -and
    -not (Test-Path (Join-Path $loc 'running.json')) -and -not (Test-Path (Join-Path $loc 'settings.json')) -and -not (Test-Path (Join-Path $loc 'deck-state.json')) -and -not (Test-Path (Join-Path $loc 'onedeck.json')))
  Check 'blocked: the shot exists (the strip)' (Test-Path (Shot 'onedeck-blocked'))
  # 2. its Quit button (the strip's right end, 1400 DIPs wide: x 1304..1384, y 13..45) ends the deck
  $log = Run 'onedeck-quit' 'click 1344 29' $st $hm
  Check 'blocked: Quit ends it' (($log -match 'onedeck: quit') -and ($log -match '(?m)^exit 0'))
  # 2b. launched again while blocked (main.js `second-instance` in blockedMode; parity row A1): it looks again. Still busy
  #     over there = the strip stays; the other deck down to no live session = this deck starts for real, in place
  $p = Run 'onedeck-again' 'wait 300; wait 11000; dump windows' $st $hm -NoWait
  Start-Sleep -Milliseconds 2500
  $l2a = Run 'onedeck-again-2' 'wait 200' $st $hm
  Start-Sleep -Milliseconds 600
  $still = (Get-Content (Join-Path $sh 'active.json') -Raw) -eq $before
  & $mk $sh 0
  $l2b = Run 'onedeck-again-3' 'wait 200' $st $hm
  $p.WaitForExit(40000) | Out-Null
  $log = Get-Content ((Shot 'onedeck-again') + '.log.txt') -Raw -Encoding UTF8
  $m = $null; try { $m = Get-Content (Join-Path $sh 'active.json') -Raw | ConvertFrom-Json } catch { }
  Check 'again: both later launches leave (exit 8) and tell the blocked deck' (($l2a -match '(?m)^exit 8') -and ($l2b -match '(?m)^exit 8') -and ([regex]::Matches($log, 'onedeck: launched again while blocked: the guard looks again')).Count -eq 2)
  Check 'again: the other deck still busy: blocked again, nothing of its own written' ($still -and ([regex]::Matches($log, 'onedeck: blocked - ')).Count -eq 2)
  Check 'again: the other deck with no live session: this deck starts, in the same process' (($log -match 'onedeck: the other deck has no live session now: this deck starts') -and ($log -match '(?m)^windows 1 \(deck clients 1\)') -and $p.ExitCode -eq 0)
  Check 'again: it took the marker (native), and quit cleanly' ($m -and $m.deck -eq 'native' -and $m.running -eq $false)
  & $mk $sh 4; $before = Get-Content (Join-Path $sh 'active.json') -Raw
  # 3. the same deck with no live session over there: it starts, takes the marker, and a clean quit leaves running:false
  & $mk $sh 0
  $log = Run 'onedeck-start' 'wait 600' $st $hm
  $m = $null; try { $m = Get-Content (Join-Path $sh 'active.json') -Raw | ConvertFrom-Json } catch { }
  Check 'start: a deck with no sessions over there does not block' ($log -notmatch 'onedeck: blocked' -and $log -match '(?m)^exit 0')
  Check 'start: it took the marker - native, its exe, --local --state-dir, its state folder' ($m -and $m.deck -eq 'native' -and $m.exe -ieq $exe -and $m.args[0] -eq '--local' -and $m.args[1] -eq '--state-dir' -and $m.stateDir -ieq $loc)
  Check 'start: a clean quit left it running:false (never deleted)' ($m -and $m.running -eq $false -and $m.liveSessions -eq 0)
  $env:CLAUDE_DECK_SHARED_DIR = $null
  # 4. no CLAUDE_DECK_SHARED_DIR: a --state-dir deck keeps the shared folder inside its own (never %APPDATA%)
  $st2 = New-Temp 'st'
  $log = Run 'onedeck-own' 'wait 300' $st2 $hm
  Check 'a scratch deck''s marker is <state>\local\onedeck-shared\active.json' ((Test-Path (Join-Path $st2 'local\onedeck-shared\active.json')) -and $log -match '(?m)^exit 0')
  # 5. the same-session guard: a session a live Claude process holds (its record names this PowerShell) is not resumed
  $st3 = New-Temp 'st'; $hm3 = New-Temp 'home'
  $loc3 = Join-Path $st3 'local'; New-Item -ItemType Directory -Force $loc3 | Out-Null
  $S = '5e550000-0000-4000-8000-0000000000f1'
  New-Item -ItemType Directory -Force (Join-Path $hm3 '.claude\sessions') | Out-Null
  [IO.File]::WriteAllText((Join-Path $hm3 ".claude\sessions\$PID.json"), (@{ pid = $PID; sessionId = $S; status = 'idle'; kind = 'interactive' } | ConvertTo-Json))
  [IO.File]::WriteAllText((Join-Path $loc3 'tiles.json'), ('{"tiles":[{"id":"held1","kind":"claude","account":"claude","sessionId":"' + $S + '","cwd":"C:\\x","title":"held elsewhere"}],"windows":[{"bounds":null,"layout":{"held1":[0]}}]}'))
  $log = Run 'onedeck-elsewhere' 'wait 1500' $st3 $hm3
  $dl = Get-Content (Join-Path $loc3 'deck.log') -Raw -ErrorAction SilentlyContinue
  Check 'same session: live in another process, not resumed; the deck log says so' (($dl -match "\[onedeck\] tile held1: session $S is open in another window \(pid $PID\): not resumed here") -and $log -match '(?m)^exit 0')
  Check 'same session: nothing was killed (this PowerShell, the holder, still runs)' ([bool](Get-Process -Id $PID -ErrorAction SilentlyContinue))
  # 6. the shared layout: a stale deck imports the newer shared file BEFORE it writes anything shared
  $newer = { param($tid) '{"v":1,"writtenBy":"electron","writtenAt":"2026-11-24T19:00:00.000Z","realChange":9,"lastChange":{"what":"a new tile","at":"2026-11-24T18:59:00.000Z","by":"electron"},' +
    '"tiles":[{"id":"' + $tid + '","kind":"claude","account":"claude","sessionId":"5e550000-0000-4000-8000-0000000000e9","cwd":"C:\\x","title":"from the electron deck","asleep":true,"sleptAt":1}],' +
    '"windows":[{"index":0,"layout":{}}],"groups":["shared-group"],"heldPrompts":[],"triggers":{},"settings":{"oneWindow":true,"grid":{"rows":2,"cols":3}}}' }
  $stale = '{"tiles":[{"id":"stale1","kind":"claude","account":"claude","sessionId":"5e550000-0000-4000-8000-0000000000e8","cwd":"C:\\x","title":"stale","asleep":true,"sleptAt":1}],"windows":[{"bounds":{"x":10,"y":10,"width":900,"height":700},"layout":{}}]}'
  $st4 = New-Temp 'st'; $hm4 = New-Temp 'home'; $sh4 = New-Temp 'shared'
  $loc4 = Join-Path $st4 'local'; New-Item -ItemType Directory -Force $loc4 | Out-Null
  [IO.File]::WriteAllText((Join-Path $loc4 'tiles.json'), $stale)
  [IO.File]::WriteAllText((Join-Path $loc4 'onedeck.json'), '{"v":1,"local":{"n":2,"last":null},"seen":{"realChange":4,"writtenAt":"2026-11-20T00:00:00.000Z","writtenBy":"native","local":2}}')
  [IO.File]::WriteAllText((Join-Path $sh4 'shared-layout.json'), (& $newer 'fresh1'))
  $env:CLAUDE_DECK_SHARED_DIR = $sh4
  $log = Run 'onedeck-import' 'wait 800' $st4 $hm4
  $env:CLAUDE_DECK_SHARED_DIR = $null
  $tj = $null; try { $tj = Get-Content (Join-Path $loc4 'tiles.json') -Raw | ConvertFrom-Json } catch { }
  $shj = $null; try { $shj = Get-Content (Join-Path $sh4 'shared-layout.json') -Raw | ConvertFrom-Json } catch { }
  $bk = @(Get-ChildItem (Join-Path $loc4 'onedeck-backups') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*-import' })
  Check 'import: a stale deck imports the newer shared layout at start' (($log -match 'onedeck: at start: import') -and $tj -and @($tj.tiles).Count -eq 1 -and $tj.tiles[0].id -eq 'fresh1' -and $tj.groups[0] -eq 'shared-group')
  Check 'import: its own window bounds kept; its own files backed up first' ($tj -and $tj.windows[0].bounds.width -eq 900 -and $bk.Count -eq 1 -and (Test-Path (Join-Path $bk[0].FullName 'tiles.json')))
  Check 'import: the newer shared file is not written over (its tiles, its realChange)' ($shj -and $shj.realChange -eq 9 -and $shj.tiles[0].id -eq 'fresh1')
  # 7. both changed: the question; "Keep it" (this deck's own) - the click on its button, 1400 x 900 DIPs: x 950..1046, y 213..245
  $st5 = New-Temp 'st'; $hm5 = New-Temp 'home'; $sh5 = New-Temp 'shared'
  $loc5 = Join-Path $st5 'local'; New-Item -ItemType Directory -Force $loc5 | Out-Null
  [IO.File]::WriteAllText((Join-Path $loc5 'tiles.json'), $stale)
  [IO.File]::WriteAllText((Join-Path $loc5 'onedeck.json'), '{"v":1,"local":{"n":3,"last":{"what":"renamed a tile","at":"2026-11-24T18:30:00.000Z","by":"native"}},"seen":{"realChange":4,"writtenAt":"2026-11-20T00:00:00.000Z","writtenBy":"native","local":2}}')
  [IO.File]::WriteAllText((Join-Path $sh5 'shared-layout.json'), (& $newer 'fresh2'))
  $env:CLAUDE_DECK_SHARED_DIR = $sh5
  $log = Run 'onedeck-ask' 'wait 300; shot shell-onedeck-question; click 998 229; wait 900' $st5 $hm5
  $env:CLAUDE_DECK_SHARED_DIR = $null
  $tj = $null; try { $tj = Get-Content (Join-Path $loc5 'tiles.json') -Raw | ConvertFrom-Json } catch { }
  $shj = $null; try { $shj = Get-Content (Join-Path $sh5 'shared-layout.json') -Raw | ConvertFrom-Json } catch { }
  $bk = @(Get-ChildItem (Join-Path $loc5 'onedeck-backups') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*-kept-own' })
  Check 'ask: both changed -> the question, each side''s most recent change' (($log -match 'onedeck: ask - both decks changed') -and ($log -match 'shared: a new tile, 2026-11-24 18:59 UTC \(the electron deck\)') -and ($log -match 'this deck: renamed a tile, 2026-11-24 18:30 UTC') -and (Test-Path (Join-Path $outDir 'n-shell-onedeck-question.png')))
  Check 'ask: "Keep it": this deck starts on its own layout' (($log -match 'onedeck: this deck''s own layout wins') -and $tj -and $tj.tiles[0].id -eq 'stale1')
  Check 'ask: ... and replaces the shared file, realChange above the other''s, named; the shared one backed up' ($shj -and $shj.writtenBy -eq 'native' -and $shj.realChange -eq 10 -and $shj.lastChange.what -eq 'kept this deck''s own layout at start' -and $bk.Count -eq 1 -and (Test-Path (Join-Path $bk[0].FullName 'shared-layout.json')))
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

if (Want 'quitwin') {
  '== quitwin: a normal quit keeps every window - two windows, the second closed, then the main one; both layouts back at the next start, and in the shared layout file (a TEMP one)'
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $sh = New-Temp 'shared'
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  # two terminals kept from an earlier run (--persist-shells): qw-one fills the main window, qw-two is not placed
  [IO.File]::WriteAllText((Join-Path $loc 'tiles.json'), '{"tiles":[{"id":"qw-one","kind":"shell","cwd":"C:\\Windows"},{"id":"qw-two","kind":"shell","cwd":"C:\\Windows"}],"groups":[],"windows":[{"bounds":null,"layout":{"qw-one":[1,2,3,4]}}]}')
  $env:CLAUDE_DECK_SHARED_DIR = $sh
  $do = 'wait 2600; rzone tile qw-two; menu Open in a new window; wait 1500; dump windows; win 1 close; wait 800; dump windows; close'
  $log = Run 'quitwin-a' $do $st $hm '--persist-shells'
  Check 'quitwin: two windows (qw-one in the main one, qw-two in the second), the second closed, then the main one (a normal quit, exit 0)' (($log -match '(?m)^exit 0') -and
    ($log -match '(?m)^window w0 primary inited 1 \S+ selected \S* layout \{"qw-one":\[1,2,3,4\]\}') -and ($log -match '(?m)^window w1 inited 1 \S+ selected \S* layout \{"qw-two":\[1,2,3,4\]\}') -and ($log -match '(?m)^windows 1 \(deck clients 1\)'))
  $tj = $null; try { $tj = Get-Content (Join-Path $loc 'tiles.json') -Raw | ConvertFrom-Json } catch { }
  $sl = $null; try { $sl = Get-Content (Join-Path $sh 'shared-layout.json') -Raw | ConvertFrom-Json } catch { }
  Check 'quitwin: tiles.json keeps BOTH windows, each with its tile' ($tj -and @($tj.windows).Count -eq 2 -and ($tj.windows[0].layout.PSObject.Properties.Name -contains 'qw-one') -and ($tj.windows[1].layout.PSObject.Properties.Name -contains 'qw-two'))
  Check 'quitwin: the shared layout file keeps both windows'' cells too' ($sl -and @($sl.windows).Count -eq 2 -and ($sl.windows[0].layout.PSObject.Properties.Name -contains 'qw-one') -and ($sl.windows[1].layout.PSObject.Properties.Name -contains 'qw-two'))
  $dl = Get-ChildItem $st -Recurse -Filter 'deck.log' -ErrorAction SilentlyContinue | Select-Object -First 1
  Check 'quitwin: the deck''s log says the quit kept both' ($dl -and ((Get-Content $dl.FullName -Raw -Encoding UTF8) -match "\[windows\] the quit keeps 2 windows' layouts"))
  $log2 = Run 'quitwin-b' 'wait 1500; dump windows; win 1 shot shell-quitwin-after-w1; shot shell-quitwin-after-w0' $st $hm '--persist-shells'
  $env:CLAUDE_DECK_SHARED_DIR = $null
  Check 'quitwin: the next start opens both windows again' ($log2 -match '(?m)^windows 2 \(deck clients 2\)')
  Check 'quitwin: the second window has its layout back (qw-two)' ($log2 -match '(?m)^window w1 inited 1 \S+ selected \S* layout \{"qw-two":\[1,2,3,4\]\}')
  Check 'quitwin: the main window has its layout back (qw-one)' ($log2 -match '(?m)^window w0 primary inited 1 \S+ selected \S* layout \{"qw-one":\[1,2,3,4\]\}')
  Check 'scene == whole frame in every shot' ((NoMismatch $log) -and (NoMismatch $log2))
}

if (Want 'setlayout') {
  '== setlayout: the Settings panel - every checkbox row is as tall as its label, so a label and the hint under it never overlap (the auditor''s two-line label ran over its hint, 2026-11-24), at the default width and the narrowest'
  # each `dump ozones` lists `box <kind> <id> [x,y wxh]`: the labels, checkboxes and hints drawn whole in view
  $parse = { param($text)
    $blocks = @(); $cur = @(); $in = $false
    foreach ($ln in ($text -split "`r?`n")) {
      if ($ln -match '^settings \[') { if ($in) { $blocks += , $cur }; $cur = @(); $in = $true }
      elseif ($in -and $ln -match '^  box (\S+) (\S+) \[(-?[\d.]+),(-?[\d.]+) ([\d.]+)x([\d.]+)\]') { if ($Matches[1] -eq 'eff-row') { continue }; $cur += , @($Matches[1], $Matches[2], [double]$Matches[3], [double]$Matches[4], [double]$Matches[5], [double]$Matches[6]) }
    }
    if ($in) { $blocks += , $cur }
    , $blocks }
  $overlaps = { param($blocks)
    $bad = @()
    foreach ($b in $blocks) { for ($i = 0; $i -lt $b.Count; $i++) { for ($j = $i + 1; $j -lt $b.Count; $j++) {
      $p = $b[$i]; $q = $b[$j]
      $ox = [Math]::Min($p[2] + $p[4], $q[2] + $q[4]) - [Math]::Max($p[2], $q[2]); $oy = [Math]::Min($p[3] + $p[5], $q[3] + $q[5]) - [Math]::Max($p[3], $q[3])
      if ($ox -gt 0.5 -and $oy -gt 0.5) { $bad += "$($p[0]) $($p[1]) / $($q[0]) $($q[1]) at y $($p[3])" } } } }
    , $bad }
  $steps = ''; for ($k = 1; $k -le 18; $k++) { $steps += "wheel 60 400 -450; wait 150; dump ozones; shot shell-setlayout-{0}-$('{0:D2}' -f $k); " }
  foreach ($wd in @('wide', 'min')) {
    $st = New-Temp 'st'; $hm = New-Temp 'home'
    # Settings widens the sidebar to 900px, or 70 % of the window when that is less: its narrowest is a narrow window.
    # At 900 the auditor's label fits one line; in the narrow panel it takes more than one, which is the case that ran over its hint.
    $size = if ($wd -eq 'min') { '520x900' } else { '1400x900' }
    $log = Run "setlayout-$wd" ('click 60 800; wait 1400; zone tool settings-btn; wait 600; dump ozones; ' + ($steps -replace '\{0\}', $wd) + 'ozone set-btn cancel; wait 200') $st $hm -Size $size
    $blocks = & $parse $log
    $all = @($blocks | ForEach-Object { $_ })
    $aud = @($all | Where-Object { $_[0] -eq 'label' -and $_[1] -eq 'set-auditor-autosend' })
    $bad = & $overlaps $blocks
    Check "setlayout ($wd): the panel was dumped as it scrolled, with labels, checkboxes and hints in it" (($log -match '(?m)^exit 0') -and $blocks.Count -ge 10 -and @($all | Where-Object { $_[0] -eq 'hint' }).Count -gt 5 -and @($all | Where-Object { $_[0] -eq 'check' }).Count -gt 5)
    if ($wd -eq 'min') { Check "setlayout ($wd): the auditor's label was seen whole, on more than one line" ($aud.Count -ge 1 -and $aud[0][5] -gt 24) }
    else { Check "setlayout ($wd): the auditor's label was seen whole" ($aud.Count -ge 1 -and $aud[0][5] -gt 8) }
    Check "setlayout ($wd): no label, checkbox or hint overlaps another, anywhere in the panel" ($bad.Count -eq 0)
    if ($bad.Count) { $bad | Select-Object -First 5 | ForEach-Object { "    overlap: $_" } }
    $pw = [regex]::Match($log, '(?m)^settings \[[\d.-]+,[\d.-]+ ([\d.]+)x'); if ($wd -eq 'min') { Check 'setlayout (min): the panel at its narrowest (70 % of a 520px window: 364px, not 900)' ($pw.Success -and [double]$pw.Groups[1].Value -lt 400) }
    Check 'scene == whole frame in every shot' (NoMismatch $log)
  }
}

# ---------------------------------------------------------------- scrolldrift: a view scrolled back keeps its lines (local mode)
if (Want 'setgroups') {
  '== setgroups: Settings shows its groups one of three ways (0.9.11) - folding sections (the default; all closed on a first run), tabs along the top, a list on the left - chosen on a right-click of the Settings button or with the panel''s Layout button, kept on this computer; the panel opens 900 wide'
  $hm = New-Temp 'home'
  $parts = { param($text) , @($text -split '(?m)^settings \[') }
  $open = 'zone tool settings-btn; wait 600'

  # a test run with nothing kept: every group open (the panel every other test walks); the panel is 900 wide in a 1400 window
  $log = Run 'setgroups-all' "$open; dump ozones; shot shell-setgroups-all" (New-Temp 'st') $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the panel opens 900 wide (it was 600)' ($log -match '(?m)^settings \[\d+,\d+ 900x')
  Check 'a test run with nothing kept shows every group open, as folding sections' ($log -match "(?m)^  layout fold group '' open 'Accounts,Asks,Graphs,Layout,Notifications,Phone,Providers,Sleep,Terminal,Tiles'")
  Check 'the groups, in the panel''s order, each with its count of controls' ($log -match '(?m)^  layout .* groups Accounts:\d+,(Providers:\d+,)?Tiles:\d+,Layout:\d+,(Asks:\d+,)?(Sleep:\d+,)?Notifications:\d+,Graphs:\d+,Terminal:\d+,Phone:\d+\s*$')
  Check 'an open group has its heading and its rows' ($log -match 'box sec Accounts:open' -and $log -match 'box acct-prov 0:')

  # what a first run shows: the ten headings, all closed (the Layout button's menu: Close every section)
  $log = Run 'setgroups-closed' "$open; ozone set-btn layout; wait 300; dump ozones; menu Close every section; wait 300; dump ozones; shot shell-setgroups-closed" (New-Temp 'st') $hm
  $p = & $parts $log
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the Layout button opens the menu: the three layouts (folding sections ticked), open every, close every' ($p[0] -match '(?m)^  Settings as folding sections \[x\]' -and $p[0] -match '(?m)^  Settings as tabs along the top \[' -and $p[0] -match '(?m)^  Settings as a list on the left \[' -and $p[0] -match '(?m)^  Open every section ' -and $p[0] -match '(?m)^  Close every section ')
  Check 'all closed: every heading is there, closed' (@(@('Accounts', 'Tiles', 'Layout', 'Notifications', 'Graphs', 'Terminal', 'Phone') | Where-Object { $p[2] -notmatch "box sec ${_}:closed" }).Count -eq 0)
  Check 'all closed: no row of any group is on the page (no box, no label; the one hint is the last line, the deck''s number)' ($p[2] -notmatch 'box (label|check|acct-prov|eff-row) ' -and @([regex]::Matches($p[2], 'box hint ')).Count -eq 1)
  Check 'all closed: the page is the headings only' ($p[2] -match '^\d+,\d+ \d+x\d+\] content (\d+)' -and [int]$Matches[1] -lt 420)
  Check 'all closed: nothing is open' ($p[2] -match "(?m)^  layout fold group '' open '' ")

  # one heading clicked: that group's rows, no other's; a control of a closed group is found by opening its group
  $log = Run 'setgroups-open' "$open; ssec none; wait 300; ozone set-sec Layout; wait 300; dump ozones; shot shell-setgroups-open; sscroll set-check set-phone-on; wait 400; dump ozones; ozone set-sec Layout; wait 300; dump ozones" (New-Temp 'st') $hm
  $p = & $parts $log
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0' -and $log -notmatch 'NO SETTING|NO ZONE')
  Check 'a click on Layout opens it: its rows, and no row of Sleep' ($p[1] -match 'box sec Layout:open' -and $p[1] -match 'box check set-one-window ' -and $p[1] -notmatch 'box check set-hib-enabled' -and $p[1] -match 'box sec Sleep:closed')
  Check 'a control of a closed group (the phone view''s switch): its group opens and the panel scrolls to it' ($p[2] -match "(?m)^  layout fold group '' open 'Layout,Phone' " -and $p[2] -match 'box check set-phone-on ')
  Check 'a second click on Layout closes it again' ($p[3] -match 'box sec Layout:closed' -and $p[3] -notmatch 'box check set-one-window' -and $p[3] -match "(?m)^  layout fold group '' open 'Phone' ")

  # the menu on a right-click of the Settings button; tabs along the top
  $st2 = New-Temp 'st'
  $log = Run 'setgroups-tabs' "$open; rzone tool settings-btn; wait 300; dump ozones; shot shell-setgroups-menu; menu Settings as tabs along the top; wait 400; dump ozones; shot shell-setgroups-tabs; ozone set-tab Sleep; wait 300; dump ozones; shot shell-setgroups-tab-sleep" $st2 $hm
  $p = & $parts $log
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0' -and $log -notmatch 'NO ZONE|NO MENU')
  Check 'a right-click on the Settings button opens the same menu' ($p[0] -match '(?m)^  Settings as folding sections \[x\]' -and $p[0] -match '(?m)^  Settings as tabs along the top \[')
  Check 'tabs: the names stand under the head, the first is chosen, and only its rows are on the page' ($p[2] -match 'box tab Accounts:on' -and $p[2] -match 'box tab Phone ' -and $p[2] -match 'box acct-prov 0:' -and $p[2] -notmatch 'box sec ' -and $p[2] -notmatch 'box check set-one-window')
  Check 'tabs: a click on Sleep shows Sleep''s rows alone' ($p[3] -match 'box tab Sleep:on' -and $p[3] -match 'box check set-hib-enabled ' -and $p[3] -notmatch 'box acct-prov' -and $p[3] -match "(?m)^  layout tabs group 'Sleep' ")

  # kept on this computer: the next run opens as tabs on Sleep; then the list on the left
  $log = Run 'setgroups-list' "$open; dump ozones; slayout list; wait 400; dump ozones; shot shell-setgroups-list; ozone set-side Graphs; wait 300; dump ozones; sscroll set-check set-notify-sound; wait 400; dump ozones; shot shell-setgroups-list-notify" $st2 $hm
  $p = & $parts $log
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0' -and $log -notmatch 'NO SETTING|NO ZONE')
  Check 'the layout and the chosen group are kept on this computer' ($p[1] -match "(?m)^  layout tabs group 'Sleep' " -and $p[1] -match 'box tab Sleep:on')
  Check 'list: the names stand in a column on the left, the chosen one lit, the rows beside it' ($p[2] -match 'box side Sleep:on' -and $p[2] -match 'box side Accounts ' -and $p[2] -notmatch 'box tab ' -and $p[2] -match 'box label set-hib-enabled \[(\d+)' -and [int]$Matches[1] -gt 100)
  Check 'list: a click on Graphs shows Graphs' ($p[3] -match 'box side Graphs:on' -and $p[3] -match "(?m)^  layout list group 'Graphs' " -and $p[3] -notmatch 'box check set-hib-enabled')
  Check 'list: a control of another group puts its group on the page' ($p[4] -match "(?m)^  layout list group 'Notifications' " -and $p[4] -match 'box check set-notify-sound ')

  # a panel too narrow for the column shows the names as tabs, in as many rows as they need
  $log = Run 'setgroups-narrow' "$open; dump ozones; shot shell-setgroups-narrow" $st2 $hm -Size '640x700'
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'list in a narrow panel: the names are tabs, in more than one row' ($log -match "(?m)^  layout list group 'Graphs' " -and $log -match 'box tab Graphs:on' -and $log -notmatch 'box side ' -and (@([regex]::Matches($log, 'box tab \S+ \[[\d.]+,([\d.]+) ') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)).Count -ge 2)
}
# ---------------------------------------------------------------- Find a setting (0.9.14; settings.hpp findNote, the head's box)
# The words typed into the head's box find the rows that hold them. Every group is closed first: the search must open
# the hit's group (folding sections), or put it on the page (tabs). Enter steps to the next hit and Shift+Enter back; a
# word no row has says so; Esc clears the words, and Esc in the empty box shuts Settings as in any other box.
if (Want 'find') {
  '== find: Settings > Find a setting - the typed words find their row: its group opens (sections) or comes on the page (tabs); Enter steps; Esc clears, then closes'
  $hm = New-Temp 'home'
  $log = Run 'find' ("wait 1500; zone tool settings-btn; wait 1500; ssec none; wait 300; ozone edit set:find; wait 100; text away after; wait 400; dump settings; hozone edit set:set-away; dump ozones; shot shell-find-fold; " +
    "key esc; wait 200; text zzqx; wait 300; dump ozones; key esc; wait 200; text sidebar; wait 300; dump ozones; key enter; wait 300; dump ozones; key shift+enter; wait 300; dump ozones; " +
    "key esc; wait 200; slayout tabs; wait 300; ozone set-tab Notifications; wait 300; ozone edit set:find; wait 100; text away after; wait 400; dump settings; dump ozones; shot shell-find-tabs; " +
    "key esc; wait 200; hozone edit set:find; wait 100; key esc; wait 400; hozone set-btn save; dump focus") (New-Temp 'st') $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the words find their row: one hit, in Tiles' ($log -match "(?m)^  find 'away after' hits 1 at 1 group 'Tiles'")
  Check 'folding sections: the hit''s group, closed before, is the one opened' ($log -match "(?m)^  layout fold group '' open 'Tiles' ")
  Check '...and the row itself is on the page' ($log -notmatch 'NO ZONE: hozone edit set:set-away')
  Check 'a word no row has: no hit' ($log -match "(?m)^  find 'zzqx' hits 0 at 0 group ''")
  $sb = [regex]::Matches($log, "(?m)^  find 'sidebar' hits (\d+) at (\d+) ")
  Check 'a word several rows have: Enter goes to the next, Shift+Enter back to the one before' ($sb.Count -eq 3 -and [int]$sb[0].Groups[1].Value -ge 2 -and $sb[0].Groups[2].Value -eq '1' -and $sb[1].Groups[2].Value -eq '2' -and $sb[2].Groups[2].Value -eq '1')
  Check 'tabs: the hit''s group is put on the page in place of the one that was there' ($log -match "(?m)^  layout tabs group 'Tiles' " -and $log -match 'box tab Tiles:on')
  Check 'Esc clears the words and leaves Settings open; Esc in the empty box shuts it' ($log -notmatch 'NO ZONE: hozone edit set:find' -and $log -match 'NO ZONE: hozone set-btn save')
  Check '...and the closed panel''s box no longer has the keys' ($log -match '(?m)^selected .*  edit -  zoom')
  Check 'nothing was saved by any of it' ($log -notmatch 'call saveSettings')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}
if (Want 'scrolldrift') {
  '== scrolldrift: scrolled back in a local pane, new output does not move the view (xterm.js keeps it still); at the bottom it follows'
  . (Join-Path $PSScriptRoot 'scroll-drift-lib.ps1')
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $f = Join-Path (New-Temp 'sd') 'scroll-drift.txt'
  [IO.File]::WriteAllText($f, (New-ScrollDriftScript 'click 60 800; wait 1400') + "`r`n")
  $log = Run 'scrolldrift' '' $st $hm -Extra "--do-file `"$f`""
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  foreach ($c in (Get-ScrollDriftChecks ($log -split "`r?`n"))) { Check "scrolldrift: $($c.what)" $c.ok; if (-not $c.ok -and $c.detail) { "    $($c.detail)" } }
}

# ---------------------------------------------------------------- narrowbar: the sidebar's row of icon buttons at any width
if (Want 'narrowbar') {
  '== narrowbar: a narrow sidebar never squeezes the icons: the clock goes, then icons move into a "..." menu (sendmany, moveall, drive, restart, groups, msgs, bars, search); collapse, settings and "..." stay'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  # the tool zones of the last `dump zones` in a log: id -> @(x, w); `zone tool <id> [x,y wxh]`
  $rowOf = {
    param($log)
    $r = [ordered]@{}
    foreach ($m in [regex]::Matches($log, '(?m)^zone tool (\S+) \[(-?[\d.]+),(-?[\d.]+) ([\d.]+)x([\d.]+)\]')) {
      if ($m.Groups[1].Value -in 'search-input', 'search-clear') { continue }
      $r[$m.Groups[1].Value] = @([double]$m.Groups[2].Value, [double]$m.Groups[4].Value)
    }
    $r
  }
  $overlapOf = { param($row) $bad = 0; $v = @($row.GetEnumerator() | Sort-Object { $_.Value[0] }); for ($i = 1; $i -lt $v.Count; $i++) { if ($v[$i].Value[0] -lt $v[$i - 1].Value[0] + $v[$i - 1].Value[1] - 0.01) { $bad++ } }; $bad }
  $smallOf = { param($row) @($row.GetEnumerator() | Where-Object { $_.Key -ne 'collapse' -and $_.Value[1] -lt 26 }).Count }
  $icons = @('search-btn', 'groups-btn', 'msgs-btn', 'bars-btn', 'sendmany-btn', 'moveall-btn', 'drive-btn', 'restart-btn')
  if ($publicEdition) { $icons = @($icons | Where-Object { $_ -ne 'moveall-btn' }) }

  # wide: everything fits at the usual 340px
  $stW = New-Temp 'st'
  $log = Run 'narrowbar-wide' 'click 60 800; wait 1400; dump zones; zone tool restart-btn; wait 400; dump restart; zone tool drive-btn; wait 400; shot narrowbar-wide' $stW $hm -Size '1400x900'
  $row = & $rowOf $log
  Check 'narrowbar wide: the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'narrowbar wide: every button is there (collapse, settings, the icons), the clock in the collapse button' ((@($icons + 'collapse', 'settings-btn' | Where-Object { -not $row.Contains($_) }).Count -eq 0) -and $row['collapse'][1] -gt 40)
  Check 'narrowbar wide: no "..." button' (-not $row.Contains('tools-more'))
  Check 'narrowbar wide: no overlap, no icon under its natural 26px' ((& $overlapOf $row) -eq 0 -and (& $smallOf $row) -eq 0)
  $wideRestart = [regex]::Match($log, '(?m)^call restartWhenQuiet .*$').Value
  $wideDrive = [regex]::Match($log, '(?m)^call setDriver .*$').Value
  Check 'narrowbar wide: the restart and drive icons call the deck (for the menu to match)' ($wideRestart -and $wideDrive)

  # medium: a 300px window (the sidebar is 70 % = 210px): the clock and at least two icons are gone, "..." is there
  foreach ($side in 'left', 'right') {
    $set = if ($side -eq 'right') { "fakeset settings.sidebarSide 'right'; wait 200; " } else { '' }
    $log = Run "narrowbar-medium-$side" ("click 60 800; wait 1400; ${set}dump zones; dump sidebar; shot narrowbar-medium-$side; zone tool tools-more; wait 300; dump ozones; shot narrowbar-medium-$side-menu; " +
      'menu Restart; wait 400; zone tool tools-more; wait 300; menu Who; wait 300; zone tool tools-more; wait 300; menu Move; wait 300; dump note; dump state') $st $hm -Size '300x700'
    $seg = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-narrowbar-medium-' + $side + '.png') + 1))
    $row = & $rowOf $seg
    $hidden = @($icons | Where-Object { -not $row.Contains($_) })
    Check "narrowbar medium ($side): the run ended cleanly" ($log -match '(?m)^exit 0')
    Check "narrowbar medium ($side): the clock is gone (collapse is just its arrow)" ($row.Contains('collapse') -and $row['collapse'][1] -lt 30)
    Check "narrowbar medium ($side): two or more icons are hidden, collapse and settings stay, `"...`" is there" ($hidden.Count -ge 2 -and $row.Contains('settings-btn') -and $row.Contains('tools-more')) "(hidden: $($hidden -join ' '))"
    Check "narrowbar medium ($side): no overlap, every icon at its natural 26px" ((& $overlapOf $row) -eq 0 -and (& $smallOf $row) -eq 0)
    $sw = [double][regex]::Match($log, '(?m)^sidebar width ([\d.]+)').Groups[1].Value
    $far = ($row.GetEnumerator() | ForEach-Object { $_.Value[0] + $_.Value[1] } | Measure-Object -Maximum).Maximum
    $near = ($row.GetEnumerator() | ForEach-Object { $_.Value[0] } | Measure-Object -Minimum).Minimum
    $x0 = if ($side -eq 'right') { 300 - $sw } else { 0 }
    Check "narrowbar medium ($side): the whole row is inside the sidebar" ($near -ge $x0 - 0.01 -and $far -le $x0 + $sw + 0.01)
    $order = @('sendmany-btn', 'moveall-btn', 'drive-btn', 'restart-btn', 'groups-btn', 'msgs-btn', 'bars-btn', 'search-btn') | Where-Object { $_ -in $icons }
    $firstShown = @($order | Where-Object { $row.Contains($_) }); $seenShown = $false; $okOrder = $true
    foreach ($o in $order) { if ($row.Contains($o)) { $seenShown = $true } elseif ($seenShown) { $okOrder = $false } }
    Check "narrowbar medium ($side): icons went in the order sendmany, moveall, drive, restart, groups, msgs, bars, search" $okOrder
    # the menu: one entry per hidden icon, in row order, its tooltip as the label
    $menu = [regex]::Match($log, '(?s)\nctx \[.*?(?=\npanel|\n\w+ \[|\z)').Value
    $labels = @([regex]::Matches($menu, '(?m)^  (.+?) \[-?[\d.]+,-?[\d.]+ [\d.]+x[\d.]+\]') | ForEach-Object { $_.Groups[1].Value })
    if ($side -eq 'right') { [array]::Reverse($hidden) }   # (the mirrored row reads right to left: so does the menu)
    Check "narrowbar medium ($side): the menu has one entry per hidden icon" ($labels.Count -eq $hidden.Count) "($($labels.Count) entries, $($hidden.Count) hidden)"
    $tips = @{ 'sendmany-btn' = '^Send to sessions$'; 'moveall-btn' = '^Move sessions$'; 'drive-btn' = '^Who drives the size$'; 'restart-btn' = '^Restart when quiet$' }
    $okLabels = $labels.Count -eq $hidden.Count; for ($i = 0; $okLabels -and $i -lt $hidden.Count; $i++) { if ($tips.ContainsKey($hidden[$i]) -and $labels[$i] -notmatch $tips[$hidden[$i]]) { $okLabels = $false } }
    Check "narrowbar medium ($side): each entry has its short name (Move sessions, Who drives the size, Restart when quiet), in row order" $okLabels "($($labels -join ' | '))"
    if ($side -eq 'left') {
      $menuRestart = [regex]::Match($log, '(?m)^call restartWhenQuiet .*$').Value
      $menuDrive = [regex]::Match($log, '(?m)^call setDriver .*$').Value
      Check 'narrowbar medium: the restart entry does what the restart icon does' ($menuRestart -and $menuRestart -eq $wideRestart) "(menu '$menuRestart' icon '$wideRestart')"
      Check 'narrowbar medium: the drive entry does what the drive icon does' ($menuDrive -and $menuDrive -eq $wideDrive) "(menu '$menuDrive' icon '$wideDrive')"
      if (-not $publicEdition) { Check 'narrowbar medium: the move-all entry does what the move-all icon does (here: says Claude is switched off)' ($log -match "note 'Moving sessions between accounts is switched off") }
      if ($publicEdition) { Check 'narrowbar medium: move-all is not in this edition: the toast checks are skipped (they need the move-all entry to raise it)' $true }
      else {
        # the toast the move-all entry raised (css #zoom-note), in a 300px window with an 90px main area: whole words, a sane width, inside the window
        $nr = [regex]::Match($log, '(?m)^note rect \[(-?[\d.]+),(-?[\d.]+) ([\d.]+)x([\d.]+)\] window ([\d.]+)x([\d.]+)')
        $nl = @([regex]::Matches($log, "(?m)^note line \d+ '(.*)' ends (\w+)") | ForEach-Object { , @($_.Groups[1].Value, $_.Groups[2].Value) })
        Check 'narrowbar medium: the note was shown and dumped (rect and lines)' ($nr.Success -and $nl.Count -ge 1)
        if ($nr.Success) {
          $nx = [double]$nr.Groups[1].Value; $ny = [double]$nr.Groups[2].Value; $nw = [double]$nr.Groups[3].Value; $nh = [double]$nr.Groups[4].Value; $vw = [double]$nr.Groups[5].Value; $vh = [double]$nr.Groups[6].Value
          Check "narrowbar medium: the note is inside the window ($nx,$ny ${nw}x$nh in ${vw}x$vh)" ($nx -ge 0 -and $ny -ge 0 -and $nx + $nw -le $vw + 0.01 -and $ny + $nh -le $vh + 0.01)
          Check "narrowbar medium: the note is at least min(260, window - 16) wide ($nw)" ($nw -ge [Math]::Min(260, $vw - 16) - 0.01)
          $mid = @($nl | Where-Object { $_[1] -eq 'word' })
          Check 'narrowbar medium: the note wraps only at spaces (no line ends or starts inside a word)' ($mid.Count -eq 0) "($(($nl | ForEach-Object { $_[0] + '/' + $_[1] }) -join ' | '))"
        }
      }
    }
    Check "narrowbar medium ($side): no label is cut or ends in an ellipsis" (@($labels | Where-Object { $_ -match '\u2026' }).Count -eq 0)
    Check "narrowbar medium ($side): scene == whole frame in every shot" (NoMismatch $log)
  }

  # the ORDER they leave in is this PC's own (2026-12-08: "an order of which icons to hide when the pane is made smaller;
  # it doesn't change its order in the pane"): config.json toolHideOrder, words; the rest follow in the default order
  $stO = New-Temp 'st'; [IO.File]::WriteAllText((Join-Path $stO 'config.json'), '{"mode":"local","toolHideOrder":["search","bars","messages"]}')
  $log = Run 'narrowbar-order' 'click 60 800; wait 1400; dump zones; shot narrowbar-order; toolhide restart, nonsense, DRIVE drive; wait 200; dump zones; shot narrowbar-order2' $stO $hm -Size '300x700'
  $seg1 = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-narrowbar-order.png') + 1)); $seg2 = $log.Substring([Math]::Max(0, $log.IndexOf('n-shell-narrowbar-order.png')))
  $row1 = & $rowOf $seg1; $row2 = & $rowOf $seg2
  $hid1 = @($icons | Where-Object { -not $row1.Contains($_) }); $hid2 = @($icons | Where-Object { -not $row2.Contains($_) })
  $want1 = @('search-btn', 'bars-btn', 'msgs-btn', 'sendmany-btn', 'moveall-btn', 'drive-btn', 'restart-btn', 'groups-btn') | Where-Object { $_ -in $icons }
  $want2 = @('restart-btn', 'drive-btn', 'sendmany-btn', 'moveall-btn', 'groups-btn', 'msgs-btn', 'bars-btn', 'search-btn') | Where-Object { $_ -in $icons }
  Check 'narrowbar order: the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'narrowbar order: with search, bars, messages first in config.json those are the first to leave' ($hid1.Count -ge 2 -and (@($hid1 | Sort-Object) -join ' ') -eq (@($want1 | Select-Object -First $hid1.Count | Sort-Object) -join ' ')) "(hidden: $($hid1 -join ' '))"
  $kept1 = @($row1.GetEnumerator() | Where-Object { $_.Key -in $icons } | Sort-Object { $_.Value[0] } | ForEach-Object { $_.Key })
  Check 'narrowbar order: ...and the icons that stay keep their places in the row (the order of leaving is not the order of the row)' ((@($kept1) -join ' ') -eq (@($icons | Where-Object { $_ -in $kept1 }) -join ' ')) "(row: $($kept1 -join ' '))"
  Check 'narrowbar order: a new order is cleaned (unknown words and repeats dropped, any case, the rest in the default order)' ($log -match '(?m)^tool hide order: restart, drive, send, move, groups, messages, bars, search\s*$')
  Check 'narrowbar order: ...and the row follows it at once: restart and drive leave first' ($hid2.Count -ge 2 -and (@($hid2 | Sort-Object) -join ' ') -eq (@($want2 | Select-Object -First $hid2.Count | Sort-Object) -join ' ')) "(hidden: $($hid2 -join ' '))"
  Check 'narrowbar order: no overlap, every icon at its natural 26px' ((& $overlapOf $row1) -eq 0 -and (& $smallOf $row1) -eq 0 -and (& $overlapOf $row2) -eq 0 -and (& $smallOf $row2) -eq 0)
  # Settings -> Tiles: the folding list with up / down buttons (the user's pick of the mockup). This PC's own: not in the payload the deck is sent
  $stS = New-Temp 'st'
  $log = Run 'narrowbar-setting' ('click 60 800; wait 1400; zone tool settings-btn; wait 700; sscroll set-fold set-toolhide; wait 250; ozone set-fold set-toolhide; wait 200; dump ozones; shot narrowbar-setting; ' +
    'ozone set-btn toolhide-up:sendmany-btn; ozone set-btn toolhide-down:search-btn; ' +
    'ozone set-btn toolhide-up:restart-btn; wait 50; ozone set-btn toolhide-up:restart-btn; wait 50; ozone set-btn toolhide-up:restart-btn; wait 50; ozone set-btn toolhide-down:sendmany-btn; wait 100; ' +
    'shot narrowbar-setting-moved; dump settings; ozone set-btn save; wait 600') $stS $hm -Size '1400x900'
  $oz = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-narrowbar-setting.png') + 1))
  Check 'narrowbar order: Settings -> Tiles has the folding list: a row per icon, in the order they leave (the default here)' ($log -match '(?m)^exit 0' -and $log -notmatch 'NO ZONE: ozone set-fold set-toolhide' -and
    ((@([regex]::Matches($oz, '(?m)^  box toolhide-row (\S+)') | ForEach-Object { $_.Groups[1].Value }) -join ' ') -eq 'sendmany-btn moveall-btn drive-btn restart-btn groups-btn msgs-btn bars-btn search-btn'))
  Check 'narrowbar order: the first row has no up, the last no down (nothing to click there)' ($log -match 'NO ZONE: ozone set-btn toolhide-up:sendmany-btn' -and $log -match 'NO ZONE: ozone set-btn toolhide-down:search-btn')
  Check 'narrowbar order: up three times and down once moves the rows one step each' ($log -match '(?m)^tool hide order: restart, move, send, drive, groups, messages, bars, search\s*$')
  Check 'narrowbar order: Save keeps it on this PC' ($log -match '(?m)^tool hide order kept: restart, move, send, drive, groups, messages, bars, search\s*$')
  Check 'narrowbar order: ...and it is not part of what the deck is sent' ($log -match '(?m)^settings payload ' -and $log -notmatch '(?m)^settings payload .*(?i)toolhide')
  $log = Run 'narrowbar-setting-cancel' ('click 60 800; wait 1400; zone tool settings-btn; wait 700; sscroll set-fold set-toolhide; wait 250; ozone set-fold set-toolhide; wait 200; ozone set-btn toolhide-up:search-btn; wait 100; ozone set-btn cancel; wait 300; ' +
    'zone tool settings-btn; wait 700; sscroll set-fold set-toolhide; wait 250; dump ozones; ozone set-btn toolhide-down:search-btn; wait 100') (New-Temp 'st') $hm -Size '1400x900'
  Check 'narrowbar order: closing the panel without Save forgets the move (search is last again: it has no down)' ($log -match '(?m)^exit 0' -and $log -match '(?m)^tool hide order: send, move, drive, restart, groups, messages, search, bars\s*$' -and
    $log -notmatch 'tool hide order kept' -and $log -match 'NO ZONE: ozone set-btn toolhide-down:search-btn')

  # narrowest: the row keeps collapse, settings and "..." and nothing else (the tool row's width set by hand: the sidebar itself stops at 160)
  $log = Run 'narrowbar-narrow' 'click 60 800; wait 1400; toolsw 80; wait 200; dump zones; shot narrowbar-narrow; zone tool tools-more; wait 300; dump ozones; menu New group; wait 300; text nbgroup; key enter; wait 400' $st $hm -Size '1400x900'
  $seg = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-narrowbar-narrow.png') + 1))
  $row = & $rowOf $seg
  Check 'narrowbar narrowest: the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'narrowbar narrowest: only collapse, settings and "..." are left' (($row.Keys -join ',') -match '^(collapse,tools-more,settings-btn|settings-btn,tools-more,collapse)$') "($($row.Keys -join ','))"
  Check 'narrowbar narrowest: no overlap' ((& $overlapOf $row) -eq 0)
  $menu = [regex]::Match($log, '(?s)\nctx \[.*').Value
  Check 'narrowbar narrowest: every icon is in the menu (search, groups + its right-click "New group", msgs, bars, ...)' ((@('Search', 'Groups', 'New group', 'Messages', 'Usage bars', 'Send to sessions', 'Move sessions', 'Who drives the size', 'Restart when quiet') | Where-Object { -not ($publicEdition -and $_ -eq 'Move sessions') } | Where-Object { $menu -notmatch ('(?m)^  ' + [regex]::Escape($_)) }).Count -eq 0)
  Check 'narrowbar narrowest: "New group" does what a right click on the groups icon does (asks for a name, then setGroups)' ($log -match 'call setGroups \[\["nbgroup"\]\]')
  Check 'narrowbar narrowest: scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- send to several sessions (61-sendmany.js; feat/send-many)
# The panel beside move-all: a tick list, quick picks, one action, "Send to N sessions" with a confirm, and the same
# per-tile deck calls the tile's own menu rows make (holdAdd, pauseTile, resumeTile). Four fake Claude / Gemini tiles
# (faketile on tiles that are terminals underneath: the deck refuses their calls, which is how "Sent to X of N" is seen).
if (Want 'sendmany') {
  '== sendmany: the panel, its list and quick picks, the action choice dimming tiles, the confirm, the per-tile calls'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $mk = { param($t, $extra) "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'sm-$t'; faketile status 'idle'; faketile title '$t'; $extra wait 200; " }
  # 2026-12-09: a Gemini tile takes Prepare for compaction and End session too, with its own texts (gemini_prompts.hpp).
  # (the public edition too since 2026-12-16, with neutral ones); $g is how many more sessions each count holds for it
  $g = 1; $pickDelta = ''
  $do = (& $mk 'alpha' '') + (& $mk 'bravo' "faketile status 'asleep'; ") + (& $mk 'charlie' "faketile pause {'state':'paused','kind':'pc'}; ") + "click 60 800; wait 1400; faketile kind 'agy'; faketile title 'delta'; wait 300; " +
    "zone tool sendmany-btn; wait 300; shot shell-sm-open; dump ozones; " +
    "ozone sm-quick none; wait 100; shot shell-sm-none; dump ozones; ozone sm-quick all; wait 100; shot shell-sm-all; dump ozones; " +
    "ozone sm-select action; wait 200; shot shell-sm-menu; dump ozones; menu Pause; wait 200; shot shell-sm-pause; dump ozones; " +
    "ozone sm-select action; wait 200; menu Resume; wait 200; shot shell-sm-resume; dump ozones; " +
    "ozone sm-select action; wait 200; menu A prompt; wait 200; ozone edit sm-text; text hello there; " + $pickDelta + "shot shell-sm-prompt; dump ozones; " +
    "ozone sm-send; wait 150; shot shell-sm-ask; dump ozones; ozone sm-no; wait 100; shot shell-sm-no; dump ozones; ozone sm-send; wait 100; ozone sm-yes; wait 1200; shot shell-sm-sent; dump ozones; " +
    "key esc; wait 200; shot shell-sm-closed; dump ozones; " +
    "zone tool sendmany-btn; wait 300; ozone sm-select action; wait 200; menu Prepare; wait 200; ozone sm-select sub; wait 200; menu Park; wait 200; ozone sm-send; wait 100; ozone sm-yes; wait 1200; shot shell-sm-park; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; ozone sm-select sub; wait 200; menu Continue; wait 200; ozone sm-pick title:alpha; wait 100; ozone sm-send; wait 100; shot shell-sm-cont-ask; dump ozones; ozone sm-yes; wait 1200; shot shell-sm-cont; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; ozone sm-select action; wait 200; menu Pause until restart; wait 200; ozone sm-select sub; wait 200; menu PC restart; wait 200; ozone sm-send; wait 100; ozone sm-yes; wait 1200; shot shell-sm-pr; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; ozone sm-select action; wait 200; menu Resume; wait 200; ozone sm-select sub; wait 200; menu After a PC; wait 200; ozone sm-send; wait 100; ozone sm-yes; wait 1200; shot shell-sm-res; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; ozone sm-select action; wait 200; menu End session; wait 200; shot shell-sm-end; dump ozones; ozone sm-send; wait 100; shot shell-sm-end-ask; dump ozones; ozone sm-yes; wait 1200; shot shell-sm-end-sent; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; ozone sm-quick paused; wait 150; shot shell-sm-paused; dump ozones; ozone sm-quick acct:g:; wait 150; shot shell-sm-gem; dump ozones; " +
    "key esc; wait 200; zone tool sendmany-btn; wait 300; zone tool sendmany-btn; wait 200; shot shell-sm-toggled; dump ozones"
  $log = Run 'sendmany' $do $st $hm '' -Size '1400x900'
  $cut = { param($a, $b) $i = $log.IndexOf("n-shell-sm-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-sm-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $head = { param($t) [regex]::Match($t, "(?m)^sendmany .*$").Value }
  $ticked = { param($t) $m = [regex]::Match((& $head $t), ' ticked (\d+) '); if ($m.Success) { [int]$m.Groups[1].Value } else { -1 } }
  $offs = { param($t) @([regex]::Matches($t, "(?m)^  row \S+ off '[^']*?(\w+)' why '([^']*)'") | ForEach-Object { $_.Groups[1].Value + ':' + $_.Groups[2].Value }) }
  $idOf = { param($t, $name) [regex]::Match($t, "(?m)^  row (\S+) \w+ '[^']*$name'").Groups[1].Value }
  $calls = { param($fn) @([regex]::Matches($log, "(?m)^call $fn \[""(\S+?)"",(\{.*\})\]") | ForEach-Object { [pscustomobject]@{ Id = $_.Groups[1].Value; Json = $_.Groups[2].Value } }) }
  $open = $log.Substring(0, [Math]::Max(0, $log.IndexOf('n-shell-sm-none.png')))
  $o = & $cut 'open' 'none'; $n = & $cut 'none' 'all'; $a = & $cut 'all' 'menu'; $mn = & $cut 'menu' 'pause'; $p = & $cut 'pause' 'resume'; $r = & $cut 'resume' 'prompt'; $pr = & $cut 'prompt' 'ask'
  $ask = & $cut 'ask' 'no'; $no = & $cut 'no' 'sent'; $sent = & $cut 'sent' 'closed'; $cl = & $cut 'closed' 'park'; $park = & $cut 'park' 'cont-ask'; $ca = & $cut 'cont-ask' 'cont'; $co = & $cut 'cont' 'pr'
  $pru = & $cut 'pr' 'res'; $res = & $cut 'res' 'end'; $en = & $cut 'end' 'end-ask'; $ea = & $cut 'end-ask' 'end-sent'; $tg = & $cut 'toggled' ''; $pa = & $cut 'paused' 'gem'; $ge = & $cut 'gem' 'toggled'
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'the sidebar button opens the panel: Prepare for compaction, every session that can take it ticked (the Gemini one too, but in the public edition), "Send to N sessions"' ((& $head $o) -match "action compact sub continue ticked $(3 + $g) canSend 1 send 'Send to $(3 + $g) sessions'")
  Check 'the list: the three Claude sessions and the Gemini one, with the account label and title' ((@([regex]::Matches($o, '(?m)^  row ')).Count -eq 4) -and $o -match "alpha'" -and $o -match "delta'")
  Check 'compaction: the Gemini session can take it with its own texts' (((& $offs $o) -join ',') -notmatch 'delta:')
  Check 'None: nothing ticked, Send disabled ("Send to 0 sessions", no send zone)' ((& $ticked $n) -eq 0 -and (& $head $n) -match 'canSend 0' -and (& $head $n) -match 'Send to 0 sessions' -and $n -notmatch '(?m)^  sm-send ')
  Check 'All: every tile that can act is ticked again' ((& $ticked $a) -eq (3 + $g))
  Check 'the quick picks: All, None and one per account are zones' ($o -match '(?m)^  sm-quick all ' -and $o -match '(?m)^  sm-quick none ' -and $o -match '(?m)^  sm-quick acct:')
  Check 'the action select lists the six choices (End session beside Prepare for compaction, 2026-12-08)' (($mn -match '(?s)Prepare for compaction.*End session.*Pause.*Pause until restart.*Resume.*A prompt of my own'))
  # (2026-12-08: Pause, Pause until restart and Resume reach a Gemini tile; compaction and End session stay Claude's)
  Check 'Pause dims the asleep and the paused tile (with reasons) and unticks them; the Gemini tile can take it like a Claude one (no reason against it; ticked where "All" under compaction took it)' (((& $offs $p) -join ',') -match 'bravo:asleep or off' -and ((& $offs $p) -join ',') -match 'charlie:already paused' -and ((& $offs $p) -join ',') -notmatch 'delta:' -and $p -match "(?m)^  row \S+ on 'gm  delta'\s*$" -and (& $ticked $p) -eq (1 + $g))
  Check 'Resume: every one can take it, the paused one and the Gemini tile too (no row has a reason against it)' ((& $ticked $r) -eq (3 + $g) -and @(& $offs $r).Count -eq 0)
  Check 'a prompt of my own: every tile can take it, the Gemini one is ticked by hand: "Send to 4 sessions"' ((& $ticked $pr) -eq 4 -and @(& $offs $pr).Count -eq 0)
  Check 'Send asks once in the panel: "Send your prompt to 4 sessions?" with Yes / No, and no call is made yet' ((& $head $ask) -match "asking 1 'Send your prompt to 4 sessions\? '" -and $ask -match '(?m)^  sm-yes ' -and $ask -match '(?m)^  sm-no ' -and $ask -notmatch 'call holdAdd')
  Check 'No: the question goes, the panel stays' ((& $head $no) -match 'asking 0')
  $hold = @(& $calls 'holdAdd')
  $hello = @($hold | Where-Object { $_.Json -match '"text":"hello there"' })
  Check 'Yes: one holdAdd (next, the text) per ticked session, four of them, each its own tile' ($hello.Count -eq 4 -and (@($hello | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -eq 4))
  $h = & $head $sent
  Check 'after the sends the panel closes, or says "Sent to X of 4" and shows each refusal' (($h -eq '') -or ($h -match "status 'Sent to \d+ of 4\.'" -and $sent -match "refused '"))
  Check 'Esc closes the panel' ((& $head $cl) -eq '')
  $park3 = @($hold | Where-Object { $_.Json -match '/prep-compact park"' })
  Check 'Park: a holdAdd of the skill with that variant per ticked session (the deck refuses the rest for a fake tile)' ($park3.Count -eq 3 -and (@($park3 | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -eq 3))
  $alpha = & $idOf $ca 'alpha'
  $cont = @($hold | Where-Object { $_.Json -match '/prep-compact continue"' })
  Check 'Continue with alpha unticked: the others are asked ("Send Prepare for compaction: Continue to N sessions?")' ((& $head $ca) -match "'Send Prepare for compaction: Continue to $(2 + $g) sessions\? '")
  Check '... and nothing at all is sent to the unticked session' ($cont.Count -eq 2 -and $alpha -and (@($cont | Where-Object { $_.Id -eq $alpha }).Count -eq 0))
  if ($true) {   # both editions: their texts start the same way
    $gpark = @($hold | Where-Object { $_.Json -match '"kind":"next","text":"PREPARE FOR COMPACTION \(park\): ' }); $gcont = @($hold | Where-Object { $_.Json -match '"kind":"next","text":"PREPARE FOR COMPACTION \(continue\): ' })
    Check 'the Gemini session gets its OWN text for Park and for Continue, held for its next turn (never the slash command)' ($gpark.Count -eq 1 -and $gcont.Count -eq 1 -and $gpark[0].Id -eq $gcont[0].Id -and (@($park3 + $cont | Where-Object { $_.Id -eq $gpark[0].Id }).Count -eq 0))
  }
  $pt = @(& $calls 'pauseTile')
  Check 'Pause until restart / PC restart: pauseTile {untilRestart, kind pc} for the two that can take it (a Claude session and the Gemini tile)' ($pt.Count -eq 2 -and (@($pt | Where-Object { $_.Json -match 'untilRestart' -and $_.Json -match '"kind":"pc"' }).Count -eq 2) -and (@($pt | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -eq 2))
  $rt = @(& $calls 'resumeTile')
  Check 'Resume / After a PC restart: resumeTile {kind pc} per ticked session (four, the Gemini tile among them)' ($rt.Count -eq 4 -and (@($rt | Where-Object { $_.Json -match '"kind":"pc"' }).Count -eq 4))
  Check 'End session: every session that can take it ticked (the Gemini one too), and no sub-choice to pick' ((& $head $en) -match "action end sub  ticked $(3 + $g) " -and ((& $offs $en) -join ',') -notmatch 'delta:' -and $en -notmatch '(?m)^  sm-select sub ' -and $en -match '(?m)^  sm-select action ')
  Check '...Send asks once: "Send End session to N sessions?"' ((& $head $ea) -match "asking 1 'Send End session to $(3 + $g) sessions\? '")
  $es = @($hold | Where-Object { $_.Json -eq '{"kind":"next","text":"/end-session"}' })
  Check '...Yes: one holdAdd per ticked session, /end-session at its next turn, each its own tile' ($es.Count -eq 3 -and (@($es | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -eq 3))
  if ($true) { Check '...and the Gemini session its OWN End session text, one prompt' (@($hold | Where-Object { $_.Json -match '"kind":"next","text":"END SESSION \(fast close\): ' }).Count -eq 1) }
  # the quick picks of 2026-12-08: "Paused" (the paused sessions, with Resume chosen) and one per Gemini account
  Check 'the quick picks: Paused is offered while a session is paused, and the Gemini account has its pick beside the Claude ones' ($o -match '(?m)^  sm-quick paused ' -and $o -match '(?m)^  sm-quick acct:g: ')
  Check 'Paused: the action becomes Resume and only the paused session is ticked' ((& $head $pa) -match 'action resume ' -and (& $ticked $pa) -eq 1)
  Check 'the Gemini account''s pick: only the Gemini tile is ticked' ((& $ticked $ge) -eq 1 -and (& $head $ge) -match 'action resume ')
  Check 'the button toggles the panel shut' ((& $head $tg) -eq '')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- the busy sessions (2026-12-08): the panel's mark and its Busy pick, the restart strip's "Pause these..."
if (Want 'pausebusy') {
  '== pausebusy: the panel says what keeps a session active and picks those; the restart strip opens it on Pause until restart with them ticked'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $mk = { param($t) "click 60 800; wait 1400; faketile kind 'claude'; faketile sessionId 'pb-$t'; faketile status 'idle'; faketile title '$t'; wait 200; " }
  # the strip's rows as the deck sends them (meta.restart.blockers): two for alpha, one for charlie, none for bravo
  $rows = "[{'id':'`$tile(alpha)','title':'alpha','reason':'mid-turn (3m)'},{'id':'`$tile(alpha)','title':'alpha','reason':'background shell: a watch'},{'id':'`$tile(charlie)','title':'charlie','reason':'recurring cron: a heartbeat'}]"
  $do = (& $mk 'alpha') + (& $mk 'bravo') + (& $mk 'charlie') +
    "fakeset restart {'armed':false,'why':null,'blockers':$rows,'shells':0,'update':null}; wait 300; shot shell-pb-quiet; dump zones; " +
    "zone tool sendmany-btn; wait 300; shot shell-pb-open; dump ozones; ozone sm-quick busy; wait 100; shot shell-pb-busy; dump ozones; key esc; wait 200; " +
    "fakeset restart {'armed':true,'why':'manual','blockers':$rows,'shells':0,'update':null}; wait 300; shot shell-pb-strip; dump zones; dump restart; " +
    "zone restart pause; wait 300; shot shell-pb-paused; dump ozones; shot shell-pb-presend; ozone sm-send; wait 100; ozone sm-yes; wait 1200; shot shell-pb-sent; dump ozones"
  $log = Run 'pausebusy' $do $st $hm '' -Size '1400x900'
  $cut = { param($a, $b) $i = $log.IndexOf("n-shell-pb-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-pb-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $head = { param($t) [regex]::Match($t, "(?m)^sendmany .*$").Value }
  $on = { param($t) @([regex]::Matches($t, "(?m)^  row \S+ on '[^']*?(\w+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object) -join ',' }
  $busy = { param($t) @([regex]::Matches($t, "(?m)^  row \S+ \w+ '[^']*?(\w+)'(?: why '[^']*')? busy '([^']*)'") | ForEach-Object { $_.Groups[1].Value + '=' + $_.Groups[2].Value } | Sort-Object) -join '|' }
  $q = & $cut 'quiet' 'open'; $o = & $cut 'open' 'busy'; $b = & $cut 'busy' 'strip'; $s = & $cut 'strip' 'paused'; $p = & $cut 'paused' 'presend'
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'not armed: the strip has no "Pause these..." button' ($q -notmatch '(?m)^zone restart pause ')
  # the deck's own window says nothing about whose restart it is (a remote desk does: remote-view.ps1 restartpc)
  Check 'the deck''s own window: no line about whose restart it is, the confirm button as it was' ($log -match "(?m)^restart words where '' stop 'Stop 3 and restart' self ''")
  Check 'the panel: a row says what keeps its session active (the strip''s reason, "+1 more"); a quiet one says nothing' ((& $busy $o) -eq 'alpha=mid-turn (3m)  +1 more|charlie=recurring cron: a heartbeat')
  Check 'the quick picks have Busy' ($o -match '(?m)^  sm-quick busy ')
  Check 'Busy ticks just the active ones (alpha, charlie)' ((& $on $b) -eq 'alpha,charlie')
  Check 'armed with rows: the strip has "Pause these..."' ($s -match '(?m)^zone restart pause ')
  Check 'it opens the panel on Pause until restart with the strip''s sessions ticked: "Send to 2 sessions"' ((& $head $p) -match 'action pauseRestart sub \S+ ticked 2 canSend 1 send .Send to 2 sessions.' -and (& $on $p) -eq 'alpha,charlie')
  Check 'nothing was sent by the button itself' ($p -notmatch '(?m)^call pauseTile')
  $pt = @([regex]::Matches($log, "(?m)^call pauseTile \[""(\S+?)"",(\{.*\})\]") | ForEach-Object { [pscustomobject]@{ Id = $_.Groups[1].Value; Json = $_.Groups[2].Value } })
  Check 'Send + Yes: pauseTile {untilRestart} for those two sessions, each its own' ($pt.Count -eq 2 -and (@($pt | Where-Object { $_.Json -match '"untilRestart":true' }).Count -eq 2) -and (@($pt | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -eq 2))
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- the native deck's gaps against the Electron one (release 41,
# parity rows A2-A5): Settings "Away after"; the titles of the tile menu's rows, the state line and the pause mark. (A1 is
# in onedeck, A6 in windows; A7 in remote-view.ps1 paste.) The tile is a terminal underneath, read as a Claude, Gemini or
# Codex tile (faketile); `dump menutips` asks the same function a rest of the pointer asks (ctxTipOf).
if (Want 'gaps') {
  '== gaps: Away after; what the tile menu''s rows, the state line and the pause mark say on a rest'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $do = "click 60 800; wait 1400; faketile kind 'claude'; faketile account 'claude'; faketile sessionId 'gp-s1'; faketile status 'idle'; " +
    "faketile state {'text':'Pick the blue one or the green one','from':'latest','needsYou':true}; faketile pause {'state':'paused','kind':'pc','by':'deck','want':false,'untilRestart':false}; " +
    "faketile links [{'id':'L7','other':'nobody','channel':'deck','by':'me','otherTitle':'the other one'}]; wait 300; shot shell-gaps-tile; dump tips; " +
    "rzone tile sel; wait 150; shot shell-gaps-menu; dump menutips; menu Model; wait 150; dump menutips; key esc; wait 80; key esc; wait 80; " +
    "faketile state {'text':'the build is green','from':'recap'}; faketile pause {'state':'resuming','kind':'pc','by':'deck'}; wait 200; shot shell-gaps-b; dump tips; " +
    "faketile pause {'state':'paused','kind':'wifi','by':'prompt'}; wait 200; shot shell-gaps-c; dump tips; " +
    "faketile pause {'state':'paused','kind':'account','by':'resume'}; wait 200; shot shell-gaps-d; dump tips; " +
    "faketile kind 'agy'; faketile pause null; faketile links null; wait 300; rzone tile sel; wait 150; menu Model; wait 150; shot shell-gaps-agy; dump menutips; key esc; wait 80; key esc; wait 80; " +
    "rzone tile sel; wait 150; menu Remote control; wait 150; dump menutips; key esc; wait 80; key esc; wait 80; " +
    "faketile kind 'codex'; wait 300; rzone tile sel; wait 150; shot shell-gaps-codex; dump menutips; menu Model; wait 150; dump menutips; key esc; wait 80; key esc; wait 80"
  $log = Run 'gaps' $do $st $hm
  $seg = { param($a, $b) $i = $log.IndexOf("n-shell-gaps-$a.png"); $j = if ($b) { $log.IndexOf("n-shell-gaps-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $t0 = & $seg 'tile' 'menu'; $m0 = & $seg 'menu' 'b'; $tb = & $seg 'b' 'c'; $tc = & $seg 'c' 'd'; $td = & $seg 'd' 'agy'; $ag = & $seg 'agy' 'codex'; $cx = & $seg 'codex' ''
  $mnote = 'takes effect after a restart of this tile; the first answer re-reads its context \(at its next idle, never mid-turn\)'
  Check 'the run ended cleanly, every menu row found' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO MENU ROW|BAD FAKETILE'))
  Check 'A4: the state line says what it is and the line in full ("Needs you: ...")' ($t0 -match "(?m)^tip tile \S+ 'Needs you: Pick the blue one or the green one'")
  Check 'A4: ...a recap reads "Recap: ..."' ($tb -match "(?m)^tip tile \S+ 'Recap: the build is green'")
  Check 'A5: the pause mark: "paused by the deck for a PC restart; the mark goes with the next prompt it gets (RESUME or any other)"' ($t0 -match "(?m)^tip tile \S+ 'paused by the deck for a PC restart; the mark goes with the next prompt it gets \(RESUME or any other\)'")
  Check 'A5: ...resuming: "the deck typed RESUME; plain again once that turn ends"' ($tb -match "(?m)^tip tile \S+ 'the deck typed RESUME; plain again once that turn ends'")
  Check 'A5: ...a PAUSE prompt pasted: "a PAUSE prompt was sent to this session; ..."' ($tc -match "(?m)^tip tile \S+ 'a PAUSE prompt was sent to this session; the mark goes with the next prompt")
  Check 'A5: ...Resume picked on a tile not paused: "Resume picked (not paused): the RESUME for an account switch goes when its turn ends"' ($td -match "(?m)^tip tile \S+ 'Resume picked \(not paused\): the RESUME for an account switch goes when its turn ends'")
  Check 'A3: End session on a Claude tile: "The fast close (the end-session skill): ..."' ($m0 -match "(?m)^menutip 0 'End session' 'The fast close \(the end-session skill\): one pass to land what would otherwise be lost, then a short reply so you can close the tile'")
  Check 'A3: a connection''s Disconnect row: "link L7, through the deck, this session opened it"' ($m0 -match "(?m)^menutip 0 'Disconnect the other one' 'link L7, through the deck, this session opened it'")
  Check 'A3: Model and Effort, and every row of the Model submenu: the note (35-groups.js MODEL_NOTE)' (($m0 -match "(?m)^menutip 0 'Model' '$mnote'") -and ($m0 -match "(?m)^menutip 0 'Effort' '$mnote'") -and ($m0 -match "(?m)^menutip 1 'Account default' '$mnote'") -and ($m0 -match "(?m)^menutip 1 'Opus 5\.5[^']*' '$mnote'"))
  Check 'A3: rows with nothing to explain carry no title (Rename, Pin)' (($m0 -match "(?m)^menutip 0 'Rename' ''") -and ($m0 -match "(?m)^menutip 0 'Pin' ''"))
  Check 'A3: a Gemini tile''s Model rows: "its conversation resumed"; Other...: the agy models line' (($ag -match "(?m)^menutip 1 'agy's default' 'takes effect after a restart of this tile, its conversation resumed \(at its next idle, never mid-turn\)'") -and ($ag -match "(?m)^menutip 1 'Other[^']*' 'An id as ``agy models`` prints it, for a model this list does not have yet'"))
  Check 'A3: its Remote control rows: the note and Google''s limit' ($ag -match "(?m)^menutip 1 'On for this tile' 'takes effect after a restart of this tile, its conversation resumed \(at its next idle, never mid-turn\)\. Google allows about ten remote-control links on an account\.'")
  Check 'A3: a Codex tile: End session in neutral words (no skill named), its Model rows "its session resumed"' (($cx -match "(?m)^menutip 0 'End session' 'The fast close: one pass to land") -and ($cx -match "(?m)^menutip 1 'Codex's default' 'takes effect after a restart of this tile, its session resumed \(at its next idle, never mid-turn\)'"))

  # A2: Settings > Tiles "Away after" (index.html #set-away, 50-settings.js awayMinutes): 30 by default, saved as typed
  $st = New-Temp 'st'
  $log = Run 'gaps-away' ("click 60 800; wait 1400; zone tool settings-btn; wait 700; sscroll edit set:set-away; wait 200; shot shell-gaps-away; dump ozones; " +
    "ozone edit set:set-away; key ctrl+a; text 12; wait 100; dump settings; ozone set-btn cancel; wait 200; call saveSettings [{'awayMinutes':'12'}]; wait 600; " +
    "zone tool settings-btn; wait 700; sscroll edit set:set-away; wait 200; dump ozones") $st $hm
  $sj = Get-Content (Join-Path $st 'local\settings.json') -Raw -ErrorAction SilentlyContinue
  Check 'A2: the run ended cleanly, the field found' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO SETTING|NO ZONE'))
  Check 'A2: "Away after" shows 30 minutes by default' ($log -match "(?m)^  edit set-away '30'")
  Check 'A2: what is typed is what Save sends (awayMinutes)' ($log -match '(?m)^settings payload .*"awayMinutes":"12"')
  Check 'A2: the deck keeps it (settings.json) and the panel shows it next time' (($sj -match '"awayMinutes":\s*12') -and ($log -match "(?m)^  edit set-away '12'"))
  # the note "think about compacting" (core compactNudgeTick, 2026-12-23): its size in Settings > Tiles, 0 = never, saved as typed
  $st2 = New-Temp 'st'
  $log2 = Run 'gaps-nudge' ("click 60 800; wait 1400; zone tool settings-btn; wait 700; sscroll edit set:set-compact-nudge; wait 200; shot shell-gaps-nudge; dump ozones; " +
    "ozone edit set:set-compact-nudge; key ctrl+a; text 400; wait 100; dump settings; ozone set-btn cancel; wait 200; call saveSettings [{'compactNudgeK':'400'}]; wait 600; " +
    "zone tool settings-btn; wait 700; sscroll edit set:set-compact-nudge; wait 200; dump ozones; ozone set-btn cancel; wait 200; call saveSettings [{'compactNudgeK':'7'}]; wait 600") $st2 $hm
  $sj2 = Get-Content (Join-Path $st2 'local\settings.json') -Raw -ErrorAction SilentlyContinue
  Check 'compact note: the run ended cleanly, the field found' (($log2 -match '(?m)^exit 0') -and ($log2 -notmatch 'NO SETTING|NO ZONE'))
  Check 'compact note: "think about compacting past" shows 0 (never) by default' ($log2 -match "(?m)^  edit set-compact-nudge '0'")
  Check 'compact note: what is typed is what Save sends (compactNudgeK)' ($log2 -match '(?m)^settings payload .*"compactNudgeK":"400"')
  Check 'compact note: the panel shows the kept size next time' ($log2 -match "(?m)^  edit set-compact-nudge '400'")
  Check 'compact note: a size under 20 thousand is kept as 20 (settings.json)' ($sj2 -match '"compactNudgeK":\s*20\b')
  # the number people see (the repo's VERSION, release 41 = 0.9.0) and the build, Settings' last line
  $ver = ([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()
  Check "Settings ends with `"$($DeckEdition.Product) $ver, build <date>-<commit>`" (the repo's VERSION; the build of this exe)" ($log -match ("(?m)^  about '" + [regex]::Escape("$($DeckEdition.Product) $ver") + ", build \d{8}-[0-9a-f]{7}'"))

  # D2: a cloud pane off the screen is closed after 15 minutes, as Electron's (48-cloud.js CLOUD_IDLE_DROP_MS), not 2: a rebuild
  # loses a half-typed prompt. The tile read as a cloud tile (no web view in a --shot run: the pane is kept all the same)
  $st = New-Temp 'st'
  $log = Run 'gaps-cloud' ("click 60 800; wait 1400; faketile kind 'cloud'; faketile account 'claude'; faketile cloudUrl 'https://claude.ai/code/session_gaps'; faketile cloudId 'c-gaps'; faketile title 'cloudone'; wait 400; cloud dump; " +
    "click 60 800; wait 1400; cloud dump; cloud age title:cloudone 180000; wait 600; cloud dump; cloud age title:cloudone 600000; wait 600; cloud dump; cloud age title:cloudone 180000; wait 600; cloud dump") $st $hm
  $closed = [regex]::Matches($log, '(?m)^cloud pane closed \(off screen (\d+) s\)')
  Check 'D2: the run ended cleanly' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO MENU ROW|BAD FAKETILE'))
  Check 'D2: off screen for 3 and then 13 minutes: the pane is kept (it was closed after 2)' ($closed.Count -le 1 -and ($closed.Count -eq 0 -or [int]$closed[0].Groups[1].Value -ge 900))
  Check 'D2: past 15 minutes it is closed' ($closed.Count -eq 1 -and [int]$closed[0].Groups[1].Value -ge 900) "($($closed.Count) closes)"
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- the keyboard through a panel (parity row A9; ui.hpp KeyFocus):
# Tab / Shift+Tab from control to control, Space on a tick box or a button, the arrows on a closed list, Alt+Down opens it;
# the ring only after a key. Settings (one that scrolls), Send to several, the special-prompt form. (Move every session
# cannot open in a test deck: the Claude launch is off there.)
if (Want 'keynav') {
  '== keynav: Settings, Send to several and the special-prompt form by keyboard'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $kn = { param($l) [regex]::Matches($l, "(?m)^keynav panel '(\w*)' focus (.+?) ring (\d) pending (-?\d+) edit (.*)$") }
  $log = Run 'keynav' ("click 60 800; wait 1400; zone tool settings-btn; wait 700; sscroll edit set:set-away; wait 200; " +
    "ozone edit set:set-away; wait 50; dump keynav; key tab; wait 50; shot shell-keynav-a; dump keynav; key tab; wait 50; dump keynav; " +
    "key tab; wait 50; dump keynav; dump ozones; key space; wait 50; dump ozones; shot shell-keynav-b; " +
    "key shift+tab; key shift+tab; key shift+tab; key shift+tab; wait 50; dump keynav; dump ozones; key down; wait 50; dump ozones; " +
    "key alt+down; wait 100; shot shell-keynav-c; dump ozones; key esc; wait 50; dump keynav; text x; wait 50; dump ozones") $st $hm
  $k = & $kn $log
  Check 'the run ended cleanly, every zone found' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO ZONE|NO SETTING'))
  Check 'a click in "Away after": that box has the keys, no ring (a click is not :focus-visible)' ($k.Count -ge 1 -and $k[0].Groups[1].Value -eq 'settings' -and $k[0].Groups[2].Value -eq 'edit set:set-away' -and $k[0].Groups[3].Value -eq '0')
  Check 'Tab: the next box (Preview lines, normal), its text selected, the ring on' ($k.Count -ge 2 -and $k[1].Groups[2].Value -eq 'edit set:set-msg-normal' -and $k[1].Groups[3].Value -eq '1' -and $k[1].Groups[5].Value -eq "'3' sel 0-1")
  Check 'Tab: the box beside it (wide), then the tick box under them' ($k.Count -ge 4 -and $k[2].Groups[2].Value -eq 'edit set:set-msg-wide' -and $k[3].Groups[2].Value -eq 'set-check set-state-line' -and $k[3].Groups[5].Value -eq '-')
  $i1 = $log.IndexOf('n-shell-keynav-b.png')
  Check 'Space ticks it (and Tab typed nothing into a box)' ($i1 -gt 0 -and $log.Substring(0, $i1) -match '(?m)^  check set-state-line 0' -and $log.Substring($i1) -match '(?m)^  check set-state-line 1' -and $log -match "(?m)^  edit set-msg-wide '10'")
  Check 'Shift+Tab four times: back over the two boxes and Away after to "Size is driven by"' ($k.Count -ge 5 -and $k[4].Groups[2].Value -eq 'set-select set-driver')
  $i2 = $log.IndexOf('n-shell-keynav-c.png')
  Check 'Down on the closed list: the next value, the list never shown' (($log -match '(?m)^  select set-driver auto') -and ($log -match '(?s)keynav set-driver stepped to row \d[^\n]*\n.*?\n  select set-driver (phone|office)'))
  Check 'Alt+Down opens it, its current value lit' ($i2 -gt 0 -and $log.Substring($i2) -match '(?m)^  [^\r\n]*\[x\] \(lit\)')
  Check 'Esc shuts the list only: the panel and the focus stay' ($k.Count -ge 6 -and $k[5].Groups[1].Value -eq 'settings' -and $k[5].Groups[2].Value -eq 'set-select set-driver')
  Check 'a letter on a focused list types nothing anywhere' ($log -notmatch "(?m)^  edit set-\S+ '[^']*x'")

  # Settings scrolls under the walk: forty Tabs from the top; every control once, in order, the panel scrolled, the focus in view
  $log = Run 'keynav-scroll' ("click 60 800; wait 1400; zone tool settings-btn; wait 700; " + ((1..40 | ForEach-Object { 'key tab; wait 30' }) -join '; ') + "; wait 100; shot shell-keynav-scroll; dump keynav; dump ozones") $st $hm -Size '1400x420'
  $seq = @([regex]::Matches($log, '(?m)^keynav settings -> (.+)$') | ForEach-Object { $_.Groups[1].Value.Trim() })
  $sc = [regex]::Match($log, '(?m)^settings \[([\d.]+),([\d.]+) ([\d.]+)x([\d.]+)\] content [\d.]+ scroll ([\d.]+)')
  $fo = [regex]::Match($log, '(?m)^  order .* \[(-?\d+),(-?\d+) (\d+)x(\d+)\] \(focus\)')
  Check 'scroll: forty Tabs, forty controls, none twice' ($seq.Count -eq 40 -and @($seq | Select-Object -Unique).Count -eq 40) "($($seq.Count) steps, $(@($seq | Select-Object -Unique).Count) different)"
  Check 'scroll: the panel scrolled down to them' ($sc.Success -and [double]$sc.Groups[5].Value -gt 0)
  Check 'scroll: the focused control is in the panel''s view' ($sc.Success -and $fo.Success -and [double]$fo.Groups[2].Value -ge ([double]$sc.Groups[2].Value + 39) -and ([double]$fo.Groups[2].Value + [double]$fo.Groups[4].Value) -le ([double]$sc.Groups[2].Value + [double]$sc.Groups[4].Value + 1))

  # Send to several (a tile read as a Claude session, so the list has a row): Tab goes through the panel's controls in its
  # order, round to the first; Down / Alt+Down / Esc on the action list; Space on a row ticks it, on None unticks all
  $log = Run 'keynav-sm' ("click 60 800; wait 1400; faketile kind 'claude'; faketile account 'claude'; faketile status 'idle'; wait 300; zone tool sendmany-btn; wait 400; dump keynav; " +
    ((1..9 | ForEach-Object { 'key tab; wait 30; dump keynav' }) -join '; ') + "; " +
    "keyfocus sm-select action; key down; wait 50; dump ozones; key alt+down; wait 100; shot shell-keynav-sm; dump ozones; key esc; wait 50; dump keynav; " +
    "keyfocus sm-pick sel; key space; wait 50; dump ozones; key space; wait 50; dump ozones; keyfocus sm-quick none; key space; wait 50; dump ozones") $st $hm
  $k = & $kn $log
  $ord = @([regex]::Matches(($log.Substring(0, [Math]::Max(0, $log.IndexOf('keynav sendmany ->')))), '(?m)^  order (.+?) (?:edit|check|select|button) \[') | ForEach-Object { $_.Groups[1].Value.Trim() })
  $went = @([regex]::Matches($log, '(?m)^keynav sendmany -> (.+)$') | ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -First 9)
  $want = @(for ($i = 0; $i -lt 9; $i++) { if ($ord.Count) { $ord[$i % $ord.Count] } })
  Check 'sendmany: the run ended cleanly, every control found' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO KEYFOCUS|BAD FAKETILE'))
  Check 'sendmany: Tab walks the panel''s controls in reading order (quick picks, the row, the two lists), round to the first' ($ord.Count -ge 5 -and (($went -join ',') -eq ($want -join ',')) -and @($ord -match '^sm-pick ').Count -eq 1 -and ($ord -contains 'sm-select action')) "(order: $($ord -join ', ') | went: $($went -join ', '))"
  $smLines = @([regex]::Matches($log, '(?m)^sendmany \[[^\]]*\] action (\S+) sub \S* ticked (\d+) ') | ForEach-Object { [pscustomobject]@{ Action = $_.Groups[1].Value; Ticked = [int]$_.Groups[2].Value } })
  Check 'sendmany: Down steps the action (Prepare for compaction -> End session)' ($smLines.Count -ge 1 -and $smLines[0].Action -eq 'end')
  Check 'sendmany: Alt+Down opens the list, End session lit' ($log -match '(?m)^  End session \[x\] \(lit\)')
  Check 'sendmany: Esc shuts the list, the focus stays on it' ($k.Count -ge 1 -and $k[$k.Count - 1].Groups[2].Value -eq 'sm-select action')
  $n = $smLines.Count
  Check 'sendmany: Space on the row unticks it and ticks it again; Space on None unticks all' ($n -ge 4 -and $smLines[$n - 4].Ticked -eq 1 -and $smLines[$n - 3].Ticked -eq 0 -and $smLines[$n - 2].Ticked -eq 1 -and $smLines[$n - 1].Ticked -eq 0)

  # the special-prompt form: from its text box to add / cancel, round to the kinds; Space picks a kind
  $log = Run 'keynav-hold' ("click 60 800; wait 1400; faketile kind 'claude'; faketile account 'claude'; faketile status 'idle'; wait 200; rzone tile sel; menu Special prompt; wait 200; dump keynav; " +
    "key tab; wait 30; dump keynav; key tab; wait 30; dump keynav; key tab; wait 30; dump keynav; key tab; wait 30; shot shell-keynav-hold-kinds; dump keynav; key space; wait 50; dump ozones; key shift+tab; wait 30; dump keynav") $st $hm
  $k = & $kn $log
  Check 'hold: the run ended cleanly, the form open with its text box focused' (($log -match '(?m)^exit 0') -and $k.Count -ge 1 -and $k[0].Groups[1].Value -eq 'hold' -and $k[0].Groups[5].Value -eq "'' sel 0-0")
  Check 'hold: Tab leaves the text box (no tab typed) for add, then cancel' ($k.Count -ge 3 -and $k[1].Groups[2].Value -match '^hold \S+ \(add\)$' -and $k[2].Groups[2].Value -match '^hold \S+ \(cancel\)$' -and $k[1].Groups[5].Value -eq '-')
  Check 'hold: round to the first kind (Next turn), then As if typed' ($k.Count -ge 5 -and $k[3].Groups[2].Value -match '^hold \S+ \(kind:next\)$' -and $k[4].Groups[2].Value -match '^hold \S+ \(kind:typed\)$')
  Check 'hold: Space picks the kind' ($log -match '(?m)hold form typed ')
  Check 'hold: Shift+Tab goes back' ($k.Count -ge 6 -and $k[5].Groups[2].Value -match '^hold \S+ \(kind:next\)$')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- undo / redo in the text boxes (parity row A11; edit.hpp):
# Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z in the search box (every box is the same EditBox): typing undone a word at a time, a run of
# Backspace as one step, a paste as one, a typed-over selection as one; nothing to undo = the key is still the box's
if (Want 'editundo') {
  '== editundo: Ctrl+Z / Ctrl+Y in a text box'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $log = Run 'editundo' ("click 60 800; wait 1400; zone tool search-btn; wait 200; text hello world; dump state; key ctrl+z; dump state; key ctrl+z; dump state; key ctrl+z; dump state; " +
    "key ctrl+y; dump state; key ctrl+shift+z; dump state; key back; key back; key back; dump state; key ctrl+z; dump state; clip PASTED; key ctrl+v; dump state; key ctrl+z; dump state; " +
    "key ctrl+a; text new; dump state; key ctrl+z; dump state; key ctrl+y; dump state") $st $hm
  $v = @([regex]::Matches($log, "(?m)^renaming \S* +search '([^']*)' open") | ForEach-Object { $_.Groups[1].Value })
  $want = @('hello world', 'hello ', '', '', 'hello ', 'hello world', 'hello wo', 'hello world', 'hello worldPASTED', 'hello world', 'new', 'hello world', 'new')
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'typing is undone a word at a time, redone with Ctrl+Y and Ctrl+Shift+Z; three Backspaces are one step; a paste is one; a typed-over selection is one' (($v -join '|') -eq ($want -join '|')) "(got: $($v -join '|'))"
  Check 'Ctrl+Z with nothing to undo sends nothing to the session' ($log -notmatch '(?m)^input \S+ \\x1a')
}

# ---------------------------------------------------------------- selecting the text of a panel (parity row A15; textsel.hpp):
# a drag over plain text selects (across wrapped lines and across texts), two presses a word, three the whole text, Ctrl+C
# and the right-click menu's Copy copy it, no copy on select, a press elsewhere clears it; a press on a control's text
# stays a click unless the pointer moves; the selection lasts while the panel scrolls; a tile's text is not selectable.
# The run's clipboard is its own (edit.hpp testClipboard): the real one is never read or written, so nothing to put back.
if (Want 'paneltext') {
  '== paneltext: selecting and copying the text of Settings and the other panels'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $hint = 'One row per account of every provider. Claude: the keyword(s) you type to run it, its config folder, and the short label shown in the sidebar'
  $label = "A line under each tile's name: where its conversation stands"
  $do = "click 60 800; wait 1400; clip BEFORE; zone tool settings-btn; wait 700; dump texts; " +
    "textdrag 0|One row per account|120; wait 50; dump textsel; dump clipboard; shot shell-paneltext-a; key ctrl+c; wait 50; dump clipboard; " +
    "wheel 300 400 -240; wait 100; dump textsel; shot shell-paneltext-scrolled; wheel 300 400 240; wait 100; " +
    "textclick 2|53|One row per account; wait 50; dump textsel; textclick 3|10|One row per account; wait 50; dump textsel; " +
    "textrclick 10|One row per account; wait 100; dump ozones; menu Copy; wait 50; dump clipboard; " +
    "click 300 15; wait 50; dump textsel; " +
    "sscroll set-check set-state-line; wait 200; dump ozones; textdrag 2|A line under each|10; wait 50; dump textsel; dump ozones; " +
    "textclick 1|5|A line under each; wait 50; dump ozones; " +
    "sscroll edit set:set-away; wait 200; textdrag 0|Away after|7|minutes with no input; wait 50; dump textsel; " +
    "key esc; wait 300; textdrag 0|cmd|2; wait 50; dump textsel"
  $log = Run 'paneltext' $do $st $hm
  $sel = @([regex]::Matches($log, "(?m)^textsel panel '(\w*)' active (\d) '(.*)'$") | ForEach-Object { [pscustomobject]@{ Panel = $_.Groups[1].Value; Active = $_.Groups[2].Value; Text = $_.Groups[3].Value } })
  $clip = @([regex]::Matches($log, "(?m)^clipboard '(.*)'$") | ForEach-Object { $_.Groups[1].Value })
  $checks = @([regex]::Matches($log, '(?m)^  check set-state-line (\d)') | ForEach-Object { $_.Groups[1].Value })
  Check 'the run ended cleanly, every text found' (($log -match '(?m)^exit 0') -and ($log -notmatch 'NO TEXT: (?!0\|cmd)|BAD TEXT STEP|NO SETTING'))
  Check 'the panel''s texts are recorded as a reader gets them: panel, name, text, rectangle' ($log -match "(?m)^text settings \[\d+,\d+ \d+x\d+\] name '' 'One row per account of every provider")
  Check 'a drag over a wrapped hint selects across its lines, exactly the characters dragged over' ($sel.Count -ge 1 -and $sel[0].Panel -eq 'settings' -and $sel[0].Text -eq $hint.Substring(0, 120)) "got '$($sel[0].Text)'"
  Check 'no copy on select in a panel: the clipboard is as it was' ($clip.Count -ge 1 -and $clip[0] -eq 'BEFORE')
  Check 'Ctrl+C copies the selection' ($clip.Count -ge 2 -and $clip[1] -eq $hint.Substring(0, 120))
  Check 'the selection lasts while the panel scrolls' ($sel.Count -ge 2 -and $sel[1].Text -eq $hint.Substring(0, 120))
  Check 'two presses: the word under the pointer' ($sel.Count -ge 3 -and $sel[2].Text -eq 'keyword') "got '$($sel[2].Text)'"
  Check 'three presses: the whole text' ($sel.Count -ge 4 -and $sel[3].Text.StartsWith($hint) -and $sel[3].Text.Length -gt 200)
  Check 'a right click on it offers Copy, and Copy copies' (($log -match '(?m)^  Copy ') -and $clip.Count -ge 3 -and $clip[2].StartsWith($hint))
  Check 'a press elsewhere clears it' ($sel.Count -ge 5 -and $sel[4].Active -eq '0')
  Check 'a press on a tick box''s label that moves selects its text, and does not tick it' ($sel.Count -ge 6 -and $sel[5].Text -eq $label.Substring(2, 8) -and $checks.Count -ge 3 -and $checks[-3] -eq $checks[-2] -and ($log -match 'text: a press on a control moved: a selection, not a click'))
  Check 'a press there that does not move is the click it always was (ticked)' ($checks.Count -ge 3 -and $checks[-1] -ne $checks[-2])
  Check 'a drag from one text to the next on its row: both, a space between' ($sel.Count -ge 7 -and $sel[6].Text -eq 'Away after minutes') "got '$($sel[6].Text)'"
  Check 'a tile''s text is not selectable (as in the Electron deck)' ($log -match 'NO TEXT: 0\|cmd\|2' -and $sel.Count -ge 8 -and $sel[7].Active -eq '0')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- web tiles (kind "web": a page this computer's settings name)
# A LOCAL deck whose settings.json names three rows; a loopback stand-in (web-test/web-page.js) takes the rows' https
# origins (--web-base). No real site is loaded, no browser opened (a test logs OPEN <address>). The REAL window, parked
# off every screen (--window-shot): it has the web views. The page plays a faint tone for four seconds in one step.
if (Want 'webtile') {
  '== webtile: a web tile: its own profile per row, no reload on zoom / resize / name click, muted and suspended when hidden, other sites outside, a row removed'
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $work = New-Temp 'web'
  $loc = Join-Path $st 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
  $seed = @{ webTiles = @(
      @{ id = 'aaaa1111'; name = 'Alpha'; url = 'https://a.example/app?row=a' },
      @{ id = 'bbbb2222'; name = 'Bravo'; url = 'https://b.example/app?row=b' },
      @{ id = 'cccc3333'; name = 'Away';  url = 'https://c.example/away' }) }
  [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), (ConvertTo-Json -Depth 6 -Compress $seed))
  $portFile = Join-Path $work 'page.port'
  $node = (Get-Command node -ErrorAction Stop).Source
  $page = Start-Process -FilePath $node -ArgumentList ('"{0}" "{1}" 8827' -f (Join-Path $root 'windows\web-test\web-page.js'), $portFile) -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput (Join-Path $work 'page.log') -RedirectStandardError (Join-Path $work 'page.err.log')
  try {
    Check 'the stand-in page server is up' (Wait-File $portFile 10)
    $extra = '--web-base http://127.0.0.1:8827 --hang 240000 --web-warm 0'
    $new = { param($name) "key ctrl+shift+p; wait 400; text New web page: $name; wait 400; key enter; wait 7000" }
    $n = "cloud eval sel document.getElementById('n').textContent; wait 400"
    $who = "cloud eval sel document.getElementById('login').textContent; wait 400"
    $do = (@(
      'wait 1500', (& $new 'Alpha'), 'dump tiles', $n,
      'key f6; wait 1500; key f6; wait 1500; size 1100 720; wait 1500; size 1400 900; wait 1500; zone pane-name sel; wait 1500', 'cloud dump', $n,
      'key f5; wait 2500', $n,
      'zone tile-action sel reload; wait 2500', $n,
      "cloud click sel document.getElementById('signin'); wait 2500", $who,
      "cloud click sel document.getElementById('ask'); wait 2500", "cloud eval sel document.getElementById('perm').textContent; wait 400",
      "cloud click sel document.getElementById('out'); wait 800", "cloud click sel document.getElementById('blank'); wait 800", 'cloud eval sel location.search; wait 400',
      "cloud click sel document.getElementById('play'); wait 600",
      (& $new 'Bravo'), 'cloud dump', $who,
      'wait 6000; cloud dump',
      (& $new 'Alpha'), $who,
      (& $new 'Away'), 'cloud dump', 'shot shell-webtile-away',
      'cloud age title:Bravo 960000; wait 7000; cloud dump',
      'rzone tile title:Alpha; wait 500; menu Open Alpha; wait 500', 'shot shell-webtile') -join '; ')
    $log = Run 'webtile' $do $st $hm $extra -WindowShot -After 1500
    Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
    Check 'a palette row makes the tile; its page is the row''s, on the row''s own profile' ($log -match 'web pane built \S+ -> http://127\.0\.0\.1:8827/app\?row=a \(as https://a\.example/app\?row=a\), profile web-aaaa1111')
    $evals = @([regex]::Matches($log, '(?m)^cloud eval \S+ "([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
    Check 'one load after it was made' ($evals.Count -ge 1 -and $evals[0] -eq '1') "got $($evals -join ' | ')"
    Check 'zoom, resize and a click on its name load nothing again' ($evals.Count -ge 2 -and $evals[1] -eq '1')
    Check 'F5 loads it again, and so does the button' ($evals.Count -ge 4 -and $evals[2] -eq '2' -and $evals[3] -eq '3')
    Check 'signed in: the cookie of the row''s profile' ($evals.Count -ge 5 -and $evals[4] -eq 'signed in')
    Check 'microphone, notifications and reading the clipboard are refused' ($evals.Count -ge 6 -and $evals[5] -match 'mic:refused' -and $evals[5] -match 'note:denied' -and $evals[5] -match 'clip:refused') "got $($evals[5])"
    Check 'a link to another site and a new window go to the browser, the page stays' (($log -match '(?m)^OPEN https://example\.com/outside') -and ($log -match '(?m)^OPEN https://example\.org/new-window') -and ($evals.Count -ge 7 -and $evals[6] -eq '?row=a'))
    Check 'a second row shares no cookie with the first' ($evals.Count -ge 8 -and $evals[7] -eq 'not signed in')
    Check 'two tiles of one row share it' ($evals.Count -ge 9 -and $evals[8] -eq 'signed in')
    Check 'hidden: muted at once' ($log -match '(?m)web:aaaa1111\|\S+ profile web-aaaa1111 .*hidden 1 .*muted 1')
    Check 'hidden: suspended once the sound has ended' ($log -match '(?m)web:aaaa1111\|\S+ profile web-aaaa1111 .*hidden 1 .*suspended 1 .*muted 1')
    Check 'a first load sent to another host: opened outside, the card says where' (($log -match '(?m)^OPEN https://elsewhere\.example/landing') -and ($log -match 'This page sends you to elsewhere\.example\.'))
    Check 'closed after its time off screen' ($log -match 'web pane closed \(off screen')
    Check 'the tile menu opens the row''s address in the browser' ($log -match '(?m)^OPEN https://a\.example/app\?row=a')
    Check 'no real site was let load' ($log -notmatch 'web nav top https://(example\.com|example\.org|elsewhere\.example)\S*: allowed')
    Check 'scene == whole frame in every shot' (NoMismatch $log)

    $do = (@('wait 3000', 'dump tiles', 'zone tile title:Alpha; wait 6000', $who,
      "call saveSettings [{'webTiles':[]}]; wait 2500", 'zone tile title:Alpha; wait 1500', 'cloud dump', 'shot shell-webtile-removed') -join '; ')
    $log = Run 'webtile-again' $do $st $hm $extra -WindowShot -After 1500
    Check 'a second run: the tiles are back' (($log -match '(?m)^exit 0') -and ([regex]::Matches($log, '(?m)^tile \S+ web ')).Count -ge 4) 'see the dump tiles lines of the log'
    Check 'still signed in' ($log -match '(?m)^cloud eval \S+ "signed in"')
    $prof = Join-Path $st 'web-cloud\EBWebView\WV2Profile_web-aaaa1111'
    Check 'the row''s profile folder holds its cookies' ([bool](Get-ChildItem $prof -Recurse -File -Filter 'Cookies*' -ErrorAction SilentlyContinue))
    Check 'the row removed: the card says so, no web view' ($log -match 'NO WEB VIEW \(This page was removed in Settings\.\)')
    Check 'scene == whole frame in every shot' (NoMismatch $log)

    # the sign-in deleted with a removed row (what Save does when its tick is on: `cloud forget`): the cookies leave the
    # disk. Then, in a run of its own, the SAME id put back: the runtime never gives a deleted profile's name out again
    # (0x8007012F, in every later run too), so the tile says so and is never signed in. (A real row never gets a removed
    # row's id back: the deck gives each new row its own.)
    $do = (@('wait 3000', "call saveSettings [{'webTiles':[]}]; wait 2500", 'cloud forget - aaaa1111; wait 8000') -join '; ')
    $log = Run 'webtile-forget' $do $st $hm $extra -WindowShot -After 1500
    Check 'the removed row''s profile is deleted' ($log -match '(?m)^web sign-in aaaa1111 deleted')
    Check 'its cookies are gone from the disk' (-not (Get-ChildItem $prof -Recurse -File -Filter 'Cookies*' -ErrorAction SilentlyContinue))
    $back = "call saveSettings [{'webTiles':[{'id':'aaaa1111','name':'Alpha','url':'https://a.example/app?row=a'}]}]; wait 6000"
    $do = (@('wait 3000', $back, 'zone tile title:Alpha; wait 7000', $who, 'cloud dump') -join '; ')
    $log = Run 'webtile-forgotten' $do $st $hm $extra -WindowShot -After 1500
    Check 'the same id put back: never signed in, and the tile says its place cannot be used again' (($log -notmatch '(?m)^cloud eval \S+ "signed in"') -and ($log -match 'NO WEB VIEW \(What this page stored was deleted'))
  } finally { try { if (-not $page.HasExited) { $page.Kill() } } catch { } }
}

# ---------------------------------------------------------------- the person's own programs (kind "program")
# A LOCAL deck whose settings.json names two rows: a stand-in the test writes itself (it says READY, the CLAUDE_DECK
# variables it was given, echoes each line, and ends with code 3 on `quit`), and a program that is not there. The
# web rows are only for the squares, the Settings block and what a remote gets: no web tile is opened here.
if (Want 'owntiles') {
  '== owntiles: a program tile (start, keys, title, end, Enter again), squares and palette rows, the two Settings blocks, nothing of either on a remote'
  $work = New-Temp 'own'; $standin = Join-Path $work 'standin.ps1'
  [IO.File]::WriteAllText($standin, (@(
    '[Console]::Title = ''stand-in (2)''',
    '''READY''; Get-ChildItem env:CLAUDE_DECK* | ForEach-Object { ''ENV '' + $_.Name }',
    'while (($l = [Console]::ReadLine()) -ne ''quit'') { "GOT $l" }',
    'exit 3') -join "`r`n"))
  function New-OwnState($seed) {
    $d = New-Temp 'st'; $loc = Join-Path $d 'local'; New-Item -ItemType Directory -Force $loc | Out-Null
    [IO.File]::WriteAllText((Join-Path $loc 'settings.json'), (ConvertTo-Json -Depth 8 -Compress $seed)); $d
  }
  $hm = New-Temp 'home'

  # empty lists: nothing new but the two folded headings, and Save sends two empty lists
  $do = "wait 500; dump zones; key ctrl+shift+p; wait 300; dump ozones; key esc; zone tool settings-btn; wait 600; sscroll set-fold set-own-web; wait 250; dump ozones; dump settings; shot shell-own-empty"
  $log = Run 'own-empty' $do (New-Temp 'st') $hm
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'empty lists: no square, no palette row' ($log -notmatch '(?m)^zone new-(web|program) ' -and $log -notmatch '(?m)^  new \| (New web page:|Run )')
  Check 'empty lists: the two headings, folded' ($log -match 'box label set-own-web' -and $log -match 'box label set-own-prog' -and $log -notmatch 'own-web-add')
  Check 'empty lists: Save would send two empty lists' ($log -match 'settings payload .*"programTiles":\[\]' -and $log -match 'settings payload .*"webTiles":\[\]')

  $token = 'abcdef0123456789'   # (a made-up token of a throwaway deck on loopback)
  $st = New-OwnState @{
    phone = @{ enabled = $false; port = 8813; bind = 'localhost'; token = $token }
    webTiles = @(@{ id = 'aaaa1111'; name = 'Alphaweb'; url = 'https://a.example/app' })
    programTiles = @(
      @{ id = 'dddd0001'; name = 'Standin'; command = 'powershell'; args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $standin); cwd = ''; remote = $false },
      @{ id = 'dddd0002'; name = 'Nothing'; command = 'no-such-program-zz9'; args = @(); cwd = ''; remote = $false },
      @{ id = 'dddd0003'; name = 'Phoneok'; command = 'cmd.exe'; args = @('/k', 'echo ticked'); cwd = ''; remote = $true }) }

  # the square, the stand-in, its keys, title, end and Enter, the buttons, the menu, the palette, a missing program
  $do = (@('wait 800', 'dump zones', 'zone new-program dddd0001; wait 7000', 'dump screen', 'dump tiles',
    'text hello; key enter; wait 1500', 'dump screen', 'dump zones', 'rzone tile sel; wait 200', 'dump ozones', 'key esc',
    'key ctrl+shift+p; wait 400', 'dump ozones', 'key esc',
    'zone tile-action sel refresh; wait 300', 'shot shell-own-asks', 'zone confirm-yes sel; wait 7000', 'dump screen', 'shot shell-own-refreshed',
    'text quit; key enter; wait 3000', 'shot shell-own-ended', 'dump screen', 'dump zones',
    'text x; wait 500; key enter; wait 7000', 'shot shell-own-again', 'dump screen',
    'key ctrl+shift+p; wait 400; text Run Nothing; wait 400; key enter; wait 4000', 'shot shell-own-missing', 'dump screen',
    'key ctrl+shift+p; wait 400; text Run Phoneok; wait 400; key enter; wait 4000', 'dump tiles') -join '; ')
  $log = Run 'own' $do $st $hm
  $cut = { param($a, $b) $i = if ($a) { $log.IndexOf("n-shell-own-$a.png") } else { 0 }; $j = if ($b) { $log.IndexOf("n-shell-own-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $first = & $cut '' 'asks'; $ended = & $cut 'ended' 'again'; $again = & $cut 'again' 'missing'; $missing = & $cut 'missing' ''
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'a square per row, both kinds' ($first -match '(?m)^zone new-web aaaa1111 ' -and $first -match '(?m)^zone new-program dddd0001 ' -and $first -match '(?m)^zone new-program dddd0002 ')
  Check 'the square sends newTile with the row''s id and nothing else' ($first -match 'call newTile \[\{"kind":"program","ownId":"dddd0001"\}\]')
  Check 'the program runs in the tile' ($first -match '(?m)^  \|READY')
  Check 'it gets the tile''s id and the state file, nothing else of the deck''s' (((@([regex]::Matches($first, '(?m)^  \|ENV (CLAUDE_\S+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)) -join ',') -eq 'CLAUDE_DECK_STATE,CLAUDE_DECK_TILE')
  Check 'what is typed reaches it' ($first -match '(?m)^  \|GOT hello')
  Check 'its own title names the tile' ($first -match "(?m)^tile \S+ program 'stand-in \(2\)'")
  Check 'the menu: group rows, no prompt rows' ($first -match '(?m)^  New group' -and $first -notmatch '(?m)^  (Special prompt|Prompts)')
  Check 'the palette: a row per program and page, and the selected tile''s own words' ($first -match '(?m)^  new \| Run Standin \|' -and $first -match '(?m)^  new \| New web page: Alphaweb \|' -and $first -match '(?m)^  this session \| Start Standin again \|' -and $first -match '(?m)^  this session \| Close the tile \|')
  Check 'refresh is sent, not blocked' ($log -match '(?m)^call refreshTile ' -and $log -notmatch 'BLOCKED refreshTile')
  Check 'it ends: the deck says so in the tile, with the code' ($ended -match 'the program has ended \(exit code 3\)\. Press Enter to start it again\.')
  Check 'no exit line of the shell''s own' ($log -notmatch 'process exited with code')
  Check 'an ended program has the restart button' ($ended -match '(?m)^zone tile-action \S+ \(restart\)')
  Check 'Enter starts it again (another key does not)' ($again -match '(?m)^  \|READY')
  Check 'a program that is not there: the words, in the tile' ($missing -match '"no-such-program-zz9" was not found')
  Check 'scene == whole frame in every shot' (NoMismatch $log)

  # a second run on the same state folder: the tiles are back and the program is started again. It serves on loopback,
  # and a REMOTE window (this exe with --link) looks at it
  $deck = Run 'own-serve' ('wait 3000; zone tile title:stand-in; wait 4000; dump screen; dump tiles; wait 20000') $st $hm ('--serve 8813 --assets "' + $root + '"') -NoWait
  Start-Sleep -Seconds 9
  $png = Shot 'own-remote'; Remove-Item $png, "$png.error.txt", "$png.log.txt" -ErrorAction SilentlyContinue
  $rst = New-Temp 'st'
  $rdo = 'wait 4000; dump tiles; dump zones; key ctrl+shift+p; wait 300; dump ozones; key esc'
  $ra = "--link `"http://127.0.0.1:8813/?t=$token`" --no-save --verify-scene --state-dir `"$rst`" --after 1500 --size 1400x900 --shot `"$png`" --do `"$rdo`""
  $rp = Start-Process -FilePath $exe -ArgumentList $ra -PassThru; Keep-Proc $rp
  $rp.WaitForExit(60000) | Out-Null
  $remote = if (Test-Path "$png.log.txt") { Get-Content "$png.log.txt" -Raw -Encoding UTF8 } else { '' }
  $deck.WaitForExit(90000) | Out-Null
  $log = Get-Content ((Shot 'own-serve') + '.log.txt') -Raw -Encoding UTF8
  Check 'a second run: the program tiles are back and started' ($log -match '(?m)^  \|READY' -and ([regex]::Matches($log, '(?m)^tile \S+ program ')).Count -ge 3)
  Check 'the remote got the ticked program, as a terminal' ($remote -match "(?m)^tile \S+ shell ")
  Check 'the remote got no tile of kind web or program' ($remote -notmatch '(?m)^tile \S+ (web|program) ')
  Check 'the remote got no other program''s name or title' ($remote -ne '' -and $remote -cnotmatch 'stand-in|Standin|Nothing|Alphaweb')
  Check 'the remote draws no square and no palette row for either' ($remote -match '(?m)^palette ' -and $remote -notmatch '(?m)^zone new-(web|program) ' -and $remote -notmatch '(?m)^  new \| (New web page:|Run )')

  # Settings: add, rename, remove, undo, a refused address, what Save would send
  $do = (@('wait 1500', 'zone tool settings-btn; wait 600', 'sscroll set-fold set-own-web; wait 250', 'ozone set-fold set-own-web; wait 250', 'sscroll set-fold set-own-web; wait 250', 'dump ozones',
    'ozone set-btn own-web-add; wait 250', 'ozone edit set:own:w:1:name; text Second', 'ozone edit set:own:w:1:url; text https://b.example/', 'wait 200', 'dump settings',
    'ozone set-btn own-web-rm:0; wait 250', 'shot shell-own-removed', 'dump ozones', 'dump settings', 'ozone set-btn own-web-undo:0; wait 250', 'shot shell-own-undone', 'dump settings',
    'sscroll set-fold set-own-prog; wait 250', 'ozone set-fold set-own-prog; wait 250', 'sscroll set-fold set-own-prog; wait 250', 'ozone set-check own-remote:0; wait 200', 'ozone set-btn own-prog-rm:1; wait 250', 'shot shell-own-programs', 'dump settings',
    "call saveSettings [{'webTiles':[{'name':'X','url':'http://x.example/'}]}]; wait 500") -join '; ')
  $log = Run 'own-settings' $do $st $hm
  $cut = { param($a, $b) $i = if ($a) { $log.IndexOf("n-shell-own-$a.png") } else { 0 }; $j = if ($b) { $log.IndexOf("n-shell-own-$b.png") } else { $log.Length }; if ($i -lt 0 -or $j -lt $i) { '' } else { $log.Substring($i, $j - $i) } }
  $add = & $cut '' 'removed'; $rm = & $cut 'removed' 'undone'; $undo = & $cut 'undone' 'programs'; $pg = & $cut 'programs' ''
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'add: a new row with no id goes out' ($add -match 'settings payload .*\{"id":"","name":"Second","url":"https://b.example/"\}')
  Check 'remove: the row is marked, its tick on, and leaves what Save sends' ($rm -match "(?m)^  own web 0 id 'aaaa1111' .* removed 1 forget 1" -and $rm -notmatch 'settings payload .*"id":"aaaa1111"')
  Check 'undo: it is sent again, under its id' ($undo -match 'settings payload .*"id":"aaaa1111"')
  Check 'programs: the tick, a removed row, the arguments as a list' ($pg -match 'settings payload .*"id":"dddd0001".*"remote":true' -and $pg -notmatch 'settings payload .*"id":"dddd0002"' -and $pg -match 'settings payload .*"args":\["-NoProfile","-ExecutionPolicy","Bypass","-File",')
  Check 'an http address is refused by name' ($log -match '(?m)^err saveSettings .*the address must start with https://')
  Check 'scene == whole frame in every shot' (NoMismatch $log)
}

# ---------------------------------------------------------------- a tip stays off the taskbar (2026-12-23)
# On a maximized window the tips of the sidebar's bottom icon row were put 20 px under the pointer, which is where
# the taskbar is: they showed under it or not at all. A tip is measured now and kept inside the work area of the
# pointer's monitor: above the pointer where there is no room below. `dump tipat` makes the tip window as the app
# does, measures it and says where it would go; it is never activated, so nothing shows.
if (Want 'tipplace') {
  '== tipplace: a tip goes under the pointer; where that would leave the screen''s work area (the taskbar under a maximized window), above it'
  $st = New-Temp 'st'; $hm = New-Temp 'home'
  $txt = 'Grouped view and a new group'
  $long = (1..40 | ForEach-Object { 'a long tip wraps' }) -join ' '
  $do = "wait 600; dump tipat 500 300 0 0 1920 1040 $txt; dump tipat 500 1030 0 0 1920 1040 $txt; dump tipat 1915 300 0 0 1920 1040 $txt; " +
    "dump tipat -500 -50 -1920 -1080 0 -40 $txt; dump tipat 500 300 0 0 1920 1040 $long; dump tipat 500 5 0 0 1920 30 $txt"
  $log = Run 'tipplace' $do $st $hm
  $t = @([regex]::Matches($log, '(?m)^tipat size (\d+)x(\d+) gap (\d+)/(\d+) at (-?\d+),(-?\d+) (above|under) shown (\d)') | ForEach-Object {
    [pscustomobject]@{ W = [int]$_.Groups[1].Value; H = [int]$_.Groups[2].Value; U = [int]$_.Groups[3].Value; A = [int]$_.Groups[4].Value; X = [int]$_.Groups[5].Value; Y = [int]$_.Groups[6].Value; Where = $_.Groups[7].Value; Shown = [int]$_.Groups[8].Value } })
  $t | ForEach-Object { "    | size $($_.W)x$($_.H) gap $($_.U)/$($_.A) at $($_.X),$($_.Y) $($_.Where)" }
  Check 'the run ended cleanly' ($log -match '(?m)^exit 0')
  Check 'six places told' ($t.Count -eq 6)
  if ($t.Count -eq 6) {
    Check 'the tip is measured: it has the size of its words' ($t[0].W -gt 40 -and $t[0].H -gt 8 -and $t[0].U -gt 0 -and $t[0].A -gt 0)
    Check 'room below: under the pointer, clear of the cursor' ($t[0].Where -eq 'under' -and $t[0].X -eq 500 -and $t[0].Y -eq 300 + $t[0].U)
    Check 'the bottom row of a maximized window (the taskbar is 10 px under the pointer): above the pointer, all of it over the taskbar' ($t[1].Where -eq 'above' -and $t[1].X -eq 500 -and $t[1].Y -eq 1030 - $t[1].A - $t[1].H -and ($t[1].Y + $t[1].H) -lt 1030)
    Check 'at the right edge: moved in, its right edge on the area''s' ($t[2].Where -eq 'under' -and $t[2].X -eq 1920 - $t[2].W -and $t[2].Y -eq 300 + $t[2].U)
    Check 'a screen left of and above the main one (places below zero): the same' ($t[3].Where -eq 'above' -and $t[3].X -eq -500 -and $t[3].Y -eq -50 - $t[3].A - $t[3].H)
    Check 'a long tip wraps, and is measured as it wraps' ($t[4].H -gt $t[0].H -and $t[4].Y -eq 300 + $t[4].U)
    Check 'no room below nor above: kept inside the area all the same' ($t[5].Where -eq 'under' -and $t[5].Y -eq [Math]::Max(0, 30 - $t[5].H))
    Check 'the measuring window never showed' (@($t | Where-Object { $_.Shown -ne 0 }).Count -eq 0)
  }
}

# ---------------------------------------------------------------- nothing left behind
Start-Sleep -Milliseconds 600
$left = @(Get-Process -Name $DeckEdition.ExeBase -ErrorAction SilentlyContinue | Where-Object { $script:pids -contains $_.Id })
$kids = @(); foreach ($id in $script:pids) { $kids += @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $id" -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^(cmd|powershell|pwsh|conhost|OpenConsole|' + [regex]::Escape($DeckEdition.ExeBase) + '|msedgewebview2|claude)\.exe$') -and (Is-OurChild $_) }) }
# (the relaunched deck is a child of the first one of the restart test: it must be gone too; claude.exe = the auditors test's stand-in)
# (a child made AFTER its deck exited is not the deck's: Windows gave that id to another process - Keep-Proc's note)
Check 'no FlightDeck.exe of this suite is left running' ($left.Count -eq 0)
Check 'no shell, console host, web view or relaunched deck is left under any of them' ($kids.Count -eq 0)
if ($left.Count -or $kids.Count) { ($left + $kids) | ForEach-Object { try { Stop-Process -Id $(if ($_.ProcessId) { $_.ProcessId } else { $_.Id }) -Force -ErrorAction SilentlyContinue } catch { } } }
foreach ($d in $script:temps) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
"shell.ps1: $($script:pass) passed, $($script:fail) failed"
if ($script:fail) { exit 1 }
