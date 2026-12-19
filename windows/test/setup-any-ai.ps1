# windows/test/setup-any-ai.ps1 - the first-run setup for any of the deck's four agents (Claude Code, Gemini's agy,
# Codex, Grok) and the one-command installs (install.ps1, install.sh at the repo root), WITHOUT the deck's exe and
# without touching this PC:
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/test/setup-any-ai.ps1 [-Work <temp folder>] [-Keep]
# Every folder is under -Work (a fake home per run, a fake state folder, fake Programs / Start-menu / Startup folders);
# the agents are empty stand-in files that are never run; setup.ps1 runs with -NoStart (nothing started, opened,
# installed or elevated) except where a case says otherwise. No vendor installer runs, no AI session starts, no window
# opens. A fake package (the scripts of this checkout, an empty exe) is zipped into a fake release folder with a
# SHA256SUMS that lists a Mac zip FIRST, so the Windows install must pick its zip by name.
#   A. setup.ps1: each agent alone, none installed, all four, no Claude, an existing Claude user, Grok's config.toml,
#      unattended (asked, and found out from a console with no keyboard)
#   B. install.ps1 (the one command): from the fake release, unattended; a wrong sha256 (nothing unpacked); a zip with
#      Windows' download mark (said, kept); a zip with a path outside its folder; a release whose setup is older
#   C. install.sh and mac/tools/open-setup-session.sh under Git Bash's dash / bash with a faked `uname` (skipped
#      without Git Bash). What needs a Mac: the dialogs, Terminal, ditto, a real quarantine mark, Gatekeeper.
param([string]$Work = '', [switch]$Keep)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $root 'windows\edition.ps1')
$script:fail = 0; $script:pass = 0
function Check([bool]$ok, [string]$what, [string]$detail = '') {
  if ($ok) { $script:pass++; Write-Host "PASS  $what" } else { $script:fail++; Write-Host "FAIL  $what$(if ($detail) { ': ' + $detail })" }
}
# a child PowerShell, its output as lines and its exit code in $script:code; -Pipe feeds it a line on stdin (no console)
function Invoke-Child([string[]]$a, [switch]$Pipe) {
  $ErrorActionPreference = 'Continue'
  if ($Pipe) { $o = '' | & powershell -NoProfile -ExecutionPolicy Bypass -File @a 2>&1 | ForEach-Object { "$_" } }
  else { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File @a 2>&1 | ForEach-Object { "$_" } }
  $script:code = $LASTEXITCODE
  return ,@($o)
}
if (-not $Work) { $Work = Join-Path $env:TEMP ('deck-anyai-' + [guid]::NewGuid().ToString('N').Substring(0, 10)) }
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$Work = (Resolve-Path -LiteralPath $Work).Path
foreach ($forbidden in (Join-Path $env:LOCALAPPDATA 'Programs'), $env:APPDATA) { if ($Work.StartsWith($forbidden, [StringComparison]::OrdinalIgnoreCase)) { throw "the work folder may not be under $forbidden" } }
$u8 = New-Object Text.UTF8Encoding $false

# ---- the real locations, before (names and times only)
function Real-State {
  $o = @()
  foreach ($dir in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Startup')) {
    if (Test-Path -LiteralPath $dir) { foreach ($f in [IO.Directory]::GetFiles($dir, '*', 'AllDirectories')) { $o += "$f|$((Get-Item -LiteralPath $f -Force).LastWriteTimeUtc.Ticks)" } }
  }
  $lp = Join-Path $env:LOCALAPPDATA 'Programs'
  if (Test-Path -LiteralPath $lp) { foreach ($e in [IO.Directory]::GetFileSystemEntries($lp)) { $o += "programs|$e" } }
  $native = Join-Path $env:APPDATA $DeckEdition.StateDir
  # (names only: a deck running on this PC writes in its own state folder all the time)
  if (Test-Path -LiteralPath $native) { foreach ($e in [IO.Directory]::GetFileSystemEntries($native)) { $o += "native|$e" } }
  $o += "user path|$([Environment]::GetEnvironmentVariable('Path', 'User'))".GetHashCode()
  return ($o | Sort-Object) -join "`n"
}
$before = Real-State
$tempInstalls = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'deck-install-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })

# ---- the fake package and the fake release
$pkgName = "$($DeckEdition.ProgramsDir)-9.9.9"
$stage = Join-Path $Work "stage\$pkgName"
New-Item -ItemType Directory -Force -Path (Join-Path $stage 'setup') | Out-Null
foreach ($s in 'install.ps1', 'uninstall.ps1', 'setup.ps1', 'ShortcutTools.ps1', 'import-from-electron.ps1') { Copy-Item -LiteralPath (Join-Path $root "windows\package\$s") -Destination (Join-Path $stage $s) }
Copy-Item -LiteralPath (Join-Path $root 'windows\edition.ps1') -Destination (Join-Path $stage 'edition.ps1')
[IO.File]::WriteAllText((Join-Path $stage 'edition.json'), ($DeckEdition | ConvertTo-Json), $u8)
Copy-Item -LiteralPath (Join-Path $root 'setup\setup-prompt.md') -Destination (Join-Path $stage 'setup\setup-prompt.md')
[IO.File]::WriteAllBytes((Join-Path $stage $DeckEdition.Exe), [byte[]]@())
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# (the package's folder is the zip's one top folder, as make-package.ps1 makes it)
function New-Release([string]$dir, [string]$fromStage, [string]$winZip = "$pkgName-win-x64.zip") {
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $zip = Join-Path $dir $winZip
  if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
  [IO.Compression.ZipFile]::CreateFromDirectory($fromStage, $zip, [IO.Compression.CompressionLevel]::Fastest, $true)
  $mac = Join-Path $dir "$pkgName-mac-universal.zip"
  if (-not (Test-Path -LiteralPath $mac)) { [IO.File]::WriteAllText($mac, 'not a real zip', $u8) }
  $line = { param($p) (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() + '  ' + [IO.Path]::GetFileName($p) }
  # the Mac zip first: decks up to release 39 take the first zip listed; this install must pick its own by name
  [IO.File]::WriteAllText((Join-Path $dir 'SHA256SUMS'), ((& $line $mac) + "`n" + (& $line $zip) + "`n"), $u8)
  return $zip
}
$rel = Join-Path $Work 'release'
$null = New-Release $rel $stage

# ---- stand-ins for the four agents (never run) and the folders of each setup run
$bin = Join-Path $Work 'bin'; New-Item -ItemType Directory -Force -Path $bin | Out-Null
$exe = @{}; foreach ($n in 'claude', 'agy', 'codex', 'grok', 'npm') { $exe[$n] = Join-Path $bin "$n.exe"; [IO.File]::WriteAllText($exe[$n], '', $u8) }
$noFile = Join-Path $bin 'not-here.exe'
$su = Join-Path $stage 'setup.ps1'
$sw = Join-Path $Work 'setup'
function Run-Setup([string]$tag, [hashtable]$has = @{}, [string[]]$more = @(), [string]$homeDir = '', [switch]$Pipe, [switch]$NoDefaults) {
  $state = Join-Path $sw "state-$tag"
  if (-not $homeDir) { $homeDir = Join-Path $sw "home-$tag" }
  New-Item -ItemType Directory -Force -Path $homeDir | Out-Null
  $a = @($su, '-StateDir', $state, '-HomeDir', $homeDir, '-ProgramDir', $stage, '-OtherStateDirs', 'none', '-TailscaleExe', $noFile, '-WingetExe', $noFile, '-NoStart')
  foreach ($k in @{ claude = '-ClaudeExe'; gemini = '-AgyExe'; codex = '-CodexExe'; grok = '-GrokExe'; npm = '-NpmExe' }.GetEnumerator()) {
    $prog = @{ claude = 'claude'; gemini = 'agy'; codex = 'codex'; grok = 'grok'; npm = 'npm' }[$k.Key]
    $a += @($k.Value, $(if ($has[$k.Key]) { $exe[$prog] } else { 'none' }))
  }
  if (-not $NoDefaults) { $a += '-Defaults' }
  $o = Invoke-Child ($a + $more) -Pipe:$Pipe
  $r = $null; $rf = Join-Path $state 'setup\setup-installer.json'
  if (Test-Path -LiteralPath $rf) { $r = Get-Content -LiteralPath $rf -Raw | ConvertFrom-Json }
  $p = ''; $pf = Join-Path $state 'setup\setup-prompt.md'
  if (Test-Path -LiteralPath $pf) { $p = [IO.File]::ReadAllText($pf) }
  return [pscustomobject]@{ Code = $script:code; Out = ($o -join "`n"); R = $r; P = $p; State = $state; Home = $homeDir; PromptFile = $pf; SetupDir = (Join-Path $state 'setup') }
}
function Pointer($run) { "Read the file '$($run.PromptFile)' and do what it says. It is the $($DeckEdition.Shortcut) setup prompt." }
# what the session window runs, with stand-ins for the four programs that record their arguments and folder
function Run-Window($run) {
  $rec = Join-Path $Work ("window-" + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')
  $fn = ''
  foreach ($n in 'claude', 'agy', 'codex', 'grok') { $fn += "function $n { ConvertTo-Json -InputObject @(@('$n', (Get-Location).Path) + @(`$args | ForEach-Object { [string]`$_ })) | Set-Content -LiteralPath '$rec' -Encoding UTF8 }`n" }
  $body = $fn + ($run.R.terminal.script -replace '(?m)^\$host\.UI\.RawUI\.WindowTitle.*$', '')
  $null = & powershell -NoProfile -NonInteractive -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($body))) 2>&1
  if (-not (Test-Path -LiteralPath $rec)) { return @() }
  $j = Get-Content -LiteralPath $rec -Raw | ConvertFrom-Json
  return @($j)
}
$skipRx = '--yolo|--always-approve|--dangerously|bypass|acceptEdits|--permission-mode (auto|dontAsk|plan)|--approve-for-me|-a never|--ask-for-approval never|--sandbox danger'
function Claude-Things([string]$h) { return @(Get-ChildItem -LiteralPath $h -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.claude*' } | ForEach-Object { $_.Name }) }
$names = @{ claude = 'Claude Code'; gemini = 'Gemini'; codex = 'Codex'; grok = 'Grok' }
$heads = @{ claude = '**Claude Code** (`claude`)'; gemini = '**Gemini** (`agy`'; codex = '**Codex** (`codex`'; grok = '**Grok** (`grok`' }

Write-Host '--- A. setup.ps1 (every folder in TEMP, -NoStart)'
Check (-not @([IO.File]::ReadAllBytes((Join-Path $root 'windows\package\setup.ps1')) | Where-Object { $_ -gt 127 }).Count -and -not @([IO.File]::ReadAllBytes((Join-Path $root 'install.ps1')) | Where-Object { $_ -gt 127 }).Count) 'setup.ps1 and install.ps1 are plain ASCII (Windows PowerShell 5.1 reads a BOM-less file as ANSI)'

# A1. each agent alone: found, chosen by default, the session started by its own command line
$expect = @{
  claude = { param($r) "claude `"$(Pointer $r)`"" }
  gemini = { param($r) "agy -i `"$(Pointer $r)`"" }
  codex = { param($r) "codex `"$(Pointer $r)`"" }
  grok = { param($r) "grok --permission-mode default --cwd '$($r.SetupDir)' `"$(Pointer $r)`"" }
}
$winArgs = @{ claude = { param($r) @('claude', $r.Home, (Pointer $r)) }; gemini = { param($r) @('agy', $r.Home, '-i', (Pointer $r)) }
  codex = { param($r) @('codex', $r.SetupDir, (Pointer $r)) }; grok = { param($r) @('grok', $r.SetupDir, '--permission-mode', 'default', '--cwd', $r.SetupDir, (Pointer $r)) } }
foreach ($id in 'claude', 'gemini', 'codex', 'grok') {
  $r = Run-Setup "alone-$id" @{ $id = $true }
  Check ($r.Code -eq 0 -and $r.R -and (@($r.R.agents) -join ',') -eq $id -and $r.R.driver -eq $id) "A1 $($id): found alone, it is the agent used and the one that runs the session" $r.Out
  Check ($r.R.commandSuggested -eq (& $expect[$id] $r) -and $r.R.commandSuggested -notmatch $skipRx) "A1 $($id): its own command line, with no flag that skips its asking" $r.R.commandSuggested
  $w = Run-Window $r
  $want = & $winArgs[$id] $r
  Check (($w -join ' | ') -eq ($want -join ' | ')) "A1 $($id): the session window runs exactly that, in $(if ($id -in 'codex', 'grok') { 'the setup folder' } else { 'the home folder' })" ($w -join ' | ')
  Check ($r.P -and $r.P -notmatch '\{\{[A-Z_]+\}\}' -and $r.P -notmatch '<!-- (BEGIN|END) (CLAUDE|NOCLAUDE|GEMINI|CODEX|GROK|SKILLS) -->' -and $r.P.Contains("# Set up $($DeckEdition.Shortcut) with $($names[$id])")) "A1 $($id): the prompt is filled in for it, no placeholder or block marker left"
  $others = @('claude', 'gemini', 'codex', 'grok' | Where-Object { $_ -ne $id -and $r.P.Contains($heads[$_]) })
  Check ($r.P.Contains($heads[$id]) -and -not $others.Count) "A1 $($id): the prompt holds its own part and no other agent's" ($others -join ', ')
  if ($id -ne 'claude') {
    $sj = Get-Content -LiteralPath (Join-Path $r.State 'settings.json') -Raw | ConvertFrom-Json
    Check (-not (Claude-Things $r.Home).Count -and -not (Test-Path -LiteralPath (Join-Path $r.Home '.claude-code-account-aliases')) -and (@($sj.PSObject.Properties).Count -eq 1) -and $sj.accountsSeeded -eq $true) "A1 $($id): nothing of Claude's is made; settings.json only tells the deck not to make Claude's alias file"
    Check ($r.Out -notmatch 'Use Claude in Chrome|Claude accounts:|Use the accounts found|login e-mail' -and $r.P.Contains('I do not use Claude') -and $r.P -notmatch 'claudevv|Claude in Chrome wanted|userswitch') "A1 $($id): no Claude question asked, and the prompt tells the session to make nothing of Claude's"
  }
}
$g = Run-Setup 'alone-grok2' @{ grok = $true }
Check ($g.P.Contains('Install the missing ones') -and $g.P.Contains('skills-grok/')) 'Grok alone: the prompt keeps the skills block (Grok has skills of the deck''s since row 3.3)'
Check ((Get-Content -LiteralPath (Join-Path $g.Home '.grok\config.toml') -Raw) -match '(?ms)^\[claude_compat\]\r?\nimported = true\r?\n.*^\[compat\.claude\]\r?\nskills = false\r?\nrules = false\r?\nagents = false\r?\nmcps = false\r?\nhooks = false\r?\nsessions = false') 'A1 grok: its config.toml gets [claude_compat] imported = true and [compat.claude] all six false'

# A2. none installed: the default is Claude Code, its own installer offered (not run); each other agent's own installer
$r = Run-Setup 'none'
Check ($r.Code -eq 0 -and (@($r.R.agents) -join ',') -eq 'claude' -and $r.R.agentState.claude.wouldInstall -eq $true -and $r.Out -match 'would run, in this window: .*irm https://claude\.ai/install\.ps1 \| iex') 'A2 none installed: Claude Code by default, Anthropic''s installer shown (not run)' $r.Out
$r = Run-Setup 'none-three' @{} @('-Agents', 'gemini,codex,grok')
$ok = $r.R.agentState.gemini.installer -eq 'irm https://antigravity.google/cli/install.ps1 | iex' -and $r.R.agentState.codex.installer -eq 'irm https://chatgpt.com/codex/install.ps1 | iex' -and $r.R.agentState.grok.installer -eq 'irm https://x.ai/cli/install.ps1 | iex'
Check ($r.Code -eq 0 -and $ok -and $r.R.agentState.gemini.wouldInstall -and $r.R.agentState.codex.wouldInstall -and $r.R.agentState.grok.wouldInstall) 'A2 none installed, three named: each maker''s own installer is shown and planned (not run)' $r.Out
Check ($r.R.driver -eq 'gemini' -and $r.R.commandSuggested -like 'agy -i *') 'A2: the first one named runs the session once it is installed'
$r = Run-Setup 'none-npm' @{ npm = $true } @('-Agents', 'codex')
Check ($r.R.agentState.codex.installer -eq "npm install -g '@openai/codex'") 'A2 Codex with npm on the PC: npm''s package (where the deck finds it), quoted for PowerShell' $r.R.agentState.codex.installer
$r = Run-Setup 'declined' @{} @('-Agents', 'codex', '-InstallCodex', 'no')
Check ($r.Code -eq 0 -and -not $r.R.commandSuggested -and $r.R.session -eq 'later' -and $r.P -and $r.P.Contains('NOT installed; its installer')) 'A2 the one agent declined: no session can start, the prompt is written and says so'

# A3. all four found
$r = Run-Setup 'all' @{ claude = $true; gemini = $true; codex = $true; grok = $true }
Check ($r.Code -eq 0 -and (@($r.R.agents) -join ',') -eq 'claude,gemini,codex,grok' -and $r.R.driver -eq 'claude') 'A3 all four found: all four used by default, Claude Code runs the session (the first)'
$missing = @('claude', 'gemini', 'codex', 'grok' | Where-Object { -not $r.P.Contains($heads[$_]) })
Check (-not $missing.Count -and -not $r.P.Contains('I do not use Claude') -and $r.P.Contains('skills-gemini/') -and $r.P.Contains('skills-codex/') -and $r.P.Contains('skills-grok/')) 'A3: the prompt holds each agent''s part and each one''s skills' ($missing -join ', ')
$r = Run-Setup 'all-codex' @{ claude = $true; gemini = $true; codex = $true; grok = $true } @('-Driver', 'codex')
Check ($r.R.driver -eq 'codex' -and $r.R.commandSuggested -like 'codex *' -and $r.P.Contains('Claude in Chrome wanted: not asked') -and $r.Out -notmatch 'Use Claude in Chrome') 'A3 -Driver codex: Codex runs it; Claude in Chrome is not asked (it is a Claude session''s)'

# A4. a person with Claude Code installed who does not use it: nothing of Claude's
$r = Run-Setup 'no-claude' @{ claude = $true; codex = $true } @('-Agents', 'codex')
Check ($r.Code -eq 0 -and (@($r.R.agents) -join ',') -eq 'codex' -and -not (Claude-Things $r.Home).Count -and $r.R.accounts -eq 'no-claude' -and $r.P.Contains('I do not use Claude') -and $r.P -notmatch '\| Claude Code \(Anthropic\)') 'A4 Claude Code installed but not used: no Claude account, folder, alias file or question; not in the prompt''s table'

# A5. an existing Claude user, with the parameters of before (no -Agents): as before
$h5 = Join-Path $sw 'home-claude-user'
New-Item -ItemType Directory -Force -Path (Join-Path $h5 '.claude-vv'), (Join-Path $h5 '.claude-ms') | Out-Null
[IO.File]::WriteAllText((Join-Path $h5 '.claude-code-account-aliases'), ("alias claudevv='CLAUDE_CONFIG_DIR=""`$HOME/.claude-vv"" claude'`nalias claudems='CLAUDE_CONFIG_DIR=""`$HOME/.claude-ms"" claude'`n"), $u8)
[IO.File]::WriteAllText((Join-Path $h5 '.claude-vv\.claude.json'), '{"oauthAccount":{"emailAddress":"work@example.com"}}', $u8)
$aliasHash = (Get-FileHash -LiteralPath (Join-Path $h5 '.claude-code-account-aliases')).Hash
$r = Run-Setup 'claude-user' @{ claude = $true } @('-Chrome', 'yes', '-UseFound', 'yes') $h5
$sj = Get-Content -LiteralPath (Join-Path $r.State 'settings.json') -Raw | ConvertFrom-Json
Check ($r.Code -eq 0 -and $r.R.commandSuggested -eq "claude --chrome `"$(Pointer $r)`"" -and $sj.aliases.claudevv -eq 'vv' -and $sj.aliases.'work@example.com' -eq 'vv' -and $sj.aliases.claudems -eq 'ms') 'A5 an existing Claude user, the same parameters as before: the labels written, claude --chrome' $r.Out
Check ($r.P.Contains('| vv | claudevv |') -and $r.P.Contains('Claude in Chrome wanted: yes') -and (Get-FileHash -LiteralPath (Join-Path $h5 '.claude-code-account-aliases')).Hash -eq $aliasHash) 'A5: the accounts in the prompt; the alias file only read'
$r = Run-Setup 'claude-user-codex' @{ claude = $true; codex = $true } @('-UseFound', 'yes') $h5
Check ((@($r.R.agents) -join ',') -eq 'claude,codex' -and $r.R.driver -eq 'claude' -and $r.P.Contains($heads.codex)) 'A5 a Claude user who has Codex too: both used, Claude Code runs the session'

# A6. Grok's config.toml: every line kept, a backup, once; another value or another form left alone; a no
$h6 = Join-Path $sw 'home-grok-kept'; New-Item -ItemType Directory -Force -Path (Join-Path $h6 '.grok') | Out-Null
$cfg = Join-Path $h6 '.grok\config.toml'
$orig = "model = `"grok-4.6`"   # my model`r`n`r`n[ui]`r`npermission_mode = `"ask`"`r`n`r`n[compat.claude]`r`nskills = false`r`n`r`n[compat.cursor]`r`nmcps = false`r`n"
[IO.File]::WriteAllBytes($cfg, [byte[]](0xEF, 0xBB, 0xBF) + $u8.GetBytes($orig))
$r = Run-Setup 'grok-kept' @{ grok = $true } @() $h6
$after = [IO.File]::ReadAllBytes($cfg); $text = $u8.GetString($after, 3, $after.Length - 3)
$origLines = $orig -split "`r`n" | Where-Object { $_ }; $newLines = $text -split "`r`n"
$inOrder = $true; $at = 0; foreach ($l in $origLines) { $i = [Array]::IndexOf($newLines, $l, $at); if ($i -lt 0) { $inOrder = $false; break }; $at = $i + 1 }
$backups = @(Get-ChildItem -LiteralPath (Join-Path $h6 '.grok') -Filter 'config.toml.bak-*')
Check ($r.R.agentState.grok.config.status -eq 'written' -and $inOrder -and $after[0] -eq 0xEF -and $text -notmatch "[^`r]`n") 'A6 Grok''s config.toml: every line it had is kept, in order, with its BOM and CRLF line ends' $text
Check ($text -match '(?ms)^\[compat\.claude\]\r\nrules = false\r\nagents = false\r\nmcps = false\r\nhooks = false\r\nsessions = false\r\nskills = false' -and $text -match '(?m)^\[claude_compat\]\r\nimported = true' -and $backups.Count -eq 1 -and ([IO.File]::ReadAllBytes($backups[0].FullName) -join ',') -eq (([byte[]](0xEF, 0xBB, 0xBF) + $u8.GetBytes($orig)) -join ',')) 'A6: the missing keys go into the table that is there, the missing table at the end; a backup of the file before'
$h1 = (Get-FileHash -LiteralPath $cfg).Hash
$r = Run-Setup 'grok-kept-again' @{ grok = $true } @() $h6
Check ($r.R.agentState.grok.config.status -eq 'already' -and (Get-FileHash -LiteralPath $cfg).Hash -eq $h1 -and @(Get-ChildItem -LiteralPath (Join-Path $h6 '.grok') -Filter 'config.toml.bak-*').Count -eq 1) 'A6 again: once only - nothing written, no second backup'
foreach ($case in @(@('conflict', "[claude_compat]`nimported = false`n"), @('other-form', "compat.claude.skills = true`n"))) {
  $hx = Join-Path $sw "home-grok-$($case[0])"; New-Item -ItemType Directory -Force -Path (Join-Path $hx '.grok') | Out-Null
  $cx = Join-Path $hx '.grok\config.toml'; [IO.File]::WriteAllText($cx, $case[1], $u8); $hb = (Get-FileHash -LiteralPath $cx).Hash
  $r = Run-Setup "grok-$($case[0])" @{ grok = $true } @() $hx
  Check ($r.R.agentState.grok.config.status -eq $case[0] -and (Get-FileHash -LiteralPath $cx).Hash -eq $hb -and $r.P.Contains('left it as it is. Show me and ask')) "A6 $($case[0]): the file is left as it is and the session is told to ask"
}
$r = Run-Setup 'grok-no' @{ grok = $true } @('-GrokConfig', 'no')
Check (-not (Test-Path -LiteralPath (Join-Path $r.Home '.grok\config.toml')) -and $r.R.agentState.grok.config.status -eq 'declined' -and $r.P.Contains('were NOT written (I said no)')) 'A6 -GrokConfig no: nothing written, and the prompt says so'

# A7. unattended: asked for, and found out from a console with no keyboard
$r = Run-Setup 'unattended' @{ codex = $true } @('-Unattended') -NoDefaults
Check ($r.Code -eq 0 -and $r.R.unattended -eq $true -and $r.R.session -eq 'paste' -and $null -eq $r.R.terminal -and $r.Out -match 'read that file now') 'A7 -Unattended: no question, no window: the prompt''s path for the agent that ran it' $r.Out
$r = Run-Setup 'piped' @{ grok = $true } @() -Pipe -NoDefaults
Check ($r.Code -eq 0 -and $r.R.unattended -eq $true -and $r.R.session -eq 'paste' -and $r.Out -match 'no console to ask in') 'A7 no console to ask in (stdin redirected): unattended by itself, no question waits'
# A8. remote control (the makers' own apps): default no; a yes writes only the deck's settings.json (accountRemote, and
# agy.remoteControl with a second yes for Gemini), every other line kept; a second run changes nothing more
$h8 = Join-Path $sw 'home-remote'; New-Item -ItemType Directory -Force -Path (Join-Path $h8 '.claude-vv') | Out-Null
[IO.File]::WriteAllText((Join-Path $h8 '.claude-code-account-aliases'), "alias claudevv='CLAUDE_CONFIG_DIR=""`$HOME/.claude-vv"" claude'`n", $u8)
$deckJson = "{`r`n  `"agy`": {`r`n    `"accounts`": [`r`n      {`r`n        `"id`": `"gm`",`r`n        `"label`": `"gm`"`r`n      }`r`n    ],`r`n    `"remoteControl`": false`r`n  },`r`n  `"aliases`": {`r`n    `"claudevv`": `"vv`"`r`n  },`r`n  `"fontSize`": 15`r`n}`r`n"
function New-RemoteState([string]$tag) { $st = Join-Path $sw "state-$tag"; New-Item -ItemType Directory -Force -Path $st | Out-Null; [IO.File]::WriteAllText((Join-Path $st 'settings.json'), $deckJson, $u8); return $st }
function Bak-Count([string]$st) { return @(Get-ChildItem -LiteralPath $st -Filter 'settings.json.bak-*' -ErrorAction SilentlyContinue).Count }
$all4 = @{ claude = $true; gemini = $true; codex = $true; grok = $true }
$st = New-RemoteState 'remote-no'; $r = Run-Setup 'remote-no' $all4 @() $h8
Check ($r.R.remoteControl.wanted -eq $false -and [IO.File]::ReadAllText((Join-Path $st 'settings.json')) -eq $deckJson -and -not (Bak-Count $st) -and -not $r.P.Contains('REMOTE CONTROL') -and $r.Out -match 'steer') 'A8 remote control, the default (no): asked with what it allows, nothing changed, nothing in the prompt'
$st = New-RemoteState 'remote-una'; $r = Run-Setup 'remote-una' $all4 @('-Unattended') $h8 -NoDefaults
Check ($r.R.remoteControl.wanted -eq $false -and [IO.File]::ReadAllText((Join-Path $st 'settings.json')) -eq $deckJson) 'A8 unattended: no'
$st = New-RemoteState 'remote-yes'; $r = Run-Setup 'remote-yes' $all4 @('-RemoteControl', 'yes', '-RemoteControlGemini', 'yes') $h8
$want = $deckJson.Replace("{`r`n  `"agy`"", "{`r`n  `"accountRemote`": { `"claude:claudevv`": `"on`", `"gemini:gm`": `"on`" },`r`n  `"agy`"").Replace('"remoteControl": false', '"remoteControl": true')
$now = [IO.File]::ReadAllText((Join-Path $st 'settings.json'))
Check ($now -eq $want -and (Bak-Count $st) -eq 1) 'A8 yes (Gemini too): exactly accountRemote claude:claudevv and gemini:gm "on" and agy.remoteControl true in the deck''s settings; every other line, the CRLF, a backup' $now
Check (-not (Test-Path -LiteralPath (Join-Path $h8 '.claude-vv\settings.json')) -and $r.P.Contains('codex remote-control start') -and $r.P.Contains('codex remote-control pair') -and $r.P.Contains('`/remote`') -and $r.P.Contains('Grok Build 2.0') -and $r.P.Contains('in no file')) 'A8: no agent''s own settings touched; the prompt has Codex''s start and pair (the code once, in no file) and Grok''s /remote from 2.0'
$h1 = (Get-FileHash -LiteralPath (Join-Path $st 'settings.json')).Hash
$r = Run-Setup 'remote-yes' $all4 @('-RemoteControl', 'yes', '-RemoteControlGemini', 'yes') $h8
Check ((Get-FileHash -LiteralPath (Join-Path $st 'settings.json')).Hash -eq $h1 -and (Bak-Count $st) -eq 1 -and $r.R.remoteControl.deck.status -eq 'already') 'A8 a second run: nothing more changed'
$st = New-RemoteState 'remote-nogem'; $r = Run-Setup 'remote-nogem' $all4 @('-RemoteControl', 'yes') $h8
$now = [IO.File]::ReadAllText((Join-Path $st 'settings.json'))
Check ($now -match '"accountRemote": \{ "claude:claudevv": "on" \}' -and $now -match '"remoteControl": false' -and $r.Out -match 'about ten linked') 'A8 yes, Gemini left at its default (no, about ten linked sessions per Google account): Claude''s only'
$st = New-RemoteState 'remote-off'; [IO.File]::WriteAllText((Join-Path $st 'settings.json'), "{`n  `"accountRemote`": {`n    `"claude:claudevv`": `"off`"`n  }`n}`n", $u8)
$r = Run-Setup 'remote-off' @{ claude = $true } @('-RemoteControl', 'yes') $h8
Check ([IO.File]::ReadAllText((Join-Path $st 'settings.json')) -match '"claude:claudevv": "off"' -and -not (Bak-Count $st)) 'A8 an account the person set to off stays off'

# A9. the standard folder: a plain `claude` login with no alias file is an account like any other - it stays, nobody signs in again
$h9 = Join-Path $sw 'home-standard'; New-Item -ItemType Directory -Force -Path (Join-Path $h9 '.claude') | Out-Null
[IO.File]::WriteAllText((Join-Path $h9 '.claude.json'), '{"oauthAccount":{"emailAddress":"plain@example.com"}}', $u8)
$r = Run-Setup 'standard' @{ claude = $true } @() $h9
$sj = Get-Content -LiteralPath (Join-Path $r.State 'settings.json') -Raw | ConvertFrom-Json
Check ($r.Out -match 'signed in: yes: plain@example\.com' -and $sj.aliases.claude -eq 'cc' -and $sj.aliases.'plain@example.com' -eq 'cc' -and $r.P.Contains("| cc | claude | $(Join-Path $h9 '.claude') | plain@example.com |") -and @(Get-ChildItem -LiteralPath $h9 -Force | Where-Object { $_.Name -like '.claude-*' }).Count -eq 0) 'A9 a standard login (~\.claude.json in the home folder) is read as signed in and kept as the account "claude"; no new folder'

# A10. what the prompt says of the session: where it was started only when the installer starts it
$r = Run-Setup 'drv-terminal' @{ codex = $true } @('-Session', 'terminal')
$r2 = Run-Setup 'drv-paste' @{ codex = $true } @('-Session', 'paste')
Check ($r.P.Contains('This session, when the installer opens it: Codex in the setup folder') -and $r2.P.Contains('The installer did not start this session') -and -not $r2.P.Contains('when the installer opens it')) 'A10 the prompt says where the session was started only when the installer starts it'
Check (-not @(Get-ChildItem -LiteralPath $sw -Recurse -Force -Filter '*.writing').Count) 'A: every file was written whole (no .writing left)'

Write-Host '--- B. install.ps1, the one command (from a fake release folder)'
$boot = Join-Path $root 'install.ps1'
function Run-Boot([string]$tag, [string]$from, [string[]]$more = @(), [switch]$Pipe) {
  $d = Join-Path $Work "b-$tag"
  $a = @($boot, '-From', $from, '-Destination', (Join-Path $d 'Programs\deck'), '-StartMenuDir', (Join-Path $d 'StartMenu'), '-StartupDir', (Join-Path $d 'Startup'),
    '-StateDir', (Join-Path $d 'state'), '-HomeDir', (Join-Path $d 'home'), '-OtherStateDirs', 'none', '-TailscaleExe', $noFile, '-WingetExe', $noFile,
    '-ClaudeExe', 'none', '-AgyExe', 'none', '-CodexExe', $exe.codex, '-GrokExe', 'none', '-NpmExe', 'none', '-NoStart') + $more
  New-Item -ItemType Directory -Force -Path (Join-Path $d 'home') | Out-Null
  $o = Invoke-Child $a -Pipe:$Pipe
  $r = $null; $rf = Join-Path $d 'state\setup\setup-installer.json'; if (Test-Path -LiteralPath $rf) { $r = Get-Content -LiteralPath $rf -Raw | ConvertFrom-Json }
  return [pscustomobject]@{ Code = $script:code; Out = ($o -join "`n"); R = $r; Dest = (Join-Path $d 'Programs\deck'); Dir = $d }
}
$b = Run-Boot 'ok' $rel @('-Unattended', '-Agents', 'codex')
Check ($b.Code -eq 0 -and $b.Out -match "zip\s+$([regex]::Escape("$pkgName-win-x64.zip"))\s+\(sha256 as SHA256SUMS lists it\)") 'B1: the Windows zip picked by name (the Mac zip is listed first), its sha256 checked' $b.Out
Check ((Test-Path -LiteralPath (Join-Path $b.Dest 'setup.ps1')) -and (Test-Path -LiteralPath (Join-Path $b.Dest 'install-manifest.json')) -and (Test-Path -LiteralPath (Join-Path $b.Dir "StartMenu\$($DeckEdition.Shortcut).lnk"))) 'B1: installed by the package''s own install.ps1 (program folder, manifest, Start-menu shortcut - all in temp folders)'
Check ($b.R -and $b.R.unattended -eq $true -and (@($b.R.agents) -join ',') -eq 'codex' -and $b.R.driver -eq 'codex' -and $b.R.session -eq 'paste' -and $b.R.programDir -eq $b.Dest) 'B1: then its setup, unattended: Codex, no window, the prompt''s path printed'
Check ($b.Out -match 'mark\s+none') 'B1: no download mark on a file fetched this way: said'
$b = Run-Boot 'piped' $rel @('-Agents', 'codex') -Pipe
Check ($b.Code -eq 0 -and $b.Out -match 'no console to ask in' -and $b.R.unattended -eq $true -and $b.R.session -eq 'paste') 'B2: run with no console to ask in (as inside another program): unattended by itself'
$badRel = Join-Path $Work 'release-bad'; Copy-Item -LiteralPath $rel -Destination $badRel -Recurse
$sums = [IO.File]::ReadAllText((Join-Path $badRel 'SHA256SUMS')); $winHash = [regex]::Match($sums, '(?m)^([0-9a-f]{64})  \S+-win-x64\.zip').Groups[1].Value
[IO.File]::WriteAllText((Join-Path $badRel 'SHA256SUMS'), $sums.Replace($winHash, ('0' * 64)), $u8)
$b = Run-Boot 'badsha' $badRel @('-Unattended', '-Agents', 'codex')
Check ($b.Code -ne 0 -and $b.Out -match 'NOTHING was unpacked' -and -not (Test-Path -LiteralPath $b.Dest) -and -not (Test-Path -LiteralPath (Join-Path $b.Dir 'state'))) 'B3 a wrong sha256: it stops, nothing unpacked, installed or set up' $b.Out
$markRel = Join-Path $Work 'release-mark'; Copy-Item -LiteralPath $rel -Destination $markRel -Recurse
$markZip = Join-Path $markRel "$pkgName-win-x64.zip"
Set-Content -LiteralPath $markZip -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"
$b = Run-Boot 'mark' $markRel @('-Unattended', '-Agents', 'codex')
$still = $null; try { $still = Get-Content -LiteralPath $markZip -Stream Zone.Identifier -ErrorAction Stop } catch { }
Check ($b.Code -eq 0 -and $b.Out -match "carries Windows' download mark \(Zone\.Identifier, zone 3\)" -and ($still -join '') -match 'ZoneId=3') 'B4 a zip with Windows'' download mark: said, and left on it' $b.Out
$slipRel = Join-Path $Work 'release-slip'; New-Item -ItemType Directory -Force -Path $slipRel | Out-Null
$slipZip = Join-Path $slipRel "$pkgName-win-x64.zip"
$zs = [IO.File]::Open($slipZip, 'Create'); $za = New-Object IO.Compression.ZipArchive($zs, [IO.Compression.ZipArchiveMode]::Create)
$en = $za.CreateEntry('../escaped.txt'); $sw2 = New-Object IO.StreamWriter($en.Open()); $sw2.Write('x'); $sw2.Dispose(); $za.Dispose(); $zs.Dispose()
[IO.File]::WriteAllText((Join-Path $slipRel 'SHA256SUMS'), ((Get-FileHash -LiteralPath $slipZip).Hash.ToLowerInvariant() + "  $pkgName-win-x64.zip`n"), $u8)
$b = Run-Boot 'slip' $slipRel @('-Unattended')
Check ($b.Code -ne 0 -and $b.Out -match 'a path outside its folder' -and -not (Test-Path -LiteralPath (Join-Path ([IO.Path]::GetTempPath()) 'escaped.txt'))) 'B5 a zip with a path outside its folder: refused' $b.Out
$b = Run-Boot 'nosetup' $rel @('-NoSetup')
Check ($b.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $b.Dest 'setup.ps1')) -and -not $b.R) 'B6 -NoSetup: installed, no setup run'
# a release made before 2026-12-17: its setup.ps1 knows no -Agents; the install hands it only what it knows
$oldStage = Join-Path $Work "stage-old\$pkgName"; Copy-Item -LiteralPath $stage -Destination $oldStage -Recurse
$argsFile = Join-Path $Work 'old-setup-args.txt'
[IO.File]::WriteAllText((Join-Path $oldStage 'setup.ps1'), "[IO.File]::WriteAllText('$argsFile', (`$args -join '|'))`n", $u8)
$oldRel = Join-Path $Work 'release-old'; $null = New-Release $oldRel $oldStage
$b = Run-Boot 'old' $oldRel @('-Unattended', '-Agents', 'codex')
$oldArgs = ''; if (Test-Path -LiteralPath $argsFile) { $oldArgs = [IO.File]::ReadAllText($argsFile) }
Check ($b.Code -eq 0 -and $oldArgs -match '\|-InstallClaude\|no\|-Chrome\|no\|-Defaults\|-NoGui\|-Session\|paste' -and $oldArgs -notmatch 'Agents|Unattended' -and $b.Out -match 'asks about Claude Code only') 'B7 an older release''s setup: no option it does not know; unattended as -Defaults -NoGui -Session paste; not Claude''s installer for a Codex user' $oldArgs
$leftTemp = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'deck-install-*' -ErrorAction SilentlyContinue | Where-Object { $tempInstalls -notcontains $_.Name })
Check (-not $leftTemp.Count) 'B: every run removed its own temp folder' (($leftTemp | ForEach-Object { $_.Name }) -join ', ')

# ---- C. the Mac's scripts under Git Bash
$gitBash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
if (-not (Test-Path -LiteralPath $gitBash)) { Write-Host 'SKIP  C: no Git Bash on this PC' }
else {
  Write-Host '--- C. install.sh (dash, a faked uname) and open-setup-session.sh (bash) under Git Bash'
  function Bash-Run([string]$line) {
    $ErrorActionPreference = 'Continue'
    $o = & $gitBash -c $line 2>&1 | ForEach-Object { "$_" }
    $script:code = $LASTEXITCODE
    return ($o -join "`n")
  }
  function U([string]$p) { return $p.Replace('\', '/') }
  function P([string]$p) { $p = U $p; if ($p -match '^([A-Za-z]):/') { $p = '/' + $Matches[1].ToLowerInvariant() + $p.Substring(2) }; return $p }   # a PATH entry: /c/..., no drive colon
  $mw = Join-Path $Work 'mac'; $fake = Join-Path $mw 'fakebin'; New-Item -ItemType Directory -Force -Path $fake | Out-Null
  # a faked uname (Darwin), and an xattr that says a quarantine mark is on whatever MARKED names, and logs every call
  [IO.File]::WriteAllText((Join-Path $fake 'uname'), "#!/bin/sh`necho Darwin`n", $u8)
  [IO.File]::WriteAllText((Join-Path $fake 'xattr'), "#!/bin/sh`necho `"`$*`" >> `"`$XATTR_LOG`"`ncase `"`$*`" in *-p*com.apple.quarantine*`$MARKED*) [ -n `"`$MARKED`" ] && { echo '0081;00000000;Safari;'; exit 0; };; esac`nexit 1`n", $u8)
  # the fake app: Info.plist, the setup script and prompt the release would carry
  $appStage = Join-Path $mw "stage\$($DeckEdition.Shortcut).app\Contents"
  New-Item -ItemType Directory -Force -Path (Join-Path $appStage 'MacOS'), (Join-Path $appStage 'Resources\setup') | Out-Null
  [IO.File]::WriteAllText((Join-Path $appStage 'Info.plist'), "<?xml version=`"1.0`"?>`n<plist><dict>`n  <key>CFBundleIdentifier</key>`n  <string>app.test.deck</string>`n</dict></plist>`n", $u8)
  [IO.File]::WriteAllText((Join-Path $appStage 'MacOS\ClaudeDeck'), '', $u8)
  [IO.File]::WriteAllText((Join-Path $appStage 'Resources\setup\open-setup-session.sh'), [IO.File]::ReadAllText((Join-Path $root 'mac\tools\open-setup-session.sh')), $u8)
  Copy-Item -LiteralPath (Join-Path $root 'setup\setup-prompt.md') -Destination (Join-Path $appStage 'Resources\setup\setup-prompt.md')
  $macRel = Join-Path $mw 'release'; New-Item -ItemType Directory -Force -Path $macRel | Out-Null
  $macZip = Join-Path $macRel "$pkgName-mac-universal.zip"
  # entry names with '/' (Windows PowerShell's ZipFile writes '\', which no Mac unzips as folders), as ditto makes them
  $mstage = Join-Path $mw 'stage'
  $zs = [IO.File]::Open($macZip, 'Create'); $za = New-Object IO.Compression.ZipArchive($zs, [IO.Compression.ZipArchiveMode]::Create)
  foreach ($f in [IO.Directory]::GetFiles($mstage, '*', 'AllDirectories')) {
    $en = $za.CreateEntry($f.Substring($mstage.Length + 1).Replace('\', '/')); $es = $en.Open(); $bytes = [IO.File]::ReadAllBytes($f); $es.Write($bytes, 0, $bytes.Length); $es.Dispose()
  }
  $za.Dispose(); $zs.Dispose()
  Copy-Item -LiteralPath (Join-Path $rel "$pkgName-win-x64.zip") -Destination $macRel
  $hl = { param($p) (Get-FileHash -LiteralPath $p).Hash.ToLowerInvariant() + '  ' + [IO.Path]::GetFileName($p) }
  [IO.File]::WriteAllText((Join-Path $macRel 'SHA256SUMS'), ((& $hl (Join-Path $macRel "$pkgName-win-x64.zip")) + "`n" + (& $hl $macZip) + "`n"), $u8)
  $sh = U (Join-Path $root 'install.sh')
  function Run-Sh([string]$tag, [string]$from, [string]$opts, [string]$envs = '') {
    $d = Join-Path $mw "run-$tag"; New-Item -ItemType Directory -Force -Path (Join-Path $d 'home') | Out-Null
    $line = "export PATH='$(P $fake)':`"`$PATH`" XATTR_LOG='$(U (Join-Path $d 'xattr.log'))' HOME='$(U (Join-Path $d 'home'))' STATE_DIR='$(U (Join-Path $d 'state'))' " +
      "SETUP_CLAUDE=none SETUP_AGY=none SETUP_CODEX='$(U $exe.codex)' SETUP_GROK=none SETUP_INSTALL_CLAUDE=no SETUP_INSTALL_GEMINI=no SETUP_INSTALL_CODEX=no SETUP_INSTALL_GROK=no $envs; " +
      "dash '$sh' --from '$(U $from)' --dest '$(U (Join-Path $d 'Applications'))' $opts"
    $o = Bash-Run $line
    $j = ''; $jf = Join-Path $d 'state\setup\setup-installer.json'; if (Test-Path -LiteralPath $jf) { $j = [IO.File]::ReadAllText($jf) }
    return [pscustomobject]@{ Code = $script:code; Out = $o; J = $j; Dir = $d; App = (Join-Path $d "Applications\$($DeckEdition.Shortcut).app") }
  }
  Check ((Bash-Run "dash -n '$sh' && bash --posix -n '$sh' && echo ok") -match 'ok$') 'C: install.sh is plain POSIX sh (dash -n, bash --posix -n)'
  $m = Run-Sh 'ok' $macRel '--unattended --agents codex'
  Check ($m.Code -eq 0 -and $m.Out -match "zip\s+$([regex]::Escape("$pkgName-mac-universal.zip"))\s+\(sha256 as SHA256SUMS lists it\)" -and (Test-Path -LiteralPath (Join-Path $m.App 'Contents\Info.plist'))) 'C1 install.sh: the Mac zip picked by name (the Windows zip listed first), sha256 checked, the app in --dest' $m.Out
  Check ($m.J -match '"agents": "codex"' -and $m.J -match '"session": "paste"' -and $m.J -match '"unattended": true' -and $m.Out -match 'read that file now') 'C1: then the app''s own setup, unattended: Codex, no Terminal, the prompt''s path printed' $m.J
  Check ($m.Out -match 'mark\s+none on the zip') 'C1: no quarantine mark: said'
  $m = Run-Sh 'again' $macRel '--dry-run --agents codex'
  $m2 = Run-Sh 'again' $macRel '--dry-run --agents codex'
  Check ($m2.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $m2.App 'Contents\Info.plist')) -and -not (Test-Path -LiteralPath "$($m2.App).installing")) 'C2 run again over the same app (its bundle id): replaced'
  $other = Join-Path $mw 'run-other\Applications\' ; $otherApp = Join-Path $other "$($DeckEdition.Shortcut).app\Contents"; New-Item -ItemType Directory -Force -Path $otherApp | Out-Null
  [IO.File]::WriteAllText((Join-Path $otherApp 'Info.plist'), "<plist><dict><key>CFBundleIdentifier</key><string>com.someone.else</string></dict></plist>", $u8)
  $m = Run-Sh 'other' $macRel '--dry-run'
  Check ($m.Code -ne 0 -and $m.Out -match 'is another app' -and (Get-Content -LiteralPath (Join-Path $otherApp 'Info.plist') -Raw) -match 'com\.someone\.else') 'C3 another app of that name in --dest: not touched'
  $badMac = Join-Path $mw 'release-bad'; Copy-Item -LiteralPath $macRel -Destination $badMac -Recurse
  $ms = [IO.File]::ReadAllText((Join-Path $badMac 'SHA256SUMS')); $mh = [regex]::Match($ms, '(?m)^([0-9a-f]{64})  \S+-mac-universal\.zip').Groups[1].Value
  [IO.File]::WriteAllText((Join-Path $badMac 'SHA256SUMS'), $ms.Replace($mh, ('f' * 64)), $u8)
  $m = Run-Sh 'badsha' $badMac '--unattended'
  Check ($m.Code -ne 0 -and $m.Out -match 'NOTHING was unpacked' -and -not (Test-Path -LiteralPath $m.App) -and -not (Test-Path -LiteralPath (Join-Path $m.Dir 'state'))) 'C4 install.sh, a wrong sha256: it stops, nothing unpacked or installed' $m.Out
  $m = Run-Sh 'mark' $macRel '--dry-run --agents codex' "MARKED='$pkgName-mac-universal.zip'"
  $log = ''; if (Test-Path -LiteralPath (Join-Path $m.Dir 'xattr.log')) { $log = [IO.File]::ReadAllText((Join-Path $m.Dir 'xattr.log')) }
  Check ($m.Code -eq 0 -and $m.Out -match "carries macOS's quarantine mark" -and $log -notmatch '(^|\s)-(d|c|dr|cr)(\s|$)') 'C5 a zip with a quarantine mark: said; xattr only read, never -d or -c' $log
  $m = Bash-Run "export PATH='$(P $fake)':`"`$PATH`"; dash '$sh' --repo 'not a repo' 2>&1; echo code=`$?"
  Check ($m -match 'must be owner/name' -and $m -match 'code=1') 'C6 a malformed --repo is refused before anything is fetched'
  $m = Bash-Run "dash '$sh' --from /nowhere 2>&1; echo code=`$?"
  Check ($m -match 'this is the Mac install' -and $m -match 'code=1') 'C6 not a Mac (the real uname): refused, with the Windows line'

  # open-setup-session.sh on its own: each agent alone, no Claude, Grok's config
  $macSh = U (Join-Path $root 'mac\tools\open-setup-session.sh')
  function Run-MacSetup([string]$tag, [string]$envs, [string]$flags = '--dry-run') {
    $d = Join-Path $mw "setup-$tag"; New-Item -ItemType Directory -Force -Path (Join-Path $d 'home') | Out-Null
    # (a real run needs the faked uname; every installer answered no, so none runs)
    $o = Bash-Run ("export PATH='$(P $fake)':`"`$PATH`"; HOME='$(U (Join-Path $d 'home'))' STATE_DIR='$(U (Join-Path $d 'state'))' PROGRAM_DIR='$(U $d)' SETUP_CLAUDE=none SETUP_AGY=none SETUP_CODEX=none SETUP_GROK=none SETUP_INSTALL_CLAUDE=no SETUP_INSTALL_GEMINI=no SETUP_INSTALL_CODEX=no SETUP_INSTALL_GROK=no $envs bash '$macSh' $flags")
    $p = ''; $pf = Join-Path $d 'state\setup\setup-prompt.md'; if (Test-Path -LiteralPath $pf) { $p = [IO.File]::ReadAllText($pf) }
    return [pscustomobject]@{ Code = $script:code; Out = $o; P = $p; Dir = $d; Home = (Join-Path $d 'home'); Setup = (U (Join-Path $d 'state\setup')); PromptFile = (U $pf) }
  }
  $macCmd = @{ claude = { param($r) "cd ~ && claude `"Read the file '$($r.PromptFile)' and do what it says. It is the Flight Deck setup prompt.`"" }
    gemini = { param($r) "cd ~ && agy -i `"Read the file '$($r.PromptFile)' and do what it says. It is the Flight Deck setup prompt.`"" }
    codex = { param($r) "cd '$($r.Setup)' && codex `"Read the file '$($r.PromptFile)' and do what it says. It is the Flight Deck setup prompt.`"" }
    grok = { param($r) "cd '$($r.Setup)' && grok --permission-mode default --cwd '$($r.Setup)' `"Read the file '$($r.PromptFile)' and do what it says. It is the Flight Deck setup prompt.`"" } }
  $macVar = @{ claude = 'SETUP_CLAUDE'; gemini = 'SETUP_AGY'; codex = 'SETUP_CODEX'; grok = 'SETUP_GROK' }
  foreach ($id in 'claude', 'gemini', 'codex', 'grok') {
    $r = Run-MacSetup "alone-$id" "$($macVar[$id])='$(U $exe[@{ claude = 'claude'; gemini = 'agy'; codex = 'codex'; grok = 'grok' }[$id]])'"
    $others = @('claude', 'gemini', 'codex', 'grok' | Where-Object { $_ -ne $id -and $r.P.Contains($heads[$_]) })
    Check ($r.Code -eq 0 -and $r.Out.Contains("would open Terminal and run: $(& $macCmd[$id] $r)") -and $r.P.Contains($heads[$id]) -and -not $others.Count -and $r.P -notmatch '\{\{[A-Z_]+\}\}|<!-- (BEGIN|END) [A-Z]+ -->') "C7 mac $($id) alone: its own command line in Terminal; the prompt holds its part only" $r.Out
    if ($id -ne 'claude') { Check (-not (Claude-Things $r.Home).Count -and $r.P.Contains('I do not use Claude') -and ([IO.File]::ReadAllText((Join-Path $r.Dir 'state\settings.json'))) -match '"accountsSeeded": true') "C7 mac $($id): nothing of Claude's made; the deck told not to make Claude's alias file" }
  }
  $r = Run-MacSetup 'none' "SETUP_AGENTS='codex,grok' SETUP_INSTALL_CODEX=yes SETUP_INSTALL_GROK=yes"
  Check ($r.Out -match 'would run: curl -fsSL https://chatgpt\.com/codex/install\.sh \| sh' -and $r.Out -match 'would run: curl -fsSL https://x\.ai/cli/install\.sh \| bash' -and $r.Out -match 'would open Terminal and run: cd .* && codex ') 'C8 mac none installed: each maker''s own installer shown (not run), then the first one''s session'
  $r = Run-MacSetup 'grok-cfg' "SETUP_GROK='$(U $exe.grok)'"
  $gc = Join-Path $r.Home '.grok\config.toml'; $gd = Join-Path $r.Dir 'state\setup\grok-config.toml.dry-run'
  Check (-not (Test-Path -LiteralPath $gc) -and (Test-Path -LiteralPath $gd) -and ([IO.File]::ReadAllText($gd)) -match '(?ms)^\[claude_compat\]\nimported = true\n.*^\[compat\.claude\]\nskills = false\nrules = false\nagents = false\nmcps = false\nhooks = false\nsessions = false') 'C9 mac Grok, dry run: config.toml not changed; what it would become (both tables) beside the prompt'
  $u1 = Run-MacSetup 'grok-real' "SETUP_GROK='$(U $exe.grok)' SETUP_SESSION=paste" '--unattended'
  $gc = Join-Path $u1.Home '.grok\config.toml'
  $u2 = Run-MacSetup 'grok-real' "SETUP_GROK='$(U $exe.grok)' SETUP_SESSION=paste" '--unattended'
  Check ((Test-Path -LiteralPath $gc) -and ([IO.File]::ReadAllText($gc)) -match '(?ms)^\[claude_compat\]\nimported = true' -and $u2.Out -match 'already there: nothing to write' -and -not @(Get-ChildItem -LiteralPath (Split-Path -Parent $gc) -Filter 'config.toml.bak-*').Count) 'C9 mac Grok, a real run: written, and once only'
  $p1 = Run-MacSetup 'preview' "SETUP_CODEX='$(U $exe.codex)'" '--dry-run --unattended'
  Check ($p1.Out -match '6\. the session: paste' -and $p1.Out -notmatch 'would open Terminal') 'C10 mac --dry-run --unattended: a preview of the unattended run (paste, no Terminal)'
  $dh = Join-Path $mw 'setup-nostate\home'; New-Item -ItemType Directory -Force -Path $dh | Out-Null
  $o = Bash-Run ("HOME='$(U $dh)' PROGRAM_DIR='$(U $mw)' SETUP_CLAUDE=none SETUP_AGY=none SETUP_CODEX='$(U $exe.codex)' SETUP_GROK=none bash '$macSh' --dry-run")
  Check (-not (Test-Path -LiteralPath (Join-Path $dh 'Library')) -and $o -match 'dry run: the files go to ') 'C10 mac --dry-run with no STATE_DIR: nothing in the real folders, the temp folder named'
  $sh9 = Join-Path $mw 'setup-standard\home'; New-Item -ItemType Directory -Force -Path (Join-Path $sh9 '.claude') | Out-Null
  [IO.File]::WriteAllText((Join-Path $sh9 '.claude.json'), '{"oauthAccount":{"emailAddress":"plain@example.com"}}', $u8)
  $r = Run-MacSetup 'standard' "SETUP_CLAUDE='$(U $exe.claude)'"
  $sjm = ''; if (Test-Path -LiteralPath (Join-Path $r.Dir 'state\settings.json')) { $sjm = [IO.File]::ReadAllText((Join-Path $r.Dir 'state\settings.json')) }
  Check ($r.Out -match 'signed in: yes: plain@example\.com' -and $sjm -match '"claude": "cc"' -and $sjm -match '"plain@example.com": "cc"') 'C11 mac: a standard login (~/.claude.json) is signed in and kept as the account "claude"'
  $rm = Join-Path $mw 'setup-remote'; New-Item -ItemType Directory -Force -Path (Join-Path $rm 'state') | Out-Null
  [IO.File]::WriteAllText((Join-Path $rm 'state\settings.json'), "{`n  `"aliases`": {`n    `"claudevv`": `"vv`"`n  },`n  `"fontSize`": 15`n}`n", $u8)
  New-Item -ItemType Directory -Force -Path (Join-Path $rm 'home\.claude-vv') | Out-Null
  [IO.File]::WriteAllText((Join-Path $rm 'home\.claude-code-account-aliases'), "alias claudevv='CLAUDE_CONFIG_DIR=""`$HOME/.claude-vv"" claude'`n", $u8)
  $r = Run-MacSetup 'remote' "SETUP_CLAUDE='$(U $exe.claude)' SETUP_AGY='$(U $exe.agy)' SETUP_REMOTE_CONTROL=yes SETUP_REMOTE_CONTROL_GEMINI=yes"
  $mj = [IO.File]::ReadAllText((Join-Path $rm 'state\settings.json'))
  Check ($mj -eq "{`n  `"agy`": { `"remoteControl`": true },`n  `"accountRemote`": { `"claude:claudevv`": `"on`", `"gemini:gm`": `"on`" },`n  `"aliases`": {`n    `"claudevv`": `"vv`"`n  },`n  `"fontSize`": 15`n}`n" -and $r.P.Contains('REMOTE CONTROL')) 'C12 mac remote control, yes: exactly accountRemote and agy.remoteControl in the deck''s settings, every other line kept' $mj
  $h2 = (Get-FileHash -LiteralPath (Join-Path $rm 'state\settings.json')).Hash
  $r = Run-MacSetup 'remote' "SETUP_CLAUDE='$(U $exe.claude)' SETUP_AGY='$(U $exe.agy)' SETUP_REMOTE_CONTROL=yes SETUP_REMOTE_CONTROL_GEMINI=yes"
  Check ((Get-FileHash -LiteralPath (Join-Path $rm 'state\settings.json')).Hash -eq $h2 -and $r.Out -match 'already on') 'C12 mac remote control again: nothing more changed'
  $r = Run-MacSetup 'remote-no' "SETUP_CLAUDE='$(U $exe.claude)'"
  Check ($r.Out -match 'steer sessions on this computer' -and -not $r.P.Contains('REMOTE CONTROL') -and -not ([IO.File]::Exists((Join-Path $r.Dir 'state\settings.json')) -and [IO.File]::ReadAllText((Join-Path $r.Dir 'state\settings.json')) -match 'accountRemote')) 'C12 mac remote control, the default (no): nothing written'
}

# ---- the real locations, after
$after = Real-State
$changed = @(Compare-Object ($before -split "`n") ($after -split "`n") | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
Check (-not $changed.Count) 'this PC: the real Start menu, Startup folder, %LOCALAPPDATA%\Programs, the deck''s state folder and the user PATH are as they were' ($changed -join '; ')
if (-not $Keep) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue } else { Write-Host "kept: $Work" }
Write-Host "`nSETUP-ANY-AI TESTS: $($script:pass) passed, $($script:fail) failed"
if ($script:fail) { exit 1 } else { exit 0 }
