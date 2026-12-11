# windows/tools/stall-symbols.ps1 - name the ClaudeDeckNative+0x... addresses of a [stall] line in deck.log.
#
# The stall logger (windows/host/stall.hpp) writes the main thread's stack as module+offset. A system DLL's frame
# already carries the nearest exported name; a frame in the deck's own exe is an offset, because the exe that ships is
# stripped. windows/build.ps1 keeps the SAME link with its symbols beside it, FlightDeck.sym.exe (never shipped;
# kept with each release): this reads its symbol table with nm and says which function each offset is in.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/tools/stall-symbols.ps1 -Sym <FlightDeck.sym.exe> -Line "<a [stall] line>"
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows/tools/stall-symbols.ps1 -Sym <...sym.exe> -Log <deck.log>      # every [stall] line of a log
#
# The sym.exe must be the one of the build that wrote the log (the release's tag names the commit). Reads only.
# A stack in the log is a SCAN of the thread's stack, not an unwind: a frame can be a stale one from an earlier call.
# Read it from the left (the innermost frames are the surest) and with the "doing:" marks.
param([Parameter(Mandatory = $true)][string]$Sym, [string]$Line = '', [string]$Log = '')
$ErrorActionPreference = 'Stop'
$Sym = (Resolve-Path $Sym).Path
$nm = (Get-Command nm -ErrorAction SilentlyContinue).Source
if (-not $nm) { $nm = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory -Filter 'BrechtSanders.WinLibs*' -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'mingw64\bin\nm.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1 }
if (-not $nm) { throw 'nm not found (it comes with the g++ windows/build.ps1 uses: winget install BrechtSanders.WinLibs.POSIX.UCRT)' }
# every function of the image, by address: "0000000140012340 T App::feedPane(...)" (T/t = code, W/w = an inline one)
$syms = New-Object 'System.Collections.Generic.List[object]'
foreach ($l in (& $nm -n --defined-only -C $Sym 2>$null)) {
  if ($l -match '^([0-9a-fA-F]{16}) [TtWw] (.+)$') { $syms.Add([pscustomobject]@{ A = [Convert]::ToUInt64($Matches[1], 16); N = $Matches[2] }) }
}
if ($syms.Count -eq 0) { throw "no symbols in $Sym (is it the stripped exe?)" }
$addrs = [UInt64[]]@($syms | ForEach-Object { $_.A })
$base = [UInt64]0x140000000
foreach ($l in (& $nm --defined-only $Sym 2>$null)) { if ($l -match '^([0-9a-fA-F]{16}) \S __image_base__$') { $base = [Convert]::ToUInt64($Matches[1], 16); break } }
function Name-Of([UInt64]$rva) {
  $pc = $base + $rva
  $i = [Array]::BinarySearch($addrs, $pc); if ($i -lt 0) { $i = (-bnot $i) - 1 }
  if ($i -lt 0) { return ('+0x{0:x}' -f $rva) }
  '{0}+0x{1:x}' -f $syms[$i].N, ($pc - $syms[$i].A)
}
function Explain([string]$l) {
  $l
  foreach ($m in [regex]::Matches($l, '(?:FlightDeck|ClaudeDeckNative)\+0x([0-9a-fA-F]+)')) { '    {0,-28} {1}' -f $m.Value, (Name-Of ([Convert]::ToUInt64($m.Groups[1].Value, 16))) }
}
if ($Line) { Explain $Line }
if ($Log) { Get-Content -LiteralPath $Log | Where-Object { $_ -match '\[stall\]' } | ForEach-Object { Explain $_; '' } }
if (-not $Line -and -not $Log) { "$($syms.Count) functions read from $Sym (image base 0x$('{0:x}' -f $base)). Give -Line or -Log." }
