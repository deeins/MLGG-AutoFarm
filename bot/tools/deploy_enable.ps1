# 等待游戏关闭后，部署新的插件并移除 .off 禁用标记
$ErrorActionPreference = 'SilentlyContinue'
# bot\tools -> bot -> 项目根目录（不写死路径，仓库放哪都能用）
$ws = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stage = Join-Path $ws 'bot\stage2'
$dist = Join-Path $ws 'bot\dist'
$dll = Join-Path $dist 'MLGG.AutoFarm.dll'

for ($i = 0; $i -lt 900; $i++) {
    $locked = $false
    try {
        $fs = [System.IO.File]::Open($dll, 'Open', 'ReadWrite', 'None')
        $fs.Close()
    } catch {
        if (Test-Path $dll) { $locked = $true }
    }
    if (-not $locked) { break }
    Start-Sleep -Seconds 1
}

Get-ChildItem $stage -Filter *.dll | Copy-Item -Destination $dist -Force
Remove-Item (Join-Path $dist 'MLGG.AutoFarm.dll.off') -Force
"DEPLOYED $(Get-Date -Format HH:mm:ss)"
