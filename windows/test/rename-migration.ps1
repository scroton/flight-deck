# windows/test/rename-migration.ps1 - an INSTALLED deck still named ClaudeDeckNative.exe is renamed in place at its first
# start (windows/src/rename.hpp; 2026-12-09, the rename to Flight Deck). Everything happens in TEMP folders: a scratch
# install, scratch "Start menu" / "Startup" folders, a scratch --state-dir, a scratch CLAUDE_DECK_SHARED_DIR and a scratch
# HKCU key (HKCU\Software\ClaudeDeckTest\Run-<guid>, removed at the end). The real install, state, shortcuts and Run key are
# never named. The one test hook: CLAUDE_DECK_TEST_RENAME=1 (honoured only with a --state-dir) lets a scratch deck migrate;
# CLAUDE_DECK_TEST_RUNKEY names the scratch Run key. Every deck is `--shot` on a TEMP --state-dir with a TEMP --home (no
# Claude session, no port, hidden).
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/rename-migration.ps1 [-Exe <the built exe>]
#
# Cases:
#   M1 the migration, every step: exe renamed (a stale FlightDeck.exe set aside and replaced), Start-menu and Startup shortcuts
#      rewritten (a "Flight Deck.lnk" that is somebody else's is NOT overwritten: the old name is kept and retargeted), manifest,
#      one-deck marker, relaunch.json, Run value, .old files gone, nothing named ClaudeDeckNative.exe* left, the new exe started
#      (CLAUDE_DECK_TEST_LNKDIRS names scratch folders searched for OTHER shortcuts that start the exe - a user's "Claude Deck Native
#      Remote.lnk", a pin, one folder deep: they are retargeted, name kept; "Claude Deck Remote.lnk" becomes "Flight Deck Remote.lnk";
#      one that starts something else is left; none of them is written into the manifest)
#   M2 a second start: nothing more happens (once)
#   M3 a bare exe (no manifest): never renamed
#   M4 a scratch --state-dir deck without the hook: never renamed
#   M5 a failure half-way (relaunch.json cannot be replaced): everything put back byte for byte, ONE FAILED line, the deck runs on
#      under the old name, and the next start does not try again
#   M6 another process of the same install running: not renamed now, the deck runs on
#   M7 a taskbar pin release 33 left without its file (it wrote the new-named shortcut as a NEW file and deleted the old one;
#      Explorer's list of pins went on naming the old file): the shortcut is renamed to the name the list holds and back,
#      the same file throughout (CLAUDE_DECK_TEST_PINDIR = a scratch pinned folder, CLAUDE_DECK_TEST_TASKBAND = a FILE with a
#      copy of the list: the real folder and HKCU ...\Explorer\Taskband are never read); not when the list already names
#      the new file, not for a shortcut that starts something else, and at most 3 times
param([string]$Exe = '')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $root 'windows\edition.ps1')
. (Join-Path $root 'windows\package\ShortcutTools.ps1')
$exeName = $DeckEdition.Exe; $legacyName = [string]$DeckEdition.LegacyExe
if (-not $legacyName) { 'this edition has no older exe name: nothing to test'; exit 0 }
$exe = if ($Exe) { (Resolve-Path $Exe).Path } else { Join-Path $root ('windows\build\' + $exeName) }
$env:CLAUDE_DECK_LINK = $null
$env:CLAUDE_DECK_AGY = Join-Path $env:TEMP 'cdn-ren-no-agy\agy.exe'
$env:CLAUDE_DECK_CODEX = Join-Path $env:TEMP 'cdn-ren-no-codex\codex.exe'   # this PC's own codex is never found either
$script:pass = 0; $script:fail = 0; $script:temps = @(); $script:keys = @(); $script:started = @()
function Check([string]$what, $cond) { if ($cond) { $script:pass++; "  ok    $what" } else { $script:fail++; "  FAIL  $what" } }
function New-Temp([string]$tag) { $d = Join-Path $env:TEMP ("cdn-ren-$tag-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Force $d | Out-Null; $script:temps += $d; $d }
function Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
# the file's identity on its volume: the same after a rename, another one for a file written anew
Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class DeckFileId {
  [StructLayout(LayoutKind.Sequential)] struct INFO { public uint attrs; public long c, a, w; public uint serial, sizeHigh, sizeLow, links, indexHigh, indexLow; }
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out INFO i);
  public static string Of(string path) { using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) { INFO i; if (!GetFileInformationByHandle(f.SafeFileHandle, out i)) return ""; return i.serial.ToString("x8") + ":" + i.indexHigh.ToString("x8") + i.indexLow.ToString("x8"); } }
}
'@
$exeSha = Sha $exe
$legacyLnk = $DeckEdition.LegacyShortcut + '.lnk'; $freshLnk = $DeckEdition.Shortcut + '.lnk'

function New-LegacyInstall([switch]$Bare, [switch]$StaleNew) {
  $i = @{}
  $i.dir = New-Temp 'inst'; $i.old = Join-Path $i.dir $legacyName; $i.new = Join-Path $i.dir $exeName
  Copy-Item $exe $i.old
  [IO.File]::WriteAllText("$($i.old).old", 'an earlier exe')
  [IO.File]::WriteAllText("$($i.old).old2", 'another earlier exe')
  [IO.File]::WriteAllText((Join-Path $i.dir 'readme.txt'), 'a package file')
  if ($StaleNew) { [IO.File]::WriteAllText($i.new, 'a stale copy an older updater made from the zip') }
  $i.st = New-Temp 'st'; $i.hm = New-Temp 'home'; $i.sh = New-Temp 'shared'
  $i.start = New-Temp 'start'; $i.startup = New-Temp 'startup'
  $i.scan = New-Temp 'scan'; New-Item -ItemType Directory -Force (Join-Path $i.scan 'sub') | Out-Null
  if (-not $Bare) {
    Write-DeckShortcut (Join-Path $i.scan "$($DeckEdition.LegacyShortcut) Remote.lnk") $i.old '--local'              # a user's own, not in the manifest: retargeted, name kept
    Write-DeckShortcut (Join-Path $i.scan "sub\$($DeckEdition.LegacyShortcut) Remote 2.lnk") $i.old ''                # one folder deep
    Write-DeckShortcut (Join-Path $i.scan ($DeckEdition.LegacyRemoteName + '.lnk')) $i.old ''                         # the older remote name: becomes Flight Deck Remote
    [DeckPkg.Shortcut]::Write((Join-Path $i.scan 'Notepad.lnk'), 'C:\Windows\notepad.exe', '', 'C:\Windows', 'not ours', '')
  }
  if (-not $Bare) {
    Write-DeckShortcut (Join-Path $i.startup $legacyLnk) $i.old '--local'
    Write-DeckShortcut (Join-Path $i.start $legacyLnk) $i.old '--local'
    # somebody else's "Flight Deck.lnk" in the same folder (the packaged Electron deck's Start-menu entry): never overwritten
    [DeckPkg.Shortcut]::Write((Join-Path $i.start $freshLnk), 'C:\Windows\notepad.exe', '', 'C:\Windows', 'the electron deck', 'app.test.electron')
    $m = [ordered]@{ product = $DeckEdition.LegacyShortcut; version = '0.0.0'; installedAt = '2026-11-25T13:00:00.0000000-05:00'; destination = $i.dir
      exe = $i.old; mode = 'local'; appUserModelId = $DeckAppId; shortcuts = @((Join-Path $i.start $legacyLnk), (Join-Path $i.startup $legacyLnk)); autoStart = $true
      files = @($legacyName, $exeName, 'readme.txt') }
    Set-Content -LiteralPath (Join-Path $i.dir 'install-manifest.json') -Value ($m | ConvertTo-Json -Depth 5) -Encoding UTF8
  }
  [IO.File]::WriteAllText((Join-Path $i.st 'relaunch.json'), (@{ command = $i.old; args = @('--local') } | ConvertTo-Json))
  [IO.File]::WriteAllText((Join-Path $i.sh 'active.json'), (@{ v = 1; deck = 'native'; running = $false; pid = 1; exe = $i.old; args = @('--local') } | ConvertTo-Json))
  $i
}
function New-RunKey([string]$exePath) {
  $k = 'Software\ClaudeDeckTest\Run-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
  New-Item -Path "HKCU:\$k" -Force | Out-Null; $script:keys += $k
  Set-ItemProperty -Path "HKCU:\$k" -Name 'FlightDeckTest' -Value ('"' + $exePath + '" --local')
  Set-ItemProperty -Path "HKCU:\$k" -Name 'Unrelated' -Value 'C:\Windows\notepad.exe'
  $k
}
# start the exe, wait for it, then for the deck it started under another name (found by its image path)
function Start-Deck($i, [string]$exePath, [string]$tag, [bool]$hook, [string]$runKey = '', [int]$waitMs = 2500, [switch]$NoWait) {
  $png = Join-Path $i.st "$tag.png"
  $env:CLAUDE_DECK_SHARED_DIR = $i.sh
  $env:CLAUDE_DECK_TEST_RENAME = if ($hook) { '1' } else { $null }
  $env:CLAUDE_DECK_TEST_RUNKEY = if ($runKey) { $runKey } else { $null }
  $env:CLAUDE_DECK_TEST_LNKDIRS = if ($hook) { $i.scan } else { $null }
  $a = "--local --state-dir `"$($i.st)`" --home `"$($i.hm)`" --after 1500 --size 1000x700 --shell cmd.exe --shot `"$png`" --do `"wait $waitMs`""
  $p = Start-Process -FilePath $exePath -ArgumentList $a -PassThru
  $script:started += $p
  $env:CLAUDE_DECK_TEST_RENAME = $null; $env:CLAUDE_DECK_TEST_RUNKEY = $null; $env:CLAUDE_DECK_TEST_LNKDIRS = $null; $env:CLAUDE_DECK_SHARED_DIR = $null
  if ($NoWait) { return @{ proc = $p; png = $png } }
  [void]$p.WaitForExit(90000)
  Wait-Children $i
  @{ exit = $p.ExitCode; png = $png }
}
function Wait-Children($i) {
  $until = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $until) {
    $kids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($i.dir, [StringComparison]::OrdinalIgnoreCase) })
    if (-not $kids.Count) { return }
    Start-Sleep -Milliseconds 400
  }
}
function Log($i) { $f = Join-Path $i.st 'local\deck.log'; if (Test-Path -LiteralPath $f) { [string](Get-Content -LiteralPath $f -Raw) } else { '' } }
function RenameLines($i) { @((Log $i) -split "`n" | Where-Object { $_ -match '\[rename\]' }) }

try {
  # ---------------------------------------------------------------- M1
  '== M1. the migration, every step'
  $m1 = New-LegacyInstall -StaleNew
  $runKey = New-RunKey $m1.old
  $lnkStartBefore = Sha (Join-Path $m1.start $freshLnk)
  $idStartupBefore = [DeckFileId]::Of((Join-Path $m1.startup $legacyLnk)); $idRemoteBefore = [DeckFileId]::Of((Join-Path $m1.scan ($DeckEdition.LegacyRemoteName + '.lnk')))
  $r = Start-Deck $m1 $m1.old 'm1' $true $runKey
  $log = Log $m1; $lines = RenameLines $m1
  $lines | ForEach-Object { "        $_" }
  Check 'the first process (the old name) went at once with exit 0' ($r.exit -eq 0)
  Check "the exe is renamed: $exeName is there, $legacyName is not, and it is the same bytes" ((Test-Path -LiteralPath $m1.new) -and -not (Test-Path -LiteralPath $m1.old) -and ((Sha $m1.new) -eq $exeSha))
  Check "nothing named $legacyName* is left in the install (no .old, no .old2, no .rename-bak, no .new)" (@(Get-ChildItem $m1.dir -Force | Where-Object { $_.Name -like "$legacyName*" -or $_.Name -like '*.rename-bak' -or $_.Name -like '*.new' }).Count -eq 0)
  Check 'the stale FlightDeck.exe was set aside, then deleted: no second copy' (($log -match '\[rename\] a stale ') -and @(Get-ChildItem $m1.dir | Where-Object { $_.Name -like "$exeName.*" }).Count -eq 0)
  $sUp = Join-Path $m1.startup $freshLnk
  Check 'Startup: "Flight Deck.lnk" replaces "Claude Deck Native.lnk"' ((Test-Path -LiteralPath $sUp) -and -not (Test-Path -LiteralPath (Join-Path $m1.startup $legacyLnk)))
  if (Test-Path -LiteralPath $sUp) { $s = Read-DeckShortcut $sUp; Check 'Startup: it starts the new exe with --local and carries the AppUserModelID' ((Test-SamePath $s.Target $m1.new) -and ($s.Arguments -eq '--local') -and ($s.AppId -eq $DeckAppId)) }
  Check 'Startup: it is the SAME file under the new name (renamed, not written anew and the old one deleted: a taskbar pin of it keeps its place), and the log says renamed' ((Test-Path -LiteralPath $sUp) -and $idStartupBefore -and ([DeckFileId]::Of($sUp) -eq $idStartupBefore) -and ($log -match ('\[rename\] renamed .*' + [regex]::Escape($legacyLnk) + ' -> ' + [regex]::Escape($freshLnk))))
  Check 'Startup: no half-way file is left beside it (.new)' (@(Get-ChildItem -LiteralPath $m1.startup -Force | Where-Object { $_.Name -ne $freshLnk }).Count -eq 0)
  $sSt = Read-DeckShortcut (Join-Path $m1.start $freshLnk)
  Check 'Start menu: the "Flight Deck.lnk" that was somebody else''s is untouched (notepad, the other app''s id)' (($sSt.Target -eq 'C:\Windows\notepad.exe') -and ($sSt.AppId -eq 'app.test.electron') -and ((Sha (Join-Path $m1.start $freshLnk)) -eq $lnkStartBefore))
  $sKept = Join-Path $m1.start $legacyLnk
  Check 'Start menu: so the older name is kept and RETARGETED at the new exe (and said so)' ((Test-Path -LiteralPath $sKept) -and (Test-SamePath (Read-DeckShortcut $sKept).Target $m1.new) -and ($log -match '\[rename\] shortcut name Flight Deck\.lnk is taken'))
  $uRem = Join-Path $m1.scan "$($DeckEdition.LegacyShortcut) Remote.lnk"; $uSub = Join-Path $m1.scan "sub\$($DeckEdition.LegacyShortcut) Remote 2.lnk"
  Check 'a user''s own shortcut that started the exe (not in the manifest) is retargeted at the new exe, name kept; so is one a folder deep' ((Test-SamePath (Read-DeckShortcut $uRem).Target $m1.new) -and ((Read-DeckShortcut $uRem).Arguments -eq '--local') -and (Test-SamePath (Read-DeckShortcut $uSub).Target $m1.new))
  $uOld = Join-Path $m1.scan ($DeckEdition.LegacyRemoteName + '.lnk'); $uNew = Join-Path $m1.scan ($DeckEdition.RemoteName + '.lnk')
  Check '"Claude Deck Remote.lnk" became "Flight Deck Remote.lnk" (target the new exe)' ((-not (Test-Path -LiteralPath $uOld)) -and (Test-Path -LiteralPath $uNew) -and (Test-SamePath (Read-DeckShortcut $uNew).Target $m1.new))
  Check '"Flight Deck Remote.lnk" is the same file "Claude Deck Remote.lnk" was' ((Test-Path -LiteralPath $uNew) -and $idRemoteBefore -and ([DeckFileId]::Of($uNew) -eq $idRemoteBefore))
  Check 'a shortcut that starts something else is left alone' ((Read-DeckShortcut (Join-Path $m1.scan 'Notepad.lnk')).Target -eq 'C:\Windows\notepad.exe')
  $m = Get-Content -LiteralPath (Join-Path $m1.dir 'install-manifest.json') -Raw | ConvertFrom-Json
  Check 'the extra shortcuts are not written into the manifest' (@($m.shortcuts | Where-Object { $_ -like "$($m1.scan)*" }).Count -eq 0)
  Check 'the manifest: exe is the new path, product Flight Deck, files list FlightDeck.exe once and no ClaudeDeckNative.exe, shortcuts as they are now' (($m.exe -eq $m1.new) -and ($m.product -eq $DeckEdition.Shortcut) -and (@($m.files | Where-Object { $_ -eq $exeName }).Count -eq 1) -and (@($m.files) -notcontains $legacyName) -and (@($m.shortcuts) -contains $sUp) -and (@($m.shortcuts) -contains $sKept) -and (@($m.shortcuts) -notcontains (Join-Path $m1.startup $legacyLnk)) -and ($m.renamedFrom -eq $legacyName))
  Check 'the one-deck marker active.json: exe is the new path' ((Get-Content -LiteralPath (Join-Path $m1.sh 'active.json') -Raw | ConvertFrom-Json).exe -eq $m1.new)
  Check 'relaunch.json: command is the new path, its arguments kept' ((($rj = Get-Content -LiteralPath (Join-Path $m1.st 'relaunch.json') -Raw | ConvertFrom-Json).command -eq $m1.new) -and (@($rj.args) -contains '--local'))
  Check 'the Run value that named the old exe now names the new one; the unrelated value is untouched' (((Get-ItemProperty "HKCU:\$runKey").FlightDeckTest -eq ('"' + $m1.new + '" --local')) -and ((Get-ItemProperty "HKCU:\$runKey").Unrelated -eq 'C:\Windows\notepad.exe'))
  foreach ($step in 'plan: ', 'shortcut ', 'Run value FlightDeckTest now starts', 'install-manifest\.json rewritten', 'active\.json rewritten', 'relaunch\.json rewritten', ('exe renamed ' + [regex]::Escape($legacyName) + ' -> ' + [regex]::Escape($exeName)), 'relaunched ', 'done: ') {
    Check "deck.log has a [rename] line: $step" ($log -match ('\[rename\] ' + $step))
  }
  Check 'the new exe was started with the same arguments (it took its shot) and waited for the old process' (Test-Path -LiteralPath $r.png)
  Check 'no deck process of that install is left running' (@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($m1.dir, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0)

  '== M2. a second start of the migrated deck: nothing more happens'
  $n0 = (RenameLines $m1).Count
  $r2 = Start-Deck $m1 $m1.new 'm2' $true $runKey
  Check 'no new [rename] line, the exe stays, the deck ran (shot)' (((RenameLines $m1).Count -eq $n0) -and (Test-Path -LiteralPath $m1.new) -and -not (Test-Path -LiteralPath $m1.old) -and (Test-Path -LiteralPath $r2.png))

  # ---------------------------------------------------------------- M3
  '== M3. a bare exe (no manifest): never renamed'
  $m3 = New-LegacyInstall -Bare
  $r3 = Start-Deck $m3 $m3.old 'm3' $true
  Check 'the exe keeps its name, no FlightDeck.exe, no [rename] line, the deck ran' ((Test-Path -LiteralPath $m3.old) -and -not (Test-Path -LiteralPath $m3.new) -and ((RenameLines $m3).Count -eq 0) -and (Test-Path -LiteralPath $r3.png))

  # ---------------------------------------------------------------- M4
  '== M4. a scratch --state-dir deck without the hook: never renamed'
  $m4 = New-LegacyInstall
  $r4 = Start-Deck $m4 $m4.old 'm4' $false
  Check 'the exe keeps its name, nothing rewritten, no [rename] line, the deck ran' ((Test-Path -LiteralPath $m4.old) -and -not (Test-Path -LiteralPath $m4.new) -and ((RenameLines $m4).Count -eq 0) -and (Test-Path -LiteralPath (Join-Path $m4.startup $legacyLnk)) -and (Test-Path -LiteralPath $r4.png))

  # ---------------------------------------------------------------- M5
  '== M5. a failure half-way: everything put back'
  $m5 = New-LegacyInstall
  $runKey5 = New-RunKey $m5.old
  # (active.json is not in the list: the deck that goes on running writes its own marker there, as it does at every start)
  $watch = @((Join-Path $m5.scan "$($DeckEdition.LegacyShortcut) Remote.lnk"), (Join-Path $m5.scan "sub\$($DeckEdition.LegacyShortcut) Remote 2.lnk"), (Join-Path $m5.scan ($DeckEdition.LegacyRemoteName + '.lnk')), (Join-Path $m5.dir 'install-manifest.json'), (Join-Path $m5.start $legacyLnk), (Join-Path $m5.startup $legacyLnk), (Join-Path $m5.start $freshLnk))
  $before5 = @{}; foreach ($f in $watch) { $before5[$f] = Sha $f }
  $reloBefore = Sha (Join-Path $m5.st 'relaunch.json')
  Set-ItemProperty -LiteralPath (Join-Path $m5.st 'relaunch.json') -Name IsReadOnly -Value $true       # the last file it rewrites cannot be replaced
  $r5 = Start-Deck $m5 $m5.old 'm5' $true $runKey5
  Set-ItemProperty -LiteralPath (Join-Path $m5.st 'relaunch.json') -Name IsReadOnly -Value $false
  $lines5 = RenameLines $m5; $lines5 | ForEach-Object { "        $_" }
  Check 'ONE FAILED line, naming the step, and saying everything was put back' ((@($lines5 | Where-Object { $_ -match 'FAILED' }).Count -eq 1) -and ((Log $m5) -match 'FAILED: relaunch\.json could not be rewritten; everything put back, running on as '))
  $diff5 = @($watch | Where-Object { (Sha $_) -ne $before5[$_] })
  Check 'every file it had changed is back byte for byte (manifest, the shortcuts, the other app''s one; no Startup entry under the new name)' (($diff5.Count -eq 0) -and -not (Test-Path -LiteralPath (Join-Path $m5.startup $freshLnk)))
  $diff5 | ForEach-Object { "        differs: $_" }
  Check 'the marker active.json names the old exe (the rewrite was undone, or the deck wrote its own)' ((Get-Content -LiteralPath (Join-Path $m5.sh 'active.json') -Raw | ConvertFrom-Json).exe -eq $m5.old)
  Check 'relaunch.json is as it was' ((Sha (Join-Path $m5.st 'relaunch.json')) -eq $reloBefore)
  Check 'the Run value is as it was' ((Get-ItemProperty "HKCU:\$runKey5").FlightDeckTest -eq ('"' + $m5.old + '" --local'))
  Check 'the exe was never renamed: still the old name, no FlightDeck.exe' ((Test-Path -LiteralPath $m5.old) -and -not (Test-Path -LiteralPath $m5.new))
  Check 'it is still a working deck: it went on and took its shot, under the old name' ((Test-Path -LiteralPath $r5.png) -and ($r5.exit -eq 0))
  Check 'it recorded the failure (rename-tried.json), so it is not tried again until the exe changes' (Test-Path -LiteralPath (Join-Path $m5.st 'rename-tried.json'))
  $n5 = (RenameLines $m5).Count
  [void](Start-Deck $m5 $m5.old 'm5b' $true $runKey5)
  Check 'the next start tries nothing (no new [rename] line, still the old name)' (((RenameLines $m5).Count -eq $n5) -and (Test-Path -LiteralPath $m5.old) -and -not (Test-Path -LiteralPath $m5.new))

  # ---------------------------------------------------------------- M6
  '== M6. another process of the same install running: not now'
  $m6 = New-LegacyInstall
  $other = New-LegacyInstall -Bare                        # (its own state / shared folders, so it can run beside the first)
  $first = Start-Deck $other $m6.old 'first' $false '' 30000 -NoWait      # the install's exe, running under the old name, in its own state folder
  Start-Sleep -Seconds 4
  $r6 = Start-Deck $m6 $m6.old 'm6' $true
  Check 'it said "not now" naming the other process, and renamed nothing' (((Log $m6) -match '\[rename\] not now: another process of this install is running') -and (Test-Path -LiteralPath $m6.old) -and -not (Test-Path -LiteralPath $m6.new))
  Check 'it went on as a deck (shot) and the files are as they were' ((Test-Path -LiteralPath $r6.png) -and (Test-Path -LiteralPath (Join-Path $m6.startup $legacyLnk)))
  if (-not $first.proc.HasExited) { Stop-Process -Id $first.proc.Id -Force -ErrorAction SilentlyContinue }   # the one this script started

  # ---------------------------------------------------------------- M7
  '== M7. a taskbar pin release 33 left without its file'
  # the migrated install of M1; a scratch "pinned" folder holding the new-named shortcut (as release 33 wrote it), and a
  # copy of Explorer's list that still names the older file
  $pin = New-Temp 'pin'; $pinF = Join-Path $pin $freshLnk; $pinOld = Join-Path $pin $legacyLnk
  Write-DeckShortcut $pinF $m1.new '--local'
  $junk = [byte[]](1..40 | ForEach-Object { 7 })
  $behind = Join-Path $pin 'list-behind.bin'; [IO.File]::WriteAllBytes($behind, [byte[]]($junk + [Text.Encoding]::Unicode.GetBytes('Excel.lnk') + $junk + [Text.Encoding]::Unicode.GetBytes($legacyLnk) + $junk))
  $follows = Join-Path $pin 'list-follows.bin'; [IO.File]::WriteAllBytes($follows, [byte[]]($junk + [Text.Encoding]::Unicode.GetBytes($freshLnk) + $junk))
  function Start-Pinned([string]$tag, [string]$list) {
    $env:CLAUDE_DECK_TEST_PINDIR = $pin; $env:CLAUDE_DECK_TEST_TASKBAND = $list
    try { Start-Deck $m1 $m1.new $tag $true $runKey } finally { $env:CLAUDE_DECK_TEST_PINDIR = $null; $env:CLAUDE_DECK_TEST_TASKBAND = $null }
  }
  function PinLines { @((Log $m1) -split "`n" | Where-Object { $_ -match '\[rename\] taskbar pin: ' }) }
  $idPin = [DeckFileId]::Of($pinF)
  $r7 = Start-Pinned 'm7a' $follows
  Check 'the list already names the new file: nothing is done, nothing is logged' ((@(PinLines).Count -eq 0) -and ([DeckFileId]::Of($pinF) -eq $idPin) -and -not (Test-Path -LiteralPath (Join-Path $m1.st 'pin-repair.json')) -and (Test-Path -LiteralPath $r7.png))
  $r7 = Start-Pinned 'm7b' $behind
  @(PinLines) | ForEach-Object { "        $_" }
  Check 'the list names the older file: ONE [rename] taskbar pin line, saying the shortcut was renamed to that name and back' ((@(PinLines).Count -eq 1) -and (@(PinLines)[0] -match 'renamed to that name and back'))
  Check 'the shortcut is there under the new name, the SAME file (renamed twice, never written anew), nothing under the older name' ((Test-Path -LiteralPath $pinF) -and ([DeckFileId]::Of($pinF) -eq $idPin) -and -not (Test-Path -LiteralPath $pinOld))
  Check 'it still starts the new exe with --local and carries the AppUserModelID' ((Test-SamePath ($s7 = Read-DeckShortcut $pinF).Target $m1.new) -and ($s7.Arguments -eq '--local') -and ($s7.AppId -eq $DeckAppId))
  Check 'the deck went on and ran (shot); the try is counted (pin-repair.json: 1)' ((Test-Path -LiteralPath $r7.png) -and ((Get-Content -LiteralPath (Join-Path $m1.st 'pin-repair.json') -Raw | ConvertFrom-Json).tries -eq 1))
  [void](Start-Pinned 'm7c' $behind); [void](Start-Pinned 'm7d' $behind); [void](Start-Pinned 'm7e' $behind)
  Check 'a list that never follows (no Explorer): tried 3 times in all, then no more' ((@(PinLines).Count -eq 3) -and ((Get-Content -LiteralPath (Join-Path $m1.st 'pin-repair.json') -Raw | ConvertFrom-Json).tries -eq 3) -and (Test-Path -LiteralPath $pinF) -and -not (Test-Path -LiteralPath $pinOld))
  # a shortcut under the new name that starts something else is nobody's to rename
  Remove-Item -LiteralPath (Join-Path $m1.st 'pin-repair.json') -Force
  [DeckPkg.Shortcut]::Write($pinF, 'C:\Windows\notepad.exe', '', 'C:\Windows', 'not ours', '')
  $idOther = [DeckFileId]::Of($pinF); $n7 = @(PinLines).Count
  [void](Start-Pinned 'm7f' $behind)
  Check 'a new-named shortcut that starts something else is left alone (no line, the same file, no try counted)' ((@(PinLines).Count -eq $n7) -and ([DeckFileId]::Of($pinF) -eq $idOther) -and -not (Test-Path -LiteralPath (Join-Path $m1.st 'pin-repair.json')))
  # the older-named shortcut is there too (a deck that renamed itself with THIS code is in the middle of it, or the user has both): nothing
  Write-DeckShortcut $pinF $m1.new '--local'; Write-DeckShortcut $pinOld $m1.new '--local'
  [void](Start-Pinned 'm7g' $behind)
  Check 'both names there: nothing is done' ((@(PinLines).Count -eq $n7) -and (Test-Path -LiteralPath $pinF) -and (Test-Path -LiteralPath $pinOld))
} finally {
  Start-Sleep -Milliseconds 500
  foreach ($p in $script:started) { try { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { } }
  foreach ($k in $script:keys) { Remove-Item -Path "HKCU:\$k" -Recurse -Force -ErrorAction SilentlyContinue }
  Remove-Item -Path 'HKCU:\Software\ClaudeDeckTest' -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
  foreach ($d in $script:temps) { Get-ChildItem $d -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { try { $_.IsReadOnly = $false } catch { } }; Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
}
"rename-migration.ps1: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
