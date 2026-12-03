# 同步 Lua 脚本到插件目录（热更新）
#
# 用法：
#   .\tools\sync_scripts.ps1 -GameDir "D:\Games\MLGG"
#
# 脚本改完同步过去后，在配置器里点「停止」→「开始」即可重新加载。

param(
    [string]$GameDir = $env:MLGG_GAME_DIR
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'script'

if ([string]::IsNullOrWhiteSpace($GameDir)) {
    Write-Host "请指定游戏目录：-GameDir `"路径`" 或设置环境变量 MLGG_GAME_DIR" -ForegroundColor Red
    exit 1
}

$pluginDir = Join-Path $GameDir 'BepInEx\plugins\AutoFarm'
if (-not (Test-Path $pluginDir)) {
    Write-Host "插件目录不存在：$pluginDir（请先部署插件）" -ForegroundColor Red
    exit 1
}

Get-ChildItem $src -Filter *.lua | ForEach-Object {
    Copy-Item $_.FullName (Join-Path $pluginDir $_.Name) -Force
    Write-Host "已同步: $($_.Name)" -ForegroundColor Green
}

Write-Host "完成。在配置器里点「停止」再点「开始」让脚本重新加载。" -ForegroundColor Cyan
