# setup.ps1 - the first run of the native deck: which AI coding agents you use, each one made ready as far as a script
# can, then "set up the rest" by the agent you pick. Per user, NO admin: the one step that needs it (a machine-wide
# Tailscale install) is elevated alone, after saying why, and only when you say yes.
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 [-Report]
#       [-StateDir <folder>] [-HomeDir <folder>] [-ProgramDir <folder>] [-OtherStateDirs "<folder>;<folder>"|none]
#       [-Agents "claude,gemini,codex,grok"|none] [-Driver claude|gemini|codex|grok]
#       [-InstallClaude yes|no] [-InstallGemini yes|no] [-InstallCodex yes|no] [-InstallGrok yes|no] [-GrokConfig yes|no]
#       [-RemoteControl yes|no] [-RemoteControlGemini yes|no] [-DesktopShortcut yes|no] [-DesktopDir <folder>]
#       [-Accounts "e-mail|label[|folder[|keyword]];..."] [-UseFound yes|no|import] [-Chrome yes|no]
#       [-InstallTailscale yes|no] [-AskMode necessary|as-you-go] [-Session terminal|paste|later] [-Command <command line>]
#       [-ClaudeExe|-AgyExe|-CodexExe|-GrokExe <path>|none] [-NpmExe <path>|none] [-TailscaleExe <path>] [-WingetExe <path>]
#       [-Defaults] [-Unattended] [-NoStart] [-NoGui]
# The agents: claude = Claude Code (Anthropic), gemini = agy, Google's Antigravity CLI, codex = Codex (OpenAI),
# grok = Grok Build (xAI). What it does, in order:
#   0. an earlier run's report (<StateDir>\setup\setup-report.md, written by the setup session): its STATUS line and
#      its "For you to do" list. -Report prints the whole report and stops.
#   1. WHICH AGENTS you use: the four, each with where it was found (where the deck looks: core/deck/platform.cpp) and
#      whether it is signed in. Only the ones you name are touched from here on. Default: the ones found (Claude Code when
#      none is found, as before).
#   2. CLAUDE'S ACCOUNTS, only when you use Claude Code and the state folder has no settings.json: the accounts and their
#      labels, found ones first (another deck's settings.json `aliases`, -OtherStateDirs, default the Electron deck's
#      %APPDATA%\claude-deck; the alias file ~\.claude-code-account-aliases with each folder's signed-in e-mail), else
#      asked for. Written as <StateDir>\settings.json { "aliases": { "<e-mail>": "<label>", "<keyword>": "<label>" } }.
#      Not while that deck runs (its running.json names a live process). WITHOUT Claude Code: settings.json
#      { "accountsSeeded": true }, so the deck does not write Claude's alias file at its first start (core/deck/deck.cpp
#      explicitAccounts), and nothing else of Claude's is asked about, written or installed.
#   3. EACH AGENT YOU USE: missing = its maker's own installer, shown, then run in THIS window when you say yes; signed in
#      or not (a file's NAME only, never its content: Claude <account>\.claude.json's e-mail, Codex auth.json, Grok
#      auth.json; agy keeps its sign-in in Windows Credential Manager, so it cannot be told). Grok: its config.toml gets
#      [claude_compat] imported = true and [compat.claude] all false - once, only with your yes, every line kept, a
#      backup first - so it does not read Claude's settings, skills, rules, MCP servers or hooks.
#   4. Tailscale missing: the ONE elevated step is offered - its machine-wide install (winget, Start-Process -Verb RunAs:
#      one UAC prompt, the console hidden). Declined or impossible: the setup session walks you through it.
#   5. (optional, default NO, unattended = no) your sessions from the makers' own apps or websites: a yes writes only the
#      deck's own settings.json, while it is closed - accountRemote "<provider>:<id>" = "on" for each Claude account and,
#      only with a second yes (about ten linked sessions per Google account), each Gemini one plus agy.remoteControl. No
#      agent's own settings change; Codex's start and pairing are left to the session, Grok's /remote to the person.
#   5b. (optional, default NO, unattended = no) a shortcut on the Desktop, to the installed exe (-ProgramDir's), with the
#      Start-menu entry's arguments; listed in that folder's install-manifest.json, so uninstall.ps1 removes it too. Asked
#      only where the exe is (an installed or unpacked deck) and there is none on the Desktop yet. -DesktopDir: tests.
#   6. "Set up the rest": which of your agents runs the session; Claude in Chrome (only when that is Claude Code); the
#      ask mode; the prompt, filled in from the program folder's setup\setup-prompt.md for that agent and your agents, to
#      <StateDir>\setup\setup-prompt.md; the agent's own command line in an editable box, started in a NORMAL PowerShell
#      window (deliberately visible: it is your session; never as administrator) - or the file's path for a session you
#      open yourself ("paste"; an agent that ran this setup reads it itself).
#   7. <StateDir>\setup\setup-installer.json: what was found, chosen and done (read by the next run and the tests).
# -NoStart: nothing is started, opened, installed or elevated - the files are written and the plan printed (the tests use
#   it with every folder in TEMP). -Defaults: a question no parameter answers takes its default, so nothing is asked.
#   -Unattended (also when there is no console to ask in): -Defaults, no dialog, and "paste" instead of a new window.
# A test's -HomeDir also stands for the AppData folders and ignores GROK_HOME, CODEX_HOME and XAI_API_KEY.
# Writes nothing outside <StateDir> except Grok's config.toml (step 3, with your yes) and the Desktop shortcut with the
# manifest that lists it (step 5b, with your yes); reads the alias file and each account folder's .claude.json, changes neither.
param(
  [switch]$Report,
  [string]$StateDir = '',
  [string]$HomeDir = '',
  [string]$ProgramDir = '',
  [string]$OtherStateDirs = '',
  [string]$Agents = '',
  [string]$Driver = '',
  [string]$Accounts = '',
  [ValidateSet('', 'yes', 'no', 'import')][string]$UseFound = '',
  [ValidateSet('', 'yes', 'no')][string]$InstallClaude = '',
  [ValidateSet('', 'yes', 'no')][string]$InstallGemini = '',
  [ValidateSet('', 'yes', 'no')][string]$InstallCodex = '',
  [ValidateSet('', 'yes', 'no')][string]$InstallGrok = '',
  [ValidateSet('', 'yes', 'no')][string]$GrokConfig = '',
  [ValidateSet('', 'yes', 'no')][string]$RemoteControl = '',
  [ValidateSet('', 'yes', 'no')][string]$RemoteControlGemini = '',
  [ValidateSet('', 'yes', 'no')][string]$DesktopShortcut = '',
  [string]$DesktopDir = '',
  [ValidateSet('', 'yes', 'no')][string]$InstallTailscale = '',
  [ValidateSet('', 'yes', 'no')][string]$Chrome = '',
  [ValidateSet('', 'necessary', 'as-you-go')][string]$AskMode = '',
  [ValidateSet('', 'terminal', 'paste', 'later')][string]$Session = '',
  [string]$Command = '',
  [string]$ClaudeExe = '',
  [string]$AgyExe = '',
  [string]$CodexExe = '',
  [string]$GrokExe = '',
  [string]$NpmExe = '',
  [string]$TailscaleExe = '',
  [string]$WingetExe = '',
  [switch]$Defaults,
  [switch]$Unattended,
  [switch]$NoStart,
  [switch]$NoGui
)
$ErrorActionPreference = 'Stop'
. $(if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'edition.ps1')) { Join-Path $PSScriptRoot 'edition.ps1' } else { Join-Path $PSScriptRoot '..\edition.ps1' })   # the edition's names (beside it in a package; windows\edition.ps1 in a checkout)
$Product = $DeckEdition.Shortcut
$ChromeUrl = 'https://chromewebstore.google.com/detail/claude/fcoeoabgfenejglbffodgkkbkcdhcgfn'
$WingetTailscale = 'install --id Tailscale.Tailscale -e --silent --accept-source-agreements --accept-package-agreements'
$utf8 = New-Object Text.UTF8Encoding $false
if (-not $Defaults -and -not $Unattended -and [Console]::IsInputRedirected) { $Unattended = $true; Write-Host '(no console to ask in: every question takes its default)' }
if ($Unattended) { $Defaults = $true; $NoGui = $true; if (-not $Session) { $Session = 'paste' } }

$homeGiven = [bool]$HomeDir
if (-not $StateDir) { $StateDir = Join-Path $env:APPDATA ($DeckEdition.StateDir + '\local') }
if (-not $HomeDir) { $HomeDir = $env:USERPROFILE }
if (-not $ProgramDir) { $ProgramDir = $PSScriptRoot }
$StateDir = [IO.Path]::GetFullPath($StateDir).TrimEnd('\')
$HomeDir = [IO.Path]::GetFullPath($HomeDir).TrimEnd('\')
$ProgramDir = [IO.Path]::GetFullPath($ProgramDir).TrimEnd('\')
# a test's home stands for the AppData folders too, and the agents' own home variables are not read for it
$localAppData = if ($homeGiven) { Join-Path $HomeDir 'AppData\Local' } else { $env:LOCALAPPDATA }
$roamingAppData = if ($homeGiven) { Join-Path $HomeDir 'AppData\Roaming' } else { $env:APPDATA }
$GrokHome = if (-not $homeGiven -and $env:GROK_HOME) { $env:GROK_HOME } else { Join-Path $HomeDir '.grok' }
$CodexHome = if (-not $homeGiven -and $env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HomeDir '.codex' }
if (-not $OtherStateDirs) {
  $o = @(Join-Path $env:APPDATA 'claude-deck')
  $nativeDefault = Join-Path $env:APPDATA ($DeckEdition.StateDir + '\local')
  if ($nativeDefault.TrimEnd('\') -ne $StateDir) { $o += $nativeDefault }
  $others = $o
} elseif ($OtherStateDirs -eq 'none') { $others = @() }
else { $others = @($OtherStateDirs -split ';' | Where-Object { $_.Trim() } | ForEach-Object { [IO.Path]::GetFullPath($_.Trim()).TrimEnd('\') }) }
$setupDir = Join-Path $StateDir 'setup'
$reportFile = Join-Path $setupDir 'setup-report.md'
$promptOut = Join-Path $setupDir 'setup-prompt.md'
$receiptFile = Join-Path $setupDir 'setup-installer.json'
$settingsFile = Join-Path $StateDir 'settings.json'
$notes = New-Object Collections.ArrayList          # what the installer did / could not do: goes into the prompt
$receipt = [ordered]@{ at = (Get-Date).ToString('o'); stateDir = $StateDir; homeDir = $HomeDir; programDir = $ProgramDir; noStart = [bool]$NoStart; unattended = [bool]$Unattended }

# ---------------------------------------------------------------- the four agents
$AgentIds = @('claude', 'gemini', 'codex', 'grok')
$AgentInfo = @{
  claude = [pscustomobject]@{ Name = 'Claude Code'; Maker = 'Anthropic'; Program = 'claude'; Installer = 'irm https://claude.ai/install.ps1 | iex'; Login = 'claude' }
  gemini = [pscustomobject]@{ Name = 'Gemini'; Maker = 'Google'; Program = 'agy'; Installer = 'irm https://antigravity.google/cli/install.ps1 | iex'; Login = 'agy login' }
  codex  = [pscustomobject]@{ Name = 'Codex'; Maker = 'OpenAI'; Program = 'codex'; Installer = 'irm https://chatgpt.com/codex/install.ps1 | iex'; Login = 'codex login' }
  grok   = [pscustomobject]@{ Name = 'Grok'; Maker = 'xAI'; Program = 'grok'; Installer = 'irm https://x.ai/cli/install.ps1 | iex'; Login = 'grok login' }
}
function Agent-Id([string]$s) {                   # a name as typed -> its id ('' = not one of the four)
  $s = $s.Trim().ToLowerInvariant()
  switch -regex ($s) { '^(claude|claude ?code|anthropic)$' { return 'claude' } '^(gemini|agy|antigravity|google)$' { return 'gemini' }
    '^(codex|openai)$' { return 'codex' } '^(grok|grok ?build|xai)$' { return 'grok' } }
  return ''
}

# ---------------------------------------------------------------- helpers
function Say([string]$s) { Write-Host $s }
function Note([string]$s) { [void]$script:notes.Add($s) }
function Read-Text([string]$path) {               # shared read: a file the deck is writing is never locked
  $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try { $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true); return $sr.ReadToEnd() } finally { $fs.Close() }
}
function Read-Json([string]$path) { try { return (Read-Text $path | ConvertFrom-Json) } catch { return $null } }
function Write-Text([string]$path, [string]$text) {
  $dir = Split-Path -Parent $path
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $tmp = "$path.writing"
  [IO.File]::WriteAllText($tmp, $text, $script:utf8)
  if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
  [IO.File]::Move($tmp, $path)
}
function Ask-YesNo([string]$given, [string]$question, [bool]$default) {
  if ($given) { return ($given -eq 'yes') }
  $d = 'y/N'; if ($default) { $d = 'Y/n' }
  if ($Defaults) { Say "$question [$d] -> $(if ($default) { 'yes' } else { 'no' }) (default)"; return $default }
  while ($true) {
    $a = ('' + (Read-Host "$question [$d]")).Trim().ToLowerInvariant()
    if (-not $a) { return $default }
    if ($a -eq 'y' -or $a -eq 'yes') { return $true }
    if ($a -eq 'n' -or $a -eq 'no') { return $false }
  }
}
function Ask-Choice([string]$given, [string]$question, [string[]]$choices, [string]$default) {
  if ($given) { return $given }
  if ($Defaults) { Say "$question -> $default (default)"; return $default }
  while ($true) {
    $a = ('' + (Read-Host "$question [$($choices -join ' / ')] (Enter = $default)")).Trim().ToLowerInvariant()
    if (-not $a) { return $default }
    $hit = @($choices | Where-Object { $_ -eq $a -or $_.StartsWith($a) })
    if ($hit.Count -eq 1) { return $hit[0] }
  }
}
function Ask-Text([string]$question, [string]$default) {
  if ($Defaults) { return $default }
  $suffix = ''; if ($default) { $suffix = " (Enter = $default)" }
  $a = ('' + (Read-Host "$question$suffix")).Trim()
  if (-not $a) { return $default }
  return $a
}
function Deck-Runs([string]$folder) {             # main.js markRunning: running.json { pid, at } while the deck is up
  $j = Read-Json (Join-Path $folder 'running.json')
  if (-not $j) { return $false }
  try { $procId = [int]$j.pid } catch { return $false }
  return ($procId -gt 0 -and [bool](Get-Process -Id $procId -ErrorAction SilentlyContinue))
}
function Expand-Folder([string]$p) {              # ~, $HOME, ${HOME}, %USERPROFILE% -> the home folder; / -> \
  $p = $p.Trim().Trim('"').Trim("'")
  foreach ($pre in '~', '${HOME}', '$HOME', '%USERPROFILE%') {
    if ($p.StartsWith($pre, [StringComparison]::OrdinalIgnoreCase) -and ($p.Length -eq $pre.Length -or ('\/').IndexOf($p[$pre.Length]) -ge 0)) { $p = $script:HomeDir + $p.Substring($pre.Length); break }
  }
  $p = $p.Replace('/', '\')
  if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $script:HomeDir $p }
  return [IO.Path]::GetFullPath($p).TrimEnd('\')
}
function Email-Of([string]$folder) {              # the account's signed-in e-mail (main.js refreshAccounts)
  # Claude Code keeps its state file in the HOME folder (~\.claude.json) while CLAUDE_CONFIG_DIR is unset: the standard
  # folder's sign-in is there, a named folder's inside it
  $files = @(Join-Path $folder '.claude.json')
  if ($folder -eq (Join-Path $script:HomeDir '.claude')) { $files = @(Join-Path $script:HomeDir '.claude.json') + $files }
  foreach ($f in $files) {
    if (-not (Test-Path -LiteralPath $f)) { continue }
    $j = Read-Json $f
    if ($j -and $j.oauthAccount -and $j.oauthAccount.emailAddress) { return [string]$j.oauthAccount.emailAddress }
  }
  return ''
}
# the alias file, parsed as core/deck/rules.cpp parseAccounts does: one account per folder, its shortest keyword is
# its id. The standard folder (~\.claude, a line with no CLAUDE_CONFIG_DIR) is an account like any other (docs/PROVIDERS.md
# "No account is the main one"). With no alias file, a standard login that is there is that one account: it stays, as
# `alias claude='claude'`, and nobody signs in again
function Read-AliasAccounts {
  $file = Join-Path $script:HomeDir '.claude-code-account-aliases'
  $out = @()
  $default = Join-Path $script:HomeDir '.claude'
  if (-not (Test-Path -LiteralPath $file)) {
    $e = Email-Of $default
    if ($e -or (Test-Path -LiteralPath $default)) { $out += [pscustomobject]@{ Email = $e; Label = ''; Folder = $default; Keyword = 'claude'; Keywords = @('claude'); From = 'Claude Code''s standard folder'; Standard = $true } }
    return ,$out
  }
  $byDir = [ordered]@{}
  foreach ($line in (Read-Text $file) -split "`n") {
    $m = [regex]::Match($line.TrimEnd("`r"), '^\s*alias\s+([A-Za-z0-9_]+)=([''"])(.*)\2\s*$')
    if (-not $m.Success) { continue }
    $kw = $m.Groups[1].Value; $rhs = $m.Groups[3].Value
    $dir = $default
    $d = [regex]::Match($rhs, 'CLAUDE_CONFIG_DIR=(?:"([^"]*)"|''([^'']*)''|(\S+))')
    if ($d.Success) { $dir = Expand-Folder ($d.Groups[1].Value + $d.Groups[2].Value + $d.Groups[3].Value) }
    $key = $dir.ToLowerInvariant()
    if (-not $byDir.Contains($key)) { $byDir[$key] = [pscustomobject]@{ Folder = $dir; Keywords = @() } }
    $byDir[$key].Keywords += $kw
  }
  foreach ($a in $byDir.Values) {
    $id = ($a.Keywords | Sort-Object Length | Select-Object -First 1)
    $out += [pscustomobject]@{ Email = (Email-Of $a.Folder); Label = ''; Folder = $a.Folder; Keyword = $id; Keywords = $a.Keywords; From = 'the alias file'; Standard = ($a.Folder -eq $default) }
  }
  return ,$out
}
function Check-Account($a, $all) {                # '' when fine, else why not
  if ($a.Label -notmatch '^[A-Za-z0-9]{1,8}$') { return "the label '$($a.Label)' must be 1-8 letters or digits (vv, ms, ts)" }
  $std = $a.Folder -eq (Join-Path $script:HomeDir '.claude')
  if ($a.Keyword -notmatch '^[A-Za-z0-9_]+$' -or ($a.Keyword -eq 'claude' -and -not $std)) { return "the keyword '$($a.Keyword)' must be letters, digits and _ only, and plain 'claude' only for the standard folder ~\.claude" }
  if ($a.Email -and $a.Email -notmatch '^[^\s"''\\|]+@[^\s"''\\|]+$') { return "'$($a.Email)' does not look like an e-mail address" }
  foreach ($b in $all) {
    if ($b.Label -eq $a.Label) { return "the label '$($a.Label)' is taken" }
    if ($b.Keyword -eq $a.Keyword) { return "the keyword '$($a.Keyword)' is taken" }
    if ($b.Folder -eq $a.Folder) { return "the folder $($a.Folder) is taken" }
  }
  return ''
}
function New-Account([string]$email, [string]$label, [string]$folder, [string]$keyword, [string]$from) {
  $label = $label.Trim()
  if (-not $folder) { $folder = '~\.claude-' + $label.ToLowerInvariant() }
  if (-not $keyword) { if ((Expand-Folder $folder) -eq (Join-Path $script:HomeDir '.claude')) { $keyword = 'claude' } else { $keyword = 'claude' + $label.ToLowerInvariant() } }
  return [pscustomobject]@{ Email = $email.Trim().ToLowerInvariant(); Label = $label; Folder = (Expand-Folder $folder); Keyword = $keyword.Trim(); Keywords = @($keyword.Trim()); From = $from }
}
function Show-Accounts($list) {
  Say ('  {0,-6} {1,-14} {2,-44} {3}' -f 'label', 'keyword', 'config folder', 'login e-mail')
  foreach ($a in $list) { Say ('  {0,-6} {1,-14} {2,-44} {3}' -f $(if ($a.Label) { $a.Label } else { '?' }), $a.Keyword, $a.Folder, $(if ($a.Email) { $a.Email } else { '(not signed in yet)' })) }
}
function Refresh-Path { $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }

# where each program is, the way the deck looks for it (core/deck/platform.cpp): Path = found, DeckSees = the deck finds it there
function Find-Agent([string]$id) {
  $none = [pscustomobject]@{ Path = ''; DeckSees = $false; Note = '' }
  $given = @{ claude = $ClaudeExe; gemini = $AgyExe; codex = $CodexExe; grok = $GrokExe }[$id]
  if ($given) {
    if ($given -ne 'none' -and (Test-Path -LiteralPath $given -PathType Leaf)) { return [pscustomobject]@{ Path = $given; DeckSees = $true; Note = '' } }
    return $none
  }
  $cmd = $null
  if (-not $script:homeGiven) { $cmd = Get-Command $AgentInfo[$id].Program -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 }
  switch ($id) {
    'claude' {
      if ($cmd) { return [pscustomobject]@{ Path = $cmd.Source; DeckSees = $true; Note = '' } }
      $local = Join-Path $HomeDir '.local\bin\claude.exe'
      if (Test-Path -LiteralPath $local) { return [pscustomobject]@{ Path = $local; DeckSees = $true; Note = '' } }
    }
    'gemini' {
      $place = Join-Path $script:localAppData 'agy\bin\agy.exe'
      if (Test-Path -LiteralPath $place) { return [pscustomobject]@{ Path = $place; DeckSees = $true; Note = '' } }
      if ($cmd) { return [pscustomobject]@{ Path = $cmd.Source; DeckSees = $false; Note = "the deck looks for it at $place" } }
    }
    'codex' {
      $mods = Join-Path $script:roamingAppData 'npm\node_modules\@openai\codex\node_modules\@openai'
      foreach ($p in @((Join-Path $mods 'codex-win32-x64\vendor\x86_64-pc-windows-msvc\bin\codex.exe'), (Join-Path $mods 'codex-win32-arm64\vendor\aarch64-pc-windows-msvc\bin\codex.exe'))) {
        if (Test-Path -LiteralPath $p) { return [pscustomobject]@{ Path = $p; DeckSees = $true; Note = '' } }
      }
      $script_ = Join-Path $script:localAppData 'Programs\OpenAI\Codex\bin\codex.exe'
      if (Test-Path -LiteralPath $script_) { return [pscustomobject]@{ Path = $script_; DeckSees = $false; Note = 'installed by OpenAI''s script: this deck finds Codex only where npm puts it (npm install -g @openai/codex)' } }
      if ($cmd) { return [pscustomobject]@{ Path = $cmd.Source; DeckSees = $false; Note = 'this deck finds Codex only where npm puts it (npm install -g @openai/codex)' } }
    }
    'grok' {
      $place = Join-Path $script:GrokHome 'bin\grok.exe'
      if (Test-Path -LiteralPath $place) { return [pscustomobject]@{ Path = $place; DeckSees = $true; Note = '' } }
      if ($cmd) { return [pscustomobject]@{ Path = $cmd.Source; DeckSees = $false; Note = "the deck looks for it at $place" } }
    }
  }
  return $none
}
# signed in, by the facts the deck uses and file NAMES only: never a credential file's content
function SignedIn-Of([string]$id) {
  switch ($id) {
    'claude' {
      $mails = @()
      foreach ($d in @(@(Join-Path $HomeDir '.claude') + @($script:aliasAccounts | ForEach-Object { $_.Folder }))) { $e = Email-Of $d; if ($e -and $mails -notcontains $e) { $mails += $e } }
      if ($mails.Count) { return "yes: $($mails -join ', ')" } else { return 'not yet' }
    }
    'gemini' { return 'cannot tell (agy keeps it in Windows Credential Manager): it asks at its first start' }
    'codex' { if (Test-Path -LiteralPath (Join-Path $script:CodexHome 'auth.json')) { return 'yes (its auth.json is there)' } else { return 'not yet' } }
    'grok' {
      if (Test-Path -LiteralPath (Join-Path $script:GrokHome 'auth.json')) { return 'yes (its auth.json is there)' }
      if (-not $script:homeGiven -and $env:XAI_API_KEY) { return 'yes (an API key in XAI_API_KEY)' }
      return 'not yet'
    }
  }
  return ''
}
function Find-Npm {
  if ($NpmExe) { if ($NpmExe -ne 'none' -and (Test-Path -LiteralPath $NpmExe)) { return $NpmExe } else { return '' } }
  if ($script:homeGiven) { return '' }
  $c = Get-Command npm -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) { return $c.Source } else { return '' }
}
# the installer of each maker, run in this window: Codex through npm when there is one (where the deck finds it)
function Installer-Of([string]$id) {
  if ($id -eq 'codex' -and (Find-Npm)) { return "npm install -g '@openai/codex'" }     # (quoted: a bare @word is PowerShell's splatting)
  return $AgentInfo[$id].Installer
}

# Grok's config.toml: [claude_compat] imported = true and [compat.claude] all false. Every line already there is kept;
# a key that is there with another value, or the same settings written another way (a dotted key, an inline table),
# leaves the file as it is and says so. A backup is made before the file is changed.
function Set-GrokCompat([string]$file) {
  $want = [ordered]@{
    'claude_compat' = [ordered]@{ imported = 'true' }
    'compat.claude' = [ordered]@{ skills = 'false'; rules = 'false'; agents = 'false'; mcps = 'false'; hooks = 'false'; sessions = 'false' }
  }
  $had = Test-Path -LiteralPath $file
  $bytes = if ($had) { [IO.File]::ReadAllBytes($file) } else { [byte[]]@() }
  $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
  $skip = 0; if ($bom) { $skip = 3 }
  $text = ''; if ($had) { $text = $script:utf8.GetString($bytes, $skip, $bytes.Length - $skip) }
  $nl = "`n"; if ($text.Contains("`r`n")) { $nl = "`r`n" }
  $lines = New-Object Collections.Generic.List[string]
  if ($text.Length) { foreach ($l in ($text -split "`r?`n")) { $lines.Add($l) }; if ($text.EndsWith("`n")) { $lines.RemoveAt($lines.Count - 1) } }
  $table = ''; $head = @{}; $keys = @{}; $odd = @()
  for ($i = 0; $i -lt $lines.Count; $i++) {
    $l = $lines[$i]
    if ($l -match '^\s*\[\[') { $table = '[[]]'; continue }
    $h = [regex]::Match($l, '^\s*\[\s*([^\[\]]+?)\s*\]\s*(#.*)?$')
    if ($h.Success) {
      $table = $h.Groups[1].Value -replace '[\s"'']', ''
      if (-not $head.ContainsKey($table)) { $head[$table] = $i }
      if ($table -match '^(claude_compat|compat\.claude)\.') { $odd += $l.Trim() }
      continue
    }
    $k = [regex]::Match($l, '^\s*([A-Za-z0-9_.\-"'' ]+?)\s*=\s*(.*)$')
    if (-not $k.Success) { continue }
    $name = $k.Groups[1].Value -replace '[\s"'']', ''
    $full = $name; if ($table) { $full = "$table.$name" }
    if ($want.Contains($table) -and $name -notmatch '\.') { $keys[$full] = (($k.Groups[2].Value -replace '\s+#.*$', '').Trim()); continue }
    if ($full -match '^(claude_compat|compat\.claude)(\.|$)' -or ($table -eq '' -and $name -eq 'compat') -or ($table -eq 'compat' -and $name -match '^claude(\.|$)')) { $odd += $l.Trim() }
  }
  if ($odd.Count) { return [pscustomobject]@{ Status = 'other-form'; Detail = ($odd -join '; ') } }
  $conflict = @(); $add = [ordered]@{}
  foreach ($t in $want.Keys) {
    foreach ($kk in $want[$t].Keys) {
      if ($keys.ContainsKey("$t.$kk")) { if ($keys["$t.$kk"] -ne $want[$t][$kk]) { $conflict += "[$t] $kk = $($keys["$t.$kk"])" } }
      else { if (-not $add.Contains($t)) { $add[$t] = @() }; $add[$t] += "$kk = $($want[$t][$kk])" }
    }
  }
  if ($conflict.Count) { return [pscustomobject]@{ Status = 'conflict'; Detail = ($conflict -join '; ') } }
  if (-not $add.Count) { return [pscustomobject]@{ Status = 'already'; Detail = '' } }
  # into a table that is there: after its header line (the later one first, so the earlier index stays right)
  foreach ($t in @($add.Keys | Where-Object { $head.ContainsKey($_) } | Sort-Object { $head[$_] } -Descending)) { $lines.InsertRange($head[$t] + 1, [string[]]$add[$t]) }
  $new = @($add.Keys | Where-Object { -not $head.ContainsKey($_) })
  if ($new.Count) {
    if ($lines.Count -and $lines[$lines.Count - 1].Trim()) { $lines.Add('') }
    $lines.Add("# $Product setup, $((Get-Date).ToString('yyyy-MM-dd')): Grok does not read Claude Code's settings, skills, rules, MCP servers or hooks")
    foreach ($t in $new) { $lines.Add("[$t]"); foreach ($x in $add[$t]) { $lines.Add($x) }; if ($t -ne $new[-1]) { $lines.Add('') } }
  }
  $backup = ''
  if ($had) { $backup = "$file.bak-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"; [IO.File]::Copy($file, $backup, $false) }
  $out = ($lines -join $nl) + $nl
  $dir = Split-Path -Parent $file
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $enc = New-Object Text.UTF8Encoding $bom
  [IO.File]::WriteAllText("$file.writing", $out, $enc)
  if ($had) { Remove-Item -LiteralPath $file -Force }
  [IO.File]::Move("$file.writing", $file)
  return [pscustomobject]@{ Status = 'written'; Detail = (@($add.Keys | ForEach-Object { "[$_] " + ($add[$_] -join ', ') }) -join '; '); Backup = $backup }
}

# The deck's own settings.json, edited as TEXT so every line stays as it was (its line ends, its BOM): the members of the
# object whose '{' is at $open (name -> index of its value), a member put in right after that '{', and a check that the
# file then reads as the same settings plus exactly the change asked for (else nothing is written).
function Get-JsonMembers([string]$t, [int]$open) {
  $m = @{}; $depth = 0; $i = $open
  while ($i -lt $t.Length) {
    $c = $t[$i]
    if ($c -eq [char]'"') {
      $j = $i + 1
      while ($j -lt $t.Length -and $t[$j] -ne [char]'"') { if ($t[$j] -eq [char]'\') { $j++ }; $j++ }
      $name = $t.Substring($i + 1, [Math]::Max(0, $j - $i - 1))
      $k = $j + 1; while ($k -lt $t.Length -and [char]::IsWhiteSpace($t[$k])) { $k++ }
      if ($depth -eq 1 -and $k -lt $t.Length -and $t[$k] -eq [char]':') {
        $v = $k + 1; while ($v -lt $t.Length -and [char]::IsWhiteSpace($t[$v])) { $v++ }
        if (-not $m.ContainsKey($name)) { $m[$name] = $v }
      }
      $i = $j + 1; continue
    }
    if ($c -eq [char]'{' -or $c -eq [char]'[') { $depth++ }
    elseif ($c -eq [char]'}' -or $c -eq [char]']') { $depth--; if ($depth -le 0) { break } }
    $i++
  }
  return $m
}
function Add-JsonMember([string]$t, [int]$open, [string]$member, [string]$nl) {
  $n = $open + 1; while ($n -lt $t.Length -and [char]::IsWhiteSpace($t[$n])) { $n++ }
  if ($n -lt $t.Length -and $t[$n] -eq [char]'}') { return $t.Substring(0, $open + 1) + ' ' + $member + ' ' + $t.Substring($n) }
  $gap = $t.Substring($open + 1, $n - $open - 1)
  if ($gap.Contains("`n")) { $indent = $gap.Substring($gap.LastIndexOf("`n") + 1); return $t.Substring(0, $open + 1) + $nl + $indent + $member + ',' + $t.Substring($open + 1) }
  return $t.Substring(0, $open + 1) + ' ' + $member + ',' + $t.Substring($open + 1)
}
function Canon($o) {
  if ($null -eq $o) { return 'null' }
  if ($o -is [string]) { return '"' + $o + '"' }
  if ($o -is [bool]) { return $o.ToString().ToLowerInvariant() }
  if ($o -is [System.Management.Automation.PSCustomObject]) { return '{' + ((@($o.PSObject.Properties | Sort-Object Name | ForEach-Object { $_.Name + ':' + (Canon $_.Value) })) -join ',') + '}' }
  if ($o -is [System.Collections.IEnumerable]) { return '[' + ((@($o | ForEach-Object { Canon $_ })) -join ',') + ']' }
  return [string]$o
}
# accountRemote entries ("<provider>:<id>" = "on") and, with -AgyRemote, agy.remoteControl = true. Returns what was done.
function Set-DeckRemote([string]$file, [string[]]$keys, [bool]$agyRemote) {
  $res = [ordered]@{ status = ''; added = @(); kept = @(); backup = '' }
  $had = Test-Path -LiteralPath $file
  $bom = $false; $body = "{`n}`n"; $nl = "`n"
  if ($had) {
    $bytes = [IO.File]::ReadAllBytes($file)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $skip = 0; if ($bom) { $skip = 3 }
    $body = $script:utf8.GetString($bytes, $skip, $bytes.Length - $skip)
    if ($body.Contains("`r`n")) { $nl = "`r`n" }
  }
  try { $obj = $body | ConvertFrom-Json } catch { $obj = $null }
  $first = 0; while ($first -lt $body.Length -and [char]::IsWhiteSpace($body[$first])) { $first++ }
  if (-not ($obj -is [System.Management.Automation.PSCustomObject]) -or $first -ge $body.Length -or $body[$first] -ne [char]'{') { $res.status = 'unreadable'; return $res }
  $exp = $body | ConvertFrom-Json
  $new = $body
  # accountRemote: missing entries go in; one that is there (on, or the person's own off) stays
  $top = Get-JsonMembers $new $first
  $want = @()
  foreach ($k in $keys) {
    $cur = $null; if ($obj.accountRemote -and ($obj.accountRemote.PSObject.Properties.Name -contains $k)) { $cur = $obj.accountRemote.$k }
    if ($null -eq $cur) { $want += $k } else { $res.kept += "$k = $cur" }
  }
  if ($want.Count) {
    if (-not $top.ContainsKey('accountRemote')) {
      $new = Add-JsonMember $new $first ('"accountRemote": { ' + ((@($want | ForEach-Object { '"' + $_ + '": "on"' })) -join ', ') + ' }') $nl
      $exp | Add-Member -NotePropertyName accountRemote -NotePropertyValue ([pscustomobject]@{})
    } else {
      $ar = $top['accountRemote']; if ($new[$ar] -ne [char]'{') { $res.status = 'unreadable'; return $res }
      foreach ($k in ($want | Sort-Object -Descending)) { $new = Add-JsonMember $new $ar ('"' + $k + '": "on"') $nl }
    }
    foreach ($k in $want) { $exp.accountRemote | Add-Member -Force -NotePropertyName $k -NotePropertyValue 'on' }
    $res.added += $want
  }
  if ($agyRemote) {
    $first2 = 0; while ([char]::IsWhiteSpace($new[$first2])) { $first2++ }
    $top = Get-JsonMembers $new $first2
    if (-not $top.ContainsKey('agy')) { $new = Add-JsonMember $new $first2 '"agy": { "remoteControl": true }' $nl; $exp | Add-Member -NotePropertyName agy -NotePropertyValue ([pscustomobject]@{ remoteControl = $true }); $res.added += 'agy.remoteControl' }
    else {
      $av = $top['agy']; if ($new[$av] -ne [char]'{') { $res.status = 'unreadable'; return $res }
      $in = Get-JsonMembers $new $av
      if ($in.ContainsKey('remoteControl')) {
        $vs = $in['remoteControl']; $tok = [regex]::Match($new.Substring($vs), '^(true|false|null|-?[0-9.eE+]+|"(?:[^"\\]|\\.)*")').Value
        if ($tok -eq 'true') { $res.kept += 'agy.remoteControl = true' }
        elseif ($tok) { $new = $new.Substring(0, $vs) + 'true' + $new.Substring($vs + $tok.Length); $res.added += 'agy.remoteControl' }
        else { $res.status = 'unreadable'; return $res }
      } else { $new = Add-JsonMember $new $av '"remoteControl": true' $nl; $res.added += 'agy.remoteControl' }
      $exp.agy | Add-Member -Force -NotePropertyName remoteControl -NotePropertyValue $true
    }
  }
  if (-not $res.added.Count) { $res.status = 'already'; return $res }
  $got = $null; try { $got = $new | ConvertFrom-Json } catch { }
  if ((Canon $got) -ne (Canon $exp)) { $res.status = 'not-written'; return $res }
  if ($had) { $res.backup = "$file.bak-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"; [IO.File]::Copy($file, $res.backup, $false) }
  $enc = New-Object Text.UTF8Encoding $bom
  [IO.File]::WriteAllText("$file.writing", $new, $enc)
  if ($had) { Remove-Item -LiteralPath $file -Force }
  [IO.File]::Move("$file.writing", $file)
  $res.status = 'written'
  return $res
}

# ---------------------------------------------------------------- 0. an earlier run's report
if ($Report) {
  if (-not (Test-Path -LiteralPath $reportFile)) { Say "no setup report yet ($reportFile): the setup session writes it when it is done"; exit 1 }
  Write-Host (Read-Text $reportFile); exit 0
}
Say "$Product - setup"
Say "  state folder  $StateDir"
if (Test-Path -LiteralPath $reportFile) {
  $rt = Read-Text $reportFile
  $st = [regex]::Match($rt, '(?m)^STATUS:\s*(\S+)').Groups[1].Value
  $todo = [regex]::Match($rt, '(?ms)^## For you to do\s*\r?\n(.*?)(?=^## |\z)').Groups[1].Value.Trim()
  Say "  an earlier setup session reported: STATUS $(if ($st) { $st } else { '(none)' })  ($reportFile)"
  if ($todo) { foreach ($l in $todo -split "`r?`n") { Say "    $l" } }
  $receipt.earlierReport = [ordered]@{ status = $st; forYou = $todo }
}

# ---------------------------------------------------------------- 1. which agents
$aliasAccounts = Read-AliasAccounts
$found = @{}; foreach ($id in $AgentIds) { $found[$id] = Find-Agent $id }
Say "`n1. Which AI coding agents do you use? The deck runs each one in tiles of its own."
foreach ($id in $AgentIds) {
  $f = $found[$id]; $i = $AgentInfo[$id]
  $where = 'not found'; if ($f.Path) { $where = "found  $($f.Path)" }
  $signed = ''; if ($f.Path -or $id -eq 'claude') { $signed = SignedIn-Of $id }
  Say ('  {0,-7} {1,-32} {2}' -f $id, "$($i.Name) ($($i.Maker): $($i.Program))", $where)
  if ($f.Path -and $f.Note) { Say "          ($($f.Note))" }
  if ($signed -and ($f.Path -or $signed -like 'yes*')) { Say "          signed in: $signed" }
}
# the default: the ones found; Claude Code also when a Claude question was answered on the command line or when none is found
$def = @($AgentIds | Where-Object { $found[$_].Path })
if (($Accounts -or $UseFound -or $InstallClaude -eq 'yes' -or $Chrome -eq 'yes') -and $def -notcontains 'claude') { $def = @('claude') + $def }
if (-not $def.Count) { $def = @('claude') }
$chosen = @()
$answer = $Agents
while ($true) {
  if (-not $answer) {
    if ($Defaults) { Say "  agents -> $($def -join ', ') (default)"; $answer = $def -join ',' }
    else { $answer = ('' + (Read-Host "  Type their names (Enter = $($def -join ', '); none = no agent)")).Trim(); if (-not $answer) { $answer = $def -join ',' } }
  }
  if ($answer.Trim().ToLowerInvariant() -eq 'none') { $chosen = @(); break }
  $chosen = @(); $bad = @()
  foreach ($w in ($answer -split '[,;\s]+' | Where-Object { $_ })) { $id = Agent-Id $w; if (-not $id) { $bad += $w } elseif ($chosen -notcontains $id) { $chosen += $id } }
  if (-not $bad.Count -and $chosen.Count) { break }
  Say "  not an agent the deck runs: $($bad -join ', ') (claude, gemini, codex, grok)"
  if ($Agents -or $Defaults) { exit 2 }
  $answer = ''
}
$useClaude = $chosen -contains 'claude'
$receipt.agents = @($chosen)
$receipt.found = [ordered]@{}; foreach ($id in $AgentIds) { $receipt.found[$id] = $found[$id].Path }
if ($chosen.Count) { Say "  you use: $(@($chosen | ForEach-Object { $AgentInfo[$_].Name }) -join ', ')" }
else { Say '  no agent: the deck still runs plain terminals. Run this again when you have one.'; Note 'No agent was chosen in the installer: ask me which ones I use.' }

# ---------------------------------------------------------------- 2. Claude's accounts (only for Claude Code users)
$accountList = @()
$labels = [ordered]@{}
$deckRuns = Deck-Runs $StateDir
if ($useClaude) {
  if (Test-Path -LiteralPath $settingsFile) {
    Say "`n2. Claude accounts: the deck has settings already ($settingsFile) - left as they are."
    $cur = Read-Json $settingsFile
    foreach ($a in $aliasAccounts) {
      if ($cur -and $cur.aliases) { foreach ($k in @($a.Email, $a.Keyword)) { if ($k -and $cur.aliases.$k) { $a.Label = [string]$cur.aliases.$k; break } } }
      $accountList += $a
    }
    if ($accountList.Count) { Show-Accounts $accountList }
    Note "The deck had settings already ($settingsFile): the installer changed no account label. Check them (Claude Code, d)."
    $receipt.accounts = 'kept'
  } else {
    Say "`n2. Claude accounts: the deck has no settings yet. Your Claude accounts and their short labels come first."
    # the labels other decks already have, by e-mail or keyword
    $foundLabels = [ordered]@{}; $foundFrom = @()
    foreach ($d in $others) {
      $sf = Join-Path $d 'settings.json'
      if (-not (Test-Path -LiteralPath $sf)) { continue }
      $j = Read-Json $sf
      if (-not $j -or -not $j.aliases) { continue }
      $n = 0
      foreach ($p in $j.aliases.PSObject.Properties) { if ($p.Value -and -not $foundLabels.Contains($p.Name)) { $foundLabels[$p.Name] = [string]$p.Value; $n++ } }
      if ($n) { $foundFrom += $sf }
    }
    foreach ($a in $aliasAccounts) {
      foreach ($k in @($a.Email) + @($a.Keywords)) { if ($k -and $foundLabels.Contains($k)) { $a.Label = $foundLabels[$k]; break } }
    }
    $use = $false
    if ($aliasAccounts.Count -or $foundLabels.Count) {
      Say '  Found on this PC:'
      if ($aliasAccounts.Count) { Show-Accounts $aliasAccounts } else { foreach ($k in $foundLabels.Keys) { Say "  $($foundLabels[$k])  <- $k" } }
      if ($foundFrom.Count) { Say "  (labels from $($foundFrom -join ', '); keywords and folders from $(Join-Path $HomeDir '.claude-code-account-aliases'))" }
      Say '  yes    = use these (you can add more after)'
      Say '  no     = type the accounts in yourself'
      Say '  import = stop here and bring ALL of the Electron deck''s state over first (import-from-electron.ps1)'
      $how = Ask-Choice $UseFound 'Use the accounts found?' @('yes', 'no', 'import') 'yes'
      if ($how -eq 'import') {
        $imp = Join-Path $ProgramDir 'import-from-electron.ps1'
        Say "`nClose BOTH decks first (wait until no electron process is left), then run:"
        Say "  powershell -NoProfile -ExecutionPolicy Bypass -File `"$imp`" -Source `"$(Join-Path $env:APPDATA 'claude-deck')`" -Destination `"$StateDir`" -DryRun"
        Say '  (without -DryRun to do it; windows\PACKAGING.md "Switching from the Electron deck"), then run setup.ps1 again.'
        $receipt.accounts = 'import'
        Write-Text $receiptFile ($receipt | ConvertTo-Json -Depth 6)
        exit 0
      }
      $use = ($how -eq 'yes')
    }
    if ($use) {
      foreach ($k in $foundLabels.Keys) { $labels[$k] = $foundLabels[$k] }
      foreach ($a in $aliasAccounts) {
        if (-not $a.Label) {
          # a guess: the folder's name after .claude- (~\.claude-ms -> ms), else a keyword after claude (claudems -> ms)
          $guess = (Split-Path -Leaf $a.Folder) -replace '^\.claude-?', ''
          if ($a.Folder -eq (Join-Path $HomeDir '.claude')) { $guess = 'cc' }      # the standard folder: Claude Code's
          if ($guess -notmatch '^[A-Za-z0-9]{1,8}$') { $guess = @($a.Keywords | ForEach-Object { $_ -replace '^claude', '' } | Where-Object { $_ -match '^[A-Za-z0-9]{1,8}$' } | Sort-Object Length)[0] }
          if (-not $guess) { $guess = '' }
          $a.Label = Ask-Text "  a short label for $($a.Keyword) ($($a.Folder))" $guess
        }
        if ($a.Label -match '^[A-Za-z0-9]{1,8}$') { $accountList += $a } else { Say "  $($a.Keyword): no usable label - left out (the session can add it)" }
      }
    }
    # typed in (or given with -Accounts)
    if ($Accounts) {
      foreach ($spec in ($Accounts -split ';' | Where-Object { $_.Trim() })) {
        $f = @($spec -split '\|')
        while ($f.Count -lt 4) { $f += '' }
        $a = New-Account $f[0] $f[1] $f[2] $f[3] 'typed in'
        $why = Check-Account $a $accountList
        if ($why) { Say "  -Accounts '$spec': $why"; exit 2 }
        $accountList += $a
      }
    } elseif (-not $Defaults -and (-not $use -or (Ask-YesNo '' 'Add another account?' $false))) {
      Say '  One account at a time; an empty e-mail ends the list.'
      Say '  (label: two or three letters shown on the tiles, like vv / ms / ts; keyword: what you type to start it)'
      while ($true) {
        $email = Ask-Text '  login e-mail' ''
        if (-not $email) { break }
        $label = Ask-Text '  short label' ''
        $folder = Ask-Text '  config folder' ('~\.claude-' + $label.ToLowerInvariant())
        $keyword = Ask-Text '  keyword' ('claude' + $label.ToLowerInvariant())
        $a = New-Account $email $label $folder $keyword 'typed in'
        $why = Check-Account $a $accountList
        if ($why) { Say "  not added: $why"; continue }
        $accountList += $a
        Say "  added: $($a.Label)  $($a.Keyword)  $($a.Folder)  $($a.Email)"
      }
    }
    foreach ($a in $accountList) {
      if ($a.Email -and -not $labels.Contains($a.Email)) { $labels[$a.Email] = $a.Label }
      foreach ($k in $a.Keywords) { if (-not $labels.Contains($k)) { $labels[$k] = $a.Label } }
    }
    if (-not $labels.Count) {
      Say '  No accounts named: the setup session will ask for them.'
      Note 'No Claude accounts were named in the installer: ask me for them (Claude Code, step 2).'
      $receipt.accounts = 'none'
    } elseif ($deckRuns) {
      Say "  The deck is running from $StateDir : its settings were NOT written (it would write its own over them)."
      Note "The deck was running, so the installer did NOT write the account labels: do Claude Code d once it is closed."
      $receipt.accounts = 'deck-running'
    } else {
      $settings = [ordered]@{ aliases = $labels }
      Write-Text $settingsFile (($settings | ConvertTo-Json -Depth 4) + "`n")
      Say "  wrote $($labels.Count) label(s) to $settingsFile"
      Note "The installer wrote the account labels to $settingsFile (``aliases``: e-mail and keyword -> label). Check them (Claude Code, d); do not write them again."
      $receipt.accounts = 'written'
    }
  }
  Note 'The installer did NOT create Claude account folders, write the alias file or the PowerShell profile, or sign in to any account (a script cannot sign in for you).'
} else {
  # no Claude Code: the deck must not make Claude's alias file at its first start (core/deck/deck.cpp explicitAccounts
  # seeds it only while settings.accountsSeeded is not true)
  if (Test-Path -LiteralPath $settingsFile) { $receipt.accounts = 'no-claude' }
  elseif ($deckRuns) { $receipt.accounts = 'no-claude'; Note "The deck was running, so the installer wrote no settings: nothing of Claude's is needed." }
  else {
    Write-Text $settingsFile (([ordered]@{ accountsSeeded = $true } | ConvertTo-Json) + "`n")
    $receipt.accounts = 'no-claude'
    Say "`n2. No Claude Code: nothing of Claude's is set up (the deck is told not to make Claude's alias file: $settingsFile)."
  }
}
$receipt.accountList = @($accountList | ForEach-Object { [ordered]@{ email = $_.Email; label = $_.Label; folder = $_.Folder; keyword = $_.Keyword; from = $_.From } })
$receipt.labels = $labels
Note 'The installer did NOT check the companion files (the deck''s skills, Node.js, Python): step 3.'

# ---------------------------------------------------------------- 3. each agent: installed, signed in, Grok's config
$state = [ordered]@{}
if ($chosen.Count) { Say "`n3. Your agents" }
foreach ($id in $chosen) {
  $i = $AgentInfo[$id]; $f = $found[$id]
  $s = [ordered]@{ found = $f.Path; deckSees = $f.DeckSees; installed = $false; wouldInstall = $false; installer = ''; signedIn = '' }
  if ($f.Path) { Say "  $($i.Name): $($f.Path)"; if ($f.Note) { Say "    ($($f.Note))"; Note "$($i.Name) is at $($f.Path): $($f.Note)." } }
  else {
    $inst = Installer-Of $id
    $s.installer = $inst
    Say "  $($i.Name) is not installed (or not where the deck looks). Its maker's installer, per user, no admin:"
    Say "    $inst"
    $given = @{ claude = $InstallClaude; gemini = $InstallGemini; codex = $InstallCodex; grok = $InstallGrok }[$id]
    if (Ask-YesNo $given "  Install $($i.Name) now (in this window)?" $true) {
      if ($NoStart) { Say "  would run, in this window: powershell -NoProfile -ExecutionPolicy Bypass -Command `"$inst`""; $s.wouldInstall = $true; Note "$($i.Name): the installer would have installed it (a test run): check it." }
      else {
        $was = $env:CODEX_NON_INTERACTIVE; $env:CODEX_NON_INTERACTIVE = '1'      # Codex's own script: no "Start Codex now?"
        try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command $inst } finally { $env:CODEX_NON_INTERACTIVE = $was }
        Refresh-Path
        $f = Find-Agent $id; $found[$id] = $f; $s.found = $f.Path; $s.deckSees = $f.DeckSees
        $s.installed = [bool]$f.Path
        if ($f.Path) { Say "  installed: $($f.Path)"; Note "The installer installed $($i.Name) ($inst)." }
        else { Say "  it is not where the deck looks yet: open a new terminal and check ``$($i.Program) --version``"; Note "$($i.Name): the installer ran its installer ($inst) but did not find it afterwards: check it." }
      }
    } else { Note "$($i.Name) is NOT installed; I chose not to install it in the installer. Its installer: $inst (ask me first)." }
  }
  if ($found[$id].Path -or $s.wouldInstall) {
    $sig = SignedIn-Of $id
    $s.signedIn = $sig
    if ($id -ne 'claude') { Say "    signed in: $sig" }
    if ($sig -eq 'not yet' -and $id -ne 'claude') { Note "$($i.Name) is not signed in yet: open a window with ``$($i.Login)`` for me." }
    # its account rows: Claude's are step 2; agy's first row is the install found (the deck adds it); Codex and Grok have one install each
    if ($id -eq 'gemini') { Say '    accounts: the agy found is your first Gemini row (the deck adds it); another Google account needs an agy of its own (the setup session can add its row)' }
    elseif ($id -ne 'claude') { Say '    accounts: one install, no account rows' }
    elseif ($id -eq 'gemini') { Note 'Gemini (agy): whether it is signed in cannot be seen from outside: ask me, and open a window with `agy login` if I have not.' }
  }
  if ($id -eq 'grok') {
    $cfg = Join-Path $GrokHome 'config.toml'
    Say '  Grok reads Claude Code''s settings, skills, rules, MCP servers and hooks unless its config.toml says not to.'
    Say "  The lines ($cfg): [claude_compat] imported = true, and [compat.claude] skills, rules, agents, mcps, hooks, sessions = false"
    Say '  (every line already there is kept; a backup is made first).'
    if (Ask-YesNo $GrokConfig '  Write them now, before Grok first starts?' $true) {
      $r = Set-GrokCompat $cfg
      $s.config = [ordered]@{ file = $cfg; status = $r.Status; detail = $r.Detail }
      switch ($r.Status) {
        'written' { Say "  written: $($r.Detail)$(if ($r.Backup) { "  (backup: $($r.Backup))" })"; Note "The installer wrote Grok's compatibility lines to $cfg ($($r.Detail))$(if ($r.Backup) { "; the file before is $($r.Backup)" }). Check them; do not write them again." }
        'already' { Say '  already there: nothing to write.'; Note "Grok's config.toml ($cfg) already has the compatibility lines." }
        default { Say "  NOT written - the file sets them another way: $($r.Detail)"; Note "Grok's config.toml ($cfg) sets the compatibility lines another way ($($r.Detail)): the installer left it as it is. Show me and ask." }
      }
    } else { $s.config = [ordered]@{ file = $cfg; status = 'declined' }; Note "Grok's compatibility lines were NOT written (I said no): Grok reads Claude's settings; the deck starts no Grok tile while Claude's settings exist without them. Ask me again." }
  }
  $state[$id] = $s
}
$receipt.agentState = $state

# ---------------------------------------------------------------- 4. Tailscale: the one step that may need admin
Say "`n4. Tailscale (the phone view and remote desks)"
$tsPath = ''
if ($TailscaleExe) { if (Test-Path -LiteralPath $TailscaleExe) { $tsPath = $TailscaleExe } }
else {
  $c = Get-Command tailscale -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) { $tsPath = $c.Source } elseif (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe')) { $tsPath = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe' }
}
$receipt.tailscale = [ordered]@{ found = $tsPath; elevated = @() }
if ($tsPath) { Say "  found: $tsPath"; Note "Tailscale is installed ($tsPath); the installer did not check that it is signed in or serving: step 4." }
else {
  Say '  Tailscale is not installed. Only the phone view and remote desks need it.'
  Say '  Its installer is MACHINE-WIDE, so it needs administrator rights: Windows shows ONE prompt (UAC) for that step'
  Say '  alone. Nothing else in this setup runs as administrator, and your setup session will not either.'
  $wg = ''
  if ($WingetExe) { if (Test-Path -LiteralPath $WingetExe) { $wg = $WingetExe } }
  else { $c = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $wg = $c.Source } }
  if (-not $wg) {
    Say '  winget is not on this PC, so the installer cannot do it: the setup session walks you through it.'
    Note 'Tailscale is NOT installed and winget is missing, so the installer could not install it: walk me through it (step 4).'
  } elseif (Ask-YesNo $InstallTailscale '  Install Tailscale now (one administrator prompt)?' $false) {
    $receipt.tailscale.elevated += "winget $WingetTailscale"
    if ($NoStart) { Say "  would run ELEVATED (one UAC prompt, console hidden): winget $WingetTailscale" ; Note 'Tailscale: the installer would have installed it (a test run): check it (step 4).' }
    else {
      try {
        $p = Start-Process -FilePath $wg -ArgumentList $WingetTailscale -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        $receipt.tailscale.exitCode = $p.ExitCode
        if ($p.ExitCode -eq 0) { Say '  Tailscale is installed. Signing in comes in the setup session (step 4).'; Note 'The installer installed Tailscale (winget, elevated). Not signed in yet: step 4 from "Sign in".' }
        else { Say "  winget ended with $($p.ExitCode): the setup session walks you through it."; Note "The installer's Tailscale install failed (winget exit $($p.ExitCode)): walk me through it (step 4)." }
      } catch {
        Say '  not installed (the administrator prompt was declined or failed): the setup session walks you through it.'
        Note 'Tailscale is NOT installed (the administrator prompt was declined): walk me through it, or skip it if I do not want the phone view (step 4).'
      }
    }
  } else { Note 'Tailscale is NOT installed; I chose not to install it from the installer: ask whether I want the phone view (step 4).' }
}

# ---------------------------------------------------------------- 5. remote control: the makers' own apps (optional, default no)
# A yes writes only into the DECK's settings.json (accountRemote, the deck's own per-account option; agy.remoteControl for
# Gemini), while the deck is closed. No agent's own settings change. Codex's start and pairing are the session's; Grok's is
# /remote inside a session.
$remote = $false; $remoteGemini = $false; $remoteLines = New-Object Collections.ArrayList
if ($chosen.Count) {
  Say "`n5. Your sessions from the AI's own app or website (optional)"
  Say '  Each maker can let its own app or website reach your sessions here (Claude Code: claude.ai and the Claude app;'
  Say '  Gemini: agy''s remote control; Codex: ChatGPT''s app; Grok: /remote). It lets that company''s app or website steer'
  Say '  sessions on this computer. The deck does not need it: it has its own phone page.'
  $remote = Ask-YesNo $RemoteControl '  Do you also want to reach your sessions from the AI''s own app or website?' $false
  if ($remote -and $chosen -contains 'gemini') {
    Say '  Gemini: Google allows about ten linked Gemini sessions per account, so it is better switched on per tile.'
    $remoteGemini = Ask-YesNo $RemoteControlGemini '  Switch it on for every Gemini session too?' $false
  }
}
$receipt.remoteControl = [ordered]@{ wanted = $remote; gemini = $remoteGemini; deck = $null; lines = @() }
if ($remote) {
  $rkeys = @()
  if ($useClaude) { foreach ($a in $accountList) { if ($a.Keyword) { $rkeys += "claude:$($a.Keyword)" } } }
  if ($remoteGemini) {
    $gids = @(); $cur = Read-Json $settingsFile
    if ($cur -and $cur.agy -and $cur.agy.accounts) { $gids = @($cur.agy.accounts | ForEach-Object { [string]$_.id } | Where-Object { $_ }) }
    if (-not $gids.Count) { $gids = @('gm') }      # the row the deck makes for the agy found, at its first start (core/deck/agy.cpp listAll)
    foreach ($g in $gids) { $rkeys += "gemini:$g" }
  }
  $deckNote = ''
  if ($rkeys.Count -or $remoteGemini) {
    if ($deckRuns) { $deckNote = 'the deck is running, so its settings were not changed: switch it on per account in the deck''s Settings' }
    else {
      $dr = Set-DeckRemote $settingsFile $rkeys $remoteGemini
      $receipt.remoteControl.deck = $dr
      switch ($dr.status) {
        'written' { $deckNote = "switched on in the deck's settings (${settingsFile}: $(@($dr.added) -join ', '))$(if ($dr.backup) { "; the file before is $($dr.backup)" })" }
        'already' { $deckNote = 'already on in the deck''s settings' }
        default { $deckNote = "NOT written: the deck's settings.json $(if ($dr.status -eq 'unreadable') { 'does not read as settings' } else { 'would have changed more than that' }); switch it on per account in the deck's Settings" }
      }
      if (@($dr.kept).Count) { $deckNote += " (left as they were: $(@($dr.kept) -join ', '))" }
    }
  }
  foreach ($id in $chosen) {
    switch ($id) {
      'claude' {
        if ($rkeys -match '^claude:') { [void]$remoteLines.Add("Claude Code, accounts $(@($accountList | ForEach-Object { $_.Keyword }) -join ', '): $deckNote. Needs a claude.ai sign-in on a paid plan (not an API key); the sessions then show in claude.ai/code and the Claude app. Undo: the account's option in the deck's Settings.") }
        else { [void]$remoteLines.Add('Claude Code: no account named yet: switch it on per account in the deck''s Settings once they are there (the setup session can add them).') }
      }
      'gemini' {
        if ($remoteGemini) { [void]$remoteLines.Add("Gemini, every session: $deckNote (Google allows about ten linked sessions per account). Undo: the account's option in the deck's Settings, or Settings > Providers > Gemini.") }
        else { [void]$remoteLines.Add('Gemini: left off (Google allows about ten linked sessions per account): switch it on per tile in the deck.') }
      }
      'codex' { [void]$remoteLines.Add('Codex (experimental): after its sign-in the setup session runs `codex remote-control start`, then `codex remote-control pair`, and shows you the short-lived pairing code once (in no file). After a restart of the computer: `codex remote-control start` again. Undo: `codex remote-control stop`.') }
      'grok' { [void]$remoteLines.Add('Grok: no setting for it: type `/remote` inside a Grok session, from Grok Build 2.0 on (check `grok --version`; an older one needs `grok update`).') }
    }
  }
  foreach ($l in $remoteLines) { Say "  $l" }
  $receipt.remoteControl.lines = @($remoteLines)
}

# ---------------------------------------------------------------- 5b. a shortcut on the Desktop (optional, default no)
# Electron's installer makes one (parity row A12); here only on a yes. It is the Start-menu entry's twin: the installed exe,
# its arguments (install-manifest.json `mode`: local = --local), its AppUserModelID; the manifest lists it, so uninstall.ps1
# removes it with the rest. Nothing is asked where there is no exe (a checkout's setup) or a shortcut is there already.
$deskExe = Join-Path $ProgramDir $DeckEdition.Exe
$deskManifestFile = Join-Path $ProgramDir 'install-manifest.json'
if (-not $DesktopDir) { $DesktopDir = [Environment]::GetFolderPath('Desktop') }
$DesktopDir = [IO.Path]::GetFullPath($DesktopDir).TrimEnd('\')
$deskLnk = Join-Path $DesktopDir ($DeckEdition.Shortcut + '.lnk')
$receipt.desktopShortcut = [ordered]@{ asked = $false; wanted = $false; path = $null; listed = $false }
if (Test-Path -LiteralPath $deskExe) {
  if (Test-Path -LiteralPath $deskLnk) { Say "`n5b. Desktop: a shortcut is there already ($deskLnk)"; $receipt.desktopShortcut.path = $deskLnk }
  else {
    Say "`n5b. A shortcut on the Desktop (optional)"
    $receipt.desktopShortcut.asked = $true
    $wantDesk = Ask-YesNo $DesktopShortcut "  Put a shortcut to $Product on your Desktop?" $false
    $receipt.desktopShortcut.wanted = $wantDesk
    if ($wantDesk) {
      . (Join-Path $PSScriptRoot 'ShortcutTools.ps1')
      $mf = $null; if (Test-Path -LiteralPath $deskManifestFile) { $mf = Read-Json $deskManifestFile }
      $deskArgs = '--local'; if ($mf -and $mf.mode -eq 'ask') { $deskArgs = '' }
      if (-not (Test-Path -LiteralPath $DesktopDir)) { New-Item -ItemType Directory -Force -Path $DesktopDir | Out-Null }
      Write-DeckShortcut $deskLnk $deskExe $deskArgs
      $receipt.desktopShortcut.path = $deskLnk
      if ($mf) {
        $list = @(@($mf.shortcuts) | Where-Object { $_ }); if ($list -notcontains $deskLnk) { $list += $deskLnk }
        $mf.shortcuts = $list
        if ($mf.PSObject.Properties.Name -contains 'desktopShortcut') { $mf.desktopShortcut = $true } else { $mf | Add-Member -NotePropertyName desktopShortcut -NotePropertyValue $true }
        Set-Content -LiteralPath $deskManifestFile -Value ($mf | ConvertTo-Json -Depth 5) -Encoding UTF8
        $receipt.desktopShortcut.listed = $true
        Say "  made $deskLnk (uninstalling the deck removes it too)"
      } else { Say "  made $deskLnk (the deck is not installed here: delete the shortcut yourself when you remove it)" }
    }
  }
}

# ---------------------------------------------------------------- 6. set up the rest, by one of your agents
Say "`n6. Set up the rest"
$ready = @($chosen | Where-Object { $found[$_].Path -or $state[$_].wouldInstall })
$drv = ''
if ($Driver) { $drv = Agent-Id $Driver; if (-not $drv) { Say "  -Driver '$Driver' is not an agent the deck runs (claude, gemini, codex, grok)"; exit 2 } }
if ($drv -and $chosen -notcontains $drv) { Say "  -Driver $drv is not one of the agents you use ($($chosen -join ', '))"; exit 2 }
if (-not $drv -and $ready.Count) {
  Say '  One of your agents does what this installer cannot: the sign-ins, the deck''s skills, Tailscale, and what is listed as not done.'
  if ($ready.Count -eq 1) { $drv = $ready[0] }
  else { $drv = Ask-Choice '' '  Which agent should do it?' $ready $ready[0] }
}
$canRun = [bool]($drv -and ($ready -contains $drv))
if (-not $canRun) {
  if ($drv) { Say "  $($AgentInfo[$drv].Name) is not installed, so it cannot run the setup session." }
  elseif ($chosen.Count) { Say '  None of your agents is installed, so no setup session can run yet.' }
  if ($chosen.Count) { Say '  Install one (the lines above), then run setup.ps1 again; the prompt is written anyway.' }
  Note 'No agent was installed to run this session when the installer ran: whoever runs it now, say so in the report.'
}
$receipt.driver = $drv
$di = $null; if ($drv) { $di = $AgentInfo[$drv] }
$useChrome = $false
if ($drv -eq 'claude') {
  Say '  Claude in Chrome lets that session (and later ones) use your browser - Chrome or Edge. It is a browser'
  Say "  extension: this installer CANNOT install it; you add it from its Web Store page: $ChromeUrl"
  $useChrome = Ask-YesNo $Chrome '  Use Claude in Chrome?' $false
  if ($useChrome -and -not $NoStart -and -not $Defaults) {
    if (Ask-YesNo '' '  Open its Web Store page now (click "Add to Chrome", then sign in to it)?' $true) { Start-Process $ChromeUrl }
  }
}
Say '  How should the session ask you things?'
Say '    necessary = only when necessary: it works on its own inside a permission block you can read and edit first'
Say '    as-you-go = as you go: it asks before each step, like a normal session'
$mode = Ask-Choice $AskMode '  Ask mode' @('necessary', 'as-you-go') 'necessary'

# where the session starts: Claude Code and agy in the home folder (as the deck starts them); Codex and Grok in the setup
# folder, so their own sandbox and approvals fence them (Grok never in the home folder: it reads every CLAUDE.md and
# AGENTS.md from its folder up)
$sessionDir = $HomeDir; if ($drv -eq 'codex' -or $drv -eq 'grok') { $sessionDir = $setupDir }

# the prompt, filled in
$template = Join-Path $ProgramDir 'setup\setup-prompt.md'
if (-not (Test-Path -LiteralPath $template)) { $template = Join-Path $PSScriptRoot '..\..\setup\setup-prompt.md' }     # run from a checkout
if (-not (Test-Path -LiteralPath $template)) { throw "no setup\setup-prompt.md in $ProgramDir" }
$text = Read-Text $template
$text = [regex]::Replace($text, '\A(\uFEFF)?ASK MODE:[^\r\n]*', $(if ($mode -eq 'necessary') { 'ASK MODE: only when necessary' } else { 'ASK MODE: as you go' }))
if ($mode -eq 'as-you-go') {
  $text = [regex]::Replace($text, '(?s)<!-- BEGIN PERMISSION BLOCK -->.*?<!-- END PERMISSION BLOCK -->', '(No permission block: in "as you go" mode the session asks you before each step.)')
}
# the blocks for the agents used: kept without their marker lines; the others' blocks go whole
$keep = @{ CLAUDE = $useClaude; NOCLAUDE = -not $useClaude; GEMINI = $chosen -contains 'gemini'; CODEX = $chosen -contains 'codex'; GROK = $chosen -contains 'grok'
  SKILLS = [bool]@($chosen).Count; REMOTE = $remote }   # (Grok too since row 3.3: skills-grok, installed by the deck's button)
foreach ($b in $keep.Keys) {
  if ($keep[$b]) { $text = [regex]::Replace($text, "(?m)^<!-- (BEGIN|END) $b -->[ \t]*\r?\n", '') }
  else { $text = [regex]::Replace($text, "(?ms)^<!-- BEGIN $b -->[ \t]*\r?\n.*?^<!-- END $b -->[ \t]*(\r?\n|\z)", '') }
}
$exe = Join-Path $ProgramDir $DeckEdition.Exe
# an install not renamed yet (before 2026-12-09) still holds the older name
if (-not (Test-Path -LiteralPath $exe) -and $DeckEdition.LegacyExe -and (Test-Path -LiteralPath (Join-Path $ProgramDir $DeckEdition.LegacyExe))) { $exe = Join-Path $ProgramDir $DeckEdition.LegacyExe }
$ver = ''; if (Test-Path -LiteralPath $exe) { $ver = ('' + (Get-Item -LiteralPath $exe).VersionInfo.FileVersion).Trim() }
$deck = "$Product for Windows $ver (start it: Start menu -> $Product, or `"$exe`" --local)".Replace('  ', ' ')
if ($accountList.Count) {
  $rows = @('| label | keyword | config folder | login e-mail |', '|---|---|---|---|')
  foreach ($a in $accountList) { $rows += "| $($a.Label) | $($a.Keyword) | $($a.Folder) | $(if ($a.Email) { $a.Email } else { '(ask me)' }) |" }
  $acctText = $rows -join "`n"
} else { $acctText = '(none named in the installer: ask me for them)' }
if ($chosen.Count) {
  $rows = @('| agent | program | on this computer | signed in |', '|---|---|---|---|')
  foreach ($id in $chosen) {
    $f = $found[$id]; $s = $state[$id]
    $on = if ($f.Path) { $f.Path + $(if ($f.Note) { " ($($f.Note))" } else { '' }) } elseif ($s.wouldInstall) { 'to be installed: ' + $s.installer } else { 'NOT installed; its installer: ' + $s.installer }
    $sig = if ($s.signedIn) { $s.signedIn } else { '-' }
    $rows += "| $($AgentInfo[$id].Name) ($($AgentInfo[$id].Maker)) | ``$($AgentInfo[$id].Program)`` | $on | $sig |"
  }
  $agentsText = $rows -join "`n"
} else { $agentsText = '(none named in the installer: ask me which agents I use: Claude Code, Gemini (agy), Codex, Grok)' }
$chromeText = 'no'
if ($useChrome) { $chromeText = 'yes - this session is started with --chrome; if /chrome says the extension is not connected, help me add it (Claude Code, g)' }
elseif ($useClaude -and $drv -ne 'claude') { $chromeText = 'not asked (this session is not Claude Code''s): ask me' }
# the command line: the agent's own way to take a first prompt (each one's --help), never a flag that skips its asking
$q = $promptOut.Replace('`', '``').Replace('$', '`$').Replace('"', '`"')
$pointer = "Read the file '$q' and do what it says. It is the $Product setup prompt."
$plainPointer = "Read the file '$promptOut' and do what it says. It is the $Product setup prompt."
$cmd = ''
if ($canRun) { switch ($drv) {
  'claude' { $cmd = 'claude'; if ($useChrome) { $cmd += ' --chrome' }; $cmd += " `"$pointer`"" }
  'gemini' { $cmd = "agy -i `"$pointer`"" }
  'codex' { $cmd = "codex `"$pointer`"" }
  'grok' { $cmd = "grok --permission-mode default --cwd '$($sessionDir.Replace("'", "''"))' `"$pointer`"" }
} }
$receipt.commandSuggested = $cmd
$how = 'later'
if ($cmd) {
  Say '  how to run it:'
  Say '    terminal = start it now in a new PowerShell window (a normal one, not as administrator)'
  Say "    paste    = I open $($di.Name) myself and paste the line (or the whole file)"
  Say '    later    = not now (run setup.ps1 again; the prompt file stays)'
  $how = Ask-Choice $Session '  Run the session' @('terminal', 'paste', 'later') 'terminal'
} elseif ($Session) { $how = $Session }
$receipt.session = $how
$receipt.started = $false
# what the prompt says of the session: where it was started only when the installer starts it (a session the person
# opens, or the agent that ran the installer, is wherever it was started)
$safety = @{ claude = ''; gemini = ' agy''s Auto mode edits files and runs safe commands without asking: keep to the permission block all the same.'
  codex = ' Codex''s own sandbox may need my yes for writing outside its folder even where the permission block allows it.'
  grok = ' On Windows Grok has no sandbox: ask mode is the fence, so never switch to always-approve or auto-review during this setup.' }
if (-not $drv) { $driverText = '- This session was not started by the installer: whoever runs this prompt, say which agent you are in the report.' }
elseif ($how -eq 'terminal') {
  $driverText = switch ($drv) {
    'claude' { "- This session, when the installer opens it: Claude Code in my home folder ($sessionDir)$(if ($useChrome) { ', with --chrome' })." }
    'gemini' { "- This session, when the installer opens it: agy (Gemini) in my home folder ($sessionDir), in its own default mode." }
    'codex' { "- This session, when the installer opens it: Codex in the setup folder ($sessionDir), with its own sandbox and approval settings." }
    'grok' { "- This session, when the installer opens it: Grok in ask mode (``--permission-mode default``) in the setup folder ($sessionDir)." }
  }
  $driverText += $safety[$drv]
} else { $driverText = "- The installer did not start this session: you ($($di.Name), or whichever agent reads this) are in the folder you were started in." + $safety[$drv] }
$fill = [ordered]@{
  '{{PRODUCT}}' = $Product; '{{AGENT}}' = $(if ($di) { $di.Name } else { 'your agent' })
  '{{DECK}}' = $deck; '{{SYSTEM}}' = "Windows $([Environment]::OSVersion.Version)"; '{{STATE_DIR}}' = $StateDir; '{{PROGRAM_DIR}}' = $ProgramDir
  '{{REPORT_FILE}}' = $reportFile; '{{CHROME}}' = $chromeText; '{{ACCOUNTS}}' = $acctText; '{{AGENTS}}' = $agentsText
  '{{DRIVER_NOTES}}' = $driverText; '{{REMOTE}}' = (@($remoteLines | ForEach-Object { "- $_" }) -join "`n")
  '{{INSTALLER_NOTES}}' = (@($notes | ForEach-Object { "- $_" }) -join "`n")
}
foreach ($k in $fill.Keys) { $text = $text.Replace($k, $fill[$k]) }
Write-Text $promptOut $text
Say "  the prompt: $promptOut"
$receipt.askMode = $mode; $receipt.chrome = [bool]$useChrome; $receipt.prompt = $promptOut; $receipt.sessionDir = $sessionDir

function Edit-CommandLine([string]$cmdText) {
  if ($Command) { return $Command }
  if ($NoGui -or $Defaults) {
    Say "    $cmdText"
    if ($Defaults) { return $cmdText }
    $a = ('' + (Read-Host '  Enter = start it as shown; or type the command line to start instead; n = do not start')).Trim()
    if (-not $a) { return $cmdText }
    if ($a -eq 'n') { return '' }
    return $a
  }
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $f = New-Object Windows.Forms.Form
  $f.Text = "$Product setup - your $($di.Name) session"; $f.StartPosition = 'CenterScreen'; $f.TopMost = $true
  $f.ClientSize = New-Object Drawing.Size(860, 230); $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
  $l = New-Object Windows.Forms.Label
  $l.Text = "This command starts your $($di.Name) session in a new PowerShell window (a normal one, not as administrator).`r`nChange it if you like, then Start. The prompt it points at (read it first if you like):`r`n$promptOut"
  $l.SetBounds(12, 10, 836, 52)
  $t = New-Object Windows.Forms.TextBox
  $t.Multiline = $true; $t.WordWrap = $true; $t.ScrollBars = 'Vertical'; $t.Font = New-Object Drawing.Font('Consolas', 10)
  $t.Text = $cmdText; $t.SetBounds(12, 68, 836, 110)
  $open = New-Object Windows.Forms.Button; $open.Text = 'Open the prompt'; $open.SetBounds(12, 190, 130, 28)
  $open.Add_Click({ Start-Process notepad.exe -ArgumentList "`"$promptOut`"" })
  $ok = New-Object Windows.Forms.Button; $ok.Text = 'Start'; $ok.DialogResult = 'OK'; $ok.SetBounds(640, 190, 100, 28)
  $no = New-Object Windows.Forms.Button; $no.Text = 'Do not start'; $no.DialogResult = 'Cancel'; $no.SetBounds(748, 190, 100, 28)
  $f.Controls.AddRange([Windows.Forms.Control[]]@($l, $t, $open, $ok, $no)); $f.AcceptButton = $ok; $f.CancelButton = $no
  $r = $f.ShowDialog()
  if ($r -ne 'OK') { return '' }
  return $t.Text.Trim()
}
if ($how -eq 'terminal' -and $cmd) {
  $final = Edit-CommandLine $cmd
  if (-not $final) { Say '  not started. The prompt stays where it is; run setup.ps1 again, or open it yourself.' }
  else {
    $receipt.command = $final
    # the window's own script: its title, the session's folder, the command echoed, then the command. -EncodedCommand
    # carries it whole (no quoting survives Start-Process's argument joining otherwise)
    $echo = $final.Replace("'", "''")
    $dirQ = $sessionDir.Replace("'", "''")
    $titleQ = "$Product setup".Replace("'", "''")
    $body = "`$host.UI.RawUI.WindowTitle = '$titleQ'`nSet-Location -LiteralPath '$dirQ'`nWrite-Host ('> ' + '$echo')`n$final`n"
    $b64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($body))
    $termArgs = "-NoExit -NoLogo -EncodedCommand $b64"
    $receipt.terminal = [ordered]@{ file = 'powershell.exe'; args = $termArgs; workingDirectory = $sessionDir; script = $body }
    if ($NoStart) { Say "  would start, in a NEW NORMAL window: powershell.exe -NoExit -NoLogo -EncodedCommand <the command above>" }
    else {
      if (-not (Test-Path -LiteralPath $sessionDir)) { New-Item -ItemType Directory -Force -Path $sessionDir | Out-Null }
      # the session is a fresh one: none of a Claude session's markers (core/deck/rules.cpp baseEnv drops the same)
      foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'CLAUDECODE*' -or $_.Name -like 'CLAUDE_*' -or $_.Name -eq 'AI_AGENT' })) { Remove-Item -LiteralPath "Env:$($v.Name)" }
      Start-Process -FilePath powershell.exe -ArgumentList $termArgs -WorkingDirectory $sessionDir
      $receipt.started = $true
      Say '  started in a new window. When it is done it writes its report; run setup.ps1 again (or setup.ps1 -Report) to read it.'
    }
  }
} elseif ($how -eq 'paste' -and $cmd) {
  Say "  Open $($di.Name) yourself - in a normal terminal, not as administrator - and paste this line:"
  Say "    $plainPointer"
  Say "  or paste the whole file: $promptOut"
  if ($useChrome) { Say '  (start it as  claude --chrome  so it can use Claude in Chrome)' }
  if ($drv -eq 'grok') { Say '  (start Grok in ask mode, outside your home folder:  grok --permission-mode default --cwd <a folder>)' }
  Say '  An agent that ran this setup for you: read that file now and do what it says.'
  if (-not $NoStart -and -not $Defaults -and (Ask-YesNo '' '  Open the prompt file in Notepad now?' $false)) { Start-Process notepad.exe -ArgumentList "`"$promptOut`"" }
} else { Say "  later: the prompt stays at $promptOut" }

# ---------------------------------------------------------------- 7. the receipt
$receipt.notes = @($notes)
Write-Text $receiptFile ($receipt | ConvertTo-Json -Depth 6)
Say "`nsetup: done ($receiptFile)"
