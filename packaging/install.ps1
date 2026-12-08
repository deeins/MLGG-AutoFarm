#Requires -Version 5.1
<#
    安装 MLGG AutoFarm：
      1. 检查游戏目录；
      2. 没有 BepInEx 6 就用包里自带的 bepinex\ 装一份（已装过则完全不动它）；
      3. 在 BepInEx\plugins 下建立指向本目录 bot\dist 的目录联接；
      4. 建桌面快捷方式。

    为什么用目录联接：
      - 配置器读写的是本目录 bot\dist\config.json，插件必须读同一份，否则改配置不生效；
      - 卸载就是删链接，不会残留副本。

    用法：
      .\install.bat                     # 自动查找游戏目录
      .\install.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"
      .\install.bat -NoShortcut         # 不建桌面快捷方式
      .\install.bat -DryRun             # 只检查，不改动
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$NoShortcut,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$appDir    = $PSScriptRoot
$dist      = Join-Path $appDir 'bot\dist'
$exe       = Join-Path $appDir 'AutoFarmConfigurator.exe'
$bepBundle = Join-Path $appDir 'bepinex'
$marker    = Join-Path $appDir '.bepinex-installed.json'

function Fail([string]$m) {
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Test-BepInEx6([string]$p) {
    if (-not $p) { return $false }
    return (Test-Path (Join-Path $p 'BepInEx\core\BepInEx.Core.dll'))
}
function Test-BepInEx5([string]$p) {
    if (-not $p) { return $false }
    return ((Test-Path (Join-Path $p 'BepInEx\core\BepInEx.dll')) -and -not (Test-BepInEx6 $p))
}

function Find-GameDir {
    # 1) 从本目录往上找（解压到游戏根目录时，这里是 <game>\AutoFarm）
    $d = $appDir
    for ($i = 0; $i -lt 4; $i++) {
        $d = Split-Path -Parent $d
        if (-not $d) { break }
        if (Test-BepInEx6 $d) { return $d }
        if (Test-Path (Join-Path $d 'muv_luv_girlsgarden_cl_Data')) { return $d }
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
            if (Test-Path (Join-Path $dir.FullName 'muv_luv_girlsgarden_cl_Data')) { return $dir.FullName }
        }
    }
    return $null
}

function Install-BepInEx([string]$g) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

    # 目录存在但不是可用的 BepInEx 6：备份而不是直接覆盖
    $beDir = Join-Path $g 'BepInEx'
    if (Test-Path $beDir) {
        $bak = "$beDir.bak-$stamp"
        Write-Host "  发现残留的 BepInEx 目录，先备份到：$bak" -ForegroundColor Yellow
        Rename-Item -LiteralPath $beDir -NewName (Split-Path -Leaf $bak)
    }
    foreach ($f in @('winhttp.dll', 'doorstop_config.ini', '.doorstop_version')) {
        $p = Join-Path $g $f
        if (Test-Path $p) { Rename-Item -LiteralPath $p -NewName "$f.autofarm-bak-$stamp" }
    }

    foreach ($f in @('winhttp.dll', 'doorstop_config.ini', '.doorstop_version')) {
        Copy-Item -Path (Join-Path $bepBundle $f) -Destination $g -Force
    }
    Copy-Item -Path (Join-Path $bepBundle 'dotnet') -Destination $g -Recurse -Force
    Copy-Item -Path (Join-Path $bepBundle 'BepInEx') -Destination $g -Recurse -Force

    if (-not (Test-BepInEx6 $g)) { Fail "BepInEx 复制完成但校验失败，请检查 $g" }

    $ver = 'unknown'
    $vfile = Join-Path $bepBundle 'VERSION'
    if (Test-Path $vfile) { $ver = ([System.IO.File]::ReadAllText($vfile)).Trim() }
    $obj = [ordered]@{
        tool          = 'MLGG AutoFarm'
        bepinex       = $ver
        doorstop      = (([System.IO.File]::ReadAllText((Join-Path $bepBundle '.doorstop_version'))).Trim())
        installedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        gameDir       = $g
    }
    # 带 BOM：Windows PowerShell 5.1 的 Get-Content 默认按 ANSI 读，无 BOM 会乱码
    [System.IO.File]::WriteAllText($marker, ($obj | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($true)))
    Write-Host "  已安装 BepInEx $ver" -ForegroundColor Green
}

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
if ($explicitGameDir -and -not (Test-Path (Join-Path $GameDir 'muv_luv_girlsgarden_cl_Data'))) {
    Fail "你指定的目录里没有 muv_luv_girlsgarden_cl_Data：$GameDir（不是这个游戏的根目录？）"
}
if (-not (Test-Path (Join-Path $GameDir 'muv_luv_girlsgarden_cl_Data'))) {
    Write-Host "  注意：$GameDir 里没看到 muv_luv_girlsgarden_cl_Data，请确认没选错目录" -ForegroundColor Yellow
}
Write-Host "游戏目录：$GameDir" -ForegroundColor Green

# ---------------------------------------------------------------- BepInEx
Write-Host ''
Write-Host '== 检查 BepInEx ==' -ForegroundColor Cyan
$needBepInEx = $false
$bepInExExisted = Test-BepInEx6 $GameDir
if ($bepInExExisted) {
    Write-Host '  已安装 BepInEx 6，保持不动' -ForegroundColor Green
    # 本包若带了 unity-libs 而游戏里没有（例如之前用的是轻量包/自己装的干净 BepInEx），
    # 补上这一份，首次启动就不需要联网去 unity.bepinex.dev 下载。
    $libSrc = Join-Path $bepBundle 'BepInEx\unity-libs'
    $libDst = Join-Path $GameDir 'BepInEx\unity-libs'
    if ((Test-Path $libSrc) -and -not (Test-Path $libDst)) {
        if ($DryRun) {
            Write-Host '  [DryRun] 将补装内置的 BepInEx\unity-libs（首启免联网）' -ForegroundColor Yellow
        } else {
            Copy-Item -LiteralPath $libSrc -Destination (Join-Path $GameDir 'BepInEx\unity-libs') -Recurse -Force
            Write-Host '  已补装 BepInEx\unity-libs（首启免联网下载）' -ForegroundColor Green
        }
    }
} elseif (Test-BepInEx5 $GameDir) {
    Fail @'
检测到游戏里装的是 BepInEx 5.x（Mono 版），不能用于这个游戏。
BepInEx 5 和 6 不能共存，请先把 BepInEx\core\BepInEx.dll、winhttp.dll、
doorstop_config.ini、.doorstop_version 和 BepInEx 目录删掉，再运行本安装。
'@
} else {
    $needBepInEx = $true
    if (-not (Test-Path (Join-Path $bepBundle 'winhttp.dll'))) {
        Fail @'
游戏里没有 BepInEx，这个安装包也没有内置（是轻量版）。
请先下载 BepInEx 6 IL2CPP (x64) 解压到游戏根目录：
  https://github.com/BepInEx/BepInEx/releases  ->  bep_win_x64_*.zip
解压后游戏根目录应有 winhttp.dll 和 BepInEx\core\BepInEx.Core.dll。
'@
    }
    if ($DryRun) {
        Write-Host "  [DryRun] 将用内置包安装 BepInEx 到 $GameDir" -ForegroundColor Yellow
    } else {
        Install-BepInEx $GameDir
    }
}

# ---------------------------------------------------------------- 目录联接
Write-Host ''
Write-Host '== 安装插件 ==' -ForegroundColor Cyan
$plugins = Join-Path $GameDir 'BepInEx\plugins'
$target  = Join-Path $plugins 'AutoFarm'

# 已存在的目标：只允许是链接，真正的目录要用户自己处理，避免误删配置
$existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
if ($existing) {
    if (-not $existing.LinkType) {
        Fail "$target 已存在且不是目录联接。为避免覆盖你的文件，请先手动删除它（或改名）。"
    }
    Write-Host "  发现旧的目录联接，将重新建立：$($existing.Target)" -ForegroundColor Yellow
}

if ($DryRun) {
    Write-Host "  [DryRun] 将建立联接：$target -> $dist" -ForegroundColor Yellow
    if (-not $NoShortcut) { Write-Host '  [DryRun] 将创建桌面快捷方式' -ForegroundColor Yellow }
    return
}

if (-not (Test-Path $plugins)) { New-Item -ItemType Directory -Path $plugins -Force | Out-Null }
if ($existing) {
    $existing.Delete()
    if (Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue) {
        Fail "旧的目录联接删不掉（可能有程序正在占用）：$target"
    }
}

New-Item -ItemType Junction -Path $target -Target $dist | Out-Null
if (-not (Test-Path (Join-Path $target 'logic.lua'))) { Fail "建立联接后校验失败：$target 里看不到 logic.lua" }
Write-Host "  已建立目录联接：$target" -ForegroundColor Green
if ($bepInExExisted) {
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
if ($needBepInEx) {
    Write-Host '  0. 第一次启动游戏会比较慢（BepInEx 要生成 interop，约 1-3 分钟，界面可能卡白屏），属正常；' -ForegroundColor Yellow
}
Write-Host '  1. 启动游戏（Steam 正常启动即可），插件会自动加载；'
Write-Host '  2. 打开「AutoFarm 配置器」，选择副本后点「开始」；'
Write-Host '  3. 规则 rules.txt、配置 config.json 都支持游戏内热改，无需重启。'
