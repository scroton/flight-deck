# install.ps1 - put the native Flight Deck on this PC for the signed-in user. No admin; in the registry only its own
# "Apps & features" entry (HKCU, step 4b).
#   powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 [-AutoStart] [-DesktopShortcut] [-Mode local|ask]
#       [-Destination <folder>] [-StartMenuDir <folder>] [-StartupDir <folder>] [-DesktopDir <folder>] [-Source <package folder>]
#       [-NoShortcut] [-NoAppsEntry] [-AppsEntryRoot <registry path>] [-AppsEntryKey <name>] [-ReleaseTag <tag>]
#       [-Force] [-Setup [setup.ps1's own options]]
# What it does, and nothing else:
#   1. copies the package (the folder this script is in, or -Source) to -Destination
#       (default %LOCALAPPDATA%\Programs\FlightDeck; an install made before 2026-12-09 lives in ...\Programs\ClaudeDeckNative
#       and is updated THERE, in place: its exe is renamed to FlightDeck.exe, its "Claude Deck Native" shortcuts become
#       "Flight Deck" ones - the same end state the deck itself reaches at its first start, windows/src/rename.hpp);
#   2. writes "Flight Deck.lnk" in -StartMenuDir (default: your Start menu's Programs folder) pointing AT THE
#      EXE, carrying the AppUserModelID the deck's toasts are sent under (demo.claude-deck-native; windows/src/
#      notify.hpp) - without that pair Windows shows no toast. -Mode local (default): it starts `--local`, the deck of
#      this PC. -Mode ask: no argument, the exe asks once (this PC, or another deck's link);
#   3. with -AutoStart: the same shortcut in -StartupDir (default: your Startup folder), so the deck starts when you
#      sign in. It starts the exe itself - never cmd, PowerShell or wscript - so no console window can flash;
#      with -DesktopShortcut: the same shortcut on the Desktop (-DesktopDir; off unless asked for: setup.ps1 asks, default no);
#   4. writes install-manifest.json in the destination: the list uninstall.ps1 removes, and nothing beyond it.
#   4b. the "Apps & features" entry (Settings > Apps > Installed apps), for this user only: a key under -AppsEntryRoot
#      (default HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall) named -AppsEntryKey (default the edition's
#      program folder name, FlightDeck; an install in another folder gets that name and a short hash of its path, so it
#      never takes the entry of the install in the usual place). Decided before anything is copied: an entry of that name whose
#      folder holds no deck any more is taken over; one another live install holds makes this one use the hashed name (said). Its Uninstall button runs uninstall.vbs: uninstall.ps1
#      with no console window, then a message saying what went and where your settings and sessions stay. An update
#      writes it again, with the new version (DisplayVersion: the exe's version, and the release's tag when -ReleaseTag
#      names it); the exe itself puts its version there at each start (a self-update: windows/src/appsentry.hpp).
#      -NoAppsEntry: none (and an earlier install's entry for this folder is removed). The tests name a scratch root.
#   5. with -Setup: runs setup.ps1 from the destination, in this window - which AI coding agents you use, each made
#      ready, then "set up the rest" by one of them (setup.ps1 says what it does). Every argument install.ps1 does not
#      know is handed to it (-Agents, -StateDir, -NoStart, ...). Without -Setup it says how to run it. The one command
#      (install.ps1 at the repo root: irm ... | iex) fetches a release and runs this with -Setup.
# It never touches the deck's state (%APPDATA%\claude-deck-native) or the Electron deck - only setup.ps1 writes
# there, and only with -Setup. It starts nothing (setup.ps1 starts your agent's setup session only when you say so).
# Run it again from a newer package to update. The deck may be RUNNING: Windows will not overwrite a running exe but
# lets it be renamed, so the running one is moved aside (FlightDeck.exe.old) and the new one copied in under
# the real name; the running deck then offers the restart itself ("Deck update waiting", within half a minute) and
# removes the .old at its next start. A font or page file the running deck holds open is left when it is unchanged.
param(
  [string]$Source = '',
  [string]$Destination = '',
  [string]$StartMenuDir = '',
  [string]$StartupDir = '',
  [ValidateSet('local', 'ask')][string]$Mode = 'local',
  [switch]$AutoStart,
  [switch]$NoShortcut,
  [switch]$DesktopShortcut,
  [string]$DesktopDir = '',
  [switch]$NoAppsEntry,
  [string]$AppsEntryRoot = '',
  [string]$AppsEntryKey = '',
  [string]$ReleaseTag = '',
  [switch]$Force,
  [switch]$Setup
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ShortcutTools.ps1')

if (-not $Source) { $Source = $PSScriptRoot }
$Source = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\')
if (-not (Test-Path -LiteralPath (Join-Path $Source $DeckExeName))) { throw "no $DeckExeName in ${Source}: run this from an unzipped package (or pass -Source)" }
if (-not $Destination) {
  $Destination = Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckProgramsDir)
  # an install made before the rename is updated where it is, not copied a second time under the new folder name
  if ($DeckLegacyProgramsDir) {
    $legacyDir = Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckLegacyProgramsDir)
    if (-not (Test-Path -LiteralPath (Join-Path $Destination 'install-manifest.json')) -and (Test-Path -LiteralPath (Join-Path $legacyDir 'install-manifest.json'))) { $Destination = $legacyDir }
  }
}
if (-not $StartMenuDir) { $StartMenuDir = [Environment]::GetFolderPath('Programs') }
if (-not $StartupDir) { $StartupDir = [Environment]::GetFolderPath('Startup') }
if (-not $DesktopDir) { $DesktopDir = [Environment]::GetFolderPath('Desktop') }
$Destination = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
$StartMenuDir = [IO.Path]::GetFullPath($StartMenuDir).TrimEnd('\')
$StartupDir = [IO.Path]::GetFullPath($StartupDir).TrimEnd('\')
$DesktopDir = [IO.Path]::GetFullPath($DesktopDir).TrimEnd('\')
if (Test-SamePath $Source $Destination) { throw 'the package is already in the destination: unzip it somewhere else and run install.ps1 from there' }
if ($Destination.StartsWith($Source + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'the destination is inside the package folder' }

$manifestFile = Join-Path $Destination 'install-manifest.json'
$destExe = Join-Path $Destination $DeckExeName
$old = $null
if (Test-Path -LiteralPath $Destination) {
  if (Test-Path -LiteralPath $manifestFile) { $old = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json }
  elseif (@([IO.Directory]::GetFileSystemEntries($Destination)).Count -and -not $Force) {
    throw "$Destination exists, is not empty and was not made by this installer (no install-manifest.json). Choose another -Destination, or -Force."
  }
}
# ---- the "Apps & features" entry's key (step 4b writes it), decided BEFORE anything is copied: a refusal here leaves nothing
# half done. The usual folders (Programs\FlightDeck and the older Programs\ClaudeDeckNative) share the edition's name; another
# folder gets that name and a short hash of its path. The usual name already taken: by an entry whose folder holds no deck any
# more (deleted by hand, its manifest and exe gone) = taken over; by another LIVE install = this one gets the hashed name, and
# says so. Only a -AppsEntryKey named by hand that another live install holds is refused.
$appsEntry = $null
$entryRoot = if ($AppsEntryRoot) { $AppsEntryRoot.TrimEnd('\') } else { 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall' }
if (-not $entryRoot.StartsWith('HKCU:\', [StringComparison]::OrdinalIgnoreCase)) { throw '-AppsEntryRoot must be a key under HKCU: (the entry is this user''s alone)' }
$usual = @((Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckProgramsDir)))
if ($DeckLegacyProgramsDir) { $usual += (Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckLegacyProgramsDir)) }
$hashedName = "$DeckProgramsDir-" + [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes($Destination.ToLowerInvariant()))).Replace('-', '').Substring(0, 8).ToLowerInvariant()
# an entry's folder still holds a deck (its manifest or its exe, under either name)
function Test-LiveInstall([string]$loc) {
  if (-not $loc -or -not (Test-Path -LiteralPath $loc -PathType Container)) { return $false }
  foreach ($n in @('install-manifest.json', $DeckExeName, $DeckLegacyExeName) | Where-Object { $_ }) { if (Test-Path -LiteralPath (Join-Path $loc $n)) { return $true } }
  return $false
}
# who holds that key now: '' = nobody (free, or this folder's own), 'stale' = an entry for a folder with no deck in it, else the live folder
function Get-EntryHolder([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return '' }
  $loc = ('' + (Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue).InstallLocation).Trim()
  if (-not $loc -or (Test-SamePath $loc $Destination)) { return '' }
  if (Test-LiveInstall $loc) { return $loc }
  return 'stale'
}
$entryNote = ''
if ($AppsEntryKey) {
  $entryName = $AppsEntryKey
  if ($entryName -match '[\\/]') { throw "-AppsEntryKey is a name, not a path: '$entryName'" }
  $holder = Get-EntryHolder "$entryRoot\$entryName"
  if ($holder -and $holder -ne 'stale') { throw "the Apps & features entry $entryRoot\$entryName belongs to the install in ${holder}: name another with -AppsEntryKey, or -NoAppsEntry (nothing was installed)" }
} else {
  $entryName = if (@($usual | Where-Object { Test-SamePath $_ $Destination }).Count) { $DeckProgramsDir } else { $hashedName }
  $holder = Get-EntryHolder "$entryRoot\$entryName"
  if ($holder -eq 'stale') { $entryNote = "the entry $entryName named a folder with no deck in it any more: this install takes it over" }
  elseif ($holder) { $entryNote = "the entry $entryName belongs to the install in ${holder}: this one is $hashedName"; $entryName = $hashedName }
}
$entryPath = "$entryRoot\$entryName"
# A program folder under TEMP is a test's: no entry in this user's real Apps list unless -AppsEntryRoot names where it goes
# (setup-any-ai.ps1, test-package.ps1 and every other suite install into TEMP and must leave Settings > Apps as it was)
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$inTemp = $Destination.StartsWith($tempRoot + '\', [StringComparison]::OrdinalIgnoreCase)
if ($inTemp -and -not $AppsEntryRoot) { $NoAppsEntry = $true; $entryNote = 'a folder under TEMP is a test''s: no entry (-AppsEntryRoot names a key for one)' }

# An install made before 2026-12-09 holds ClaudeDeckNative.exe: that file becomes FlightDeck.exe (a running one is RENAMED, which
# Windows allows, and then moved aside below like any running exe), so the end state is the one the deck's own migration reaches;
# nothing named like the old exe is left, and the package's copy of it (the zip ships both names) is not installed.
$legacyExe = if ($DeckLegacyExeName) { Join-Path $Destination $DeckLegacyExeName } else { '' }
$legacyRenamed = $false
if ($legacyExe -and (Test-Path -LiteralPath $legacyExe)) {
  if (Test-FileLocked $legacyExe) {
    if ((Test-Path -LiteralPath $destExe) -and (Test-FileLocked $destExe)) { throw "both $DeckLegacyExeName and $DeckExeName are running from the destination: close the deck (all its windows), then run this again" }
    if (Test-Path -LiteralPath $destExe) { Remove-Item -LiteralPath $destExe -Force }
    try { [IO.File]::Move($legacyExe, $destExe); $legacyRenamed = $true }
    catch { throw "the deck is running as $DeckLegacyExeName and could not be renamed: close it (all its windows), then run this again" }
  } else { Remove-Item -LiteralPath $legacyExe -Force }
  foreach ($o in @(Get-ChildItem -LiteralPath $Destination -Filter ($DeckLegacyExeName + '.old*') -File -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue }
}
# The deck is running from the destination: its exe cannot be overwritten, but it can be moved aside.
$aside = "$destExe.old"; $movedAside = $false
if ((Test-Path -LiteralPath $Destination) -and (Test-FileLocked $destExe)) {
  if (Test-Path -LiteralPath $aside) {
    try { Remove-Item -LiteralPath $aside -Force -ErrorAction Stop }
    catch { throw "the deck is running from the destination and an older copy of it ($DeckExeName.old) is still in use too: restart the deck, or close it, then run this again" }
  }
  try { [IO.File]::Move($destExe, $aside) }
  catch { throw 'the deck is running from the destination and its exe could not be moved aside: close it (all its windows), then run this again' }
  $movedAside = $true
}

# ---- 1. the files
$files = @([IO.Directory]::GetFiles($Source, '*', 'AllDirectories') | ForEach-Object { $_.Substring($Source.Length + 1) } | Where-Object { $_ -ne 'install-manifest.json' -and (-not $DeckLegacyExeName -or $_ -ne $DeckLegacyExeName) })
New-Item -ItemType Directory -Force -Path $Destination | Out-Null
try {
  foreach ($rel in $files) {
    $to = Join-Path $Destination $rel; $from = Join-Path $Source $rel
    $dir = Split-Path -Parent $to
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    try { [IO.File]::Copy($from, $to, $true) }
    catch {
      # a file the running deck holds open (a font it loaded): nothing to do when it is the same file already
      $same = $movedAside -and (Test-Path -LiteralPath $to) -and ((Get-Item -LiteralPath $to).Length -eq (Get-Item -LiteralPath $from).Length)
      if ($same) { try { $same = (Get-FileHash -LiteralPath $to).Hash -eq (Get-FileHash -LiteralPath $from).Hash } catch { $same = $false } }
      if (-not $same) { throw }
    }
  }
} catch {
  # the running deck's exe goes back under its own name: a half-made update must not leave no exe behind
  if ($movedAside) { try { if (Test-Path -LiteralPath $destExe) { Remove-Item -LiteralPath $destExe -Force }; [IO.File]::Move($aside, $destExe) } catch { } }
  if ($legacyRenamed) { try { [IO.File]::Move($destExe, $legacyExe) } catch { } }
  throw
}
# an update: what the older version installed and this one no longer has goes
if ($old -and $old.files) {
  foreach ($rel in $old.files) {
    if ($files -notcontains $rel -and -not ($DeckLegacyExeName -and $rel -eq $DeckLegacyExeName)) { $p = Join-Path $Destination $rel; if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force } }
  }
}

# ---- 2. and 3. the shortcuts (always straight at the exe)
$arguments = ''
if ($Mode -eq 'local') { $arguments = '--local' }
$shortcuts = @()
if ($old -and $old.shortcuts) { $shortcuts = @($old.shortcuts) }      # an update keeps removing what the first install made
# an older install's shortcuts under the older name ("Claude Deck Native.lnk", in the Start menu and, with -AutoStart, in Startup):
# each one that started the older exe becomes a "Flight Deck.lnk" beside it, with the same arguments, and the old one goes
if ($DeckLegacyShortcutName) {
  foreach ($s in @($shortcuts)) {
    if (-not $s -or (Split-Path -Leaf $s) -ne $DeckLegacyShortcutName -or -not (Test-Path -LiteralPath $s -PathType Leaf)) { continue }
    $t = $null; try { $t = Read-DeckShortcut $s } catch { }
    if (-not $t -or -not ((Test-SamePath $t.Target $legacyExe) -or (Test-SamePath $t.Target $destExe))) { continue }
    $nl = Join-Path (Split-Path -Parent $s) $DeckShortcutName
    Write-DeckShortcut $nl $destExe $t.Arguments
    Remove-Item -LiteralPath $s -Force
    $shortcuts = @($shortcuts | Where-Object { $_ -ne $s })
    if ($shortcuts -notcontains $nl) { $shortcuts += $nl }
  }
}
function Add-Shortcut([string]$dir) {
  $lnk = Join-Path $dir $DeckShortcutName
  Write-DeckShortcut $lnk $destExe $arguments
  if ($script:shortcuts -notcontains $lnk) { $script:shortcuts += $lnk }
  return $lnk
}
$startLnk = $null; $autoLnk = $null; $deskLnk = $null
if (-not $NoShortcut) { $startLnk = Add-Shortcut $StartMenuDir }
if ($AutoStart) { $autoLnk = Add-Shortcut $StartupDir }
if ($DesktopShortcut) { $deskLnk = Add-Shortcut $DesktopDir }
# (an update run without -DesktopShortcut leaves the Desktop shortcut an earlier install or setup.ps1 made: uninstall removes it)
if (-not $deskLnk) { $deskLnk = $shortcuts | Where-Object { Test-SamePath (Split-Path -Parent $_) $DesktopDir } | Select-Object -First 1 }
# (an update run without -AutoStart leaves an auto-start entry an earlier install made: uninstall removes it)
if (-not $autoLnk) { $autoLnk = $shortcuts | Where-Object { Test-SamePath (Split-Path -Parent $_) $StartupDir } | Select-Object -First 1 }

# ---- 4. the manifest. The version: the package's VERSION (the number people see: 0.9.0 = release 41), else the exe's own
$version = if (Test-Path -LiteralPath (Join-Path $Destination 'VERSION')) { ([IO.File]::ReadAllText((Join-Path $Destination 'VERSION'))).Trim() } else { '' }
if (-not $version) { $version = ('' + (Get-Item -LiteralPath $destExe).VersionInfo.FileVersion).Trim() }
# ---- 4b. the "Apps & features" entry (per user, HKCU), under the key decided before step 1
# an earlier install's entry under another key (or none now): it goes, when it is this folder's
if ($old -and $old.appsEntry -and ($NoAppsEntry -or $old.appsEntry -ne $entryPath) -and (Test-Path -LiteralPath $old.appsEntry)) {
  $loc = (Get-ItemProperty -LiteralPath $old.appsEntry -ErrorAction SilentlyContinue).InstallLocation
  if ($loc -and (Test-SamePath $loc $Destination)) { Remove-Item -LiteralPath $old.appsEntry -Recurse -Force }
}
if (-not $NoAppsEntry) {
  if (Test-Path -LiteralPath $entryPath) { Remove-Item -LiteralPath $entryPath -Recurse -Force }   # (a stale one taken over: none of its old values stay)
  New-Item -Path $entryPath -Force | Out-Null
  $wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
  $vbs = Join-Path $Destination 'uninstall.vbs'
  $kb = 0; foreach ($rel in $files) { $kb += (Get-Item -LiteralPath (Join-Path $Destination $rel)).Length }; $kb = [int][Math]::Ceiling($kb / 1024)
  $shown = $version; if ($ReleaseTag) { $shown = "$version ($ReleaseTag)" }
  $vals = [ordered]@{
    DisplayName = $DeckEdition.Shortcut; DisplayVersion = $shown; DisplayIcon = "$destExe,0"; InstallLocation = $Destination
    UninstallString = "`"$wscript`" //Nologo `"$vbs`""; QuietUninstallString = "`"$wscript`" //Nologo `"$vbs`" /quiet"
    InstallDate = (Get-Date).ToString('yyyyMMdd'); URLInfoAbout = "https://github.com/$($DeckEdition.ReleasesRepo)"
  }
  foreach ($k in $vals.Keys) { New-ItemProperty -LiteralPath $entryPath -Name $k -Value $vals[$k] -PropertyType String -Force | Out-Null }
  foreach ($k in 'NoModify', 'NoRepair') { New-ItemProperty -LiteralPath $entryPath -Name $k -Value 1 -PropertyType DWord -Force | Out-Null }
  New-ItemProperty -LiteralPath $entryPath -Name 'EstimatedSize' -Value $kb -PropertyType DWord -Force | Out-Null
  $appsEntry = $entryPath
}

$manifest = [ordered]@{
  product = $DeckEdition.Shortcut; version = $version; installedAt = (Get-Date).ToString('o')
  destination = $Destination; exe = $destExe; mode = $Mode; appUserModelId = $DeckAppId
  shortcuts = @($shortcuts); autoStart = [bool]$autoLnk; desktopShortcut = [bool]$deskLnk
  appsEntry = $appsEntry; releaseTag = $(if ($ReleaseTag) { $ReleaseTag } else { $null })
  files = @($files)
}
Set-Content -LiteralPath $manifestFile -Value ($manifest | ConvertTo-Json -Depth 5) -Encoding UTF8

Write-Host "installed $($DeckEdition.Shortcut) $version"
if ($movedAside) { Write-Host ('  the deck is running: it will offer the restart itself ("Deck update waiting", within half a minute). Its old exe was moved to ' + $DeckExeName + '.old and goes at the deck''s next start.') }
Write-Host "  program     $Destination  ($($files.Count) files)"
if ($startLnk) { Write-Host "  Start menu  $startLnk  ->  $DeckExeName $arguments" } else { Write-Host '  Start menu  (no shortcut asked for; the exe makes its own entry the first time it runs)' }
if ($autoLnk) { Write-Host "  auto-start  $autoLnk  (starts the deck when you sign in)" } else { Write-Host '  auto-start  off (run install.ps1 -AutoStart to turn it on)' }
if ($deskLnk) { Write-Host "  Desktop     $deskLnk" } else { Write-Host '  Desktop     no shortcut (install.ps1 -DesktopShortcut makes one; setup.ps1 asks)' }
if ($appsEntry) { Write-Host "  Apps        `"$($DeckEdition.Shortcut)`" in Settings > Apps > Installed apps ($appsEntry): its Uninstall removes this, keeps your settings and sessions$(if ($entryNote) { " ($entryNote)" })" } else { Write-Host "  Apps        no entry in Apps & features ($(if ($entryNote) { $entryNote } else { '-NoAppsEntry' }))" }
$guide = Join-Path $Destination 'docs\USER-GUIDE.md'
if (Test-Path -LiteralPath $guide) { Write-Host "  guides      $guide, $(Join-Path $Destination 'docs\setup-guide.html')  (the deck's palette, Ctrl+Shift+P: Open the user guide)" }
Write-Host "  state       $(Join-Path $env:APPDATA $DeckStateDir)  (made by the deck when it first runs; never touched by this script)"
Write-Host "  uninstall   powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Destination 'uninstall.ps1')`""

# ---- 5. the first-run setup (setup.ps1), when asked for
$setupScript = Join-Path $Destination 'setup.ps1'
if ($Setup) {
  if (-not (Test-Path -LiteralPath $setupScript)) { throw "no setup.ps1 in $Destination (an older package?)" }
  Write-Host ''
  $more = @(); if ($DesktopShortcut -and ([IO.File]::ReadAllText($setupScript) -match '\$DesktopShortcut')) { $more = @('-DesktopShortcut', 'yes', '-DesktopDir', $DesktopDir) }   # made above: setup.ps1 need not ask
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -ProgramDir $Destination @more @args
  if ($LASTEXITCODE) { exit $LASTEXITCODE }
} elseif (Test-Path -LiteralPath $setupScript) {
  Write-Host "  setup       powershell -NoProfile -ExecutionPolicy Bypass -File `"$setupScript`"  (which agents you use, then the rest by one of them)"
}
