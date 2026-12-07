#Requires -Version 5.1
<#
.SYNOPSIS
    从本机已装好的 BepInEx（或官方 bep_win_x64.zip）提取一份干净的 BepInEx 基础包，
    放到 third_party\bepinex\，供 tools\release.ps1 打进 release 包。

.DESCRIPTION
    只复制「安装必需」的部分，绝不带这些：
        BepInEx\interop      首次启动游戏时自动生成（170MB+）
        BepInEx\unity-libs   同上
        BepInEx\cache / plugins / 日志
    这样基础包只有 ~72MB（其中 dotnet\ 占 66MB），压缩后约 +25MB。

.EXAMPLE
    pwsh -File tools\make_bepinex_bundle.ps1
    pwsh -File tools\make_bepinex_bundle.ps1 -GameDir "D:\...\マブラヴ ガールズガーデン"
    pwsh -File tools\make_bepinex_bundle.ps1 -FromZip "C:\Downloads\bep_win_x64.zip"
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [string]$FromZip,
    [string]$OutDir,
    [switch]$SkipUnityLibs
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# 仓库根用标记定位（VERSION + bot\），不依赖脚本自己所在的目录层级/名字
$root = Get-RepoRoot -StartPath $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $root 'third_party\bepinex' }

function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "   $m" -ForegroundColor DarkGray }
function Good([string]$m) { Write-Host "   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   ! $m" -ForegroundColor Yellow }
function Die([string]$m) {
    Write-Host ''
    Write-Host "生成 BepInEx 包失败：$m" -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Test-BepInEx6([string]$p) {
    return (Test-Path (Join-Path $p 'BepInEx\core\BepInEx.Core.dll'))
}

# ---------------------------------------------------------------- 找源
Step '定位 BepInEx 源'
$tmp = $null
if ($FromZip) {
    if (-not (Test-Path $FromZip)) { Die "找不到 $FromZip" }
    $tmp = Join-Path $env:TEMP ('bepx-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    Expand-Archive -LiteralPath $FromZip -DestinationPath $tmp -Force
    $src = Get-ChildItem $tmp -Recurse -Directory -ErrorAction SilentlyContinue |
           Where-Object { Test-BepInEx6 $_.FullName } | Select-Object -First 1
    if ($src) { $src = Split-Path -Parent (Join-Path $src.FullName 'BepInEx') } else { $src = $null }
    if (-not $src -or -not (Test-Path (Join-Path $src 'winhttp.dll'))) {
        $src = Get-ChildItem $tmp -Recurse -Filter winhttp.dll -ErrorAction SilentlyContinue |
               Select-Object -First 1 -ExpandProperty DirectoryName
    }
    if (-not $src) { Die '压缩包里没找到 winhttp.dll + BepInEx\core\BepInEx.Core.dll，确认下是不是 BepInEx 6 IL2CPP x64 包' }
} else {
    if ($GameDir) {
        $GameDir = Resolve-ExplicitGameDir -Path $GameDir -Who 'make_bepinex_bundle'
    } else {
        $GameDir = Resolve-GameDir -RepoRoot $root
    }
    if (-not $GameDir) { Die '找不到游戏目录，用 -GameDir 指定（或 -FromZip 指定官方压缩包）' }
    $src = $GameDir
}
if (-not (Test-BepInEx6 $src)) { Die "$src 不是 BepInEx 6 IL2CPP 安装（缺少 BepInEx\core\BepInEx.Core.dll）" }
if (-not (Test-Path (Join-Path $src 'dotnet\hostpolicy.dll'))) {
    Die "$src 缺少 dotnet\ 运行时目录（BepInEx 6 IL2CPP 必需）。若你用的是自包含版本，请改从官方 bep_win_x64.zip 用 -FromZip 生成。"
}
Info "源：$src"

# ---------------------------------------------------------------- 清理并复制
Step '复制基础文件'
if (Test-Path $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $OutDir 'BepInEx\core') -Force | Out-Null

# 根目录的门卫文件
foreach ($f in @('winhttp.dll', '.doorstop_version', 'doorstop_config.ini')) {
    $p = Join-Path $src $f
    if (-not (Test-Path $p)) { Die "源里缺少 $f" }
    Copy-Item -LiteralPath $p -Destination $OutDir -Force
}

# 框架本体 + 官方配置
Copy-Item -Path (Join-Path $src 'BepInEx\core\*') -Destination (Join-Path $OutDir 'BepInEx\core') -Force
$cfg = Join-Path $src 'BepInEx\config\BepInEx.cfg'
if (Test-Path $cfg) {
    New-Item -ItemType Directory -Path (Join-Path $OutDir 'BepInEx\config') -Force | Out-Null
    Copy-Item -LiteralPath $cfg -Destination (Join-Path $OutDir 'BepInEx\config') -Force
}
$patchers = Join-Path $src 'BepInEx\patchers'
if ((Test-Path $patchers) -and (Get-ChildItem $patchers -File -Recurse -ErrorAction SilentlyContinue)) {
    Copy-Item -LiteralPath $patchers -Destination (Join-Path $OutDir 'BepInEx\patchers') -Recurse -Force
}

# Unity 基础库：BepInEx 首次启动本来要从 https://unity.bepinex.dev 下载
# （<Unity 版本>.zip，约 2.3MB，解压出 71 个 UnityEngine.*.dll）再生成 interop。
# 一起带上，玩家首启就不需要联网，也不会卡在下载失败。
$unityLibsCopied = $false
$unityLibNote = ''
$unityLibCredit = ''
if (-not $SkipUnityLibs) {
    $unityLibs = Join-Path $src 'BepInEx\unity-libs'
    if (Test-Path $unityLibs) {
        Copy-Item -LiteralPath $unityLibs -Destination (Join-Path $OutDir 'BepInEx\unity-libs') -Recurse -Force
        $uc = @(Get-ChildItem (Join-Path $OutDir 'BepInEx\unity-libs') -File)
        $unityLibsCopied = $true
        Info ("Unity 基础库：{0} 个文件，{1:N1} MB（首启无需联网下载）" -f $uc.Count, (($uc | Measure-Object Length -Sum).Sum / 1MB))
        $unityLibNote = '  BepInEx\unity-libs\    Unity engine reference assemblies for interop'
        $unityLibCredit = @"
Unity engine reference assemblies in BepInEx\unity-libs are Copyright (c) Unity
Technologies. They are normally downloaded by BepInEx from
https://unity.bepinex.dev on first launch and are included here so that the
first launch can run offline. They are only consumed by BepInEx to generate
interop assemblies for this game.
"@
    } else {
        Warn '源里没有 BepInEx\unity-libs（游戏至少启动过一次才会生成）；本次不内置，玩家首启需要联网下载'
    }
}

# .NET 运行时（BepInEx 6 IL2CPP 必需，66MB）
Copy-Item -LiteralPath (Join-Path $src 'dotnet') -Destination (Join-Path $OutDir 'dotnet') -Recurse -Force

# ---------------------------------------------------------------- 版本与许可
Step '版本与许可'
$coreVer = (Get-Item (Join-Path $src 'BepInEx\core\BepInEx.Core.dll')).VersionInfo.ProductVersion
if (-not $coreVer) { $coreVer = 'unknown' }
$beVersion = ($coreVer -split '\+')[0]        # 去掉 commit 后缀
$doorstop = 'unknown'
$dv = Join-Path $OutDir '.doorstop_version'
if (Test-Path $dv) { $doorstop = ([System.IO.File]::ReadAllText($dv)).Trim() }

$licSrc = Join-Path $root 'third_party\LGPL-2.1.txt'
if (Test-Path $licSrc) {
    Copy-Item -LiteralPath $licSrc -Destination (Join-Path $OutDir 'LICENSE') -Force
    Good '已附带 LGPL-2.1 全文'
} else {
    Warn '缺少 third_party\LGPL-2.1.txt，发布包里将没有许可证全文（LGPL 要求随附）'
}

$notice = @"
BepInEx — bundled third-party component
=======================================

BepInEx version : $beVersion
Doorstop version: $doorstop
Bundled from    : official BepInEx 6 IL2CPP (x64) distribution
Upstream        : https://github.com/BepInEx/BepInEx
License         : GNU Lesser General Public License v2.1 (see LICENSE in this folder)
Copyright       : BepInEx team and contributors

What is included (the minimum needed to load plugins):
  winhttp.dll            Unity Doorstop (injects the CLR into the game)
  .doorstop_version
  doorstop_config.ini
  BepInEx\core\          BepInEx 6 IL2CPP framework
  BepInEx\config\BepInEx.cfg   framework defaults
  dotnet\                .NET runtime used by BepInEx
$unityLibNote

What is NOT included (generated locally on first game launch, ~180 MB):
  BepInEx\interop\       per-game IL2CPP interop assemblies
  BepInEx\cache\  BepInEx\plugins\  logs

If you already have BepInEx installed, the installer will not touch it.
Regenerate this folder with: tools\make_bepinex_bundle.ps1

$unityLibCredit
"@
[System.IO.File]::WriteAllText((Join-Path $OutDir 'NOTICE.txt'), $notice, (New-Object System.Text.UTF8Encoding($false)))
[System.IO.File]::WriteAllText((Join-Path $OutDir 'VERSION'), "$beVersion`r`n", (New-Object System.Text.UTF8Encoding($false)))

# ---------------------------------------------------------------- 校验
Step '校验'
$must = @('winhttp.dll', 'dotnet\hostpolicy.dll', 'BepInEx\core\BepInEx.Core.dll',
          'BepInEx\core\BepInEx.Unity.IL2CPP.dll', 'doorstop_config.ini', '.doorstop_version')
$missing = @($must | Where-Object { -not (Test-Path (Join-Path $OutDir $_)) })
if ($missing.Count -gt 0) { Die ("缺少: " + ($missing -join ', ')) }

$forbidden = Get-ChildItem -LiteralPath $OutDir -Recurse -ErrorAction SilentlyContinue |
             Where-Object { $_.FullName -match '\\(interop|cache|plugins|logs?)\\' -or $_.Name -like '*.log' }
if ($forbidden) {
    $forbidden | Select-Object -First 5 | ForEach-Object { Warn "不该复制：$($_.FullName)" }
    Die '混进了运行期生成/用户数据目录'
}

if ($unityLibsCopied) {
    $dllCount = @(Get-ChildItem (Join-Path $OutDir 'BepInEx\unity-libs') -Filter *.dll).Count
    if ($dllCount -lt 50) { Die "unity-libs 不完整（只有 $dllCount 个 dll）" }
    Good ("unity-libs {0} 个 dll" -f $dllCount)
}

$files = Get-ChildItem -LiteralPath $OutDir -Recurse -File
$size = ($files | Measure-Object Length -Sum).Sum
$libSize = 0
if ($unityLibsCopied) { $libSize = ((Get-ChildItem (Join-Path $OutDir 'BepInEx\unity-libs') -File | Measure-Object Length -Sum).Sum) }
Good ("{0} 个文件，{1:N1} MB（BepInEx {2} / Doorstop {3}）" -f $files.Count, ($size / 1MB), $beVersion, $doorstop)
if ($unityLibsCopied) { Info ("其中 unity-libs {0:N1} MB；interop 仍由玩家首启本地生成" -f ($libSize / 1MB)) }
if ($tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ''
Write-Host "已生成：$OutDir" -ForegroundColor Green
Write-Host '接下来直接跑 tools\release.ps1 就会把它打进发布包。' -ForegroundColor DarkGray
