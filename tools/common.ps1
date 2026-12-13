#Requires -Version 5.1
<#
.SYNOPSIS
    公共路径解析：项目根目录 / 游戏目录 / Qt / MSVC。

.DESCRIPTION
    被 tools\*.ps1、bot\tools\*.ps1、research\*.ps1 点源（dot-source）引用：
        . (Join-Path $repo 'tools\common.ps1')

    全部从「脚本自身位置 + 环境变量 + 常见安装位置」推导，不写死任何机器路径。
    优先级：
        项目根  : 从起点向上找「同时有 VERSION 和 bot\」的目录
        游戏目录: -Hint 参数 → $env:MLGG_GAME_DIR → 仓库上两级（<game>\tool 布局）
                  → 扫 Steam 库里的 steamapps\common\*
        Qt      : -Hint → $env:AF_QT → $env:QTDIR → D:\QT / C:\Qt / %USERPROFILE%\Qt 下找 msvc*_64
        MSVC    : -Hint → $env:AF_VCVARS → vswhere → Program Files 下 2022\* 扫描
#>

function Get-RepoRoot {
    param([string]$StartPath)

    $d = if ($StartPath) { $StartPath } else { $PSScriptRoot }
    if (-not $d) { $d = (Get-Location).Path }
    if (-not (Test-Path -LiteralPath $d)) { throw "起点不存在：$d" }
    $d = (Resolve-Path -LiteralPath $d).Path

    while ($d) {
        if ((Test-Path (Join-Path $d 'VERSION')) -and (Test-Path (Join-Path $d 'bot'))) { return $d }
        $parent = Split-Path -Parent $d
        if (-not $parent -or $parent -eq $d) { break }
        $d = $parent
    }
    throw "找不到项目根目录（应同时包含 VERSION 和 bot\），起点：$StartPath"
}

function Test-GameDir {
    param([string]$Path)
    if (-not $Path) { return $false }
    $hasData = [bool](Get-ChildItem -LiteralPath $Path -Directory -Filter 'muv_luv_girlsgarden*_Data' -ErrorAction SilentlyContinue)
    return $hasData -or (Test-Path (Join-Path $Path 'BepInEx\core\BepInEx.Core.dll'))
}

function Get-SteamLibraries {
    $steam = $null
    foreach ($k in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam')) {
        try {
            $v = Get-ItemProperty -Path $k -Name SteamPath -ErrorAction Stop
            if ($v.SteamPath) { $steam = $v.SteamPath; break }
        } catch { }
    }
    if (-not $steam) { return @() }

    $libs = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        $txt = Get-Content -LiteralPath $vdf -Raw -ErrorAction SilentlyContinue
        foreach ($m in [regex]::Matches($txt, '"path"\s+"([^"]+)"')) {
            $libs += $m.Groups[1].Value.Replace('\\', '\')
        }
    }
    return $libs
}

function Resolve-GameDir {
    param(
        [string]$Hint,
        [string]$RepoRoot,
        [switch]$NoSteamScan
    )

    $cands = New-Object System.Collections.Generic.List[string]
    if ($Hint) { $cands.Add($Hint) }
    if ($env:MLGG_GAME_DIR) { $cands.Add($env:MLGG_GAME_DIR) }
    if ($RepoRoot) {
        $d = $RepoRoot
        for ($i = 0; $i -lt 3; $i++) {
            $d = Split-Path -Parent $d
            if (-not $d) { break }
            $cands.Add($d)
        }
    }

    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c) -and (Test-GameDir $c)) {
            return (Resolve-Path -LiteralPath $c).Path
        }
    }

    if (-not $NoSteamScan) {
        foreach ($lib in (Get-SteamLibraries)) {
            $common = Join-Path $lib 'steamapps\common'
            if (-not (Test-Path -LiteralPath $common)) { continue }
            foreach ($dir in (Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue)) {
                if (Test-GameDir $dir.FullName) { return $dir.FullName }
            }
        }
    }
    return $null
}

# -GameDir 是用户显式指定的目录时，必须严格使用它：
# 不能因为校验不过就静默回退到 Steam 扫描出来的"另一个游戏"，否则会改错环境。
function Resolve-ExplicitGameDir {
    param(
        [string]$Path,
        [string]$Who = '本工具'
    )
    if (-not $Path) { throw "$Who：内部错误，Path 为空" }
    if (-not (Test-Path -LiteralPath $Path)) { throw "$Who：指定的游戏目录不存在：$Path" }
    $p = (Resolve-Path -LiteralPath $Path).Path
    if (-not (Test-Path (Join-Path $p 'BepInEx'))) {
        throw "$Who：$p 里没有 BepInEx\，不是游戏根目录（或还没装 BepInEx）"
    }
    return $p
}

function Resolve-QtDir {
    param([string]$Hint)

    foreach ($c in @($Hint, $env:AF_QT, $env:QTDIR)) {
        if ($c -and (Test-Path (Join-Path $c 'bin\moc.exe'))) { return (Resolve-Path -LiteralPath $c).Path }
    }

    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($driveName in @('D', 'C')) {
        $drv = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
        if ($drv -and $drv.Root) {
            $roots.Add((Join-Path $drv.Root 'QT'))
            $roots.Add((Join-Path $drv.Root 'Qt'))
        }
    }
    if ($env:USERPROFILE) { $roots.Add((Join-Path $env:USERPROFILE 'Qt')) }
    $roots = @($roots | Where-Object { Test-Path -LiteralPath $_ })

    $kits = @()
    foreach ($r in $roots) {
        foreach ($ver in (Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
            foreach ($kit in (Get-ChildItem -LiteralPath $ver.FullName -Directory -Filter 'msvc*_64' -ErrorAction SilentlyContinue)) {
                if (Test-Path (Join-Path $kit.FullName 'bin\moc.exe')) { $kits += $kit.FullName }
            }
        }
    }
    if ($kits.Count -gt 0) { return $kits[0] }
    return $null
}

function Resolve-VcVars {
    param([string]$Hint)

    foreach ($c in @($Hint, $env:AF_VCVARS)) {
        if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path }
    }

    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $inst = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
        if ($inst) {
            $p = Join-Path $inst 'VC\Auxiliary\Build\vcvars64.bat'
            if (Test-Path -LiteralPath $p) { return $p }
        }
    }

    foreach ($base in @("${env:ProgramFiles}\Microsoft Visual Studio", "${env:ProgramFiles(x86)}\Microsoft Visual Studio")) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        foreach ($year in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
            foreach ($ed in (Get-ChildItem -LiteralPath $year.FullName -Directory -ErrorAction SilentlyContinue)) {
                $p = Join-Path $ed.FullName 'VC\Auxiliary\Build\vcvars64.bat'
                if (Test-Path -LiteralPath $p) { return $p }
            }
        }
    }
    return $null
}

# 「源码范围」：正式仓库跟踪哪些文件。
# 构建产物、日志、抓包快照、发布包、72MB 内置 BepInEx、缓存一律排除；
# bot\dist 只保留运行必需的 5 个文件；research 只保留代码，不带 meta 转储和编译产物。
function Test-SourcePath {
    param([string]$RelPath)

    $r = $RelPath.Replace('/', '\')
    if ($r -match '(^|\\)(\.tmp|\.nuget|\.dotnet_home|bin|obj|__pycache__)(\\|$)') { return $false }
    if ($r -match '\.pyc$') { return $false }
    if ($r -match '^bot\\stage2[^\\]*(\\|$)' -or $r -match '^bot\\logs(\\|$)') { return $false }
    if ($r -match '^bot\\tools\\python(\\|$)') { return $false }   # 随包 Python（脚本生成，约 13.5MB）
    if ($r -match '^bot\\data\\scoring\\\.backup(\\|$)') { return $false }  # 评分表自动备份
    if ($r -match '^ui\\QtConfigurator\\build[^\\]*\\') { return $false }   # 目录，不能误伤 build.bat
    if ($r -match '^ui\\QtConfigurator\\ui\\QtConfigurator\\build[^\\]*\\') { return $false }
    if ($r -match '^dist(\\|$)' -or $r -match '^third_party\\bepinex(\\|$)') { return $false }
    if ($r -eq '_dsh_list.txt') { return $false }
    if ($r -eq '.bepinex-installed.json') { return $false }   # 本机安装记录（含绝对游戏路径）
    if ($r -match '^mlgg-connect.*\.log$') { return $false }
    if ($r -match '^bot\\dist(\\|$)') {
        if ($r -match '^bot\\dist\\textmap\\') {
            # 文本适配表是发布内容；运行期生成的 textmap_miss.txt 不进仓库
            return ($r -match '\.(json|md)$' -and $r -notmatch '\\textmap_miss\.txt$')
        }
        if ($r -match '^bot\\dist\\catalog\\') {
            # 名称目录（配置器多语言显示）是发布内容
            return ($r -match '\.json$')
        }
        return ($r -match '^bot\\dist\\(MLGG\.AutoFarm\.dll|MoonSharp\.Interpreter\.dll|logic\.lua|rules\.txt|config\.json)$')
    }
    if ($r -match '^research(\\|$)') {
        if ($r -match '^research\\(luacheck\\out|samples)') { return $false }
        if ($r -match '\\meta_[^\\]*$') { return $false }
        return ($r -match '\.(py|lua|ps1|cs|csproj|md|json|jsonl)$' -or
                $r -match '^research\\(mazesim|metainspect|train|luacheck)(\\|$)')
    }
    if ($r -match '\.(bak|old|log|pdb|user|suo)$' -or $r -match '\.bak-' -or $r -match '\.old\d+$') { return $false }
    if ($r -match '_out\.txt$') { return $false }   # 临时输出，例如 ui\QtConfigurator\t_run_out.txt
    if ($r -match '\.local\.(md|html)$') { return $false } # 个人本地笔记/报告（*.local.md / *.local.html），不入库
    if ($r -match '^RELEASE[-_]NOTES-.*\.md$') { return $false } # 发布文案自用（dist\release\*.local.md），不入库
    if ($r -match '(^|\\)Thumbs\.db$|(^|\\)desktop\.ini$') { return $false }
    return $true
}

function Get-RepoSourceFiles {
    param([string]$RepoRoot)

    if (-not $RepoRoot) { throw 'Get-RepoSourceFiles 需要 -RepoRoot' }
    $RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path
    $files = Get-ChildItem -LiteralPath $RepoRoot -Recurse -File -Force -ErrorAction SilentlyContinue
    $files |
        Where-Object { Test-SourcePath ($_.FullName.Substring($RepoRoot.Length + 1)) }
}
