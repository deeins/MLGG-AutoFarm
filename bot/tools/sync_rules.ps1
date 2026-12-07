# Sync tool/rules.txt -> bot/dist/rules.txt with validation + backup.
# Why: dist/rules.txt was once truncated to 1 byte and the engine silently ran
# with 0 rules (status.txt: rules=0, actions=0) for ~47 minutes.
# The engine (Rules.cs) ignores unknown keys and bad numbers, and an empty file
# is not an error there, so the check has to happen here.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File bot\tools\sync_rules.ps1
#   powershell -ExecutionPolicy Bypass -File bot\tools\sync_rules.ps1 -CheckOnly
#   powershell -ExecutionPolicy Bypass -File bot\tools\sync_rules.ps1 -Force   # deploy despite warnings-as-errors
param(
    [switch]$CheckOnly,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$bot  = Split-Path -Parent $PSScriptRoot          # bot/
$src  = Join-Path (Split-Path -Parent $bot) 'rules.txt'   # tool/rules.txt
$dist = Join-Path $bot 'dist\rules.txt'

if (-not (Test-Path $src)) { throw "source rules not found: $src" }
if ((Get-Item $src).Length -eq 0) { throw "source rules is empty (0 bytes): $src" }

$knownKeys = @('id','enabled','has','not','hastext','nottext','dungeon','click',
               'clickpath','clicklabel','labeled','wait','cooldown','delay','index',
               'action','pos')
$numericKeys = @('wait','cooldown','delay','index')

# rules.txt is BOM-less UTF-8 with Chinese labels; Windows PowerShell 5.1 would
# decode it as GBK and swallow the LF that follows a CJK char, merging lines.
$lines = Get-Content -LiteralPath $src -Encoding UTF8

$errors   = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]
$rules    = New-Object System.Collections.Generic.List[object]
$seenIds  = @{}
$lineNo   = 0
$cur      = $null

function New-Rule { [pscustomobject]@{ Id=''; Line=0; Keys=@{}; Has=@(); Not=@(); Dungeons=@(); Action=''; Click=@() } }

foreach ($raw in $lines) {
    $lineNo++
    $line = $raw.Trim()
    if ($line.Length -eq 0 -or $line.StartsWith('#') -or $line.StartsWith('//')) { continue }

    if ($line.StartsWith('[') -and $line.EndsWith(']')) {
        $section = $line.Trim('[',']').Trim().ToLowerInvariant()
        $cur = $null
        if ($section -eq 'rule' -or $section -eq '规则') {
            $cur = New-Rule
            $cur.Line = $lineNo
            $rules.Add($cur)
        }
        continue
    }

    if ($null -eq $cur) {
        $warnings.Add("line ${lineNo}: key/value outside [rule] section: $line")
        continue
    }

    $eq = $line.IndexOf('=')
    if ($eq -le 0) { $errors.Add("line ${lineNo}: missing '=' in: $line"); continue }

    $key = $line.Substring(0, $eq).Trim().ToLowerInvariant()
    $val = $line.Substring($eq + 1).Trim()

    if ($knownKeys -notcontains $key) {
        $warnings.Add("line ${lineNo} ($($cur.Id)): unknown key '$key' is ignored by the engine")
    }

    if ($numericKeys -contains $key) {
        $n = 0.0
        if (-not [double]::TryParse($val, [ref]$n) -or $n -lt 0) {
            $errors.Add("line ${lineNo} ($($cur.Id)): '$key=$val' is not a non-negative number")
        }
    }

    switch ($key) {
        'id'        { $cur.Id = $val }
        'action'    { $cur.Action = $val.ToLowerInvariant() }
        'has'       { $cur.Has += ($val -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        'not'       { $cur.Not += ($val -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        'click'     { $cur.Click += ($val -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        'dungeon'   { $cur.Dungeons += ($val -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        'pos'       {
            $parts = $val -split ','
            if ($parts.Count -ne 2) { $errors.Add("line ${lineNo} ($($cur.Id)): pos needs 'x,y'") }
        }
    }
}

if ($rules.Count -eq 0) { $errors.Add('no [rule] sections found - the engine would run with 0 rules') }

foreach ($r in $rules) {
    $label = if ($r.Id) { $r.Id } else { "<no-id@line $($r.Line)>" }
    if ([string]::IsNullOrWhiteSpace($r.Id)) { $errors.Add("line $($r.Line): rule without id") }
    elseif ($seenIds.ContainsKey($r.Id)) { $errors.Add("rule id duplicated: $($r.Id) (line $($r.Line), first at line $($seenIds[$r.Id]))") }
    else { $seenIds[$r.Id] = $r.Line }

    $action = if ($r.Action) { $r.Action } else { 'click' }
    if ($action -eq 'click' -and $r.Click.Count -eq 0) {
        $errors.Add("$label : action=click but no 'click=' target")
    }

    foreach ($d in $r.Dungeons) {
        if ($d -notin @('maze','battle')) { $warnings.Add("$label : dungeon='$d' is not maze/battle (rule will never fire)") }
    }

    foreach ($h in $r.Has) {
        if ($r.Not -contains $h) { $warnings.Add("$label : has and not both contain '$h' (rule can never fire)") }
    }
}

Write-Host ("rules: {0}  bytes: {1}  warnings: {2}  errors: {3}" -f `
    $rules.Count, (Get-Item $src).Length, $warnings.Count, $errors.Count)

foreach ($w in $warnings) { Write-Host "  WARN  $w" -ForegroundColor Yellow }

if ($errors.Count -gt 0) {
    foreach ($e in $errors) { Write-Host "  ERROR $e" -ForegroundColor Red }
    if (-not $Force) { throw "rules validation failed ($($errors.Count) errors); nothing deployed" }
    Write-Host 'continuing because -Force was given' -ForegroundColor Yellow
}

if ($CheckOnly) { Write-Host 'check only, nothing deployed' -ForegroundColor Cyan; return }

# backup + atomic replace (temp file in the same directory, then rename)
if (Test-Path $dist) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item $dist (Join-Path $bot "dist\rules.txt.bak-$stamp") -Force
    Get-ChildItem (Join-Path $bot 'dist') -Filter 'rules.txt.bak-*' |
        Sort-Object LastWriteTime -Descending | Select-Object -Skip 10 |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

$tmp = Join-Path (Split-Path -Parent $dist) ('.rules.' + [guid]::NewGuid().ToString('N') + '.tmp')
Copy-Item $src $tmp -Force
Move-Item $tmp $dist -Force

$srcHash  = (Get-FileHash $src).Hash
$distHash = (Get-FileHash $dist).Hash
if ($srcHash -ne $distHash) { throw "deployed file hash mismatch: $srcHash vs $distHash" }

Write-Host ("deployed {0:N0} bytes, {1} rules, hash {2}" -f (Get-Item $dist).Length, $rules.Count, $distHash.Substring(0,12)) -ForegroundColor Green
