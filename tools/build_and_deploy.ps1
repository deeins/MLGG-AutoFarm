# 一键构建插件并部署到游戏目录
#
# 用法：
#   .\tools\build_and_deploy.ps1 -GameDir "D:\Games\MUV-LUV GIRLS GARDEN X"
#
# 如果已经设置环境变量 MLGG_GAME_DIR，可以省略 -GameDir。

param(
    [string]$GameDir = $env:MLGG_GAME_DIR,
    [switch]$NoDeploy
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot     # 仓库根目录
$plugin = Join-Path $root 'plugin'
$out = Join-Path $root 'build'

if ([string]::IsNullOrWhiteSpace($GameDir)) {
    Write-Host "请指定游戏目录：-GameDir `"路径`" 或设置环境变量 MLGG_GAME_DIR" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path (Join-Path $GameDir 'BepInEx\core\BepInEx.Core.dll'))) {
    Write-Host "该目录下没有 BepInEx：$GameDir" -ForegroundColor Red
    exit 1
}

Write-Host "==> 编译插件" -ForegroundColor Cyan
Push-Location $plugin
try {
    dotnet build -c Release -o $out -p:GameDir="$GameDir"
    if ($LASTEXITCODE -ne 0) { throw "编译失败" }
}
finally { Pop-Location }

if ($NoDeploy) { Write-Host "编译完成：$out" -ForegroundColor Green; exit 0 }

$pluginDir = Join-Path $GameDir 'BepInEx\plugins\AutoFarm'
New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null

Write-Host "==> 等待游戏退出（最多 10 分钟）" -ForegroundColor Cyan
$dll = Join-Path $pluginDir 'MLGG.AutoFarm.dll'
for ($i = 0; $i -lt 600; $i++) {
    $locked = $false
    if (Test-Path $dll) {
        try { $fs = [IO.File]::Open($dll, 'Open', 'ReadWrite', 'None'); $fs.Close() }
        catch { $locked = $true }
    }
    if (-not $locked) { break }
    Start-Sleep -Seconds 1
}

Write-Host "==> 部署" -ForegroundColor Cyan
Get-ChildItem $out -Filter *.dll | Copy-Item -Destination $pluginDir -Force

# 脚本与配置（已存在则不覆盖配置）
$lua = Join-Path $root 'script\logic.lua'
if (Test-Path $lua) { Copy-Item $lua (Join-Path $pluginDir 'logic.lua') -Force }

foreach ($name in 'rules.txt', 'config.json') {
    $srcFile = Join-Path $root "config-sample\$name"
    $dstFile = Join-Path $pluginDir $name
    if ((Test-Path $srcFile) -and -not (Test-Path $dstFile)) {
        Copy-Item $srcFile $dstFile -Force
        Write-Host "  已放置示例 $name"
    }
}

Write-Host "部署完成：$pluginDir" -ForegroundColor Green
Write-Host "启动游戏后，在配置器里点「开始」即可。" -ForegroundColor Cyan
