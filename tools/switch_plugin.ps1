#Requires -Version 5.1
<#
.SYNOPSIS
    管理游戏里的插件目录联接（junction）：
      查看当前指向 / 切到开发目录 / 切到某个发布包。

.DESCRIPTION
    为什么用联接：
      - 插件（BepInEx）读的 logic.lua / rules.txt / config.json 和配置器写的是**同一份**，
        不需要两份配置；
      - 改文件即热加载（logic.lua、rules.txt、config.json 都是按 mtime 重载）；
      - 开发版和多个正式版可以同时存在于不同目录，靠改联接指向切换，互不覆盖。

    新克隆的仓库第一次接入游戏，用：
      pwsh -File tools\switch_plugin.ps1 -Mode dev

    想看当前游戏到底加载的是哪一份、有哪些可切换目标：
      pwsh -File tools\switch_plugin.ps1 -List

.PARAMETER Mode
    dev      → 指向本仓库的 bot\dist（开发用，改完即生效）
    release  → 指向发布包里的 bot\dist（不写 -ReleaseDir 时取 dist\release 下最新的）

.PARAMETER List
    只显示状态，不做任何改动。可与 -GameDir 一起用。

.PARAMETER ReleaseDir
    release 模式下指定发布包目录，例如 dist\release\MLGG-AutoFarm-v0.4.0。

.EXAMPLE
    pwsh -File tools\switch_plugin.ps1 -List
    pwsh -File tools\switch_plugin.ps1 -Mode dev
    pwsh -File tools\switch_plugin.ps1 -Mode release
    pwsh -File tools\switch_plugin.ps1 -Mode release -ReleaseDir "dist\release\MLGG-AutoFarm-v0.4.0"
    pwsh -File tools\switch_plugin.ps1 -Mode dev -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('dev', 'release')][string]$Mode,
    [string]$GameDir,
    [string]$ReleaseDir,
    [switch]$List,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# 仓库根用标记定位（VERSION + bot\），不依赖脚本自己所在的目录层级/名字
$root = Get-RepoRoot -StartPath $PSScriptRoot

function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Good([string]$m) { Write-Host "   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   ! $m" -ForegroundColor Yellow }
function Fail([string]$m) {
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Test-PluginDir([string]$p) {
    return (Test-Path (Join-Path $p 'logic.lua')) -and (Test-Path (Join-Path $p 'MLGG.AutoFarm.dll'))
}

if (-not $Mode -and -not $List) {
    Fail @'
用法：
  pwsh -File tools\switch_plugin.ps1 -List                  # 看当前指向和可切换目标
  pwsh -File tools\switch_plugin.ps1 -Mode dev              # 指向本仓库 bot\dist
  pwsh -File tools\switch_plugin.ps1 -Mode release          # 指向最新发布包
  pwsh -File tools\switch_plugin.ps1 -Mode dev -DryRun      # 只看会怎么改
'@
}

# ---------------------------------------------------------------- 游戏目录
if ($GameDir) {
    try { $GameDir = Resolve-ExplicitGameDir -Path $GameDir -Who 'switch_plugin' }
    catch { Fail $_.Exception.Message }
} else {
    $GameDir = Resolve-GameDir -RepoRoot $root
    if (-not $GameDir) {
        Fail '找不到游戏目录：用 -GameDir 指定，或设置环境变量 MLGG_GAME_DIR 指向游戏根目录（里面有 BepInEx\ 的那个目录）'
    }
}
if (-not (Test-Path (Join-Path $GameDir 'BepInEx'))) {
    Fail @"
$GameDir 里没有 BepInEx，看起来不是游戏根目录（或还没装 BepInEx）。
开发环境需要先在游戏里装一次 BepInEx 6 IL2CPP (x64)：
  - 官方 release 的 bep_win_x64_*.zip 解压到游戏根目录；或
  - 直接用本仓库打出的发布包运行 AutoFarm\install.bat 装一次，再回来跑本脚本。
"@
}

$plugins = Join-Path $GameDir 'BepInEx\plugins'
$link = Join-Path $plugins 'AutoFarm'

# ---------------------------------------------------------------- -List
if ($List) {
    Step '当前状态'
    Write-Host "   游戏目录：$GameDir"
    $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if (-not $item) {
        Write-Host "   插件目录：$link 不存在" -ForegroundColor Yellow
    } elseif (-not $item.LinkType) {
        Warn "$link 是真实目录，不是联接（手动复制进去的？）"
        Write-Host "   想让本仓库接管，先删掉它再跑 -Mode dev" -ForegroundColor DarkGray
    } else {
        $targetText = "$($item.Target)"
        $ok = Test-PluginDir $link
        Write-Host "   插件目录：$targetText" -ForegroundColor Green
        if (-not $ok) { Warn '联接目标里看不到 logic.lua / MLGG.AutoFarm.dll（断链或目标被移走了？）' }
    }

    $dev = Join-Path $root 'bot\dist'
    $cur = if ($item -and $item.LinkType) { ("$($item.Target)" -replace '^Global\\', '') } else { '' }
    Write-Host ''
    Write-Host '   可切换目标：'
    $devMark = if ($cur -and ($cur -eq (Resolve-Path -LiteralPath $dev -ErrorAction SilentlyContinue).Path)) { '  ← 当前' } else { '' }
    if (Test-Path $dev) {
        Write-Host ("   [dev]     {0}  ({1} 个文件, {2}){3}" -f $dev,
            (@(Get-ChildItem -LiteralPath $dev -File)).Count,
            (Get-Item -LiteralPath $dev).LastWriteTime.ToString('MM-dd HH:mm'), $devMark)
    } else {
        Write-Host "   [dev]     $dev 不存在" -ForegroundColor Yellow
    }

    $relRoot = Join-Path $root 'dist\release'
    $rels = @(Get-ChildItem -LiteralPath $relRoot -Directory -Filter 'MLGG-AutoFarm-v*' -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($rels.Count -eq 0) {
        Write-Host '   [release] 还没有发布包（先跑 tools\release.ps1）' -ForegroundColor DarkGray
    }
    foreach ($d in $rels) {
        $p = Join-Path $d.FullName 'AutoFarm\bot\dist'
        $mark = if ($cur -and $cur -eq (Resolve-Path -LiteralPath $p -ErrorAction SilentlyContinue).Path) { '  ← 当前' } else { '' }
        Write-Host ("   [release] {0}{1}" -f $d.Name, $mark)
        Write-Host ("             {0}" -f $p) -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host '   切换：-Mode dev  /  -Mode release [-ReleaseDir <目录>]' -ForegroundColor DarkGray
    return
}

# ---------------------------------------------------------------- 目标目录
if ($Mode -eq 'dev') {
    $target = Join-Path $root 'bot\dist'
    if (-not (Test-PluginDir $target)) {
        Fail @"
开发目录不完整：$target
缺少 logic.lua 或 MLGG.AutoFarm.dll。
  - 新克隆的仓库应自带 bot\dist 的 5 个文件（git 里有跟踪）；
  - 如果是自己删掉/没同步，先跑一次完整打包或从发布包里拷回来：
      pwsh -File tools\release.ps1 -SkipBuild
"@
    }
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
    if (-not (Test-PluginDir $target)) { Fail "发布目录不完整：$target（先跑 tools\release.ps1）" }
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
Step "切换插件目录 -> $Mode"
$existing = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
if ($existing) {
    if (-not $existing.LinkType) {
        Fail "$link 是真实目录而不是联接（可能是手动复制的）。为避免误删，请先自己删掉它，再重新运行本脚本。"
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
if (-not (Test-PluginDir $link)) { Fail "建立联接后校验失败：$link 里看不到 logic.lua / MLGG.AutoFarm.dll" }

Good "已建立联接：$link"
Write-Host "   指向：$target" -ForegroundColor DarkGray
$t = Get-Item -LiteralPath $link -Force
Write-Host "   校验：$($t.LinkType)  logic.lua $((Get-Item (Join-Path $link 'logic.lua')).Length) 字节" -ForegroundColor DarkGray

Write-Host ''
if ($Mode -eq 'dev') {
    Write-Host '现在游戏加载的是开发目录：改 tool\bot\dist 里的文件即生效。' -ForegroundColor Cyan
    Write-Host '  - logic.lua / rules.txt / config.json：直接改，1 秒内热加载；' -ForegroundColor DarkGray
    Write-Host '  - 改 bot\scripts 下的模块后跑 bot\tools\sync_scripts.ps1 重新合成；' -ForegroundColor DarkGray
    Write-Host '  - 改 C# 源码后编译并把 DLL 放到 bot\dist（游戏运行时 DLL 会被锁，先退游戏）。' -ForegroundColor DarkGray
} else {
    Write-Host '现在游戏加载的是发布包：你在开发目录里的改动不会影响游戏。' -ForegroundColor Cyan
    Write-Host '测完记得切回来：pwsh -File tools\switch_plugin.ps1 -Mode dev' -ForegroundColor DarkGray
}
