# Capture current game UI snapshot (scan only, no rules executed)
#
# Usage:
#   .\tools\capture_screen.ps1
#
# It temporarily replaces rules.txt with an empty file (no rules = no clicks),
# arms the plugin briefly so it scans once, then restores rules.txt.
#
# ASCII only on purpose: PowerShell 5.1 mis-decodes BOM-less UTF-8 scripts.

param(
    [int]$Seconds = 5
)

$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$pluginDir = Join-Path $root 'dist'
$logDir = Join-Path $root 'logs'

$rules  = Join-Path $pluginDir 'rules.txt'
$armed  = Join-Path $pluginDir 'armed.txt'
$pause  = Join-Path $pluginDir 'pause.txt'
$texts  = Join-Path $pluginDir 'current_texts.txt'

if (-not (Test-Path $rules)) { throw "rules.txt not found: $rules" }
if (-not (Test-Path $texts)) { throw "snapshot not found: $texts" }
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }

$beforeHash = (Get-FileHash -LiteralPath $rules -Algorithm SHA256).Hash
if ($beforeHash.Length -eq 0) { throw "cannot hash $rules" }

# Two copies on purpose: one timestamped (survives a later capture overwriting the
# fixed name) and the legacy fixed name kept for existing docs/notes.
$backup  = Join-Path $logDir 'rules_capture_backup.txt'
$stamped = Join-Path $logDir ('rules_capture_' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
Copy-Item -LiteralPath $rules -Destination $backup -Force
Copy-Item -LiteralPath $rules -Destination $stamped -Force
if (-not (Test-Path $backup)) { throw "backup failed, abort without changes" }
if ((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $beforeHash) {
    throw "backup hash mismatch, abort without changes"
}

$restored = $false
$stubHash = $null
$keptUserEdit = $false
try {
    Set-Content -LiteralPath $rules -Value "# capture mode: no rules" -Encoding ASCII -NoNewline
    $stubHash = (Get-FileHash -LiteralPath $rules -Algorithm SHA256).Hash

    $before = (Get-Item -LiteralPath $texts).LastWriteTime
    Remove-Item $pause -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath $armed -Value 'capture' -Encoding ASCII

    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        if ((Get-Item -LiteralPath $texts).LastWriteTime -gt $before) {
            Start-Sleep -Milliseconds 600
            break
        }
    }

    Set-Content -LiteralPath $pause -Value 'capture' -Encoding ASCII
    Remove-Item $armed -Force -ErrorAction SilentlyContinue
}
finally {
    if (Test-Path $backup) {
        $curHash = if (Test-Path $rules) { (Get-FileHash -LiteralPath $rules -Algorithm SHA256).Hash } else { '' }
        if ($curHash -eq $stubHash -or $curHash -eq $beforeHash) {
            Copy-Item -LiteralPath $backup -Destination $rules -Force
        } else {
            # Someone edited rules.txt while we were in capture mode: keep their
            # version, the pre-capture copy is still on disk.
            $keptUserEdit = $true
            Write-Host "rules.txt changed during capture, not overwriting it" -ForegroundColor Yellow
            Write-Host ("pre-capture copy: " + $stamped)
        }
        $restored = ((Get-FileHash -LiteralPath $rules -Algorithm SHA256).Hash -eq $beforeHash)
    }
}

$lines = (Get-Content -LiteralPath $rules -Encoding UTF8).Count
if ($restored) {
    Write-Host "rules.txt restored ($lines lines)" -ForegroundColor Green
} elseif ($keptUserEdit) {
    Write-Host ("rules.txt kept as edited during capture ($lines lines); pre-capture copy: " + $stamped) -ForegroundColor Yellow
} else {
    Write-Host ("WARNING: rules.txt not restored; use " + $stamped + " or " + $backup) -ForegroundColor Red
}
Write-Host ("snapshot: " + (Get-Item -LiteralPath $texts).LastWriteTime)

# report which screen was captured
$t = Get-Content -LiteralPath $texts -Encoding UTF8 -Raw
$marks = @('MazeRelicSelection','MazeRouteSelection','Battle Component','MazeTop','TuneUpStore','MazeHelperSelection','MazeSearchResult')
foreach ($m in $marks) {
    if ($t -match [regex]::Escape($m)) { Write-Host ("screen marker: " + $m) -ForegroundColor Cyan }
}
