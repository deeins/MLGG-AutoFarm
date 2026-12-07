#Requires -Version 5.1
<#
.SYNOPSIS
    切换游戏实际加载的插件目录：开发目录（tool\bot\dist） ↔ 发布包（dist\release\...\AutoFarm\bot\dist）。

.DESCRIPTION
    为什么需要它：
      用 install.bat 装过 release 版之后，BepInEx\plugins\AutoFarm 这个目录联接指向的是
      「发布包里的 bot\dist」，而不是你平时开发用的 tool\bot\dist。
      这时候你在 tool\bot\dist 里调脚本、改规则，游戏里完全没反应——改的是另一份。

    两种目录装的东西一模一样（都是插件本体 + logic.lua + rules.txt + config.json），
    区别只是数据在哪份上。改联接指向即可切换，不用重装。

.EXAMPLE
    pwsh -File tools\switch_plugin.ps1 -Mode dev
    pwsh -File tools\switch_plugin.ps1 -Mode release
    pwsh -File tools\switch_plugin.ps1 -Mode release -ReleaseDir "dist\release\MLGG-AutoFarm-v0.4.0"
    pwsh -File tools\switch_plugin.ps1 -Mode dev -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet('dev', 'release')][string]$Mode,
    [string]$GameDir,
    [string]$ReleaseDir,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'common.ps1')

function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Good([string]$m) { Write-Host "   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   ! $m" -ForegroundColor Yellow }
function Fail([string]$m) {
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit 1
}

# ---------------------------------------------------------------- 游戏目录
$GameDir = Resolve-GameDir -Hint $GameDir -RepoRoot $root
if (-not $GameDir) { Fail '找不到游戏目录，请用 -GameDir 指定（或设置环境变量 MLGG_GAME_DIR 指向游戏根目录）' }
if (-not (Test-Path (Join-Path $GameDir 'BepInEx'))) { Fail "$GameDir 里没有 BepInEx 目录，看起来不是游戏根目录" }

# ---------------------------------------------------------------- 目标目录
if ($Mode -eq 'dev') {
    $target = Join-Path $root 'bot\dist'
    if (-not (Test-Path (Join-Path $target 'logic.lua'))) { Fail "开发目录不完整：$target" }
} else {
    if ($ReleaseDir) {
        $rel = if (Test-Path (Join-Path $ReleaseDir 'AutoFarm')) { Join-Path $ReleaseDir 'AutoFarm' } else { $ReleaseDir }
        $target = Join-Path $rel 'bot\dist'
    } else {
        $relRoot = Join-Path $root 'dist\release'
        $latest = Get-ChildItem -LiteralPath $relRoot -Directory -Filter 'MLGG-AutoFarm-v*' -ErrorAction SilentlyContinue |
                  Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $latest) { Fail 'dist\release 下没有发布包，先跑 tools\release.ps1' }
        $target = Join-Path $latest.FullName 'AutoFarm\bot\dist'
    }
    if (-not (Test-Path (Join-Path $target 'logic.lua'))) { Fail "发布目录不完整：$target（先跑 tools\release.ps1）" }
}

# ---------------------------------------------------------------- 游戏是否在跑
$game = Get-Process -Name 'muv_luv_girlsgarden_cl' -ErrorAction SilentlyContinue
if ($game -and -not $Force) {
    Fail @"
游戏正在运行（PID $($game.Id)），不能切换插件目录：
  - 运行中的 BepInEx 已经按旧路径加载了插件，换联接会让"改文件"落到另一份上，
    状态文件（status.json / pause.txt）也会分裂到两个目录。
请先退出游戏再切换；确实要强切就加 -Force。
"@
}

# ---------------------------------------------------------------- 切换
$plugins = Join-Path $GameDir 'BepInEx\plugins'
$link = Join-Path $plugins 'AutoFarm'

Step "切换插件目录 -> $Mode"
$existing = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
if ($existing) {
    if (-not $existing.LinkType) {
        Fail "$link 是真实目录而不是联接（可能是手动复制的）。为避免误删，请先自己删掉它。"
    }
    Write-Host "   当前指向：$($existing.Target)" -ForegroundColor DarkGray
    if (-not $DryRun) {
        $existing.Delete()
        if (Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue) { Fail "旧联接删不掉（可能被占用）：$link" }
    }
}

if ($DryRun) {
    Warn "[DryRun] 将建立联接：$link -> $target"
    return
}

if (-not (Test-Path $plugins)) { New-Item -ItemType Directory -Path $plugins -Force | Out-Null }
New-Item -ItemType Junction -Path $link -Target $target | Out-Null
if (-not (Test-Path (Join-Path $link 'logic.lua'))) { Fail "建立联接后校验失败：$link 里看不到 logic.lua" }

Good "已建立联接：$link"
Write-Host "   指向：$target" -ForegroundColor DarkGray
$t = Get-Item -LiteralPath $link -Force
Write-Host "   校验：$($t.LinkType)  logic.lua $((Get-Item (Join-Path $link 'logic.lua')).Length) 字节" -ForegroundColor DarkGray

Write-Host ''
if ($Mode -eq 'dev') {
    Write-Host '现在游戏加载的是开发目录：改 tool\bot\dist 里的文件即生效（logic.lua / rules.txt / config.json 都是热加载）。' -ForegroundColor Cyan
    Write-Host '改源码后记得跑 bot\tools\sync_scripts.ps1 合成 logic.lua。' -ForegroundColor DarkGray
} else {
    Write-Host '现在游戏加载的是发布包：你在开发目录里的改动不会影响游戏。' -ForegroundColor Cyan
    Write-Host '测完记得切回来：pwsh -File tools\switch_plugin.ps1 -Mode dev' -ForegroundColor DarkGray
}
