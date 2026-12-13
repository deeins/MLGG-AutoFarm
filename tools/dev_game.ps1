#Requires -Version 5.1
<#
    开发用：在仓库的 .tmp\devgame 造一个“假游戏目录”。

    目的：配置器的「连接游戏」→「其他 / 免安装版（e服）」可以直接对这个目录
    安装 / 删除联接 / 卸载，完全不碰真实游戏；目录在工作区内，所以从
    受限终端/沙盒里启动配置器也能完成整套流程。

    用法：
      pwsh -File tools\dev_game.ps1            # 创建（已存在就补齐）
      pwsh -File tools\dev_game.ps1 -Reset     # 删除联接、安装记录和目录
#>
[CmdletBinding()]
param(
    [string]$Path,
    [switch]$Reset
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Path) { $Path = Join-Path $root '.tmp\devgame' }
$Path = [System.IO.Path]::GetFullPath($Path)

# 只允许动仓库目录下的路径，避免手滑把真实游戏目录当假游戏删了
if (-not $Path.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw "只允许在仓库目录下创建/清理假游戏：$root"
}

$link   = Join-Path $Path 'BepInEx\plugins\AutoFarm'
$marker = Join-Path $root '.bepinex-installed.json'

if ($Reset) {
    if (Test-Path -LiteralPath $link) {
        try { (Get-Item -LiteralPath $link -Force).Delete() }
        catch { Remove-Item -LiteralPath $link -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if (Test-Path -LiteralPath $marker) {
        try {
            $m = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
            if ($m.gameDir -and ([System.IO.Path]::GetFullPath([string]$m.gameDir) -ieq $Path)) {
                Remove-Item -LiteralPath $marker -Force
            }
        } catch { }
    }
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "已清理：$Path" -ForegroundColor Green
    exit 0
}

New-Item -ItemType Directory -Force -Path (Join-Path $Path 'muv_luv_girlsgardenx_cl_Data') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Path 'BepInEx\core') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Path 'BepInEx\plugins') | Out-Null

# 空文件就够：安装器看到 BepInEx 已存在，就不会再拷 81 MB 的随包底座
[System.IO.File]::WriteAllText((Join-Path $Path 'BepInEx\core\BepInEx.Core.dll'), '')
[System.IO.File]::WriteAllText((Join-Path $Path 'muv_luv_girlsgardenx_cl.exe'), '')

Write-Host ''
Write-Host "假游戏目录：$Path" -ForegroundColor Green
Write-Host '配置器里：连接游戏 → 其他 / 免安装版（e服）→ 粘贴这个路径 → 安装 / 删除联接 / 卸载。'
Write-Host '清理：pwsh -File tools\dev_game.ps1 -Reset'
