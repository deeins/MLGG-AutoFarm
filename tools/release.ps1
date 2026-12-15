#Requires -Version 5.1
<#
.SYNOPSIS
    一条命令打出可直接发布的 release 包（不含任何源码）。

.DESCRIPTION
    流水线：
      1. 编译 C# 插件（Release，带版本号）
      2. 把 bot/scripts 的 Lua 模块合成 dist/logic.lua（含语法检查）
      3. 编译 Qt 配置器（带图标 + VERSIONINFO，GUI 子系统不弹控制台）
      4. 组装 dist/release/MLGG-AutoFarm-v<版本>/AutoFarm/  （白名单复制，绝不带 .cs/.cpp/log/bak）
      5. 校验（必需文件、无源码泄漏、exe 版本号、子系统）
      6. 打 zip + 生成 SHA256SUMS.txt

    产物：
      dist/release/MLGG-AutoFarm-v0.4.0-win-x64.zip      ← 上传到 GitHub Release
      dist/release/SHA256SUMS.txt
      dist/release/MLGG-AutoFarm-v0.4.0/AutoFarm/        ← 组装好的目录，可先本地试装

.EXAMPLE
    pwsh -File tools/release.ps1
    pwsh -File tools/release.ps1 -Version 0.5.0
    pwsh -File tools/release.ps1 -SkipBuild -SkipZip    # 只用现有产物重新组装
    pwsh -File tools/release.ps1 -QtDir "<Qt 的 msvc2022_64 目录>"
    pwsh -File tools/release.ps1 -GameDir "X:\SteamLibrary\steamapps\common\游戏目录"
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$OutDir,
    # 下面三个留空就自动探测（-QtDir / AF_QT / QTDIR、-VcVars / AF_VCVARS、MLGG_GAME_DIR / Steam 库扫描）
    [string]$QtDir,
    [string]$VcVars,
    [string]$GameDir,
    [switch]$SkipBuild,
    [switch]$SkipZip,
    [switch]$SyncRules,
    [switch]$SkipBepInEx,
    [switch]$DataOnly
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# 仓库根用标记定位（VERSION + bot\），不依赖脚本自己所在的目录层级/名字
$root = Get-RepoRoot -StartPath $PSScriptRoot

function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "   $m" -ForegroundColor DarkGray }
function Good([string]$m) { Write-Host "   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   ! $m" -ForegroundColor Yellow }
function Die([string]$m) {
    Write-Host ''
    Write-Host "发布失败：$m" -ForegroundColor Red
    Write-Host ''
    exit 1
}

# 从已组装好的目录里读出内置 BepInEx 的摘要（没有内置就返回 $null）
function Get-BepInfo([string]$AppDir) {
    $p = Join-Path $AppDir 'bepinex'
    if (-not (Test-Path (Join-Path $p 'winhttp.dll'))) { return $null }
    $f = @(Get-ChildItem -LiteralPath $p -Recurse -File)
    $v = 'unknown'
    $vf = Join-Path $p 'VERSION'
    if (Test-Path $vf) { $v = ([System.IO.File]::ReadAllText($vf)).Trim() }
    return [ordered]@{ version = $v; files = $f.Count; size = ($f | Measure-Object Length -Sum).Sum }
}

# 文本适配表：整个 textmap 目录一起同步（新增/删除 profile 都不会漏）
function Sync-TextMap([string]$DestDist) {
    $src = Join-Path $distDir 'textmap'
    if (-not (Test-Path $src)) {
        Warn '缺少 bot\dist\textmap：发布包将没有可编辑的文本适配表（插件会退回内置兜底）'
        return
    }
    $dst = Join-Path $DestDist 'textmap'
    if (Test-Path $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }
    Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    # 运行期生成的“未命中”清单属于个人环境，不随包发
    $miss = Join-Path $dst 'textmap_miss.txt'
    if (Test-Path $miss) { Remove-Item -LiteralPath $miss -Force }
    $n = @(Get-ChildItem -LiteralPath $dst -File).Count
    Good ("文本适配表 {0} 个文件" -f $n)
}

# 名称目录：配置器按 id 显示多语言商品名；缺了会回落到 config.json 里的中文名
function Sync-Catalog([string]$DestDist) {
    $src = Join-Path $distDir 'catalog'
    if (-not (Test-Path $src)) {
        Warn '缺少 bot\dist\catalog：配置器只能显示中文商品名（功能不受影响）'
        return
    }
    $dst = Join-Path $DestDist 'catalog'
    if (Test-Path $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }
    Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    $n = @(Get-ChildItem -LiteralPath $dst -File).Count
    Good ("名称目录 {0} 个文件" -f $n)
}

# 评分表依赖：随包 Python 运行时 + scoring_api + xlsx 源表 + 导入/导出脚本
function Sync-Scoring([string]$AppDir) {
    $pySrc      = Join-Path $botDir 'tools\python'
    $scoringSrc = Join-Path $botDir 'tools\scoring'
    $dataSrc    = Join-Path $botDir 'data\scoring'
    $toolsDst   = Join-Path $AppDir 'bot\tools'
    New-Item -ItemType Directory -Path $toolsDst -Force | Out-Null

    if (Test-Path $pySrc) {
        $pyDst = Join-Path $toolsDst 'python'
        if (Test-Path $pyDst) { Remove-Item -LiteralPath $pyDst -Recurse -Force }
        Copy-Item -LiteralPath $pySrc -Destination $toolsDst -Recurse -Force
        $mb = ((Get-ChildItem -LiteralPath $pyDst -Recurse -File | Measure-Object Length -Sum).Sum / 1MB)
        Good ("随包 Python 运行时 {0:N1} MB" -f $mb)
    } else {
        Warn 'bot\tools\python 不存在：评分表需要用户自己装 Python'
    }

    if (Test-Path $scoringSrc) {
        $dst = Join-Path $toolsDst 'scoring'
        if (Test-Path $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }
        Copy-Item -LiteralPath $scoringSrc -Destination $toolsDst -Recurse -Force
        Get-ChildItem -LiteralPath $dst -Recurse -Directory -Filter '__pycache__' -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    } else {
        Warn 'bot\tools\scoring 不存在：配置器评分表页无法工作'
    }

    if (Test-Path $dataSrc) {
        $dst = Join-Path $AppDir 'bot\data\scoring'
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item -Path (Join-Path $dataSrc '*.xlsx') -Destination $dst -Force
        Good ("评分表源表 {0} 个 xlsx" -f @(Get-ChildItem -LiteralPath $dst -Filter '*.xlsx').Count)
    } else {
        Warn 'bot\data\scoring 不存在：评分表页没有数据源'
    }

    foreach ($c in @('导入角色评分.cmd', '导入路线评分.cmd', '导入遗物评级.cmd', '导出路线评分.cmd')) {
        $src = Join-Path $botDir "tools\$c"
        if (Test-Path $src) { Copy-Item -LiteralPath $src -Destination $toolsDst -Force }
    }
}

# 默认配置：优先用 packaging/default-config.json（干净的发布默认值），
# 避免把开发者本机在用的 config.json（区域、开关、故事自动等）当成新用户默认。
function Sync-DefaultConfig([string]$DestDist) {
    $packaged = Join-Path $root 'packaging\default-config.json'
    $src = if (Test-Path $packaged) { $packaged } else { Join-Path $distDir 'config.json' }
    if (-not (Test-Path $src)) { Die "找不到默认 config.json（$src）" }
    Copy-Item -LiteralPath $src -Destination (Join-Path $DestDist 'config.json') -Force
    if ($src -eq $packaged) {
        Good '默认配置：packaging/default-config.json'
    } else {
        Warn 'packaging/default-config.json 不存在，默认配置用了 bot\dist\config.json（可能是本机在用的设置）'
    }
}

# 重写 build-info.json（BepInEx 只记摘要，其余逐文件记 sha256）
function Write-BuildInfo([string]$AppDir, $BepInfo) {
    $bepRoot = Join-Path $AppDir 'bepinex'
    $files = Get-ChildItem -LiteralPath $AppDir -Recurse -File |
             Where-Object { $_.FullName -notlike "$bepRoot\*" } |
             ForEach-Object {
        [pscustomobject]@{
            path   = $_.FullName.Substring($AppDir.Length + 1).Replace('\', '/')
            size   = $_.Length
            sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLower()
        }
    }
    $info = [ordered]@{
        name      = 'MLGG AutoFarm'
        version   = $Version
        builtAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
        builtWith = [ordered]@{
            dotnet = (& dotnet --version 2>$null)
            qt     = $QtDir
            vs     = $VcVars
            os     = [System.Environment]::OSVersion.VersionString
        }
        files     = $files
    }
    if ($BepInfo) { $info['bepinex'] = $BepInfo }
    [System.IO.File]::WriteAllText((Join-Path $AppDir 'build-info.json'), ($info | ConvertTo-Json -Depth 5),
        (New-Object System.Text.UTF8Encoding($false)))
    return $files.Count
}

# 打 zip（条目分隔符必须是 /，并校验顶层目录）。顶层即 AutoFarm/，解压到游戏根目录可直接用。
function New-ReleaseZip([string]$Stage, [string]$ZipPath, [string]$ZipName) {
    if (Test-Path $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
    # ZipArchive/ZipArchiveMode 在 System.IO.Compression，ZipFile 在 .FileSystem（.NET Framework 拆成两个程序集）
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # 不用 ZipFile.CreateFromDirectory：在 Windows 上它写出的条目分隔符是反斜杠，
    # 严格的解压工具会把 "AutoFarm\bot\dist\x.dll" 当成一个文件名。这里手动按 / 写入。
    $zip = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $all = @(Get-ChildItem -LiteralPath $Stage -Recurse -File)
        $i = 0
        foreach ($f in $all) {
            $i++
            if ($i % 20 -eq 0) { Write-Progress -Activity '压缩' -Status "$i / $($all.Count)" -PercentComplete (100 * $i / $all.Count) }
            $rel = $f.FullName.Substring($Stage.Length + 1).Replace('\', '/')
            $entry = $zip.CreateEntry($rel, [System.IO.Compression.CompressionLevel]::Optimal)
            $es = $entry.Open()
            try {
                $fs = [System.IO.File]::OpenRead($f.FullName)
                try { $fs.CopyTo($es) } finally { $fs.Dispose() }
            } finally { $es.Dispose() }
        }
    } finally { $zip.Dispose(); Write-Progress -Activity '压缩' -Completed }

    $zr = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $names = @($zr.Entries | ForEach-Object { $_.FullName })
        $badSep = @($names | Where-Object { $_ -match '\\' })
        if ($badSep.Count -gt 0) { Die ("压缩包里有 $($badSep.Count) 个条目用了反斜杠，例如 " + $badSep[0]) }
        $roots = @($names | ForEach-Object { ($_ -split '/')[0] } | Sort-Object -Unique)
        if ($roots.Count -ne 1 -or $roots[0] -ne 'AutoFarm') {
            Die ('压缩包顶层应该只有 AutoFarm/，实际：' + ($roots -join ', '))
        }
        Good ("{0} 个条目，顶层 AutoFarm/" -f $names.Count)
    } finally { $zr.Dispose() }

    $hash = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLower()
    "$hash  $ZipName" | Set-Content -LiteralPath (Join-Path (Split-Path -Parent $ZipPath) 'SHA256SUMS.txt') -Encoding ASCII
    Good ("{0}  {1:N1} MB" -f $ZipName, ((Get-Item $ZipPath).Length / 1MB))
    Info "SHA256  $hash"
}

# 复制 .ps1 并把编码转成 UTF-8 BOM（Windows PowerShell 5.1 读无 BOM 的 UTF-8 会乱码）
function Copy-TextWithBom([string]$src, [string]$dst) {
    $text = [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($dst, $text, (New-Object System.Text.UTF8Encoding($true)))
}

# 把模块化 Lua 源码和合成工具一起放进发布目录（发布之后仍能按模块调脚本）
function Sync-ScriptTree([string]$AppDir) {
    $src = Join-Path $botDir 'scripts'
    $dst = Join-Path $AppDir 'bot\scripts'
    if (-not (Test-Path (Join-Path $src 'build_order.txt'))) { Die '缺少 bot\scripts\build_order.txt' }
    if (Test-Path $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }

    # 只带 .lua/.txt/.md，且排除 *.bak-* 之类的备份（开发目录里常有）
    $copied = 0
    foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File |
                    Where-Object { $_.Extension -in @('.lua', '.txt', '.md') -and $_.Name -notmatch '\.bak' })) {
        $relPath = $f.FullName.Substring($src.Length + 1)
        $dstFile = Join-Path $dst $relPath
        New-Item -ItemType Directory -Path (Split-Path -Parent $dstFile) -Force | Out-Null
        Copy-Item -LiteralPath $f.FullName -Destination $dstFile -Force
        $copied++
    }
    Info ("脚本文件 {0} 个（.lua/.txt/.md，已排除备份）" -f $copied)

    New-Item -ItemType Directory -Path (Join-Path $AppDir 'bot\tools') -Force | Out-Null
    Copy-TextWithBom (Join-Path $botDir 'tools\sync_scripts.ps1') (Join-Path $AppDir 'bot\tools\sync_scripts.ps1')

    # 返回 build_order.txt 里的模块清单，给校验用
    return @(Get-Content (Join-Path $src 'build_order.txt') -Encoding UTF8 |
             ForEach-Object { $_.Trim() } |
             Where-Object { $_ -and -not $_.StartsWith('#') })
}

# 校验 dist\logic.lua 确实由这批模块合成，防止发出一个和源码对不上的旧脚本
function Test-ScriptMerge([string]$AppDir, [string[]]$Modules) {
    $logicPath = Join-Path $AppDir 'bot\dist\logic.lua'
    if (-not (Test-Path $logicPath)) { Die "缺少 $logicPath" }
    $text = [System.IO.File]::ReadAllText($logicPath, [System.Text.Encoding]::UTF8)
    $missing = @($Modules | Where-Object { -not $text.Contains("-- ===== $_ =====") })
    if ($missing.Count -gt 0) {
        Die ('dist\logic.lua 和模块源码对不上，缺：' + ($missing -join ', ') + '。先跑 bot\tools\sync_scripts.ps1。')
    }
    if (-not $text.Contains('function run(')) { Die 'dist\logic.lua 里没有 run()，合成结果可疑' }
    Good ("logic.lua 包含全部 {0} 个模块" -f $Modules.Count)
}

# ---------------------------------------------------------------- 参数与版本
if (-not $Version) {
    $vf = Join-Path $root 'VERSION'
    if (-not (Test-Path $vf)) { Die '缺少 VERSION 文件，或用 -Version 指定版本号' }
    $Version = ([System.IO.File]::ReadAllText($vf)).Trim()
}
if ($Version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.\-]+)?$') {
    Die "版本号格式不对：'$Version'（应类似 0.4.0 / 0.5.0-beta）"
}
if (-not $OutDir) { $OutDir = Join-Path $root 'dist\release' }
$OutDir = [System.IO.Path]::GetFullPath($OutDir)

$name    = "MLGG-AutoFarm-v$Version"
$stage   = Join-Path $OutDir $name
$app     = Join-Path $stage 'AutoFarm'
$zipName = "$name-win-x64.zip"
$zipPath = Join-Path $OutDir $zipName

$botDir   = Join-Path $root 'bot'
$distDir  = Join-Path $botDir 'dist'
$stage2   = Join-Path $botDir 'stage2'
$qtProj   = Join-Path $root 'ui\QtConfigurator'
$qtBuild  = Join-Path $qtProj 'build_rel'
$packDir  = Join-Path $root 'packaging'

# 数值版本号（AssemblyVersion / FILEVERSION 都是 4 段）
$numeric = ($Version -split '-')[0]
$parts = @($numeric -split '\.')
while ($parts.Count -lt 4) { $parts += '0' }
$quad = ($parts[0..3] | ForEach-Object { [int]$_ }) -join '.'

Write-Host "MLGG AutoFarm $Version  ->  $OutDir" -ForegroundColor Magenta

# ---------------------------------------------------------------- 1. C# 插件
if ($DataOnly) {
    Step '1/6 跳过编译（-DataOnly 只刷数据）'
} elseif (-not $SkipBuild) {
    Step '1/6 编译 C# 插件'
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { Die '找不到 dotnet CLI' }
    if ($GameDir) {
        try { $GameDir = Resolve-ExplicitGameDir -Path $GameDir -Who 'release' }
        catch { Die $_.Exception.Message }
    } else {
        $GameDir = Resolve-GameDir -RepoRoot $root
    }
    if (-not $GameDir) {
        Die '找不到游戏目录（编译插件要引用游戏里的 BepInEx/Interop 程序集）。用 -GameDir 指定，或设置环境变量 MLGG_GAME_DIR。'
    }
    Good "游戏目录：$GameDir"

    $csproj = Join-Path $botDir 'AutoFarm\AutoFarm.csproj'
    foreach ($d in @('.dotnet_home', '.nuget', '.tmp')) {
        $p = Join-Path $root $d
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    $env:DOTNET_CLI_HOME = Join-Path $root '.dotnet_home'
    $env:NUGET_PACKAGES  = Join-Path $root '.nuget'
    $env:TMP             = Join-Path $root '.tmp'
    $env:TEMP            = $env:TMP
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'

    # GenerateAssemblyInfo=true 让 -p:Version 真正写进 DLL 的程序集属性
    # BuildVersion.cs 是 BepInPlugin / 日志用的版本号，构建前临时改写、构建后还原，
    # 保证 DLL 里自报的版本和 VERSION 一致（否则会一直显示旧版本）。
    $bvPath = Join-Path (Split-Path -Parent $csproj) 'src\BuildVersion.cs'
    $bvRaw = $null
    if (Test-Path $bvPath) {
        $bvRaw = [System.IO.File]::ReadAllBytes($bvPath)
        $bvText = [System.Text.Encoding]::UTF8.GetString($bvRaw)
        $bvPatched = [regex]::Replace($bvText, 'Value\s*=\s*"[^"]*"', ('Value = "' + $Version + '"'))
        [System.IO.File]::WriteAllBytes($bvPath, (New-Object System.Text.UTF8Encoding($false)).GetBytes($bvPatched))
    }
    try {
        & dotnet build $csproj -c Release -o $stage2 --nologo -v:m `
            -p:GenerateAssemblyInfo=true -p:Version=$Version `
            -p:AssemblyVersion=$quad -p:FileVersion=$quad -p:GameDir=$GameDir
        if ($LASTEXITCODE -ne 0) { Die "dotnet build 失败（退出码 $LASTEXITCODE）" }
    } finally {
        if ($bvRaw) { [System.IO.File]::WriteAllBytes($bvPath, $bvRaw) }
    }

    $dll = Join-Path $stage2 'MLGG.AutoFarm.dll'
    if (-not (Test-Path $dll)) { Die "没有生成 $dll" }
    Good ("MLGG.AutoFarm.dll  {0:N0} 字节  v{1}" -f (Get-Item $dll).Length, $Version)
} else {
    Step '1/6 跳过编译（-SkipBuild）'
    if (-not (Test-Path (Join-Path $stage2 'MLGG.AutoFarm.dll'))) { Die 'bot\stage2 里没有 DLL，不能跳过编译' }
}

# ---------------------------------------------------------------- 2. 合成 Lua
Step '2/6 合成 Lua（bot/scripts -> bot/dist/logic.lua）'
$syncStart = Get-Date
if (-not $SkipBuild -or $DataOnly) {
    $sync = Join-Path $botDir 'tools\sync_scripts.ps1'
    & $sync
}
$logic = Join-Path $distDir 'logic.lua'
if (-not (Test-Path $logic)) { Die '缺少 dist\logic.lua' }
if ((Get-Item $logic).Length -lt 10KB) { Die 'dist\logic.lua 太小，可能没有合成成功' }
if ((-not $SkipBuild -or $DataOnly) -and (Get-Item $logic).LastWriteTime -lt $syncStart) {
    Die 'dist\logic.lua 没有更新（sync_scripts.ps1 里可能有语法错误，看上面的输出）'
}
Good ("logic.lua  {0:N0} 字节" -f (Get-Item $logic).Length)

# 规则文件：tool\rules.txt 是源，bot\dist\rules.txt 是部署副本，两边经常只改一边
$rulesRoot = Join-Path $root 'rules.txt'
$rulesDist = Join-Path $distDir 'rules.txt'
if ($SyncRules) { & (Join-Path $botDir 'tools\sync_rules.ps1') }
if ((Test-Path $rulesRoot) -and (Test-Path $rulesDist) -and
    ((Get-FileHash -LiteralPath $rulesRoot).Hash -ne (Get-FileHash -LiteralPath $rulesDist).Hash)) {
    Warn 'tool\rules.txt 与 bot\dist\rules.txt 不一致：本次发布用 dist（游戏里正在跑的那份）。'
    Warn '想以 tool\rules.txt 为准，先跑 bot\tools\sync_rules.ps1，或打包时加 -SyncRules。'
}

# ---------------------------------------------------------------- data-only
# 打包之后继续调脚本：只把 logic.lua / rules.txt / config.json 推到已有的发布目录，
# 不重编、不重拷 72MB 的 BepInEx，可选重新压缩。
if ($DataOnly) {
    Step 'data-only：只刷新发布目录里的脚本 / 规则 / 配置'
    if (-not (Test-Path $app)) { Die "发布目录不存在：$app（先完整跑一次 tools\release.ps1）" }
    $rd = Join-Path $app 'bot\dist'
    if (-not (Test-Path $rd)) { Die "发布目录里没有 bot\dist：$rd" }

    foreach ($f in @('logic.lua', 'rules.txt')) {
        $dst = Join-Path $rd $f
        Copy-Item -LiteralPath (Join-Path $distDir $f) -Destination $dst -Force
        Good ("{0,-11} -> {1:N0} 字节" -f $f, (Get-Item $dst).Length)
    }
    Sync-DefaultConfig $rd
    Sync-TextMap $rd
    Sync-Catalog $rd

    # 模块源码也要一起刷新，否则包里的 scripts\ 会和合成出来的 logic.lua 对不上
    $scriptModules = Sync-ScriptTree $app
    Good ("脚本模块 {0} 个已同步" -f $scriptModules.Count)
    Test-ScriptMerge $app $scriptModules
    Sync-Scoring $app

    $bepInfo = Get-BepInfo $app
    $n = Write-BuildInfo $app $bepInfo
    Info ("build-info.json 已刷新（{0} 个文件）" -f $n)

    if ($SkipZip) {
        Step '跳过压缩（-SkipZip）'
    } else {
        Step '重新压缩 + 校验和'
        New-ReleaseZip -Stage $stage -ZipPath $zipPath -ZipName $zipName
    }

    Write-Host ''
    Write-Host '------------------------- data-only 完成 -------------------------' -ForegroundColor Green
    Write-Host "  目录   $stage"
    Write-Host "  数据   logic.lua / rules.txt / config.json 已更新"
    Write-Host ("  脚本   bot\scripts 模块源码已同步（{0} 个模块）" -f $scriptModules.Count)
    if (-not $SkipZip) { Write-Host "  压缩包 $zipPath" }
    if ($bepInfo) { Write-Host ("  内置   BepInEx {0}（未动）" -f $bepInfo.version) -ForegroundColor DarkGray }
    Write-Host ''
    Write-Host '  如果游戏现在装的就是这个发布包：logic.lua 改完 1 秒内热加载，规则/配置同理。' -ForegroundColor DarkGray
    Write-Host '  如果游戏还连着开发目录，用 tools\switch_plugin.ps1 -Mode release 切过去才生效。' -ForegroundColor DarkGray
    return
}

# ---------------------------------------------------------------- 3. Qt 配置器
# （-DataOnly 在上面已经 return，走不到这里）
Step '3/6 编译 Qt 配置器（图标 + 版本资源）'
if (-not $SkipBuild) {
    $QtDir = Resolve-QtDir $QtDir
    if (-not $QtDir) { Die '找不到 Qt6 msvc2022_64（需要 bin\moc.exe）。用 -QtDir 指定，或设置环境变量 AF_QT / QTDIR。' }
    $VcVars = Resolve-VcVars $VcVars
    if (-not $VcVars) { Die '找不到 Visual Studio 2022 的 vcvars64.bat。用 -VcVars 指定，或设置环境变量 AF_VCVARS。' }
    Good "Qt：$QtDir"
    Info "MSVC：$VcVars"

    $env:AF_QT     = $QtDir
    $env:AF_VCVARS = $VcVars
    Push-Location $qtProj
    try {
        $log = & cmd.exe /c "build.bat build_rel $Version 2>&1"
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        $log | Select-Object -Last 20 | ForEach-Object { Write-Host "   $_" -ForegroundColor Red }
        Die "配置器编译失败（退出码 $code），详见 ui\QtConfigurator\build_rel\cl.log"
    }
} else {
    if (-not (Test-Path (Join-Path $qtBuild 'AutoFarmConfigurator.exe'))) { Die 'ui\QtConfigurator\build_rel 里没有 exe，不能跳过编译' }
}
$qtExe = Join-Path $qtBuild 'AutoFarmConfigurator.exe'
$vi = (Get-Item $qtExe).VersionInfo
if ($vi.FileVersion -ne $Version) {
    Warn "exe 版本信息是 '$($vi.FileVersion)'，与 $Version 不一致（可能是 -SkipBuild 用了旧产物）"
} else {
    Good "AutoFarmConfigurator.exe  v$($vi.FileVersion)  $($vi.FileDescription)"
}

# ---------------------------------------------------------------- 4. 组装
Step '4/6 组装 release 目录'
if (Test-Path $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Path $app -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $app 'bot\dist') -Force | Out-Null

# 4.1 配置器本体 + Qt 运行库 + app-local VC++ 运行库（build.bat 会把它们一起放在 build_rel 根目录）
Copy-Item -LiteralPath $qtExe -Destination $app -Force
foreach ($dll in (Get-ChildItem -LiteralPath $qtBuild -Filter *.dll -ErrorAction SilentlyContinue)) {
    Copy-Item -LiteralPath $dll.FullName -Destination $app -Force
}
foreach ($must in @('Qt6Core.dll', 'Qt6Gui.dll', 'Qt6Widgets.dll')) {
    if (-not (Test-Path (Join-Path $app $must))) { Warn "缺少 $must（检查 windeployqt / 回退复制是否成功）" }
}
if (-not (Test-Path (Join-Path $app 'vcruntime140.dll'))) {
    Warn '缺少 vcruntime140.dll：没装 VC++ 运行库的玩家会打不开配置器（检查 build.bat 的 VC runtime 步骤）'
} else {
    Good 'VC++ 运行库已随包（app-local）'
}
foreach ($sub in @('platforms', 'styles')) {
    $srcSub = Join-Path $qtBuild $sub
    if (Test-Path $srcSub) { Copy-Item -LiteralPath $srcSub -Destination $app -Recurse -Force }
}
if (-not (Test-Path (Join-Path $app 'platforms\qwindows.dll'))) { Die '缺少 platforms\qwindows.dll，配置器在别的机器上会启动失败' }

# 4.2 插件运行数据（只复制运行必需的 5 个文件）
$rd = Join-Path $app 'bot\dist'
Copy-Item -LiteralPath (Join-Path $stage2 'MLGG.AutoFarm.dll') -Destination $rd -Force
$ms = Join-Path $stage2 'MoonSharp.Interpreter.dll'
if (-not (Test-Path $ms)) { $ms = Join-Path $distDir 'MoonSharp.Interpreter.dll' }
if (-not (Test-Path $ms)) { Die '找不到 MoonSharp.Interpreter.dll' }
Copy-Item -LiteralPath $ms -Destination $rd -Force
foreach ($f in @('logic.lua', 'rules.txt')) {
    Copy-Item -LiteralPath (Join-Path $distDir $f) -Destination $rd -Force
}
Sync-DefaultConfig $rd
Sync-TextMap $rd
Sync-Catalog $rd

# 4.2b 模块化 Lua 源码 + 合成工具：发布之后仍能按模块调脚本
$scriptModules = Sync-ScriptTree $app
Good ("脚本模块 {0} 个 + build_order.txt 已随包" -f $scriptModules.Count)
Test-ScriptMerge $app $scriptModules
Sync-Scoring $app

# 4.3 内置 BepInEx（没有装过 BepInEx 的玩家直接能用）
$bepInfo = $null
if (-not $SkipBepInEx) {
    $bepSrc = Join-Path $root 'third_party\bepinex'
    if (-not (Test-Path (Join-Path $bepSrc 'winhttp.dll'))) {
        Die 'third_party\bepinex 不存在或不完整。先跑 tools\make_bepinex_bundle.ps1；只想打轻量包就加 -SkipBepInEx。'
    }
    Copy-Item -LiteralPath $bepSrc -Destination (Join-Path $app 'bepinex') -Recurse -Force
    $bepInfo = Get-BepInfo $app
    Good ("内置 BepInEx {0}：{1:N0} 个文件，{2:N1} MB" -f $bepInfo.version, $bepInfo.files, ($bepInfo.size / 1MB))
    if (-not (Test-Path (Join-Path $app 'bepinex\LICENSE'))) {
        Warn '内置 BepInEx 缺少 LICENSE（LGPL-2.1 要求随附），见 third_party\LGPL-2.1.txt'
    }
}

# 4.4 安装/更新脚本 + 文档（.ps1 统一转成 UTF-8 BOM，Windows PowerShell 5.1 才不会乱码）
foreach ($f in @('install.ps1', 'uninstall.ps1', 'update.ps1')) {
    Copy-TextWithBom (Join-Path $packDir $f) (Join-Path $app $f)
}
foreach ($f in @('install.bat', 'uninstall.bat', 'update.bat')) {
    Copy-Item -LiteralPath (Join-Path $packDir $f) -Destination $app -Force
}

$readme = [System.IO.File]::ReadAllText((Join-Path $packDir 'README.txt'), [System.Text.Encoding]::UTF8)
if ($bepInfo) {
    $bepNote = "安装包已经内置了 BepInEx 6 IL2CPP (x64)（BepInEx $($bepInfo.version)），不用另外下载。"
} else {
    $bepNote = "本包不含 BepInEx。请先下载 BepInEx 6 IL2CPP (x64) 解压到游戏根目录（bep_win_x64_*.zip），再运行 install.bat。"
}
$readme = $readme.Replace('{{BEPINEX_NOTE}}', $bepNote)
$readme = $readme.Replace('{{VERSION}}', $Version)
$readme = $readme.Replace('{{DATE}}', (Get-Date -Format 'yyyy-MM-dd'))
$readme = $readme.Replace('{{ZIP}}', $zipName)
[System.IO.File]::WriteAllText((Join-Path $app 'README.txt'), $readme, (New-Object System.Text.UTF8Encoding($true)))

foreach ($f in @('CHANGELOG.md', 'LICENSE')) {
    $p = Join-Path $root $f
    if (Test-Path $p) { Copy-Item -LiteralPath $p -Destination $app -Force }
}

# 4.5 构建信息（用户反馈问题时可以附上；内置 BepInEx 只记摘要，不列 200+ 个文件）
$n = Write-BuildInfo $app $bepInfo
Info ("已复制 {0} 个文件" -f $n)

# ---------------------------------------------------------------- 5. 校验
Step '5/6 校验'
$required = @(
    'AutoFarmConfigurator.exe',
    'platforms\qwindows.dll',
    'bot\dist\MLGG.AutoFarm.dll',
    'bot\dist\MoonSharp.Interpreter.dll',
    'bot\dist\logic.lua',
    'bot\dist\rules.txt',
    'bot\dist\config.json',
    'bot\dist\textmap\official-cn.json',
    'bot\dist\textmap\jp.json',
    'bot\dist\textmap\fan-cn.json',
    'bot\dist\textmap\custom.json',
    'bot\dist\catalog\shop_catalog.json',
    'bot\scripts\build_order.txt',
    'bot\scripts\logic.lua',
    'bot\tools\sync_scripts.ps1',
    'bot\tools\scoring\scoring_api.py',
    'bot\tools\python\python.exe',
    'bot\data\scoring\relics.xlsx',
    'install.bat', 'install.ps1', 'uninstall.bat', 'uninstall.ps1',
    'update.bat', 'update.ps1', 'README.txt'
)
$missing = @($required | Where-Object { -not (Test-Path (Join-Path $app $_)) })
if ($missing.Count -gt 0) { Die ("缺少文件: " + ($missing -join ', ')) }
Good '必需文件齐全'

if (-not $SkipBepInEx) {
    foreach ($f in @('bepinex\winhttp.dll', 'bepinex\BepInEx\core\BepInEx.Core.dll', 'bepinex\dotnet\hostpolicy.dll')) {
        if (-not (Test-Path (Join-Path $app $f))) { Die "内置 BepInEx 不完整：缺 $f" }
    }
    Good '内置 BepInEx 完整（winhttp.dll + core + dotnet 运行时）'
}

# 源码 / 中间产物泄漏检查
$leak = Get-ChildItem -LiteralPath $stage -Recurse -File | Where-Object {
    $_.Extension -in @('.cs', '.cpp', '.c', '.h', '.hpp', '.obj', '.res', '.lib', '.pdb', '.exp', '.ilk', '.bak', '.log', '.qrc', '.rc', '.sln', '.csproj') -or
    $_.Name -like '*.old*' -or
    $_.Name -match '\.bak-'
}
if ($leak) {
    $leak | ForEach-Object { Warn "不该出现的文件：$($_.FullName.Substring($stage.Length + 1))" }
    Die 'release 目录里混进了源码/中间产物'
}
Good '没有源码、编译中间产物或日志残留'

# 配置 JSON 合法性（打包前抓一次损坏的配置）
try {
    $cfgText = [System.IO.File]::ReadAllText((Join-Path $rd 'config.json'), [System.Text.Encoding]::UTF8)
    $null = $cfgText | ConvertFrom-Json
    Good 'config.json 是合法 JSON'
} catch {
    Die "bot\dist\config.json 不是合法 JSON：$($_.Exception.Message)"
}

# exe 子系统必须是 GUI(2)，否则双击会弹黑色控制台
$exePath = Join-Path $app 'AutoFarmConfigurator.exe'
$fs = [System.IO.File]::OpenRead($exePath)
try {
    $br = New-Object System.IO.BinaryReader($fs)
    $fs.Position = 0x3C
    $peOff = $br.ReadInt32()
    $fs.Position = $peOff + 0x5C
    $subsystem = $br.ReadInt16()
} finally { $br.Close(); $fs.Close() }
if ($subsystem -ne 2) { Die "exe 子系统是 $subsystem（应为 2=WINDOWS），双击会多一个控制台窗口" }
Good 'exe 为 GUI 子系统（不会弹控制台）'

# ---------------------------------------------------------------- 6. 打包
if ($SkipZip) {
    Step '6/6 跳过压缩（-SkipZip）'
} else {
    Step '6/6 压缩 + 校验和'
    New-ReleaseZip -Stage $stage -ZipPath $zipPath -ZipName $zipName
}

# ---------------------------------------------------------------- 汇总
Write-Host ''
Write-Host '------------------------------ 完成 ------------------------------' -ForegroundColor Green
Write-Host "  目录   $stage"
if (-not $SkipZip) { Write-Host "  压缩包 $zipPath" ; Write-Host "  校验和 $(Join-Path $OutDir 'SHA256SUMS.txt')" }
$stageSize = (Get-ChildItem -LiteralPath $stage -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("  大小   目录 {0:N1} MB" -f ($stageSize / 1MB))
if ($scriptModules) {
    Write-Host ("  脚本   模块源码 {0} 个 + build_order.txt + sync_scripts.ps1" -f $scriptModules.Count) -ForegroundColor DarkGray
}
if ($bepInfo) {
    Write-Host ("  内置   BepInEx {0}（未装过的玩家可一键装）" -f $bepInfo.version) -ForegroundColor DarkGray
} else {
    Write-Host '  内置   无 BepInEx（轻量包，要求玩家自备）' -ForegroundColor DarkGray
}
Write-Host ''
Write-Host '  上传 GitHub Release 时附上 zip + SHA256SUMS.txt 即可；' -ForegroundColor DarkGray
Write-Host '  想先本地试装：把 AutoFarm 文件夹拷到游戏根目录，双击 install.bat。' -ForegroundColor DarkGray
