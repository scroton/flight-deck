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
# Every run is `--shot` on a TEMP --state-dir with a TEMP --home: no window, no Claude session, no port.
# -HeldOld (case A only, and only for an exe built since 2026-12-07): one more update with an earlier <exe>.old that
# cannot be deleted or replaced, as when a deck left running has already staged one update and its own image is that
# .old; and a second check in the same run, which must say the restart is pending, not "up to date".
param([Parameter(Mandatory = $true)][string]$From, [string]$Exe = '', [switch]$HeldOld)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $root 'windows\edition.ps1')
$exeName = $DeckEdition.Exe
$exe = if ($Exe) { (Resolve-Path $Exe).Path } else { Join-Path $root ('windows\build\' + $exeName) }
$From = (Resolve-Path $From).Path
$env:CLAUDE_DECK_LINK = $null
$env:CLAUDE_DECK_AGY = Join-Path $env:TEMP 'cdn-upd-no-agy\agy.exe'
$script:pass = 0; $script:fail = 0; $script:temps = @(); $script:procs = @()
function Check([string]$what, $cond) { if ($cond) { $script:pass++; "  ok    $what" } else { $script:fail++; "  FAIL  $what" } }
function New-Temp([string]$tag) { $d = Join-Path $env:TEMP ("cdn-upd-$tag-" + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Force $d | Out-Null; $script:temps += $d; $d }
function Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
function Files([string]$dir) { @([IO.Directory]::GetFiles($dir, '*', 'AllDirectories') | ForEach-Object { $_.Substring($dir.Length + 1) }) }

# ---- the signed list
$sums = @{}; foreach ($l in (Get-Content (Join-Path $From 'SHA256SUMS'))) { if ($l -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $sums[$Matches[2].Trim()] = $Matches[1].ToLower() } }
$zipName = @($sums.Keys | Where-Object { $_ -like '*.zip' })[0]
if (-not $sums[$exeName] -or -not $zipName) { throw "SHA256SUMS in $From names no $exeName or no zip" }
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
function New-Install([switch]$Fresh) {
  $inst = New-Temp 'inst'
  Copy-Item (Join-Path $pkg '*') $inst -Recurse -Force
  Copy-Item $exe (Join-Path $inst $exeName) -Force
  $side = @($pkgFiles | Where-Object { $_ -like 'renderer\*' -or $_ -like 'skills\*' -or $_ -like 'bin\*' })
  if ($side.Count -lt 3) { throw 'the package has no side files to make stale' }
  $changed = $side[0]; $deleted = $side[$side.Count - 1]
  if ($Fresh) {
    # as install.ps1 leaves it: every file the package's, a manifest that names no package
    $manifest = [ordered]@{ product = $DeckEdition.Shortcut; version = '0.0.0'; installedAt = '2026-11-25T13:00:00.0000000-05:00'; destination = $inst
      exe = (Join-Path $inst $exeName); mode = 'local'; appUserModelId = 'test.update-package'; shortcuts = @('C:\nowhere\a.lnk'); autoStart = $false; files = @($pkgFiles) }
    Set-Content -LiteralPath (Join-Path $inst 'install-manifest.json') -Value ($manifest | ConvertTo-Json -Depth 5) -Encoding UTF8
    return @{ dir = $inst; changed = $changed; deleted = $deleted }
  }
  [IO.File]::AppendAllText((Join-Path $inst $changed), "`n/* stale: an older package's copy */`n")
  Remove-Item -LiteralPath (Join-Path $inst $deleted) -Force
  New-Item -ItemType Directory -Force (Join-Path $inst 'renderer\gone') | Out-Null
  [IO.File]::WriteAllText((Join-Path $inst 'renderer\gone\old-only.txt'), 'a file only the older package had')
  [IO.File]::WriteAllText((Join-Path $inst 'mine.txt'), 'the user''s own file: never the installer''s to remove')
  $manifest = [ordered]@{ product = $DeckEdition.Shortcut; version = '0.0.0'; installedAt = '2026-11-25T13:00:00.0000000-05:00'; destination = $inst
    exe = (Join-Path $inst $exeName); mode = 'local'; appUserModelId = 'test.update-package'; shortcuts = @('C:\nowhere\a.lnk'); autoStart = $false
    files = @($pkgFiles + 'renderer\gone\old-only.txt') }
  Set-Content -LiteralPath (Join-Path $inst 'install-manifest.json') -Value ($manifest | ConvertTo-Json -Depth 5) -Encoding UTF8   # with a byte-order mark, as install.ps1 writes it
  @{ dir = $inst; changed = $changed; deleted = $deleted }
}
function Run-Check($inst, [string]$from, [string]$name, [switch]$Twice) {
  $st = New-Temp 'st'; $hm = New-Temp 'home'; $png = Join-Path $st "$name.png"
  $env:CLAUDE_DECK_UPDATE_FROM = $from
  $again = if ($Twice) { '; tap ctrl+shift+P; wait 300; text Check for updates; wait 200; tap enter; wait 12000' } else { '' }
  $a = "--local --state-dir `"$st`" --home `"$hm`" --after 1200 --size 1400x900 --shell cmd.exe --shot `"$png`" --do `"click 60 800; wait 800; tap ctrl+shift+P; wait 300; text Check for updates; wait 200; tap enter; wait 25000$again`""
  $p = Start-Process -FilePath (Join-Path $inst.dir $exeName) -ArgumentList $a -Wait -PassThru
  $env:CLAUDE_DECK_UPDATE_FROM = $null
  $script:procs += $p
  $dl = Get-Content (Join-Path $st 'local\deck.log') -Raw -ErrorAction SilentlyContinue
  @{ exit = $p.ExitCode; log = [string]$dl }
}
function Same-AsPackage($inst) {
  $bad = @()
  foreach ($rel in $pkgFiles) {
    if ($rel -eq $exeName) { continue }
    $to = Join-Path $inst.dir $rel
    if (-not (Test-Path -LiteralPath $to) -or (Sha $to) -ne (Sha (Join-Path $pkg $rel))) { $bad += $rel }
  }
  $bad
}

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
Check "every side file is the package's now ($($pkgFiles.Count - 1) files)" ($diff.Count -eq 0)
if ($diff.Count) { $diff | Select-Object -First 5 | ForEach-Object { "        differs: $_" } }
Check 'the changed file is the package''s again, the deleted one is back' (((Sha (Join-Path $i.dir $i.changed)) -eq (Sha (Join-Path $pkg $i.changed))) -and (Test-Path -LiteralPath (Join-Path $i.dir $i.deleted)))
Check 'the file only the older package had is gone' (-not (Test-Path (Join-Path $i.dir 'renderer\gone\old-only.txt')))
Check 'the user''s own file is still there' (Test-Path (Join-Path $i.dir 'mine.txt'))
Check 'the exe is the signed one' ((Sha (Join-Path $i.dir $exeName)) -eq $sums[$exeName])
$m = Get-Content -LiteralPath (Join-Path $i.dir 'install-manifest.json') -Raw | ConvertFrom-Json
Check 'the manifest names the package (packageSha256 = the zip''s signed hash)' ($m.packageSha256 -eq $sums[$zipName])
Check 'the manifest lists the package''s files, without the one that went' ((@($m.files).Count -eq $pkgFiles.Count) -and (@($m.files) -notcontains 'renderer\gone\old-only.txt') -and (@($m.files) -contains $exeName))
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
Check 'the temp folder the package was unpacked in is gone' (@(Get-ChildItem $env:TEMP -Directory -Filter 'claude-deck-package-*' -ErrorAction SilentlyContinue).Count -eq 0)
Start-Sleep -Milliseconds 500
Check 'no deck process left' (@($script:procs | Where-Object { -not $_.HasExited }).Count -eq 0)
foreach ($d in $script:temps) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue }
"update-package.ps1: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
