# install.ps1 - the deck in one command, on Windows: the newest release, checked, installed for you alone (no admin),
# then its first-run setup. In PowerShell:
#     irm https://raw.githubusercontent.com/scroton/flight-deck/main/install.ps1 | iex
# With options (any shell):
#     powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/scroton/flight-deck/main/install.ps1))) -Unattended -Agents codex"
#   -Repo <owner/name>   the GitHub repo whose newest release is taken (default: this edition's own)
#   -Tag <tag>           that release instead of the newest
#   -From <folder>       take SHA256SUMS and the zip from this folder instead of GitHub (offline; the tests)
#   -Agents <list>       the agents you use: claude, gemini (agy), codex, grok - for the setup (default: the ones found)
#   -Driver <agent>      the one that runs the rest of the setup (default: the first of them)
#   -Unattended          ask nothing: every question takes its default, no window is opened, the setup prompt's path is
#                        printed for the agent that ran this. Also when there is no console to ask in.
#   -NoSetup             install only
#   any other option goes to the package's install.ps1 (-Destination, -StartMenuDir, -StartupDir, -AutoStart, -Mode,
#   -NoShortcut, -DesktopShortcut, -NoAppsEntry) and from there to setup.ps1 (-AskMode, -Session, -InstallCodex, -GrokConfig,
#   -StateDir, -NoStart, ...). The release's tag goes to install.ps1 as -ReleaseTag (the Apps & features entry shows it).
#   (-RemoteControl yes|no goes to setup.ps1 like the rest: your sessions also reachable from the AI makers' own apps;
#   default no - it lets that company's app or website steer sessions on this computer, and the deck does not need it)
# For `irm ... | iex`, which takes no options: DECK_REPO, DECK_TAG, DECK_FROM, DECK_AGENTS, DECK_DRIVER, DECK_UNATTENDED=1,
# DECK_REMOTE_CONTROL=yes|no, DECK_DESKTOP_SHORTCUT=yes (a shortcut on the Desktop; default none).
# In order: the release's SHA256SUMS; the Windows zip it lists (by name: *-win-x64.zip); its sha256 against that list -
# a mismatch stops everything before a single file is unpacked; Windows' download mark on the zip, if it has one, is
# shown and left as it is; the zip unpacked into a temp folder (no entry may point outside it); the package's own
# install.ps1 -Setup, which copies it to %LOCALAPPDATA%\Programs and runs setup.ps1; the temp folder removed.
# Fetched this way the files carry no download mark, so Windows shows no SmartScreen warning when the deck first starts.
# Not checked here: the release's signature (SHA256SUMS.asc). The deck's own updater checks it for every update.
param([string]$Repo = '', [string]$Tag = '', [string]$From = '', [string]$Agents = '', [string]$Driver = '', [switch]$Unattended, [switch]$NoSetup)

& {
  param($Repo, $Tag, $From, $Agents, $Driver, [bool]$Unattended, [bool]$NoSetup, [object[]]$Rest)
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'      # Windows PowerShell's progress bar makes a download many times slower
  $Edition = @{ Product = 'scroDeck'; Repo = 'scroton/flight-deck' }   # the edition's name and its releases repo (each edition's copy has its own)
  if (-not $Repo) { $Repo = $env:DECK_REPO }; if (-not $Repo) { $Repo = $Edition.Repo }
  if (-not $Tag) { $Tag = $env:DECK_TAG }
  if (-not $From) { $From = $env:DECK_FROM }
  if (-not $Agents) { $Agents = $env:DECK_AGENTS }
  if (-not $Driver) { $Driver = $env:DECK_DRIVER }
  if ($env:DECK_UNATTENDED -eq '1') { $Unattended = $true }
  $redirected = $false; try { $redirected = [Console]::IsInputRedirected } catch { }
  if ($redirected -and -not $Unattended) { $Unattended = $true; Write-Host '(no console to ask in: unattended, every question takes its default)' }
  if ($env:OS -ne 'Windows_NT') { throw 'this is the Windows install; on a Mac: curl -fsSL https://raw.githubusercontent.com/scroton/flight-deck/main/install.sh | sh' }
  if ($Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw "-Repo must be owner/name, not '$Repo'" }

  Write-Host "$($Edition.Product) - install, for you alone (no administrator rights)"
  $work = Join-Path ([IO.Path]::GetTempPath()) ('deck-install-' + [Guid]::NewGuid().ToString('N').Substring(0, 12))
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  try {
    # ---- 1. the release: its list of hashes, and the Windows zip by name
    $sums = Join-Path $work 'SHA256SUMS'
    $assets = @{}; $relTag = ''
    if ($From) {
      $From = (Resolve-Path -LiteralPath $From).Path
      Write-Host "  release    from the folder $From"
      Copy-Item -LiteralPath (Join-Path $From 'SHA256SUMS') -Destination $sums
    } else {
      [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
      $api = "https://api.github.com/repos/$Repo/releases/" + $(if ($Tag) { 'tags/' + [Uri]::EscapeDataString($Tag) } else { 'latest' })
      $rel = Invoke-RestMethod -UseBasicParsing -Uri $api -Headers @{ 'User-Agent' = 'deck-install'; Accept = 'application/vnd.github+json' }
      foreach ($a in @($rel.assets)) { $assets[[string]$a.name] = [string]$a.browser_download_url }
      Write-Host "  release    $Repo $($rel.tag_name)"
      $relTag = [string]$rel.tag_name
      if (-not $assets.ContainsKey('SHA256SUMS')) { throw "the release $($rel.tag_name) of $Repo has no SHA256SUMS: nothing was downloaded" }
      Invoke-WebRequest -UseBasicParsing -Uri $assets['SHA256SUMS'] -OutFile $sums -Headers @{ 'User-Agent' = 'deck-install' }
    }
    $want = $null; $zipName = $null
    foreach ($line in [IO.File]::ReadAllLines($sums)) {
      $m = [regex]::Match($line, '^\s*([0-9A-Fa-f]{64})\s+\*?(\S.*?)\s*$')
      if ($m.Success -and $m.Groups[2].Value -match '^[^\\/:]+-win-x64\.zip$') { $want = $m.Groups[1].Value.ToLowerInvariant(); $zipName = $m.Groups[2].Value; break }
    }
    if (-not $zipName) { throw 'the release lists no Windows zip (*-win-x64.zip) in its SHA256SUMS: nothing was downloaded' }
    $zip = Join-Path $work $zipName
    if ($From) { Copy-Item -LiteralPath (Join-Path $From $zipName) -Destination $zip; $origin = Join-Path $From $zipName }
    else {
      if (-not $assets.ContainsKey($zipName)) { throw "SHA256SUMS lists $zipName but the release has no such file: nothing was downloaded" }
      Invoke-WebRequest -UseBasicParsing -Uri $assets[$zipName] -OutFile $zip -Headers @{ 'User-Agent' = 'deck-install' }
      $origin = $zip
    }
    # ---- 2. its sha256, before anything is unpacked
    $got = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($got -ne $want) { throw "the sha256 of $zipName is $got, but SHA256SUMS says ${want}: NOTHING was unpacked or installed" }
    Write-Host "  zip        $zipName  (sha256 as SHA256SUMS lists it)"
    # ---- 3. Windows' download mark: said, never removed
    $zone = $null; try { $zone = Get-Content -LiteralPath $origin -Stream Zone.Identifier -ErrorAction Stop } catch { }
    if ($zone) {
      $zid = ([regex]::Match(($zone -join "`n"), 'ZoneId=(\d)')).Groups[1].Value
      Write-Host "  mark       the zip carries Windows' download mark (Zone.Identifier$(if ($zid) { ", zone $zid" })). It is left on it as it is;"
      Write-Host '             the files unpacked here from it do not carry it (this unpacker does not copy it).'
    } else { Write-Host '  mark       none: fetched this way, Windows shows no SmartScreen warning when the deck first starts' }
    # ---- 4. unpacked into the temp folder, every entry inside it
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $unz = Join-Path $work 'package'
    New-Item -ItemType Directory -Force -Path $unz | Out-Null
    $root = [IO.Path]::GetFullPath($unz).TrimEnd('\') + '\'
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
      foreach ($e in $z.Entries) {
        $to = [IO.Path]::GetFullPath((Join-Path $unz $e.FullName))
        if (-not $to.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { throw "the zip holds a path outside its folder ($($e.FullName)): not installed" }
        if (-not $e.Name) { New-Item -ItemType Directory -Force -Path $to | Out-Null; continue }
        $d = Split-Path -Parent $to; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $to, $true)
      }
    } finally { $z.Dispose() }
    $pkg = $unz
    if (-not (Test-Path -LiteralPath (Join-Path $pkg 'install.ps1'))) { $sub = @(Get-ChildItem -LiteralPath $unz -Directory); if ($sub.Count -eq 1) { $pkg = $sub[0].FullName } }
    if (-not (Test-Path -LiteralPath (Join-Path $pkg 'install.ps1'))) { throw "the zip holds no install.ps1: not a package of the deck" }
    # ---- 5. the package's own installer, then (with -Setup) its setup, in this window
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $pkg 'install.ps1'))
    $a += @($Rest | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
    $instText = [IO.File]::ReadAllText((Join-Path $pkg 'install.ps1'))
    if ($relTag -and $instText -match '\[string\]\$ReleaseTag' -and -not ($Rest -contains '-ReleaseTag')) { $a += @('-ReleaseTag', $relTag) }
    if ($env:DECK_DESKTOP_SHORTCUT -eq 'yes' -and $instText -match '\[switch\]\$DesktopShortcut' -and -not ($Rest -contains '-DesktopShortcut')) { $a += '-DesktopShortcut' }
    if (-not $NoSetup) {
      $a += '-Setup'
      $setupText = ''; if (Test-Path -LiteralPath (Join-Path $pkg 'setup.ps1')) { $setupText = [IO.File]::ReadAllText((Join-Path $pkg 'setup.ps1')) }
      if ($setupText -match '\[string\]\$Agents') {
        if ($Agents) { $a += @('-Agents', $Agents) }
        if ($Driver) { $a += @('-Driver', $Driver) }
        if ($env:DECK_REMOTE_CONTROL -in 'yes', 'no' -and $setupText -match '\[string\]\$RemoteControl' -and -not ($Rest -contains '-RemoteControl')) { $a += @('-RemoteControl', $env:DECK_REMOTE_CONTROL) }
        if ($Unattended) { $a += '-Unattended' }
      } else {
        # a release from before 2026-12-17: its setup knows Claude Code only, and would install it by default
        if ($Agents -or $Driver) { Write-Host '  note       this release''s setup asks about Claude Code only; the next one asks which agents you use' }
        if ($Agents -and ($Agents -split '[,;\s]+') -notcontains 'claude') { $a += @('-InstallClaude', 'no', '-Chrome', 'no') }
        if ($Unattended) { $a += @('-Defaults', '-NoGui', '-Session', 'paste') }
      }
    }
    Write-Host ''
    & powershell.exe @a
    if ($LASTEXITCODE) { throw "the package's install.ps1 ended with $LASTEXITCODE" }
  } finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }
} $Repo $Tag $From $Agents $Driver ([bool]$Unattended) ([bool]$NoSetup) $args
