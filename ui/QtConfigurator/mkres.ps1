# Build-time Windows resources for AutoFarmConfigurator:
#   <OutDir>\app.rc        - ICON + VERSIONINFO (exe file icon, version tab in Explorer)
#   <OutDir>\app.ico       - copy of the icon (keeps rc.exe on an ASCII-safe cwd)
#   <OutDir>\app.png       - 512px icon for the Qt window/taskbar icon
#   <OutDir>\appicon.qrc   - Qt resource file embedding app.png as ":/app.png"
#   <OutDir>\app.res       - compiled resource, pass to cl.exe/link.exe
#
# ASCII only: Windows PowerShell 5.1 would otherwise misdecode this file.
# Invoked by build.bat and tools/release.ps1, so both paths share one source of truth.

param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$Version = '0.0.0',
    [string]$IconPath,
    [string]$ProductName = 'MLGG AutoFarm',
    [string]$FileDescription = 'MLGG AutoFarm Configurator',
    [string]$CompanyName = 'MLGG AutoFarm',
    [string]$Copyright = 'Fan-made tool. Not affiliated with the game publisher.'
)

$ErrorActionPreference = 'Stop'

# Locate the repo root by marker file (VERSION), not by this script's depth.
$repo = $PSScriptRoot
while ($repo -and -not (Test-Path (Join-Path $repo 'VERSION'))) {
    $parent = Split-Path -Parent $repo
    if (-not $parent -or $parent -eq $repo) { break }
    $repo = $parent
}
if (-not (Test-Path (Join-Path $repo 'VERSION'))) {
    throw "repo root not found (no VERSION above $PSScriptRoot)"
}
$assets = Join-Path $repo 'assets'
if (-not $IconPath) { $IconPath = Join-Path $assets 'app.ico' }

$icoSrc = $IconPath
$pngSrc = Join-Path $assets 'app.png'
if (-not (Test-Path $icoSrc)) { throw "icon not found: $icoSrc (run tools/gen_icon.py or drop your own assets/app.ico)" }

if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$OutDir = (Resolve-Path $OutDir).Path

# Keep rc.exe working on plain relative names (the repo path contains non-ASCII chars).
Copy-Item -LiteralPath $icoSrc -Destination (Join-Path $OutDir 'app.ico') -Force
if (Test-Path $pngSrc) {
    Copy-Item -LiteralPath $pngSrc -Destination (Join-Path $OutDir 'app.png') -Force
} else {
    $pngSrc = $null
}

# ---- version numbers: "1.2.3-beta" -> 1,2,3,0 + "1.2.3-beta" ----
$numeric = ($Version -split '-')[0]
$parts = @($numeric -split '\.')
while ($parts.Count -lt 4) { $parts += '0' }
$quad = ($parts[0..3] | ForEach-Object { [int]$_ }) -join ','

$rc = @"
#include <winver.h>

1 ICON "app.ico"

1 VERSIONINFO
 FILEVERSION $quad
 PRODUCTVERSION $quad
 FILEOS 0x40004L
 FILETYPE 0x1L
{
  BLOCK "StringFileInfo"
  {
    BLOCK "040904B0"
    {
      VALUE "CompanyName", "$CompanyName"
      VALUE "FileDescription", "$FileDescription"
      VALUE "FileVersion", "$Version"
      VALUE "InternalName", "AutoFarmConfigurator"
      VALUE "OriginalFilename", "AutoFarmConfigurator.exe"
      VALUE "ProductName", "$ProductName"
      VALUE "ProductVersion", "$Version"
      VALUE "LegalCopyright", "$Copyright"
    }
  }
  BLOCK "VarFileInfo"
  {
    VALUE "Translation", 0x409, 1200
  }
}
"@
Set-Content -LiteralPath (Join-Path $OutDir 'app.rc') -Value $rc -Encoding ASCII

if ($pngSrc) {
    $qrc = @'
<RCC>
  <qresource prefix="/">
    <file alias="app.png">app.png</file>
  </qresource>
</RCC>
'@
    Set-Content -LiteralPath (Join-Path $OutDir 'appicon.qrc') -Value $qrc -Encoding ASCII
}

# ---- i18n.qrc: embed .qm files found in the build dir ----
# build.bat runs lrelease (af_*.qm) and copies qtbase_*.qm from the Qt install.
$qms = @(Get-ChildItem -LiteralPath $OutDir -Filter '*.qm' -File -ErrorAction SilentlyContinue | Sort-Object Name)
if ($qms.Count -gt 0) {
    $qrc = @('<RCC>', '  <qresource prefix="/i18n">')
    foreach ($q in $qms) { $qrc += ('    <file>{0}</file>' -f $q.Name) }
    $qrc += @('  </qresource>', '</RCC>')
    Set-Content -LiteralPath (Join-Path $OutDir 'i18n.qrc') -Value ($qrc -join "`r`n") -Encoding ASCII
}

# ---- locate rc.exe: PATH first (vcvars64 sets it), then Windows Kits ----
$rcExe = (Get-Command rc.exe -ErrorAction SilentlyContinue).Source
if (-not $rcExe) {
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    if (Test-Path $kits) {
        $rcExe = Get-ChildItem $kits -Recurse -Filter rc.exe -ErrorAction SilentlyContinue |
                 Where-Object { $_.DirectoryName -match '\\x64$' } |
                 Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
}
if (-not $rcExe) { throw 'rc.exe not found (install Windows SDK or run inside a VS developer prompt)' }

Push-Location $OutDir
try {
    & $rcExe /nologo /fo 'app.res' 'app.rc'
    if ($LASTEXITCODE -ne 0) { throw "rc.exe failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

Write-Host ("[mkres] version={0} -> {1}" -f $Version, (Join-Path $OutDir 'app.res'))
