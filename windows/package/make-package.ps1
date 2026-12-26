# windows/package/make-package.ps1 - assemble the native deck as a folder that runs without a checkout, and zip it.
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/package/make-package.ps1 [-Exe <FlightDeck.exe>]
#       [-Version 0.9.0] [-OutDir <folder>] [-NoUserswitch] [-NoZip]
# -Version: by default the repo's VERSION file (the number people see; 0.9.0 = release 41, 1.0.0 = release 42), which the
# exe's own version must say too (the package refuses an exe that says another); it names the package and goes into it.
# Output: <OutDir>\FlightDeck-<version>\  and  <OutDir>\FlightDeck-<version>-win-x64.zip
# and, with the zip, the RELEASE FOLDER <OutDir>\release-<version>\ holding exactly the files a release publishes and
# sign-release.ps1 signs: FlightDeck.exe, ClaudeDeckNative.exe (the same bytes: THE BRIDGE, see below) and the zip.
# (OutDir defaults to windows/package/out, which is git-ignored). Prints the size and the sha256 of the zip.
#
# THE BRIDGE (2026-12-09, the rename to Flight Deck): a deck on release 32 or older is installed as ClaudeDeckNative.exe and its
# updater asks the release for an asset of that name and a zip whose root holds a file of that name, with the signed hash
# (RENAME-MAP.md section 3). So the exe goes into the package, the zip's root and the release folder under BOTH names, one hash,
# until the owner says no deck on release 32 or older is left (the edition's DECK_EDITION_LEGACY_EXE; the public edition has none).
#
# What goes in is EXACTLY what the exe reads beside itself (PACKAGING.md has the why of every line):
#   FlightDeck.exe, ClaudeDeckNative.exe   the same bytes twice (the bridge)
#   assets\fonts\**                      the bundled console fonts (app.cpp loadBundledFonts: `assets\fonts` beside the
#                                        exe) - also served to a browser desk (/desk/assets/fonts/...)
#   renderer\phone\*                     the phone page, its icons, manifest and service worker (core/deck/server.cpp)
#   renderer\index.html, style.css, js\*.js, desk\bridge.js      the browser desk (deskFileAllowed)
#   lib\layout.js, lib\trustprompt.js    the two lib files the desk page loads (renderer\index.html; core/deck/server.cpp deskFileAllowed)
#   lib\codexprompts.js, lib\grokprompts.js   a Codex and a Grok tile's prompts: /codexprompts.js, /grokprompts.js for the
#                                        phone, ../lib/ for the desk (2026-12-17)
#   node_modules\@xterm\...              the three xterm files the routes serve, where the routes look for them
#   LICENSES\, README.txt, install.ps1, uninstall.ps1, uninstall.vbs (what the Apps & features entry runs: uninstall.ps1
#                                        with no console), import-from-electron.ps1, ShortcutTools.ps1, setup.ps1
#   docs\USER-GUIDE.md, docs\setup-guide.html   the user guide and the setup guide, to read later (the palette's "Open the
#                                        user guide"; Electron ships them in resources\docs: parity row A13)
#   bin\userswitch                       the account-move script (core/deck/platform.cpp userswitchPath looks in <asset
#                                        root>\bin after ~\.local\bin): without it a person with two Claude accounts cannot
#                                        move a session (parity row A14). In both editions; -NoUserswitch leaves it out
#   setup\setup-prompt.md               the prompt setup.ps1 hands to the setup session of the person's agent (from setup\ in the repo)
#   skills\<name>\**, skills-gemini\<name>\**, skills-codex\<name>\**, skills-grok\<name>\**   THE DECK'S SKILLS, for each kind of session
#                                        (2026-12-16): every folder of the three that holds a SKILL.md, found by LISTING
#                                        (a new skill needs no change here), without tests, __pycache__, dot files and a
#                                        settings.json somebody's use of one left. The deck installs them from here
#                                        (core/deck/skills.hpp; Settings > Providers > "Deck skills")
#   skills\shipped.json                their version (tools/gen-skills-version.js)
#   bin\deck-link, bin\deck-tile-model   the two commands some of them run (Node scripts; installed into ~/.local/bin)
# Nothing else of the repository: no main.js, no other lib file, no source maps, no tests.
# Without -Exe the exe is built first (windows/build.ps1); with it nothing is compiled. Nothing is installed,
# nothing is started.
param(
  [string]$Exe = '',
  [string]$Version = '',
  [string]$OutDir = '',
  [string]$Root = '',
  [switch]$IncludeUserswitch,    # (the default since 2026-12-17; kept so an older call still works)
  [switch]$NoUserswitch,
  [switch]$NoZip
)
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path }
if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot 'out' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
. (Join-Path $Root 'windows\edition.ps1')   # the edition's names (core/deck/edition.hpp): the exe, the package's name, ...
$exeName = $DeckEdition.Exe
$legacyExeName = [string]$DeckEdition.LegacyExe       # '' = none (the public edition)

if (-not $Exe) {
  Write-Host "building $exeName (windows/build.ps1)"
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'windows\build.ps1') | ForEach-Object { Write-Host "  $_" }
  if ($LASTEXITCODE -ne 0) { throw 'the build failed (see PACKAGING.md: build a private export of HEAD and pass -Exe)' }
  $Exe = Join-Path $Root ('windows\build\' + $exeName)
}
if (-not (Test-Path -LiteralPath $Exe)) { throw "no exe at $Exe" }
$Exe = (Resolve-Path -LiteralPath $Exe).Path

$exeVersion = ('' + (Get-Item -LiteralPath $Exe).VersionInfo.FileVersion).Trim()
$repoVersion = if (Test-Path -LiteralPath (Join-Path $Root 'VERSION')) { ([IO.File]::ReadAllText((Join-Path $Root 'VERSION'))).Trim() } else { '' }
if ($repoVersion -and $exeVersion -and $exeVersion -ne $repoVersion) { throw "the exe says version $exeVersion but VERSION says ${repoVersion}: build it from this tree (windows/build.ps1), or make the two the same" }
if (-not $Version) {
  $Version = if ($repoVersion) { $repoVersion } else { $exeVersion }
  if (-not $Version) { $Version = '0.0.0' }
}
if ($Version -notmatch '^[0-9A-Za-z][0-9A-Za-z._-]*$') { throw "not a usable version: '$Version'" }

$name = "$($DeckEdition.ProgramsDir)-$Version"
$stage = Join-Path $OutDir $name
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

# one file, by literal path (font files are named like `FiraCode[wght].ttf`: never a wildcard)
function Add-File([string]$from, [string]$rel) {
  if (-not (Test-Path -LiteralPath $from -PathType Leaf)) { throw "missing in the tree: $from" }
  $to = Join-Path $stage $rel
  $dir = Split-Path -Parent $to
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::Copy($from, $to, $true)
}
function Add-Tree([string]$fromDir, [string]$relDir, [string]$skip = '') {
  if (-not (Test-Path -LiteralPath $fromDir -PathType Container)) { throw "missing in the tree: $fromDir" }
  $base = (Resolve-Path -LiteralPath $fromDir).Path.TrimEnd('\')
  foreach ($f in [IO.Directory]::GetFiles($base, '*', 'AllDirectories')) {
    $rel = $f.Substring($base.Length + 1)
    if ($skip -and $rel -match $skip) { continue }
    Add-File $f (Join-Path $relDir $rel)
  }
}

# ---- the exe
Add-File $Exe $exeName
if ($legacyExeName -and $legacyExeName -ne $exeName) { Add-File $Exe $legacyExeName }   # the bridge: the same file under the older name

# ---- the fonts (files, licences, fonts.css and families.json: the desk page and the exe both read this folder)
Add-Tree (Join-Path $Root 'assets\fonts') 'assets\fonts'

# ---- the phone page: everything in its folder is the page (the server serves any file below it)
Add-Tree (Join-Path $Root 'renderer\phone') 'renderer\phone' '\.map$'

# ---- the browser desk: exactly what core/deck/server.cpp deskFileAllowed lets through
Add-File (Join-Path $Root 'renderer\index.html') 'renderer\index.html'
Add-File (Join-Path $Root 'renderer\style.css') 'renderer\style.css'
Add-File (Join-Path $Root 'renderer\desk\bridge.js') 'renderer\desk\bridge.js'
foreach ($f in [IO.Directory]::GetFiles((Join-Path $Root 'renderer\js'), '*.js')) {
  $n = [IO.Path]::GetFileName($f)
  if ($n -match '^[\w.-]+\.js$') { Add-File $f (Join-Path 'renderer\js' $n) }
}
Add-File (Join-Path $Root 'lib\layout.js') 'lib\layout.js'
Add-File (Join-Path $Root 'lib\trustprompt.js') 'lib\trustprompt.js'   # index.html loads it since the trust-prompt fix (2026-12-02)
Add-File (Join-Path $Root 'lib\codexprompts.js') 'lib\codexprompts.js'   # a Codex tile's prompts, for both pages (2026-12-17)
Add-File (Join-Path $Root 'lib\grokprompts.js') 'lib\grokprompts.js'     # ...and a Grok tile's

# ---- the vendor files, at the paths the routes read (node_modules\@xterm\...), each package with its licence
$xterm = Join-Path $Root 'node_modules\@xterm'
Add-File (Join-Path $xterm 'xterm\lib\xterm.js') 'node_modules\@xterm\xterm\lib\xterm.js'
Add-File (Join-Path $xterm 'xterm\css\xterm.css') 'node_modules\@xterm\xterm\css\xterm.css'
Add-File (Join-Path $xterm 'xterm\LICENSE') 'node_modules\@xterm\xterm\LICENSE'
Add-File (Join-Path $xterm 'addon-fit\lib\addon-fit.js') 'node_modules\@xterm\addon-fit\lib\addon-fit.js'
Add-File (Join-Path $xterm 'addon-fit\LICENSE') 'node_modules\@xterm\addon-fit\LICENSE'
Add-File (Join-Path $xterm 'addon-unicode11\lib\addon-unicode11.js') 'node_modules\@xterm\addon-unicode11\lib\addon-unicode11.js'   # wide characters in two cells
Add-File (Join-Path $xterm 'addon-unicode11\LICENSE') 'node_modules\@xterm\addon-unicode11\LICENSE'
function Package-Version([string]$pkgJson) { try { return (Get-Content -LiteralPath $pkgJson -Raw | ConvertFrom-Json).version } catch { return '?' } }
$xtermVer = Package-Version (Join-Path $xterm 'xterm\package.json')
$fitVer = Package-Version (Join-Path $xterm 'addon-fit\package.json')
$u11Ver = Package-Version (Join-Path $xterm 'addon-unicode11\package.json')

# ---- the account-move script (core/deck/platform.cpp userswitchPath looks in <asset root>\bin after ~\.local\bin): in
# every package since 2026-12-17 (Electron always shipped it); a box that has its own in ~\.local\bin keeps using that one
if (-not $NoUserswitch) { Add-File (Join-Path $Root 'bin\userswitch') 'bin\userswitch' }
# ---- the number people see (the repo's VERSION): install.ps1 puts it in the Apps & features entry
if ($repoVersion) { Add-File (Join-Path $Root 'VERSION') 'VERSION' }
# ---- the guides, to read later (Electron: resources\docs): the user guide, and the setup guide the Electron installer opens
Add-File (Join-Path $Root 'docs\USER-GUIDE.md') 'docs\USER-GUIDE.md'
Add-File (Join-Path $Root 'build\guide\setup-guide.html') 'docs\setup-guide.html'
# ---- the other docs the Electron packages carried in resources\docs (2026-12-19, after Alex's list of what the
# native package had lost): every docs\*.md of this tree, so the public edition ships what its tree has. NOT the two
# that are the maintainer's own working papers - the handoff log and the desk prompt with his computers' names - for
# the private edition's packages are downloaded from a public releases repo.
$DocsNotPackaged = 'HANDOFF.md', 'DESK-PROMPT.md'
Get-ChildItem -LiteralPath (Join-Path $Root 'docs') -Filter *.md -File | Where-Object { $DocsNotPackaged -notcontains $_.Name -and $_.Name -ne 'USER-GUIDE.md' } | Sort-Object Name |
  ForEach-Object { Add-File $_.FullName ('docs\' + $_.Name) }

# ---- licences, collected from the tree
Add-File (Join-Path $xterm 'xterm\LICENSE') 'LICENSES\xterm.js-LICENSE.txt'
Add-File (Join-Path $xterm 'addon-fit\LICENSE') 'LICENSES\xterm-addon-fit-LICENSE.txt'
Add-File (Join-Path $xterm 'addon-unicode11\LICENSE') 'LICENSES\xterm-addon-unicode11-LICENSE.txt'
Add-File (Join-Path $Root 'core\third_party\nlohmann\LICENSE.MIT') 'LICENSES\nlohmann-json-LICENSE.MIT.txt'
Add-File (Join-Path $Root 'core\third_party\miniz-tinfl\LICENSE.Unlicense') 'LICENSES\miniz-tinfl-LICENSE.Unlicense.txt'
$wv = Join-Path $Root 'windows\third_party\webview2'
Add-File (Join-Path $wv 'LICENSE.txt') 'LICENSES\WebView2-SDK-LICENSE.txt'
Add-File (Join-Path $wv 'NOTICE.txt') 'LICENSES\WebView2-SDK-NOTICE.txt'
Add-File (Join-Path $wv 'LICENSE-webview.txt') 'LICENSES\webview-loader-LICENSE.txt'
$wvVer = ''
if (Test-Path -LiteralPath (Join-Path $wv 'VERSION.txt')) { Add-File (Join-Path $wv 'VERSION.txt') 'LICENSES\WebView2-SDK-VERSION.txt'; $wvVer = ((Get-Content -LiteralPath (Join-Path $wv 'VERSION.txt') -TotalCount 1) + '').Trim() }
Add-File (Join-Path $Root 'assets\fonts\LICENSES.md') 'LICENSES\fonts\LICENSES.md'
foreach ($d in [IO.Directory]::GetDirectories((Join-Path $Root 'assets\fonts'))) {
  foreach ($f in [IO.Directory]::GetFiles($d, '*.txt')) { Add-File $f (Join-Path 'LICENSES\fonts' ((Split-Path -Leaf $d) + '-' + [IO.Path]::GetFileName($f))) }
}
$third = @"
$($DeckEdition.Shortcut) $Version - third-party software in this package
===================================================================

In $exeName (compiled in)
  nlohmann/json            MIT                 nlohmann-json-LICENSE.MIT.txt
  miniz tinfl.c v1.11      public domain       miniz-tinfl-LICENSE.Unlicense.txt  (the WebSocket inflater)
  Microsoft WebView2 SDK   BSD-style           WebView2-SDK-LICENSE.txt, WebView2-SDK-NOTICE.txt  (header only; $wvVer)
  webview/webview loader   MIT                 webview-loader-LICENSE.txt  (the loader code the web pane was written from)
  MinGW-w64 runtime, libstdc++, libgcc, winpthreads (WinLibs build; linked statically)
                           their own terms: the GCC Runtime Library Exception for libgcc / libstdc++, the
                           MinGW-w64 runtime licence and the winpthreads licence (MIT / BSD style). Their texts are
                           NOT in the source tree this package was collected from; they ship with the compiler
                           (WinLibs: mingw64\share\licenses, or https://www.mingw-w64.org/).

Served to a browser (files beside the exe)
  xterm.js $xtermVer            MIT                 xterm.js-LICENSE.txt
  @xterm/addon-fit $fitVer     MIT                 xterm-addon-fit-LICENSE.txt
  @xterm/addon-unicode11 $u11Ver MIT              xterm-addon-unicode11-LICENSE.txt

Fonts (assets\fonts, read by the exe and served to a browser desk)
  Reddit Mono, JetBrains Mono, Fira Code, Source Code Pro, IBM Plex Mono, Inconsolata
                           SIL Open Font License 1.1    fonts\<family>-OFL.txt
  Ubuntu Mono              Ubuntu Font Licence 1.0      fonts\ubuntumono-UFL.txt
  fonts\LICENSES.md lists every family with its source.

The WebView2 RUNTIME (Microsoft Edge WebView2) is not in this package: it is part of Windows 11. Without it the
ask pane and the cloud panes show a card with a link instead of a page.
"@
Set-Content -LiteralPath (Join-Path $stage 'LICENSES\THIRD-PARTY.txt') -Value $third -Encoding UTF8

# ---- the scripts that install it, and the README
foreach ($s in 'install.ps1', 'uninstall.ps1', 'uninstall.vbs', 'import-from-electron.ps1', 'ShortcutTools.ps1', 'setup.ps1') { Add-File (Join-Path $PSScriptRoot $s) $s }
# the edition's names for those scripts (no source tree beside them): windows\edition.ps1 reads edition.json
Add-File (Join-Path $Root 'windows\edition.ps1') 'edition.ps1'
[IO.File]::WriteAllText((Join-Path $stage 'edition.json'), ($DeckEdition | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
# the setup session's prompt
Add-File (Join-Path $Root 'setup\setup-prompt.md') 'setup\setup-prompt.md'
# the deck's skills, for each kind of session, by listing (a kind with no folder, or an empty one, has none). What is left
# out is what core/deck/skills.cpp `ships` leaves out
$skillSkip = '(^|\\)(tests?|__pycache__|\.[^\\]*)(\\|$)|\.pyc$|^settings\.json$'
$skillCount = 0
foreach ($set in 'skills', 'skills-gemini', 'skills-codex', 'skills-grok') {
  $setDir = Join-Path $Root $set
  if (-not (Test-Path -LiteralPath $setDir -PathType Container)) { continue }
  foreach ($d in [IO.Directory]::GetDirectories($setDir)) {
    $n = [IO.Path]::GetFileName($d)
    if ($n -match '^(\.|tests?$|__pycache__$)' -or -not (Test-Path -LiteralPath (Join-Path $d 'SKILL.md') -PathType Leaf)) { continue }
    Add-Tree $d (Join-Path $set $n) $skillSkip
    $skillCount++
  }
}
if (-not $skillCount) { throw 'no skill in skills\, skills-gemini\, skills-codex\ or skills-grok\: the package would ship none' }
Add-File (Join-Path $Root 'skills\shipped.json') 'skills\shipped.json'   # their version (tools/gen-skills-version.js)
# the two commands some of them run
foreach ($s in 'deck-link', 'deck-tile-model', 'deck-ctl', 'deck-board') { Add-File (Join-Path $Root "bin\$s") "bin\$s" }   # (deck-ctl: 0.9.2, a session managing tiles)
$readme = @"
$($DeckEdition.Shortcut) $Version
===========================

Your AI coding agents' sessions in one window (Claude Code, Gemini's agy, Codex, Grok): the native (C++) $($DeckEdition.Product) for Windows 10 / 11, x64.
One program, $exeName, and the files it reads beside itself. No runtime to install, no admin.
$(if ($legacyExeName -and $legacyExeName -ne $exeName) { "$legacyExeName is the same program under the name it had until 2026-12-09: decks on release 32 or older update
  themselves by that name. You can ignore it (install.ps1 does not install it)." })

START IT
  As the deck of this PC (sessions run here):
      $exeName --local
  As a remote desk of a deck that runs on another PC:
      $exeName
      and paste that deck's link (on the other PC: Settings -> Phone shows it,
      https://<pc>.<tailnet>.ts.net/?t=...). Tailscale must be on, on both machines.
  Started with no option it asks once which of the two it is and remembers the answer;
  $exeName --forget asks again. Ctrl+Shift+P has "Connect to another deck..." and
  "Use this PC" to change it later.

SET IT UP (which agents you use, then the rest by one of them)
      powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 -Setup
  installs, then asks which AI coding agents you use (Claude Code, Gemini's agy, Codex, Grok) and shows which
  are on this PC; offers each missing one's own installer; for Claude Code, your accounts and their short
  labels (vv / ms / ts); for Grok, the two lines that keep it from reading Claude's settings. Then one of your
  agents does what a script cannot: the sign-ins, the deck's skills, Tailscale. setup.ps1 alone does the same
  for an installed deck. The prompt it hands over is setup\setup-prompt.md: read it first if you like, or paste
  it into a session you open yourself. Nothing runs as administrator except, if you say yes, the one
  machine-wide Tailscale install (one UAC prompt).

INSTALL IT (optional; per user, no admin)
  Running the exe from this folder is enough. To put it in the Start menu from a fixed place:
      powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
  copies this folder to %LOCALAPPDATA%\Programs\$($DeckEdition.ProgramsDir), makes the Start-menu entry
  "$($DeckEdition.Shortcut)" (it starts the exe with --local) and its entry in Settings > Apps > Installed apps
  (its Uninstall button removes the program and keeps your settings and sessions). Add -AutoStart to start the
  deck when you sign in, -DesktopShortcut for a shortcut on the Desktop (setup.ps1 asks too; default no), -Mode ask
  for an entry without --local. Every destination is a parameter (see the top of install.ps1).
  Run a newer package's install.ps1 over it to update; close the deck first.

THE GUIDES
  docs\USER-GUIDE.md (every feature, every key) and docs\setup-guide.html (accounts, keywords, the phone view).
  In the deck: Ctrl+Shift+P, "Open the user guide" / "Open the setup guide".

KEEP THIS FOLDER TOGETHER
  The exe looks beside itself for assets\fonts (the bundled console fonts), for renderer\, lib\ and
  node_modules\ (the pages it serves to a phone and to a browser desk), and for skills*\ and bin\ (the skills it
  installs for your sessions: Settings -> Providers -> Deck skills). Move the folder, not the exe alone.

WHERE ITS STATE LIVES (never in this folder)
  %APPDATA%\$($DeckEdition.StateDir)\            config.json: the mode, a remembered link (its token protected), windows
  %APPDATA%\$($DeckEdition.StateDir)\local\      the local deck: tiles.json, settings.json, triggers.json,
                                           held-prompts.json, usage-cache.json, uploads\, backups
  %APPDATA%\$($DeckEdition.StateDir)\web-cloud\  the claude.ai sign-ins of the cloud panes (one profile per account)
  It never reads or writes the Electron deck's folder (%APPDATA%\claude-deck). To bring the Electron deck's
  tiles and settings over once, see import-from-electron.ps1 (it copies; it changes nothing at the source).

THE PHONE AND THE BROWSER DESK
  Settings -> Phone, as in the Electron deck. Tailscale in front: bind "localhost only" and
      tailscale serve --bg https / http://localhost:<port>
  Never tailscale funnel.

UNINSTALL
  Settings > Apps > Installed apps > $($DeckEdition.Shortcut) > Uninstall, or
      powershell -NoProfile -ExecutionPolicy Bypass -File "%LOCALAPPDATA%\Programs\$($DeckEdition.ProgramsDir)\uninstall.ps1"
  removes what install.ps1 put there: the program folder's files, the Start-menu entry, the auto-start and Desktop
  shortcuts, the Apps entry.
  It does NOT remove your state (%APPDATA%\$($DeckEdition.StateDir)): delete that folder yourself if you want it gone.
  Not installed, only unzipped? Delete this folder; the exe made one Start-menu entry of its own the first time
  it ran ("$($DeckEdition.Shortcut)" - delete it too).

LICENCES
  LICENSES\THIRD-PARTY.txt lists what is in here and under which terms.
"@
Set-Content -LiteralPath (Join-Path $stage 'README.txt') -Value $readme -Encoding UTF8

# ---- what must be there, and what must not
$must = $exeName, $(if ($legacyExeName) { $legacyExeName }), 'edition.ps1', 'edition.json', 'renderer\phone\index.html', 'renderer\phone\app.js', 'renderer\phone\style.css', 'renderer\phone\sw.js',
  'renderer\phone\manifest.webmanifest', 'renderer\phone\icon-192.png', 'renderer\phone\icon-512.png', 'renderer\index.html', 'renderer\style.css',
  'renderer\desk\bridge.js', 'renderer\js\90-boot.js', 'lib\layout.js', 'lib\trustprompt.js', 'lib\codexprompts.js', 'lib\grokprompts.js', 'assets\fonts\fonts.css', 'assets\fonts\families.json',
  'node_modules\@xterm\xterm\lib\xterm.js', 'node_modules\@xterm\xterm\css\xterm.css', 'node_modules\@xterm\addon-fit\lib\addon-fit.js', 'node_modules\@xterm\addon-unicode11\lib\addon-unicode11.js',
  'uninstall.vbs', 'docs\USER-GUIDE.md', 'docs\setup-guide.html', $(if (-not $NoUserswitch) { 'bin\userswitch' })
foreach ($m in $must) { if (-not (Test-Path -LiteralPath (Join-Path $stage $m))) { throw "the package lacks $m" } }
# every file the desk page itself names must be in the package (a new script in index.html must not be forgotten)
$index = Get-Content -LiteralPath (Join-Path $stage 'renderer\index.html') -Raw
foreach ($m in [regex]::Matches($index, '(?:src|href)="([^"#?:]+)"')) {
  $ref = $m.Groups[1].Value
  $p = [IO.Path]::GetFullPath((Join-Path (Join-Path $stage 'renderer') ($ref -replace '/', '\')))
  if (-not (Test-Path -LiteralPath $p)) { throw "renderer\index.html names $ref, which is not in the package" }
}
$files = [IO.Directory]::GetFiles($stage, '*', 'AllDirectories')
$bad = @($files | ForEach-Object { '\' + $_.Substring($stage.Length + 1) } | Where-Object { $_ -match '\.map$' -or $_ -match '\\(test|tests|\.git|__pycache__)\\' -or ($_ -match '\\docs\\' -and $_ -notmatch '^\\skills[^\\]*\\' -and $_ -notmatch '^\\docs\\(setup-guide\.html|(?!HANDOFF\.md$|DESK-PROMPT\.md$)[A-Za-z0-9-]+\.md)$') -or $_ -match '\\(main|preload)\.js$' -or $_ -match '\\package(-lock)?\.json$' })
if ($bad.Count) { throw "the package holds what it must not: $($bad -join ', ')" }
$bytes = 0; foreach ($f in $files) { $bytes += (Get-Item -LiteralPath $f).Length }
Write-Host ("package  {0}" -f $stage)
Write-Host ("  {0} files, {1:N0} bytes ({2:N1} MB) unpacked; exe {3:N0} bytes; version {4}" -f $files.Count, $bytes, ($bytes / 1MB), (Get-Item -LiteralPath (Join-Path $stage $exeName)).Length, $Version)

if (-not $NoZip) {
  $zip = Join-Path $OutDir "$name-win-x64.zip"
  if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
  Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal
  # Compress-Archive has lost files with [ ] in their names before: count what is in the zip, and write it with
  # the framework's own zipper if anything is missing.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  function Zip-FileCount([string]$z) { $a = [IO.Compression.ZipFile]::OpenRead($z); try { return @($a.Entries | Where-Object { $_.FullName -notmatch '[\\/]$' }).Count } finally { $a.Dispose() } }
  if ((Zip-FileCount $zip) -ne $files.Count) {
    Write-Host "  Compress-Archive wrote $(Zip-FileCount $zip) of $($files.Count) files: writing the zip with System.IO.Compression instead"
    Remove-Item -LiteralPath $zip -Force
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    if ((Zip-FileCount $zip) -ne $files.Count) { throw 'the zip does not hold every file of the package' }
  }
  $z = Get-Item -LiteralPath $zip
  Write-Host ("zip      {0}" -f $z.FullName)
  Write-Host ("  {0:N0} bytes ({1:N1} MB), {2} files" -f $z.Length, ($z.Length / 1MB), $files.Count)
  Write-Host ("  sha256 {0}" -f (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower())
  # the release folder: what is published and signed (sign-release.ps1 -Files ...): the exe under both names, and the zip
  $rel = Join-Path $OutDir "release-$Version"
  if (Test-Path -LiteralPath $rel) { Remove-Item -LiteralPath $rel -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $rel | Out-Null
  $relFiles = @()
  foreach ($n in @($exeName, $legacyExeName) | Where-Object { $_ }) { [IO.File]::Copy($Exe, (Join-Path $rel $n), $true); $relFiles += (Join-Path $rel $n) }
  [IO.File]::Copy($zip, (Join-Path $rel (Split-Path -Leaf $zip)), $true); $relFiles += (Join-Path $rel (Split-Path -Leaf $zip))
  Write-Host "release  $rel"
  foreach ($f in $relFiles) { Write-Host ("  {0}  {1:N0} bytes" -f (Split-Path -Leaf $f), (Get-Item -LiteralPath $f).Length) }
  Write-Host ("  sign:  sign-release.ps1 -Files " + (($relFiles | ForEach-Object { "'$_'" }) -join ','))
}
