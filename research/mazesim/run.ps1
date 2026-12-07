# ASCII-only: concatenate stub + logic.lua + driver into one chunk and run it
# through the bundled MoonSharp host (soft sandbox has no dofile/load).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # tool/
$stub = Join-Path $PSScriptRoot 'stub.lua'
$driver = Join-Path $PSScriptRoot 'driver.lua'
$logic = Join-Path $root 'bot\dist\logic.lua'
$checker = Join-Path $root 'research\luacheck\out\luacheck.exe'
$out = Join-Path $root '.tmp\mazesim.lua'

$parts = @()
$parts += Get-Content $stub -Raw -Encoding UTF8
$parts += "`n-- ==== logic.lua ====`n"
$parts += Get-Content $logic -Raw -Encoding UTF8
$parts += "`n-- ==== driver.lua ====`n"
$parts += Get-Content $driver -Raw -Encoding UTF8
Set-Content -Path $out -Value ($parts -join "`n") -Encoding UTF8

& $checker $out
exit $LASTEXITCODE
