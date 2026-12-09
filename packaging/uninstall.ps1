#Requires -Version 5.1
<#
    卸载 MLGG AutoFarm：
      1. 删掉 BepInEx\plugins\AutoFarm 目录联接；
      2. 删掉桌面快捷方式；
      3. 只有「BepInEx 是本安装包装的」且「没有别的插件/配置、文件也没被改过」时，
         才按安装清单精确移除 winhttp.dll / dotnet\ / BepInEx\ 里属于我们的文件。

    为什么不再整个删 BepInEx：
      - 汉化补丁（MuvluvMod 等）也用 BepInEx，共用 winhttp.dll / dotnet / BepInEx\core；
      - 补丁可能覆盖过这些文件（比如 BepInEx be.788 vs 我们的 be.793）；
      - 所以卸载以 .bepinex-installed.json 里的逐文件 sha256 为准：
        内容变了（被补丁覆盖/用户改过）就保留，不删。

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

# Steam 版是 muv_luv_girlsgarden_cl_Data；DMM e 服是 muv_luv_girlsgardenx_cl_Data。
function Test-GameData([string]$p) {
    if (-not $p) { return $false }
    return [bool](Get-ChildItem -LiteralPath $p -Directory -Filter 'muv_luv_girlsgarden*_Data' -ErrorAction SilentlyContinue)
}

function Read-Marker([string]$path) {
    try {
        if (-not (Test-Path $path)) { return $null }
        $json = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        return ($json | ConvertFrom-Json)
    } catch { return $null }
}

function Save-Marker([string]$path, $m) {
    [System.IO.File]::WriteAllText($path, ($m | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($true)))
}

function Find-GameDir {
    $d = $appDir
    for ($i = 0; $i -lt 4; $i++) {
        $d = Split-Path -Parent $d
        if (-not $d) { break }
        if (Test-BepInEx6 $d) { return $d }
        if (Test-GameData $d) { return $d }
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
            if (Test-GameData $dir.FullName) { return $dir.FullName }
        }
    }
    return $null
}

function Get-PatchInfo([string]$g) {
    $out = @()
    $plugins = Join-Path $g 'BepInEx\plugins'
    if (-not (Test-Path $plugins)) { return $out }
    foreach ($name in @('MuvluvMod', 'MuvluvUiTranslate')) {
        $dir = Join-Path $plugins $name
        $file = Join-Path $plugins ($name + '.dll')
        if (Test-Path $dir) {
            $dll = Join-Path $dir ($name + '.dll')
        } elseif (Test-Path $file) {
            $dll = $file
        } else {
            continue
        }
        $ver = 'unknown'
        if (Test-Path $dll) {
            try {
                $v = (Get-Item $dll).VersionInfo.ProductVersion
                if ($v) { $ver = ($v -split '\+')[0] }
            } catch { }
        }
        $out += [pscustomobject]@{ name = $name; version = $ver }
    }
    return $out
}

Write-Host '=== MLGG AutoFarm 卸载 ===' -ForegroundColor Cyan

# 安装记录里带着游戏路径，比猜更可靠（显式按 UTF-8 读，别依赖 Get-Content 的默认编码）
$m = Read-Marker $marker
if (-not $GameDir -and $m -and $m.gameDir) { $GameDir = $m.gameDir }
if (-not $GameDir) { $GameDir = Find-GameDir }
if (-not $GameDir) {
    Write-Host ''
    Write-Host '找不到游戏目录，请用 -GameDir 指定，例如：' -ForegroundColor Red
    Write-Host '  .\uninstall.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"' -ForegroundColor Red
    Write-Host ''
    exit 1
}

$patches = @(Get-PatchInfo $GameDir)
if ($patches.Count -gt 0) {
    Write-Host ''
    foreach ($p in $patches) {
        Write-Host "  检测到补丁：$($p.name) $($p.version)（会保留）" -ForegroundColor Yellow
    }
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
Write-Host ''
Write-Host '== 检查 BepInEx ==' -ForegroundColor Cyan

if ($KeepBepInEx) {
    Write-Host '  -KeepBepInEx：保留 BepInEx 及其文件不动' -ForegroundColor DarkGray
    return
}
if (-not $m) {
    Write-Host '  BepInEx 不是本安装包装的（没有安装记录），保持不动' -ForegroundColor DarkGray
    return
}
if ($m.frameworkOwned -ne $true) {
    Write-Host '  BepInEx 是安装前就有的（安装记录里 frameworkOwned=false），保持不动' -ForegroundColor DarkGray
    return
}
if (-not (Test-BepInEx6 $GameDir)) {
    Write-Host '  游戏里已经没有 BepInEx 6 了，只清理安装记录' -ForegroundColor DarkGray
    if (-not $DryRun) { Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue }
    return
}

# 清单：相对路径（/） -> sha256
$manifest = @{}
$manifestOrder = @()
foreach ($it in @($m.files)) {
    if (-not $it -or -not $it.path) { continue }
    $key = ([string]$it.path).Replace('/', '\')
    $manifest[$key] = ([string]$it.sha256).ToLower()
    $manifestOrder += $key
}
if ($manifest.Count -eq 0) {
    Write-Host '  安装记录里没有文件清单（老版本安装包），为安全起见保留 BepInEx' -ForegroundColor Yellow
    Write-Host '  想彻底还原可手动删除：winhttp.dll、doorstop_config.ini、.doorstop_version、BepInEx\、dotnet\' -ForegroundColor DarkGray
    return
}

$foreign = New-Object System.Collections.ArrayList
function Add-Foreign([string]$why) { [void]$foreign.Add($why) }

# 1) plugins：除了 AutoFarm 之外任何东西都算别人的（AutoFarm 联接上面已删）
$plugins = Join-Path $GameDir 'BepInEx\plugins'
if (Test-Path $plugins) {
    foreach ($c in (Get-ChildItem -LiteralPath $plugins -Force -ErrorAction SilentlyContinue)) {
        if ($c.Name -eq 'AutoFarm') { Add-Foreign ('plugins\' + $c.Name + '（联接没删掉？）'); continue }
        Add-Foreign ('plugins\' + $c.Name)
    }
}

# 2) core / config / patchers / unity-libs / dotnet：清单外、或内容被改过，都算“不是我们的了”
foreach ($dir in @('BepInEx\core', 'BepInEx\config', 'BepInEx\patchers', 'BepInEx\unity-libs', 'dotnet')) {
    $full = Join-Path $GameDir $dir
    if (-not (Test-Path $full)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $full -Recurse -File -ErrorAction SilentlyContinue)) {
        $rel = $f.FullName.Substring($GameDir.Length + 1)
        $norm = $rel.Replace('\', '/')
        if ($norm -eq 'BepInEx/config/BepInEx.cfg') { continue }   # 框架默认配置，生成/重写过的，不算外来插件
        if (-not $manifest.ContainsKey($rel)) { Add-Foreign $rel; continue }
        $cur = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower()
        if ($cur -ne $manifest[$rel]) { Add-Foreign ($rel + '（内容已改变）') }
    }
}

# 3) 根目录共享文件：只认清单里的 hash
foreach ($f in @('winhttp.dll', 'doorstop_config.ini', '.doorstop_version')) {
    $p = Join-Path $GameDir $f
    if (-not (Test-Path $p)) { continue }
    if (-not $manifest.ContainsKey($f)) { Add-Foreign $f; continue }
    $cur = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()
    if ($cur -ne $manifest[$f]) { Add-Foreign ($f + '（内容已改变，可能被补丁覆盖）') }
}

if ($foreign.Count -gt 0) {
    Write-Host '  检测到别的插件/补丁，或共享文件已经被覆盖，BepInEx 整体保留：' -ForegroundColor Yellow
    $foreign | Select-Object -First 12 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    if ($foreign.Count -gt 12) { Write-Host "    ... 还有 $($foreign.Count - 12) 项" -ForegroundColor DarkGray }
    Write-Host '  AutoFarm 联接和快捷方式已经删掉；以后补丁卸了再运行一次本脚本即可继续清理。' -ForegroundColor DarkGray

    if (-not $DryRun) {
        # 保留安装记录，下次还能按同一份清单继续判断
        $m | Add-Member -NotePropertyName frameworkKept -NotePropertyValue 'foreign-or-modified' -Force
        $m | Add-Member -NotePropertyName lastUninstall -NotePropertyValue ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) -Force
        Save-Marker $marker $m
    }
    Write-Host ''
    Write-Host '卸载完成（BepInEx 保留）。' -ForegroundColor Cyan
    return
}

# 到这里说明：BepInEx 是我们装的、没有别的插件、共享文件也没被改过 —— 可以精确删
if ($DryRun) {
    Write-Host "  [DryRun] 将按清单删除 $($manifest.Count) 个文件，并清掉 interop\cache\ 等运行期产物" -ForegroundColor Yellow
    Write-Host "  [DryRun] 不会动游戏本体和 AutoFarm 文件夹" -ForegroundColor Yellow
    return
}

$deleted = 0
$changed = New-Object System.Collections.ArrayList
foreach ($rel in $manifestOrder) {
    $full = Join-Path $GameDir $rel
    if ($rel.Replace('\', '/') -eq 'BepInEx/config/BepInEx.cfg') { continue }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $cur = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLower()
    if ($cur -ne $manifest[$rel]) { [void]$changed.Add($rel); continue }
    try {
        Remove-Item -LiteralPath $full -Force
        $deleted++
    } catch {
        [void]$changed.Add($rel + '（删不掉：' + $_.Exception.Message + '）')
    }
}

if ($changed.Count -gt 0) {
    Write-Host '  有文件在卸载过程中被改动/占用，已保留：' -ForegroundColor Yellow
    $changed | Select-Object -First 10 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    $m | Add-Member -NotePropertyName frameworkKept -NotePropertyValue 'changed-during-uninstall' -Force
    $m | Add-Member -NotePropertyName lastUninstall -NotePropertyValue ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) -Force
    Save-Marker $marker $m
} else {
    # 运行期生成物：只有确认没有别的插件时才清
    foreach ($p in @('BepInEx\interop', 'BepInEx\cache')) {
        $full = Join-Path $GameDir $p
        if (Test-Path $full) { Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction SilentlyContinue }
    }
    foreach ($p in @('BepInEx\LogOutput.log', 'BepInEx\ErrorLog.log', 'BepInEx\chainloader.log',
                     'BepInEx\config\BepInEx.cfg')) {
        $full = Join-Path $GameDir $p
        if (Test-Path $full) { Remove-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue }
    }

    # 只删空目录，绝不递归删有内容的目录
    foreach ($dir in @('BepInEx\unity-libs', 'BepInEx\patchers', 'BepInEx\config', 'BepInEx\core',
                       'BepInEx\plugins', 'BepInEx', 'dotnet')) {
        $full = Join-Path $GameDir $dir
        if (-not (Test-Path $full)) { continue }
        $left = @(Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue)
        if ($left.Count -eq 0) {
            Remove-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
        } else {
            Write-Host "  目录里还有内容，保留：$dir" -ForegroundColor DarkGray
        }
    }

    Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
    Write-Host "  已按清单移除安装包自带的 BepInEx（$deleted 个文件；游戏本体未改动）" -ForegroundColor Green
}

Write-Host ''
Write-Host "卸载完成。如果不再需要，直接删除整个文件夹即可：$appDir" -ForegroundColor Cyan
Write-Host '（安装时如果备份过旧文件，会留下 *.autofarm-bak-*，可自行删除）' -ForegroundColor DarkGray
