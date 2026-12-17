# uninstall.ps1 - remove what install.ps1 put on this PC, and only that.
#   powershell -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1 [-Destination <folder>] [-Gui | -Quiet]
# It reads <Destination>\install-manifest.json (default: the folder this script is in when that holds one, else
# %LOCALAPPDATA%\Programs\FlightDeck, else the ...\ClaudeDeckNative folder an install made before 2026-12-09 lives in) and removes:
#   - every shortcut the manifest lists (Start menu, auto-start) - but only one that still points at this install's
#     exe (FlightDeck.exe, or the ClaudeDeckNative.exe it was called before): a shortcut you re-pointed at something else
#     is yours and stays;
#   - every file the manifest lists, then the folders that are empty afterwards, then the manifest;
#   - its "Apps & features" entry (the manifest's appsEntry), when that entry is still this folder's.
# -Gui (what the entry's Uninstall button runs, through uninstall.vbs, with no console): the outcome in a message box -
# what went, and where your settings and sessions stay - or why nothing was removed. -Quiet: no box (QuietUninstallString).
# (A test names a file for the message instead: CLAUDE_DECK_UNINSTALL_MESSAGE_FILE.)
# A file in the program folder that install.ps1 did not put there stays, and the folder with it.
# IT NEVER REMOVES YOUR STATE: %APPDATA%\claude-deck-native (config.json, local\tiles.json, local\settings.json,
# the cloud panes' sign-ins) is the deck's own and stays; delete that folder yourself if you want it gone.
# Nothing of the Electron deck is touched.
param([string]$Destination = '', [switch]$Gui, [switch]$Quiet)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ShortcutTools.ps1')
# the outcome, said where a person who pressed Uninstall in Settings sees it (no console there)
function Say-Outcome([string]$text, [bool]$failed) {
  if (-not $Gui -or $Quiet) { return }
  $file = $env:CLAUDE_DECK_UNINSTALL_MESSAGE_FILE
  if ($file) { [IO.File]::WriteAllText($file, $(if ($failed) { "FAILED`n" } else { "OK`n" }) + $text, (New-Object Text.UTF8Encoding $false)); return }
  try { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show($text, "$($DeckEdition.Shortcut) - uninstall", 'OK', $(if ($failed) { 'Warning' } else { 'Information' })) } catch { }
}
$stateFolder = Join-Path $env:APPDATA $DeckStateDir
trap { Say-Outcome ("$($DeckEdition.Shortcut) was NOT uninstalled: " + $_.Exception.Message + "`n`nNothing more was removed. Your settings and sessions are where they were.") $true; break }

if (-not $Destination) {
  if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'install-manifest.json')) { $Destination = $PSScriptRoot }
  else {
    $Destination = Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckProgramsDir)
    if ($DeckLegacyProgramsDir -and -not (Test-Path -LiteralPath (Join-Path $Destination 'install-manifest.json')) -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckLegacyProgramsDir) 'install-manifest.json'))) { $Destination = Join-Path $env:LOCALAPPDATA ('Programs\' + $DeckLegacyProgramsDir) }
  }
}
$Destination = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
$manifestFile = Join-Path $Destination 'install-manifest.json'
if (-not (Test-Path -LiteralPath $manifestFile)) { throw "nothing to uninstall: no install-manifest.json in $Destination" }
$m = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json
$exe = Join-Path $Destination $DeckExeName
$exes = @($exe); if ($DeckLegacyExeName) { $exes += (Join-Path $Destination $DeckLegacyExeName) }       # either naming
if (@($exes | Where-Object { Test-FileLocked $_ }).Count) { throw 'the deck is running: close it (all its windows), then run this again' }
Set-Location -LiteralPath ([IO.Path]::GetPathRoot($Destination))      # never stand in the folder being removed

$kept = @()
foreach ($lnk in @($m.shortcuts)) {
  if (-not $lnk -or -not (Test-Path -LiteralPath $lnk -PathType Leaf)) { continue }
  $target = ''
  try { $target = (Read-DeckShortcut $lnk).Target } catch { }
  if (@($exes | Where-Object { Test-SamePath $target $_ }).Count) { Remove-Item -LiteralPath $lnk -Force; Write-Host "removed  $lnk" }
  else { $kept += $lnk; Write-Host "kept     $lnk  (it points at '$target', not at this install)" }
}
$dirs = @{}
foreach ($rel in @($m.files)) {
  if (-not $rel -or [IO.Path]::IsPathRooted($rel) -or $rel -match '(^|\\)\.\.(\\|$)') { continue }     # only below the destination
  $p = Join-Path $Destination $rel
  if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
  $d = Split-Path -Parent $p
  while ($d -and $d.Length -gt $Destination.Length) { $dirs[$d] = $true; $d = Split-Path -Parent $d }
}
# the "Apps & features" entry install.ps1 wrote (step 4b), when it still names this folder
if ($m.appsEntry -and (Test-Path -LiteralPath $m.appsEntry)) {
  $loc = (Get-ItemProperty -LiteralPath $m.appsEntry -ErrorAction SilentlyContinue).InstallLocation
  if (-not $loc -or (Test-SamePath $loc $Destination)) { Remove-Item -LiteralPath $m.appsEntry -Recurse -Force; Write-Host "removed  the Apps & features entry ($($m.appsEntry))" }
  else { Write-Host "kept     the Apps & features entry $($m.appsEntry) (it names another folder: $loc)" }
}
Remove-Item -LiteralPath $manifestFile -Force
# what an update of a running deck left (install.ps1 moves the running exe aside) and the deck never got to remove
foreach ($x in $exes) { foreach ($o in @(Get-ChildItem -LiteralPath $Destination -Filter ((Split-Path -Leaf $x) + '.old*') -File -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue } }
foreach ($d in ($dirs.Keys | Sort-Object { $_.Length } -Descending)) {
  if ((Test-Path -LiteralPath $d) -and -not @([IO.Directory]::GetFileSystemEntries($d)).Count) { [IO.Directory]::Delete($d) }
}
$left = @()
if (Test-Path -LiteralPath $Destination) { $left = @([IO.Directory]::GetFileSystemEntries($Destination)) }
if (-not $left.Count) {
  if (Test-Path -LiteralPath $Destination) { [IO.Directory]::Delete($Destination) }
  Write-Host "removed  $Destination"
} else {
  Write-Host "removed  the installed files from $Destination; the folder stays because it holds what this installer did not put there:"
  $left | ForEach-Object { Write-Host "           $_" }
}
Write-Host "kept     your state: $(Join-Path $env:APPDATA $DeckStateDir)  (never removed by this script)"
Say-Outcome ("$($DeckEdition.Shortcut) is uninstalled: its program files, its shortcuts and its entry in Apps & features.`n`n" +
  "Kept, as they were:`n" +
  "- your settings, tiles and layout: $stateFolder`n" +
  "- your sessions' conversations, where each AI keeps them (Claude Code: the .claude folders in your home folder; Gemini: .gemini; Codex: .codex; Grok: .grok)`n`n" +
  "Delete those folders yourself if you want them gone. Installing $($DeckEdition.Shortcut) again finds them.") $false
