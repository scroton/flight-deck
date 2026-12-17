# windows/test/update-package.ps1 - the exe's own update taking the WHOLE package (windows/src/update.hpp, step 4), run
# for real against a SIGNED release folder. Not part of shell.ps1: only a release's own files carry the release key's
# signature, and the updater has no way round the signature (on purpose), so this runs when a release is cut, on the
# folder sign-release.ps1 made (the exe, the zip, SHA256SUMS, SHA256SUMS.asc), BEFORE it is published.
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/update-package.ps1 -From <signed release folder> [-Exe <exe to test>]
#
# What it does: makes an "installed" deck in a TEMP folder from the release's zip, puts the exe under test in it, makes
# its side files stale (one changed, one deleted, one that only an older package had, one of the user's own), writes
# the manifest install.ps1 would have, and has that deck check for updates against -From (CLAUDE_DECK_UPDATE_FROM;
# nothing is downloaded, GitHub is never asked). Two cases, by the exe under test:
#   A. its hash is NOT the signed one (a build newer or older than the release): the files AND the exe are replaced;
#   B. it IS the signed exe (the release's own): the files alone, no restart; a second check says "up to date".
# And before either: a package that is not the one the signed list names is refused and nothing is touched.
# THE TWO EXE NAMES (2026-12-09, the rename to Flight Deck; the release must carry FlightDeck.exe AND ClaudeDeckNative.exe, one hash):
#   1. an OLD-NAME deck (ClaudeDeckNative.exe, with a manifest) <- the both-names release: the file at its own path is the signed
#      exe, no FlightDeck.exe appears beside it (a second exe), the manifest keeps its exe path and lists no FlightDeck.exe;
#   2. a NEW-NAME deck <- the both-names release: the files, the exe; no ClaudeDeckNative.exe appears (the zip's second name is
#      skipped, not copied) - this is the main flow above, which also checks it;
#   3. a NEW-NAME deck <- a release that (wrongly) has only the old name: refused with a note, nothing changed;
#   4. a bare exe (no manifest) under the OLD name <- the release: updated in place, keeps its name, nothing else appears.
# (-From must be a both-names release: make-package.ps1's release folder, signed with sign-release.ps1.)
# -OlderExe: -Exe is an exe of an EARLIER release (<= 32: asks for ClaudeDeckNative.exe, copies every file of the zip but its own
#   exe, so it leaves the zip's FlightDeck.exe beside itself as an ordinary file). Case 1 then expects exactly that, and goes on:
#   the exe it has become (the new code, still named ClaudeDeckNative.exe) is started once with the migration's test hook
#   (CLAUDE_DECK_TEST_RENAME=1), and must rename itself in place, replacing the stale FlightDeck.exe: the whole bridge, old deck ->
#   updated -> restarted -> migrated. (The other cases are run as they are; an older exe's own updater is what they exercise.)
# Every run is `--shot` on a TEMP --state-dir with a TEMP --home: no window, no Claude session, no port.
# -HeldOld (case A only, and only for an exe built since 2026-12-07): one more update with an earlier <exe>.old that
# cannot be deleted or replaced, as when a deck left running has already staged one update and its own image is that
# .old; and a second check in the same run, which must say the restart is pending, not "up to date".
param([Parameter(Mandatory = $true)][string]$From, [string]$Exe = '', [switch]$HeldOld, [switch]$OlderExe)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $root 'windows\edition.ps1')
$exeName = $DeckEdition.Exe
$legacyName = [string]$DeckEdition.LegacyExe       # '' = the edition has no older name: cases 1, 3 and 4 do not run
$exe = if ($Exe) { (Resolve-Path $Exe).Path } else { Join-Path $root ('windows\build\' + $exeName) }
$From = (Resolve-Path $From).Path
$env:CLAUDE_DECK_LINK = $null
$env:CLAUDE_DECK_AGY = Join-Path $env:TEMP 'cdn-upd-no-agy\agy.exe'
$env:CLAUDE_DECK_CODEX = Join-Path $env:TEMP 'cdn-upd-no-codex\codex.exe'   # this PC's own codex is never found either
$script:pass = 0; $script:fail = 0; $script:temps = @(); $script:procs = @()
function Check([string]$what, $cond) { if ($cond) { $script:pass++; "  ok    $what" } else { $script:fail++; "  FAIL  $what" } }
function New-Temp([string]$tag) { $d = Join-Path $env:TEMP ("cdn-upd-$tag-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Force $d | Out-Null; $script:temps += $d; $d }
function Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
function Files([string]$dir) { @([IO.Directory]::GetFiles($dir, '*', 'AllDirectories') | ForEach-Object { $_.Substring($dir.Length + 1) }) }

# ---- the signed list
$sums = @{}; foreach ($l in (Get-Content (Join-Path $From 'SHA256SUMS'))) { if ($l -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $sums[$Matches[2].Trim()] = $Matches[1].ToLower() } }
$zipName = @(@($sums.Keys | Where-Object { $_ -like '*-win-x64.zip' }) + @($sums.Keys | Where-Object { $_ -like '*.zip' -and $_ -notlike '*-mac-*' }))[0]   # (the Mac app's zip is in the list too since release 40)
if (-not $sums[$exeName] -or -not $zipName) { throw "SHA256SUMS in $From names no $exeName or no zip" }
if ($legacyName -and (-not $sums[$legacyName] -or $sums[$legacyName] -ne $sums[$exeName])) { throw "SHA256SUMS in $From must name $legacyName too, with the same hash as $exeName (a both-names release)" }
$caseB = (Sha $exe) -eq $sums[$exeName]
"the exe under test: $exe"
"the signed folder:  $From ($zipName)"
"case: " + $(if ($caseB) { 'B - the exe IS the signed one: the files alone are updated' } else { 'A - the exe is NOT the signed one: the files and the exe are updated' })

# ---- the package, unpacked (the reference), and an installed deck made stale
$ref = New-Temp 'ref'
& (Join-Path $env:SystemRoot 'System32\tar.exe') -xf (Join-Path $From $zipName) -C $ref
if ($LASTEXITCODE -ne 0) { throw 'tar.exe could not unpack the zip' }
$pkg = @(Get-ChildItem $ref -Directory | Where-Object { Test-Path (Join-Path $_.FullName $exeName) })[0].FullName
$pkgFiles = Files $pkg
function New-Install([switch]$Fresh, [string]$As = $exeName) {
  $inst = New-Temp 'inst'
  Copy-Item (Join-Path $pkg '*') $inst -Recurse -Force
  # the package holds the exe under both names; an install holds ONE (install.ps1 does not install the older name's copy)
  foreach ($n in @($exeName, $legacyName) | Where-Object { $_ }) { Remove-Item -LiteralPath (Join-Path $inst $n) -Force -ErrorAction SilentlyContinue }
  Copy-Item $exe (Join-Path $inst $As) -Force
  $side = @($pkgFiles | Where-Object { $_ -like 'renderer\*' -or $_ -like 'skills\*' -or $_ -like 'bin\*' })
  if ($side.Count -lt 3) { throw 'the package has no side files to make stale' }
  $changed = $side[0]; $deleted = $side[$side.Count - 1]
  if ($Fresh) {
    # as install.ps1 leaves it: every file the package's, a manifest that names no package
    $manifest = [ordered]@{ product = $DeckEdition.Shortcut; version = '0.0.0'; installedAt = '2026-11-25T13:00:00.0000000-05:00'; destination = $inst
      exe = (Join-Path $inst $As); mode = 'local'; appUserModelId = 'test.update-package'; shortcuts = @('C:\nowhere\a.lnk'); autoStart = $false; files = @($pkgFiles) }
    Set-Content -LiteralPath (Join-Path $inst 'install-manifest.json') -Value ($manifest | ConvertTo-Json -Depth 5) -Encoding UTF8
    return @{ dir = $inst; changed = $changed; deleted = $deleted; exeName = $As }
  }
  [IO.File]::AppendAllText((Join-Path $inst $changed), "`n/* stale: an older package's copy */`n")
  Remove-Item -LiteralPath (Join-Path $inst $deleted) -Force
  New-Item -ItemType Directory -Force (Join-Path $inst 'renderer\gone') | Out-Null
  [IO.File]::WriteAllText((Join-Path $inst 'renderer\gone\old-only.txt'), 'a file only the older package had')
  [IO.File]::WriteAllText((Join-Path $inst 'mine.txt'), 'the user''s own file: never the installer''s to remove')
  $manifest = [ordered]@{ product = $DeckEdition.Shortcut; version = '0.0.0'; installedAt = '2026-11-25T13:00:00.0000000-05:00'; destination = $inst
    exe = (Join-Path $inst $As); mode = 'local'; appUserModelId = 'test.update-package'; shortcuts = @('C:\nowhere\a.lnk'); autoStart = $false
    files = @($pkgFiles + 'renderer\gone\old-only.txt') }
  Set-Content -LiteralPath (Join-Path $inst 'install-manifest.json') -Value ($manifest | ConvertTo-Json -Depth 5) -Encoding UTF8   # with a byte-order mark, as install.ps1 writes it
  @{ dir = $inst; changed = $changed; deleted = $deleted; exeName = $As }
}
function Run-Check($inst, [string]$from, [string]$name, [switch]$Twice) {
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $png = Join-Path $st "$name.png"
  $env:CLAUDE_DECK_UPDATE_FROM = $from
  $again = if ($Twice) { '; tap ctrl+shift+P; wait 300; text Check for updates; wait 200; tap enter; wait 12000' } else { '' }
  $a = "--local --state-dir `"$st`" --home `"$hm`" --after 1200 --size 1400x900 --shell cmd.exe --shot `"$png`" --do `"click 60 800; wait 800; tap ctrl+shift+P; wait 300; text Check for updates; wait 200; tap enter; wait 25000$again`""
  $p = Start-Process -FilePath (Join-Path $inst.dir $inst.exeName) -ArgumentList $a -Wait -PassThru
  $env:CLAUDE_DECK_UPDATE_FROM = $null
  $script:procs += $p
  $dl = Get-Content (Join-Path $st 'local\deck.log') -Raw -ErrorAction SilentlyContinue
  @{ exit = $p.ExitCode; log = [string]$dl }
}
function Same-AsPackage($inst) {
  $bad = @()
  foreach ($rel in $pkgFiles) {
    if ($rel -eq $exeName -or ($legacyName -and $rel -eq $legacyName)) { continue }   # (the exe: the swap's, checked on its own; the other name: never installed)
    $to = Join-Path $inst.dir $rel
    if (-not (Test-Path -LiteralPath $to) -or (Sha $to) -ne (Sha (Join-Path $pkg $rel))) { $bad += $rel }
  }
  $bad
}

if (-not $OlderExe) {   # (an older exe is tested on the two-names cases only: its own updater is what the rest would exercise, with the older rules)
'== a package that is not the one the signed list names: refused, nothing touched'
$bad = New-Temp 'badfrom'
Copy-Item (Join-Path $From '*') $bad -Force
[IO.File]::AppendAllText((Join-Path $bad $zipName), 'x')
$i0 = New-Install
$before = @{}; foreach ($f in (Files $i0.dir)) { $before[$f] = Sha (Join-Path $i0.dir $f) }
$r = Run-Check $i0 $bad 'refused'
Check 'the signature was good (the list itself is the release''s)' ($r.log -match '\[update\] SHA256SUMS is signed by the release key')
Check 'it said so: the downloaded package is not the one the signed list names' ($r.log -match '\[update\] the downloaded package is not the one the signed list names: not installed')
$after = @{}; foreach ($f in (Files $i0.dir)) { $after[$f] = Sha (Join-Path $i0.dir $f) }
Check 'no file beside the exe changed, none added, none removed' ((@($before.Keys | Where-Object { $after[$_] -ne $before[$_] }).Count -eq 0) -and ($after.Count -eq $before.Count))

'== the update, for real'
$i = New-Install
Check 'before: the install is stale (the changed and the deleted file differ from the package)' (@(Same-AsPackage $i).Count -eq 2)
$r = Run-Check $i $From 'update'
Check 'the signature was checked and good' ($r.log -match '\[update\] SHA256SUMS is signed by the release key')
Check 'the package was taken and its hash was the signed one' (($r.log -match '\[update\] downloading the package') -and ($r.log -match '\[update\] downloaded, \d+ bytes, its hash is the signed one'))
$diff = @(Same-AsPackage $i)
Check "every side file is the package's now ($($pkgFiles.Count - $(if ($legacyName) { 2 } else { 1 })) files)" ($diff.Count -eq 0)
if ($diff.Count) { $diff | Select-Object -First 5 | ForEach-Object { "        differs: $_" } }
Check 'the changed file is the package''s again, the deleted one is back' (((Sha (Join-Path $i.dir $i.changed)) -eq (Sha (Join-Path $pkg $i.changed))) -and (Test-Path -LiteralPath (Join-Path $i.dir $i.deleted)))
Check 'the file only the older package had is gone' (-not (Test-Path (Join-Path $i.dir 'renderer\gone\old-only.txt')))
Check 'the user''s own file is still there' (Test-Path (Join-Path $i.dir 'mine.txt'))
Check 'the exe is the signed one' ((Sha (Join-Path $i.dir $exeName)) -eq $sums[$exeName])
$m = Get-Content -LiteralPath (Join-Path $i.dir 'install-manifest.json') -Raw | ConvertFrom-Json
Check 'the manifest names the package (packageSha256 = the zip''s signed hash)' ($m.packageSha256 -eq $sums[$zipName])
Check 'the manifest lists the package''s files, without the one that went (and without the other name''s exe: it was not copied)' ((@($m.files).Count -eq $pkgFiles.Count - $(if ($legacyName) { 1 } else { 0 })) -and (@($m.files) -notcontains 'renderer\gone\old-only.txt') -and (@($m.files) -contains $exeName) -and (-not $legacyName -or @($m.files) -notcontains $legacyName))
if ($legacyName) { Check ("2. a new-name deck <- the both-names release: no $legacyName appeared beside it (the zip's second name is skipped, not copied)") (-not (Test-Path -LiteralPath (Join-Path $i.dir $legacyName))) }
Check 'the manifest keeps what install.ps1 wrote (mode, the shortcuts, the product)' (($m.mode -eq 'local') -and (@($m.shortcuts)[0] -eq 'C:\nowhere\a.lnk') -and ($m.product -eq $DeckEdition.Shortcut) -and ($m.updatedBy -eq 'self-update'))
Check 'no .new file left beside anything' (@(Files $i.dir | Where-Object { $_ -like '*.new' }).Count -eq 0)
if ($caseB) {
  Check 'B: the exe was not swapped (no .old beside it), and it said no restart is needed' (-not (Test-Path (Join-Path $i.dir "$exeName.old")) -and ($r.log -match '\[update\] done - the exe was current .* no restart needed'))
  $r2 = Run-Check $i $From 'again'
  Check 'B: a second check says up to date, the package too, and takes nothing' (($r2.log -match '\[update\] up to date \([0-9a-f]{12}, the package beside it too\)') -and ($r2.log -notmatch 'downloading the package'))
  # the first check after install.ps1: the exe current, every file the package's, no package recorded
  $f = New-Install -Fresh
  $r3 = Run-Check $f $From 'fresh'
  $m3 = Get-Content -LiteralPath (Join-Path $f.dir 'install-manifest.json') -Raw | ConvertFrom-Json
  Check 'B: a fresh install (no package recorded): the zip is taken once, every file is the same, and that is "up to date", not an update' (($r3.log -match '\[update\] downloading the package') -and ($r3.log -match '\[update\] up to date \([0-9a-f]{12}; the package beside it checked file by file, every one the same: recorded as [0-9a-f]{12}\)') -and ($r3.log -notmatch 'no restart needed'))
  Check 'B: ... and the manifest names the package now, so the next check takes nothing' (($m3.packageSha256 -eq $sums[$zipName]) -and ((Run-Check $f $From 'fresh2').log -notmatch 'downloading the package'))
} else {
  Check 'A: the exe that ran was moved aside (.old = the exe under test), and it said the new one runs from the next start' ((Test-Path (Join-Path $i.dir "$exeName.old")) -and ((Sha (Join-Path $i.dir "$exeName.old")) -eq (Sha $exe)) -and ($r.log -match '\[update\] staged - the new exe \([0-9a-f]{12}\) and its package are in place'))
  '        (A second check would run the RELEASE''s exe, with the release''s own updater: case B covers it, on the release''s own exe.)'
}
if ($HeldOld -and -not $caseB) {
  '== an earlier .old that is still run (a deck that already staged one update; a second deck from the same exe): the exe goes aside under another name'
  $h = New-Install
  $oldPath = Join-Path $h.dir "$exeName.old"
  [IO.File]::WriteAllText($oldPath, 'an earlier exe, still running in another deck')
  $hold = [IO.File]::Open($oldPath, 'Open', 'Read', 'Read')   # no delete sharing: it can be neither deleted nor replaced
  try { $rh = Run-Check $h $From 'heldold' -Twice } finally { $hold.Close() }
  Check 'held .old: the update went through (the exe is the signed one; no "could not move the running exe aside")' (((Sha (Join-Path $h.dir $exeName)) -eq $sums[$exeName]) -and ($rh.log -notmatch 'could not move the running exe aside'))
  Check 'held .old: the exe that ran is beside it as .old2' ((Test-Path -LiteralPath "${oldPath}2") -and ((Sha "${oldPath}2") -eq (Sha $exe)))
  Check 'held .old: the held file is as it was' ((Get-Content -LiteralPath $oldPath -Raw) -eq 'an earlier exe, still running in another deck')
  Check 'held .old: no .new file left' (@(Files $h.dir | Where-Object { $_ -like '*.new' }).Count -eq 0)
  Check 'a second check in the same run says the restart is pending, not "up to date", and stages nothing again' (($rh.log -match '\[update\] the newest exe \([0-9a-f]{12}\) is in place, staged earlier in this run') -and ($rh.log -notmatch '\[update\] up to date') -and (([regex]::Matches($rh.log, '\[update\] staged - ')).Count -eq 1))
}
}   # -not $OlderExe
if ($legacyName) {
  '== 1. an OLD-NAME deck (' + $legacyName + ', installed, with a manifest) <- the both-names release'
  $o1 = New-Install -As $legacyName
  $r1 = Run-Check $o1 $From 'oldname'
  Check '1: the signature was checked and good, the package taken' (($r1.log -match '\[update\] SHA256SUMS is signed by the release key') -and ($r1.log -match '\[update\] downloaded, \d+ bytes, its hash is the signed one'))
  Check "1: the file at the deck's own path ($legacyName) is the signed exe" ((Sha (Join-Path $o1.dir $legacyName)) -eq $sums[$exeName])
  $m1 = Get-Content -LiteralPath (Join-Path $o1.dir 'install-manifest.json') -Raw | ConvertFrom-Json
  if ($OlderExe) {
    Check "1 (older exe): it copied the zip's $exeName beside itself as an ordinary file, as before the rename (the migration deals with it below)" ((Test-Path -LiteralPath (Join-Path $o1.dir $exeName)) -and ((Sha (Join-Path $o1.dir $exeName)) -eq $sums[$exeName]))
    Check "1 (older exe): the manifest still names $legacyName as the exe and records the package" (([IO.Path]::GetFileName($m1.exe) -eq $legacyName) -and ($m1.packageSha256 -eq $sums[$zipName]))
    # the old deck, now the new code under the old name, restarts ("Restart to finish the update"): its first start migrates
    $stM = New-Temp 'migst'; $hmM = New-Temp 'migho'; $shM = New-Temp 'migsh'; $pngM = Join-Path $stM 'mig.png'
    $env:CLAUDE_DECK_TEST_RENAME = '1'; $env:CLAUDE_DECK_SHARED_DIR = $shM
    $pm = Start-Process -FilePath (Join-Path $o1.dir $legacyName) -PassThru -ArgumentList "--local --state-dir `"$stM`" --home `"$hmM`" --after 1500 --size 1000x700 --shell cmd.exe --shot `"$pngM`" --do `"wait 2500`""
    $env:CLAUDE_DECK_TEST_RENAME = $null; $env:CLAUDE_DECK_SHARED_DIR = $null
    [void]$pm.WaitForExit(90000)
    $until = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $until -and @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($o1.dir, [StringComparison]::OrdinalIgnoreCase) }).Count) { Start-Sleep -Milliseconds 400 }
    $mlog = Get-Content (Join-Path $stM 'local\deck.log') -Raw -ErrorAction SilentlyContinue
    $m1b = Get-Content -LiteralPath (Join-Path $o1.dir 'install-manifest.json') -Raw | ConvertFrom-Json
    Check "1 (older exe) -> migrated: the updated deck renamed itself in place; $exeName is the signed exe, nothing named $legacyName* is left" ((Test-Path -LiteralPath (Join-Path $o1.dir $exeName)) -and ((Sha (Join-Path $o1.dir $exeName)) -eq $sums[$exeName]) -and @(Get-ChildItem $o1.dir -Force | Where-Object { $_.Name -like "$legacyName*" }).Count -eq 0)
    Check '1 (older exe) -> migrated: the manifest names the new exe and lists no older-named file; the new deck ran (shot); the log says so' (([IO.Path]::GetFileName($m1b.exe) -eq $exeName) -and (@($m1b.files) -notcontains $legacyName) -and (Test-Path -LiteralPath $pngM) -and ($mlog -match '\[rename\] done: '))
  } else {
    Check "1: no $exeName appeared beside it (a second exe)" (-not (Test-Path -LiteralPath (Join-Path $o1.dir $exeName)))
    Check "1: the manifest still names $legacyName as the exe, lists it, does not list $exeName, and records the package" (([IO.Path]::GetFileName($m1.exe) -eq $legacyName) -and (@($m1.files) -contains $legacyName) -and (@($m1.files) -notcontains $exeName) -and ($m1.packageSha256 -eq $sums[$zipName]))
  }
  Check '1: the side files are the package''s' (@(Same-AsPackage $o1).Count -eq 0)
  Check '1: no .new file left' (@(Files $o1.dir | Where-Object { $_ -like '*.new' -or $_ -like '*.rename-bak' }).Count -eq 0)

  if (-not $OlderExe) {   # (an older exe asks for the older name, which that release has: it would update, as it should)
  '== 3. a NEW-NAME deck <- a release that (wrongly) has only the old name: refused, nothing changed'
  $only = New-Temp 'oldonly'; $onlyPkg = Join-Path (New-Temp 'oldonlypkg') ([IO.Path]::GetFileNameWithoutExtension($zipName))
  Copy-Item -LiteralPath $pkg -Destination $onlyPkg -Recurse -Force
  Remove-Item -LiteralPath (Join-Path $onlyPkg $exeName) -Force
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::CreateFromDirectory($onlyPkg, (Join-Path $only $zipName), [IO.Compression.CompressionLevel]::Optimal, $true)
  Copy-Item (Join-Path $From $legacyName) (Join-Path $only $legacyName)
  $signOut = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'windows\package\sign-release.ps1') -NoBridge -Files ((Join-Path $only $legacyName) + ',' + (Join-Path $only $zipName)) 2>&1 | ForEach-Object { "$_" }
  Check '3: a scratch release with only the old name was signed' (($signOut -join "`n") -match 'verified every signature')
  $i3 = New-Install
  $before3 = @{}; foreach ($f in (Files $i3.dir)) { $before3[$f] = Sha (Join-Path $i3.dir $f) }
  $r3 = Run-Check $i3 $only 'onlyold'
  Check '3: the signature was good (the list itself is signed)' ($r3.log -match '\[update\] SHA256SUMS is signed by the release key')
  Check "3: refused with a clear note: the signed list has no line for $exeName, and nothing was changed" ($r3.log -match ('\[update\] the signed list has no line for ' + [regex]::Escape($exeName) + '.*nothing was changed'))
  $after3 = @{}; foreach ($f in (Files $i3.dir)) { $after3[$f] = Sha (Join-Path $i3.dir $f) }
  Check '3: no file changed, none added (no .old, no .new), none removed' ((@($before3.Keys | Where-Object { $after3[$_] -ne $before3[$_] }).Count -eq 0) -and ($after3.Count -eq $before3.Count))

  }   # -not $OlderExe
  '== 4. a BARE exe (no manifest) under the old name <- the release: updated in place, keeps its name'
  $b4 = New-Temp 'bare'
  Copy-Item $exe (Join-Path $b4 $legacyName)
  $r4 = Run-Check @{ dir = $b4; exeName = $legacyName } $From 'bare'
  $now4 = @(Files $b4)
  if ($caseB) {
    Check '4: the exe is the signed one already: up to date, nothing else appeared' (($r4.log -match '\[update\] up to date') -and ($now4.Count -eq 1))
  } else {
    Check "4: the file at its own path ($legacyName) is the signed exe now" ((Sha (Join-Path $b4 $legacyName)) -eq $sums[$exeName])
    Check '4: the exe that ran is beside it as .old, and it said the new one runs from the next start' ((Test-Path (Join-Path $b4 "$legacyName.old")) -and ((Sha (Join-Path $b4 "$legacyName.old")) -eq (Sha $exe)) -and ($r4.log -match '\[update\] staged - the new exe \([0-9a-f]{12}\) is in place'))
    Check "4: nothing else appeared (no $exeName, no other file): $($now4 -join ', ')" (-not (Test-Path (Join-Path $b4 $exeName)) -and ($now4.Count -eq 2))
  }
}
Check 'the temp folder the package was unpacked in is gone' (@(Get-ChildItem $env:TEMP -Directory -Filter 'claude-deck-package-*' -ErrorAction SilentlyContinue).Count -eq 0)
Start-Sleep -Milliseconds 500
Check 'no deck process left' (@($script:procs | Where-Object { -not $_.HasExited }).Count -eq 0)
foreach ($d in $script:temps) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
"update-package.ps1: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
