# windows/test/version.ps1 - THE NUMBER PEOPLE SEE is the file VERSION at the repo root (2026-12-17: release 41 =
# 0.9.0, release 42 = 1.0.0). Every place that says it must say the same; this fails when one does not.
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/version.ps1 [-Exe <FlightDeck.exe>] [-Root <tree>]
# The places: core/deck/version.hpp (the compiler and the exe's version resource), package.json and package-lock.json
# (the Electron deck: app.getVersion()), tools/public-export/overlay/package.json (the public tree), and the scripts that
# READ the file - windows/build.ps1 (refuses a build that disagrees), windows/package/make-package.ps1 (its -Version, and
# the file goes into the package), windows/package/install.ps1 (the Apps & features entry), mac/tools/make-app.sh
# (CFBundleShortVersionString). With -Exe (or a built windows\build exe): its FileVersion too. The release TAG
# (native-<date>-<commit>) is not this number: the updaters compare that, and nothing here touches it.
# Then the same checks on a copy of those files with ONE of them changed: each must be caught.
param([string]$Exe = '', [string]$Root = '')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (-not $Root) { $Root = $repo }
# the public tree has no lock file and not the tools that made it: those places are the private checkout's alone
$privateOnly = if (Test-Path -LiteralPath (Join-Path $Root 'tools\public-export')) { @() } else { 'package-lock.json', 'package-lock.json packages', 'tools\public-export\overlay\package.json', 'tools\public-export\export.py' }
$script:pass = 0; $script:fail = 0
function Check([string]$what, $cond, [string]$detail = '') { if ($cond) { $script:pass++; "  ok    $what" } else { $script:fail++; "  FAIL  $what $detail" } }
function Read-T([string]$p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { '' } }
# what each place says (or whether a script reads VERSION); '' = the place is missing
function Places([string]$r) {
  $o = [ordered]@{}
  $o['VERSION'] = (Read-T (Join-Path $r 'VERSION')).Trim()
  $h = Read-T (Join-Path $r 'core\deck\version.hpp')
  $o['version.hpp'] = [regex]::Match($h, '(?m)^#define CLAUDE_DECK_NATIVE_VERSION "([^"]+)"').Groups[1].Value
  $o['version.hpp commas'] = ([regex]::Match($h, '(?m)^#define CLAUDE_DECK_NATIVE_VERSION_COMMAS (\d+),(\d+),(\d+),\d+').Groups | Select-Object -Skip 1 | ForEach-Object { $_.Value }) -join '.'
  foreach ($f in 'package.json', 'tools\public-export\overlay\package.json') { $j = $null; try { $j = (Read-T (Join-Path $r $f)) | ConvertFrom-Json } catch { }; $o[$f] = if ($j) { [string]$j.version } else { '' } }
  $l = Read-T (Join-Path $r 'package-lock.json')   # (read by pattern: Windows PowerShell's JSON reader refuses its "" key)
  $o['package-lock.json'] = [regex]::Match($l, '^\{\s*"name":\s*"[^"]*",\s*"version":\s*"([^"]+)"').Groups[1].Value
  $o['package-lock.json packages'] = [regex]::Match($l, '"packages":\s*\{\s*"":\s*\{\s*"name":\s*"[^"]*",\s*"version":\s*"([^"]+)"').Groups[1].Value
  return $o
}
function Readers([string]$r) {
  [ordered]@{
    'windows\build.ps1' = (Read-T (Join-Path $r 'windows\build.ps1')) -match "Join-Path \`$root 'VERSION'"
    'windows\package\make-package.ps1' = (Read-T (Join-Path $r 'windows\package\make-package.ps1')) -match "Join-Path \`$Root 'VERSION'"
    'windows\package\install.ps1' = (Read-T (Join-Path $r 'windows\package\install.ps1')) -match "Join-Path \`$Destination 'VERSION'"
    'mac\tools\make-app.sh' = (Read-T (Join-Path $r 'mac\tools\make-app.sh')) -match '"\$REPO/VERSION"'
    'tools\public-export\export.py' = (Read-T (Join-Path $r 'tools\public-export\export.py')) -match "'VERSION',"
  }
}
function Disagree([string]$r) {
  $p = Places $r; $v = $p['VERSION']; $bad = @()
  if ($v -notmatch '^\d+\.\d+\.\d+$') { $bad += "VERSION ('$v') is not a number like 0.9.0" }
  foreach ($k in @($p.Keys)) { if ($k -ne 'VERSION' -and $privateOnly -notcontains $k -and $p[$k] -ne $v) { $bad += "$k says '$($p[$k])'" } }
  $rd = Readers $r; foreach ($k in @($rd.Keys)) { if ($privateOnly -notcontains $k -and -not $rd[$k]) { $bad += "$k does not read VERSION" } }
  return ,$bad
}

'== the repo: every place says what VERSION says'
$bad = Disagree $Root
Check "VERSION = $((Places $Root)['VERSION']); version.hpp, package.json, package-lock.json, the public package.json agree; build.ps1, make-package.ps1, install.ps1, make-app.sh and the export read the file" (-not $bad.Count) ($bad -join '; ')
if (-not $Exe) { . (Join-Path $Root 'windows\edition.ps1'); $c = Join-Path $Root ('windows\build\' + $DeckEdition.Exe); if (Test-Path -LiteralPath $c) { $Exe = $c } }
if ($Exe) {
  $fv = ('' + (Get-Item -LiteralPath $Exe).VersionInfo.FileVersion).Trim()
  Check "the exe's own version ($fv) is VERSION's ($Exe)" ($fv -eq (Places $Root)['VERSION'])
} else { '  (no exe built here: its version resource not checked)' }

'== each place changed on its own, in a copy: caught'
$work = Join-Path $env:TEMP ('cdn-version-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$files = @('VERSION', 'core\deck\version.hpp', 'package.json', 'package-lock.json', 'tools\public-export\overlay\package.json', 'windows\build.ps1', 'windows\package\make-package.ps1', 'windows\package\install.ps1', 'mac\tools\make-app.sh', 'tools\public-export\export.py') | Where-Object { $privateOnly -notcontains $_ }
function Fresh { if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }; foreach ($f in $files) { $t = Join-Path $work $f; New-Item -ItemType Directory -Force (Split-Path -Parent $t) | Out-Null; Copy-Item -LiteralPath (Join-Path $Root $f) -Destination $t } }
$v = (Places $Root)['VERSION']
$cases = @(
  @('VERSION', { param($t) $t -replace [regex]::Escape($v), '9.9.9' }),
  @('core\deck\version.hpp', { param($t) $t -replace ('CLAUDE_DECK_NATIVE_VERSION "' + [regex]::Escape($v) + '"'), 'CLAUDE_DECK_NATIVE_VERSION "9.9.9"' }),
  @('core\deck\version.hpp', { param($t) $t -replace 'CLAUDE_DECK_NATIVE_VERSION_COMMAS \d+,\d+,\d+', 'CLAUDE_DECK_NATIVE_VERSION_COMMAS 9,9,9' }),
  @('package.json', { param($t) $t -replace ('"version": "' + [regex]::Escape($v) + '"'), '"version": "9.9.9"' }),
  @('package-lock.json', { param($t) ([regex]'"version": "[^"]+"').Replace($t, '"version": "9.9.9"', 1) }),
  @('tools\public-export\overlay\package.json', { param($t) $t -replace ('"version": "' + [regex]::Escape($v) + '"'), '"version": "9.9.9"' }),
  @('mac\tools\make-app.sh', { param($t) $t -replace '"\$REPO/VERSION"', '"$REPO/NOT-VERSION"' }),
  @('windows\package\install.ps1', { param($t) $t -replace "Join-Path \`$Destination 'VERSION'", "Join-Path `$Destination 'NOTVERSION'" }))
try {
  foreach ($c in ($cases | Where-Object { $privateOnly -notcontains $_[0] })) {
    Fresh
    $f = Join-Path $work $c[0]; [IO.File]::WriteAllText($f, (& $c[1] ([IO.File]::ReadAllText($f))))
    $b = Disagree $work
    Check "a change to $($c[0]) alone is caught ($($b -join '; '))" ($b.Count -ge 1)
  }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
"version.ps1: $($script:pass) passed, $($script:fail) failed"
if ($script:fail) { exit 1 }
