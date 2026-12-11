# Build a standalone Python runtime for the configurator, under bot/tools/python.
#
# Why: the scoring UI needs openpyxl to read the xlsx tables. Requiring a
# system-wide Python is fragile, so we ship a minimal runtime next to the tool:
#   python.exe + python312.dll + stdlib (python312.zip) + openpyxl
# Total ~13-14 MB.
#
# Source: any CPython 3.12 installation that has Lib/ and openpyxl installed.
#   - AF_PYTHON_SRC env var, or
#   - the DSH bundled runtime (dev machine), or
#   - `python` from PATH
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File bot\tools\scoring\make_python_runtime.ps1
#   ... -SourcePython "C:\Python312" -OutDir "bot\tools\python"
#
# Keep this file ASCII-only (PowerShell 5.1 reads BOM-less UTF-8 as ANSI).

param(
    [string]$SourcePython = "",
    [string]$OutDir = ""
)

$ErrorActionPreference = 'Stop'

function Fail($msg) { Write-Host "[ERROR] $msg" -ForegroundColor Red; exit 1 }

# ---------- locate source ----------
if (-not $SourcePython) {
    if ($env:AF_PYTHON_SRC) { $SourcePython = $env:AF_PYTHON_SRC }
}
if (-not $SourcePython) {
    $cands = @(Get-ChildItem "$env:USERPROFILE\.dsh\dsh-runtimes\*\dependencies\python" -Directory -ErrorAction SilentlyContinue)
    foreach ($c in $cands) {
        if ((Test-Path (Join-Path $c.FullName 'python.exe')) -and (Test-Path (Join-Path $c.FullName 'Lib'))) {
            $SourcePython = $c.FullName
            break
        }
    }
}
if (-not $SourcePython) {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if ($cmd) {
        $candidate = Split-Path -Parent $cmd.Source
        if ((Test-Path (Join-Path $candidate 'Lib')) -and (Test-Path (Join-Path $candidate 'python.exe'))) {
            $SourcePython = $candidate
        }
    }
}
if (-not $SourcePython) { Fail "Python 3.12 source not found. Set AF_PYTHON_SRC." }
if (-not (Test-Path (Join-Path $SourcePython 'Lib'))) { Fail "Not a CPython install (no Lib\): $SourcePython" }

$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))  # tool/
if (-not $OutDir) { $OutDir = Join-Path $root 'bot\tools\python' }

Write-Host "source : $SourcePython"
Write-Host "output : $OutDir"

# ---------- clean ----------
if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $OutDir, (Join-Path $OutDir 'Lib\site-packages') | Out-Null

# ---------- copy interpreter ----------
$files = @('python.exe', 'python312.dll', 'python3.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'LICENSE.txt')
foreach ($f in $files) {
    $p = Join-Path $SourcePython $f
    if (Test-Path $p) { Copy-Item $p $OutDir }
}
if (-not (Test-Path (Join-Path $OutDir 'python.exe'))) { Fail "python.exe not copied" }
if (-not (Test-Path (Join-Path $OutDir 'python312.dll'))) { Fail "python312.dll not copied (not Python 3.12?)" }

# ---------- copy extension modules, drop the ones we never use ----------
$dropDlls = @(
    'tcl86t.dll', 'tk86t.dll', '_tkinter.pyd',
    'sqlite3.dll', '_sqlite3.pyd',
    'libcrypto-3-x64.dll', 'libssl-3-x64.dll', '_ssl.pyd', '_hashlib.pyd',
    '_testbuffer.pyd', '_testcapi.pyd', '_testclinic.pyd', '_testconsole.pyd',
    '_testimportmultiple.pyd', '_testinternalcapi.pyd', '_testmultiphase.pyd',
    '_testsinglephase.pyd', '_ctypes_test.pyd',
    '_msi.pyd', '_wmi.pyd', 'winsound.pyd',
    '_asyncio.pyd', '_overlapped.pyd', '_multiprocessing.pyd'
)
Copy-Item (Join-Path $SourcePython 'DLLs') (Join-Path $OutDir 'DLLs') -Recurse
foreach ($d in $dropDlls) {
    $p = Join-Path $OutDir "DLLs\$d"
    if (Test-Path $p) { Remove-Item $p -Force }
}

# ---------- copy only the packages we need ----------
foreach ($pkg in @('openpyxl', 'et_xmlfile')) {
    $p = Join-Path $SourcePython "Lib\site-packages\$pkg"
    if (-not (Test-Path $p)) { Fail "missing site-packages\$pkg in source python" }
    Copy-Item $p (Join-Path $OutDir "Lib\site-packages\$pkg") -Recurse
}
Get-ChildItem $OutDir -Recurse -Directory -Filter '__pycache__' -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force

# ---------- zip the stdlib ----------
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipPath = Join-Path $OutDir 'python312.zip'
$skip = @('site-packages', 'ensurepip', 'idlelib', 'tkinter', 'lib2to3', 'pydoc_data',
          'test', 'tests', 'venv', 'turtledemo', '__pycache__')
$lib = Join-Path $SourcePython 'Lib'
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
$count = 0
try {
    $stack = New-Object System.Collections.Stack
    $stack.Push(@($lib, ''))
    while ($stack.Count -gt 0) {
        $item = $stack.Pop()
        $dir = $item[0]; $rel = $item[1]
        foreach ($f in Get-ChildItem $dir -File) {
            if ($f.Extension -eq '.pyc') { continue }
            $name = if ($rel) { "$rel/$($f.Name)" } else { $f.Name }
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $name)
            $count++
        }
        foreach ($d in Get-ChildItem $dir -Directory) {
            if ($skip -contains $d.Name) { continue }
            $childRel = if ($rel) { "$rel/$($d.Name)" } else { $d.Name }
            $stack.Push(@($d.FullName, $childRel))
        }
    }
}
finally { $zip.Dispose() }
Write-Host "stdlib entries: $count"

# ---------- ._pth ----------
$pth = @(
    'python312.zip',
    '.',
    'DLLs',
    'Lib\site-packages',
    'import site'
) -join "`r`n"
Set-Content -Path (Join-Path $OutDir 'python312._pth') -Value $pth -Encoding ASCII -NoNewline

# ---------- verify ----------
$py = Join-Path $OutDir 'python.exe'
$check = & $py -c "import openpyxl, json, csv, subprocess, tempfile, shutil, zipfile, unicodedata, xml.etree.ElementTree; print('ok')" 2>&1
if ($LASTEXITCODE -ne 0) { Fail "runtime check failed: $check" }

$size = (Get-ChildItem $OutDir -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("[OK] {0} ({1:N1} MB)" -f $OutDir, ($size / 1MB)) -ForegroundColor Green
