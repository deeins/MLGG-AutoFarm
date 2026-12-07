#Requires -Version 5.1
<#
    卸载 MLGG AutoFarm：
      1. 删掉 BepInEx\plugins\AutoFarm 目录联接；
      2. 删掉桌面快捷方式；
      3. 如果 BepInEx 是安装包替你装的，一并移除（你自己另外装过插件/配置则保留）。

    用法：
      .\uninstall.bat
      .\uninstall.bat -GameDir "X:\...\マブラヴ ガールズガーデン"
      .\uninstall.bat -KeepBepInEx    # 只卸插件，保留 BepInEx
      .\uninstall.bat -DryRun
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$KeepBepInEx,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$appDir = $PSScriptRoot
$marker = Join-Path $appDir '.bepinex-installed.json'

function Test-BepInEx6([string]$p) {
    if (-not $p) { return $false }
    return (Test-Path (Join-Path $p 'BepInEx\core\BepInEx.Core.dll'))
}

function Find-GameDir {
    $d = $appDir
    for ($i = 0; $i -lt 4; $i++) {
        $d = Split-Path -Parent $d
        if (-not $d) { break }
        if (Test-BepInEx6 $d) { return $d }
        if (Test-Path (Join-Path $d 'muv_luv_girlsgarden_cl_Data')) { return $d }
    }

    $steam = $null
    foreach ($k in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam')) {
        try {
            $v = Get-ItemProperty -Path $k -Name SteamPath -ErrorAction Stop
            if ($v.SteamPath) { $steam = $v.SteamPath; break }
        } catch { }
    }
    if (-not $steam) { return $null }

    $libs = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path $vdf) {
        $txt = Get-Content -LiteralPath $vdf -Raw -ErrorAction SilentlyContinue
        foreach ($m in [regex]::Matches($txt, '"path"\s+"([^"]+)"')) {
            $libs += $m.Groups[1].Value.Replace('\\', '\')
        }
    }

    foreach ($lib in $libs) {
        $common = Join-Path $lib 'steamapps\common'
        if (-not (Test-Path $common)) { continue }
        foreach ($dir in Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue) {
            if (Test-Path (Join-Path $dir.FullName 'muv_luv_girlsgarden_cl_Data')) { return $dir.FullName }
        }
    }
    return $null
}

Write-Host '=== MLGG AutoFarm 卸载 ===' -ForegroundColor Cyan

# 安装记录里带着游戏路径，比猜更可靠（显式按 UTF-8 读，别依赖 Get-Content 的默认编码）
if (-not $GameDir -and (Test-Path $marker)) {
    try {
        $markerJson = [System.IO.File]::ReadAllText($marker, [System.Text.Encoding]::UTF8)
        $GameDir = ($markerJson | ConvertFrom-Json).gameDir
    } catch { }
}
if (-not $GameDir) { $GameDir = Find-GameDir }
if (-not $GameDir) {
    Write-Host ''
    Write-Host '找不到游戏目录，请用 -GameDir 指定，例如：' -ForegroundColor Red
    Write-Host '  .\uninstall.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"' -ForegroundColor Red
    Write-Host ''
    exit 1
}

# ---------------------------------------------------------------- 插件联接
$target = Join-Path $GameDir 'BepInEx\plugins\AutoFarm'
$item   = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue

if (-not $item) {
    Write-Host "  没有找到插件目录联接，可能已经卸载过了：$target" -ForegroundColor Yellow
} elseif (-not $item.LinkType) {
    Write-Host "  $target 不是目录联接（可能是手动复制的）。为安全起见不自动删除，请自行确认后手动删除。" -ForegroundColor Yellow
} else {
    if ($DryRun) {
        Write-Host "  [DryRun] 将删除联接：$target" -ForegroundColor Yellow
    } else {
        $item.Delete()
        Write-Host "  已删除目录联接：$target" -ForegroundColor Green
    }
}

# ---------------------------------------------------------------- 快捷方式
$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'AutoFarm 配置器.lnk'
if (Test-Path $lnk) {
    if ($DryRun) {
        Write-Host "  [DryRun] 将删除快捷方式：$lnk" -ForegroundColor Yellow
    } else {
        try {
            Remove-Item -LiteralPath $lnk -Force
            Write-Host '  已删除桌面快捷方式' -ForegroundColor Green
        } catch {
            Write-Host "  删除快捷方式失败（忽略，可手动删）：$($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

# ---------------------------------------------------------------- BepInEx
if ($KeepBepInEx) {
    Write-Host '  -KeepBepInEx：保留 BepInEx 不动' -ForegroundColor DarkGray
} elseif (-not (Test-Path $marker)) {
    Write-Host '  BepInEx 不是本安装包装的（没有安装记录），保持不动' -ForegroundColor DarkGray
} else {
    $beDir = Join-Path $GameDir 'BepInEx'
    $foreign = @()
    $plugins = Join-Path $beDir 'plugins'
    if (Test-Path $plugins) { $foreign += Get-ChildItem -LiteralPath $plugins -Force -ErrorAction SilentlyContinue }
    $cfg = Join-Path $beDir 'config'
    if (Test-Path $cfg) {
        $foreign += Get-ChildItem -LiteralPath $cfg -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -ne 'BepInEx.cfg' }
    }

    if ($foreign.Count -gt 0) {
        Write-Host '  检测到你另外装过插件或配置，为免误删，BepInEx 保留：' -ForegroundColor Yellow
        $foreign | Select-Object -First 5 | ForEach-Object { Write-Host "    $($_.Name)" -ForegroundColor DarkGray }
        Write-Host '  想彻底还原游戏，可手动删除：winhttp.dll、doorstop_config.ini、.doorstop_version、BepInEx\、dotnet\' -ForegroundColor DarkGray
    } elseif ($DryRun) {
        Write-Host "  [DryRun] 将删除安装包自带的 BepInEx（$GameDir 下的 winhttp.dll / BepInEx / dotnet 等）" -ForegroundColor Yellow
    } else {
        foreach ($f in @('winhttp.dll', 'doorstop_config.ini', '.doorstop_version', 'dotnet', 'BepInEx')) {
            $p = Join-Path $GameDir $f
            if (Test-Path $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
        }
        Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
        Write-Host '  已移除安装包自带的 BepInEx（游戏本体未改动）' -ForegroundColor Green
    }
}

if (-not $DryRun) {
    Write-Host ''
    Write-Host "卸载完成。如果不再需要，直接删除整个文件夹即可：$appDir" -ForegroundColor Cyan
    Write-Host '（安装时如果备份过旧文件，会留下 *.autofarm-bak-* 和 BepInEx.bak-*，可自行删除）' -ForegroundColor DarkGray
}
