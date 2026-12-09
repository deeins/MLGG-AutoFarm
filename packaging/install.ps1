#Requires -Version 5.1
<#
    安装 MLGG AutoFarm：
      1. 检查游戏目录；
      2. 没有 BepInEx 6 才用包里自带的 bepinex\ 装一份；已经有的（包括汉化补丁
         自带的 BepInEx）完全不动，只补 unity-libs；
      3. 在 BepInEx\plugins 下建立指向本目录 bot\dist 的目录联接；
      4. 建桌面快捷方式。

    和汉化补丁共存：
      - BepInEx / winhttp.dll / dotnet 是“共享底座”，谁先装就用谁的，本脚本
        不会覆盖已有版本；
      - 安装时写一份 .bepinex-installed.json 清单（每个文件 + sha256），
        卸载时只删清单里、且内容没被改过的文件；
      - 检测到 MuvluvMod / MuvluvUiTranslate 时只提示，不动它们。

    用法：
      .\install.bat                     # 自动查找游戏目录
      .\install.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"
      .\install.bat -NoShortcut         # 不建桌面快捷方式
      .\install.bat -DryRun             # 只检查，不改动
      .\install.bat -Force              # 允许把残留的 BepInEx / 共享文件改名备份
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$NoShortcut,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$appDir    = $PSScriptRoot
$dist      = Join-Path $appDir 'bot\dist'
$exe       = Join-Path $appDir 'AutoFarmConfigurator.exe'
$bepBundle = Join-Path $appDir 'bepinex'
$marker    = Join-Path $appDir '.bepinex-installed.json'

$ManifestFiles = New-Object System.Collections.ArrayList
$FrameworkOwned = $false

function Fail([string]$m) {
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Step([string]$m) {
    Write-Host ''
    Write-Host "== $m" -ForegroundColor Cyan
}

function Test-BepInEx6([string]$p) {
    if (-not $p) { return $false }
    return (Test-Path (Join-Path $p 'BepInEx\core\BepInEx.Core.dll'))
}
function Test-BepInEx5([string]$p) {
    if (-not $p) { return $false }
    return ((Test-Path (Join-Path $p 'BepInEx\core\BepInEx.dll')) -and -not (Test-BepInEx6 $p))
}

# Steam 版是 muv_luv_girlsgarden_cl_Data；DMM e 服是 muv_luv_girlsgardenx_cl_Data。
# 用通配，避免以后再加版本时又认不出来。
function Test-GameData([string]$p) {
    if (-not $p) { return $false }
    return [bool](Get-ChildItem -LiteralPath $p -Directory -Filter 'muv_luv_girlsgarden*_Data' -ErrorAction SilentlyContinue)
}

function Get-BepInExVersion([string]$p) {
    try {
        $f = Join-Path $p 'BepInEx\core\BepInEx.Core.dll'
        if (Test-Path $f) {
            $v = (Get-Item $f).VersionInfo.ProductVersion
            if ($v) { return (($v -split '\+')[0]) }
        }
    } catch { }
    return 'unknown'
}

function Get-DoorstopVersion([string]$p) {
    try {
        $f = Join-Path $p '.doorstop_version'
        if (Test-Path $f) { return ([System.IO.File]::ReadAllText($f)).Trim() }
    } catch { }
    return 'unknown'
}

function Read-Marker([string]$path) {
    try {
        if (-not (Test-Path $path)) { return $null }
        $json = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        return ($json | ConvertFrom-Json)
    } catch { return $null }
}

function Write-Marker([string]$path, [string]$g, [bool]$owned, [string]$beVersion, [string]$doorstop) {
    $obj = [ordered]@{
        tool          = 'MLGG AutoFarm'
        bepinex       = $beVersion
        doorstop      = $doorstop
        installedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        gameDir       = $g
        frameworkOwned = $owned
        files         = @($ManifestFiles)
    }
    # 带 BOM：Windows PowerShell 5.1 的 Get-Content 默认按 ANSI 读，无 BOM 会乱码
    [System.IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 5),
        (New-Object System.Text.UTF8Encoding($true)))
}

function Add-ManifestFile([string]$g, [string]$rel) {
    $full = Join-Path $g $rel
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return }
    $norm = $rel.Replace('\', '/')
    # BepInEx.cfg 是框架运行期会重写/生成的默认配置，不纳入“我们的文件”清单，
    # 卸载时单独当运行期产物清理，避免用户改过一次就永远卸不掉框架。
    if ($norm -eq 'BepInEx/config/BepInEx.cfg') { return }
    $h = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLower()
    [void]$ManifestFiles.Add([ordered]@{
        path   = $norm
        size   = (Get-Item -LiteralPath $full).Length
        sha256 = $h
    })
}

function Add-ManifestTree([string]$g, [string]$relDir) {
    $full = Join-Path $g $relDir
    if (-not (Test-Path -LiteralPath $full)) { return }
    foreach ($f in (Get-ChildItem -LiteralPath $full -Recurse -File -ErrorAction SilentlyContinue)) {
        $rel = $f.FullName.Substring($g.Length + 1)
        Add-ManifestFile $g $rel
    }
}

function Find-GameDir {
    # 1) 从本目录往上找（解压到游戏根目录时，这里是 <game>\AutoFarm）
    $d = $appDir
    for ($i = 0; $i -lt 4; $i++) {
        $d = Split-Path -Parent $d
        if (-not $d) { break }
        if (Test-BepInEx6 $d) { return $d }
        if (Test-GameData $d) { return $d }
    }

    # 2) 扫所有 Steam 库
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
            $p = $dir
            $dll = Join-Path $dir ($name + '.dll')
        } elseif (Test-Path $file) {
            $p = $file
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
        $out += [pscustomobject]@{ name = $name; version = $ver; path = $p }
    }
    return $out
}

# ---------------------------------------------------------------- BepInEx
function Install-BepInEx([string]$g) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $beDir = Join-Path $g 'BepInEx'
    $shared = @('winhttp.dll', 'doorstop_config.ini', '.doorstop_version')

    foreach ($req in @('dotnet', 'BepInEx')) {
        if (-not (Test-Path -LiteralPath (Join-Path $bepBundle $req))) {
            Fail "安装包不完整：bepinex\ 里缺少 $req\（请重新解压完整安装包，或用 -SkipBepInEx 的轻量包先自己装 BepInEx）"
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $bepBundle 'BepInEx\core\BepInEx.Core.dll'))) {
        Fail '安装包不完整：bepinex\BepInEx\core\BepInEx.Core.dll 不存在'
    }

    # 目录/文件已经存在但不是完整 BepInEx 6：默认不动，避免把别人的补丁改名。
    $leftovers = @()
    if (Test-Path -LiteralPath $beDir) { $leftovers += 'BepInEx\' }
    if (Test-Path -LiteralPath (Join-Path $g 'dotnet')) { $leftovers += 'dotnet\' }
    foreach ($f in $shared) {
        if (Test-Path -LiteralPath (Join-Path $g $f)) { $leftovers += $f }
    }
    if ($leftovers.Count -gt 0 -and -not $Force) {
        Fail @"
游戏目录里已经有 BepInEx 相关文件，但不是完整的 BepInEx 6：
  $($leftovers -join ', ')

很可能是另一个 BepInEx 插件/汉化补丁的残留。为避免误删或覆盖，安装已停止。
请先确认那个补丁是否需要保留：
  - 需要保留：把它补完整（BepInEx\core\BepInEx.Core.dll 存在即可），再运行安装；
  - 不需要：手动删掉这些文件，或加 -Force 让安装脚本把它们改名备份（*.autofarm-bak-*）。
"@
    }

    if ($DryRun) {
        Write-Host "  [DryRun] 将用内置包安装 BepInEx 到 $g" -ForegroundColor Yellow
        return
    }

    if ($Force) {
        if (Test-Path -LiteralPath $beDir) {
            $bak = "$beDir.autofarm-bak-$stamp"
            Write-Host "  -Force：先把残留 BepInEx 目录改名到 $bak" -ForegroundColor Yellow
            Rename-Item -LiteralPath $beDir -NewName (Split-Path -Leaf $bak)
        }
        $dotnetDir = Join-Path $g 'dotnet'
        if (Test-Path -LiteralPath $dotnetDir) {
            $bak = "$dotnetDir.autofarm-bak-$stamp"
            Write-Host "  -Force：先把残留 dotnet 目录改名到 $bak" -ForegroundColor Yellow
            Rename-Item -LiteralPath $dotnetDir -NewName (Split-Path -Leaf $bak)
        }
        foreach ($f in $shared) {
            $p = Join-Path $g $f
            if (Test-Path -LiteralPath $p) {
                Rename-Item -LiteralPath $p -NewName "$f.autofarm-bak-$stamp"
            }
        }
    }

    foreach ($f in $shared) {
        $src = Join-Path $bepBundle $f
        if (-not (Test-Path -LiteralPath $src)) { Fail "安装包不完整：缺少 bepinex\$f" }
        Copy-Item -LiteralPath $src -Destination $g -Force
    }
    Copy-Item -Path (Join-Path $bepBundle 'dotnet') -Destination $g -Recurse -Force
    Copy-Item -Path (Join-Path $bepBundle 'BepInEx') -Destination $g -Recurse -Force

    if (-not (Test-BepInEx6 $g)) { Fail "BepInEx 复制完成但校验失败，请检查 $g" }

    # 清单：根目录共享文件 + dotnet + BepInEx（interop/cache 是运行期生成，不在清单里）
    $ManifestFiles.Clear()
    foreach ($f in $shared) { Add-ManifestFile $g $f }
    Add-ManifestTree $g 'dotnet'
    Add-ManifestTree $g 'BepInEx'
    $FrameworkOwned = $true

    $ver = 'unknown'
    $vfile = Join-Path $bepBundle 'VERSION'
    if (Test-Path $vfile) { $ver = ([System.IO.File]::ReadAllText($vfile)).Trim() }
    $doorstop = Get-DoorstopVersion $g
    Write-Marker $marker $g $true $ver $doorstop
    Write-Host "  已安装 BepInEx $ver（文件清单 $($ManifestFiles.Count) 项，卸载时按清单精确删除）" -ForegroundColor Green
}

# ---------------------------------------------------------------- main
Write-Host '=== MLGG AutoFarm 安装 ===' -ForegroundColor Cyan

if (-not (Test-Path $dist))  { Fail "安装包不完整：找不到 $dist（请把整个 AutoFarm 文件夹解压出来）" }
if (-not (Test-Path $exe))   { Fail '安装包不完整：找不到 AutoFarmConfigurator.exe' }
if (-not (Test-Path (Join-Path $dist 'MLGG.AutoFarm.dll'))) { Fail '安装包不完整：bot\dist 里没有 MLGG.AutoFarm.dll' }

$explicitGameDir = [bool]$GameDir
if (-not $GameDir) { $GameDir = Find-GameDir }
if (-not $GameDir) {
    Fail @'
找不到游戏目录。请手动指定，例如：
  .\install.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"
'@
}
if ($explicitGameDir -and -not (Test-GameData $GameDir)) {
    Fail "你指定的目录里没有 muv_luv_girlsgarden*_Data：$GameDir（不是这个游戏的根目录？）"
}
if (-not (Test-GameData $GameDir)) {
    Write-Host "  注意：$GameDir 里没看到 muv_luv_girlsgarden*_Data，请确认没选错目录" -ForegroundColor Yellow
}
# 统一成绝对路径：清单里的相对路径、联接目标都依赖它
$GameDir = (Resolve-Path -LiteralPath $GameDir).Path
Write-Host "游戏目录：$GameDir" -ForegroundColor Green

# 已有安装记录：保留“这个 BepInEx 是不是我们装的”这一所有权信息
$oldMarker = Read-Marker $marker
if ($oldMarker -and $oldMarker.gameDir -and $oldMarker.gameDir -ne $GameDir) {
    Write-Host ''
    Write-Host '  注意：这个 AutoFarm 之前已经安装到另一个游戏目录：' -ForegroundColor Yellow
    Write-Host "    $($oldMarker.gameDir)" -ForegroundColor Yellow
    Write-Host '    两个游戏共用同一个 AutoFarm\bot\dist 时，会共享 armed.txt / pause.txt /' -ForegroundColor Yellow
    Write-Host '    config.json / status.json；如果两边同时运行并点开始，两个客户端都会执行。' -ForegroundColor Yellow
    Write-Host '    建议复制一份整个 AutoFarm 文件夹，分别安装到 Steam 版和 DMM 版。' -ForegroundColor Yellow
    Write-Host ''
}
$beExisted = Test-BepInEx6 $GameDir
$beVersion = Get-BepInExVersion $GameDir
$doorstop  = Get-DoorstopVersion $GameDir

Step '检查 BepInEx / 汉化补丁'
$patches = @(Get-PatchInfo $GameDir)
if ($patches.Count -gt 0) {
    foreach ($p in $patches) {
        Write-Host "  检测到补丁：$($p.name) $($p.version)" -ForegroundColor Yellow
    }
    Write-Host '  会保留补丁自带的 BepInEx / 插件，只新增 AutoFarm 联接' -ForegroundColor DarkGray
}

if ($beExisted) {
    Write-Host "  已安装 BepInEx 6（$beVersion），保持不动" -ForegroundColor Green
    $bundleVer = 'unknown'
    $bv = Join-Path $bepBundle 'VERSION'
    if (Test-Path $bv) { $bundleVer = ([System.IO.File]::ReadAllText($bv)).Trim() }
    if ($bundleVer -ne 'unknown' -and $bundleVer -ne $beVersion) {
        Write-Host "  注意：游戏里是 BepInEx $beVersion，本工具随包是 $bundleVer；不会替换，插件按现有版本加载。" -ForegroundColor Yellow
    }

    # 本包若带了 unity-libs 而游戏里没有（例如之前用的是轻量包/自己装的干净 BepInEx），
    # 补上这一份，首次启动就不需要联网去 unity.bepinex.dev 下载。
    $libSrc = Join-Path $bepBundle 'BepInEx\unity-libs'
    $libDst = Join-Path $GameDir 'BepInEx\unity-libs'
    if ((Test-Path $libSrc) -and -not (Test-Path $libDst)) {
        if ($DryRun) {
            Write-Host '  [DryRun] 将补装内置的 BepInEx\unity-libs（首启免联网）' -ForegroundColor Yellow
        } else {
            Copy-Item -LiteralPath $libSrc -Destination $libDst -Recurse -Force
            Write-Host '  已补装 BepInEx\unity-libs（首启免联网下载）' -ForegroundColor Green
        }
    }

    if (-not $DryRun) {
        # 所有权沿用旧清单：以前是我们装的、且现在还是 BepInEx 6，就仍然由我们负责卸载；
        # 否则视为外部 BepInEx，卸载时一律保留。
        $owned = $false
        if ($oldMarker -and ($oldMarker.frameworkOwned -eq $true)) { $owned = $true }
        if ($owned -and $oldMarker.files) {
            $ManifestFiles.Clear()
            foreach ($it in $oldMarker.files) { [void]$ManifestFiles.Add($it) }
        }
        Write-Marker $marker $GameDir $owned $beVersion $doorstop
    }
} elseif (Test-BepInEx5 $GameDir) {
    Fail @'
检测到游戏里装的是 BepInEx 5.x（Mono 版），不能用于这个游戏。
BepInEx 5 和 6 不能共存，请先把 BepInEx\core\BepInEx.dll、winhttp.dll、
doorstop_config.ini、.doorstop_version 和 BepInEx 目录删掉，再运行本安装。
'@
} else {
    if (-not (Test-Path (Join-Path $bepBundle 'winhttp.dll'))) {
        Fail @'
游戏里没有 BepInEx，这个安装包也没有内置（是轻量版）。
请先下载 BepInEx 6 IL2CPP (x64) 解压到游戏根目录：
  https://github.com/BepInEx/BepInEx/releases  ->  bep_win_x64_*.zip
解压后游戏根目录应有 winhttp.dll 和 BepInEx\core\BepInEx.Core.dll。
'@
    }
    Install-BepInEx $GameDir
}

# ---------------------------------------------------------------- 目录联接
Step '安装插件'
$plugins = Join-Path $GameDir 'BepInEx\plugins'
$target  = Join-Path $plugins 'AutoFarm'

$existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
if ($existing) {
    if (-not $existing.LinkType) {
        if (-not $Force) {
            Fail @"
$target 已存在且不是目录联接（可能是你手动复制的旧版本）。
为避免覆盖你的文件，安装已停止。请先手动删除或改名，或加 -Force 让脚本改名备份。
"@
        }
    }
    Write-Host "  发现旧的 AutoFarm 目录，将重新建立：$($existing.Target)" -ForegroundColor Yellow
}

if ($DryRun) {
    Write-Host "  [DryRun] 将建立联接：$target -> $dist" -ForegroundColor Yellow
    if (-not $NoShortcut) { Write-Host '  [DryRun] 将创建桌面快捷方式' -ForegroundColor Yellow }
    Write-Host ''
    Write-Host '[DryRun] 检查完成，没有改动任何文件。' -ForegroundColor Cyan
    return
}

if (-not (Test-Path $plugins)) { New-Item -ItemType Directory -Path $plugins -Force | Out-Null }
if ($existing) {
    if ($existing.LinkType) {
        $existing.Delete()
    } else {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        Rename-Item -LiteralPath $target -NewName "AutoFarm.autofarm-bak-$stamp"
    }
    if (Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue) {
        Fail "旧的 AutoFarm 目录删不掉（可能有程序正在占用）：$target"
    }
}

New-Item -ItemType Junction -Path $target -Target $dist | Out-Null
if (-not (Test-Path (Join-Path $target 'logic.lua'))) { Fail "建立联接后校验失败：$target 里看不到 logic.lua" }
Write-Host "  已建立目录联接：$target" -ForegroundColor Green
if ($beExisted) {
    Write-Host '  （只重建了联接：BepInEx 与 interop 未动，下次启动不会重新生成）' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 快捷方式
if (-not $NoShortcut) {
    try {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'AutoFarm 配置器.lnk'
        $ws  = New-Object -ComObject WScript.Shell
        $sc  = $ws.CreateShortcut($lnk)
        $sc.TargetPath       = $exe
        $sc.WorkingDirectory = $appDir
        $sc.IconLocation     = "$exe,0"
        $sc.Description      = 'MLGG AutoFarm 配置器'
        $sc.Save()
        Write-Host "  已创建桌面快捷方式：$lnk" -ForegroundColor Green
    } catch {
        # 桌面被 OneDrive 重定向、只剩只读权限、沙箱环境等情况下会失败，不该影响插件本身
        Write-Host "  创建桌面快捷方式失败（不影响使用）：$($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "  直接双击这个文件即可：$exe" -ForegroundColor DarkGray
    }
}

Write-Host ''
Write-Host '安装完成。接下来：' -ForegroundColor Cyan
if (-not $beExisted) {
    Write-Host '  0. 第一次启动游戏会比较慢（BepInEx 要生成 interop，约 1-3 分钟，界面可能卡白屏），属正常；' -ForegroundColor Yellow
}
Write-Host '  1. 启动游戏（Steam / DMM / 免安装启动器都可以），插件会自动加载；'
Write-Host '  2. 打开「AutoFarm 配置器」，选择副本后点「开始」；'
Write-Host '  3. 规则 rules.txt、配置 config.json 都支持游戏内热改，无需重启。'
Write-Host '  4. 多版本/汉化：配置器底部「文本」选自动即可；要补词看 bot\dist\textmap\README.md。' -ForegroundColor DarkGray
