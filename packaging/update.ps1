#Requires -Version 5.1
<#
    更新 MLGG AutoFarm：
      GitHub Release 检查版本 → 下载 → sha256 校验 → 解包 → 逐文件三方比对 →
      保留用户配置、同步新版本文件 → 原子替换（保留上一版，可回滚）。

    用法（在 AutoFarm 目录里）：
      update.bat                    检查并应用
      update.bat -Check             只看有没有新版
      update.bat -FromZip <zip>     用本地包（离线 / 镜像下载后）
      update.bat -FromZip <zip> -SumsFile <SHA256SUMS.txt>   离线校验完整性
      update.bat -AppDir <dir>      测试接口：对指定副本执行（不传=脚本所在目录）
      update.bat -WhatIf            只打印计划，不写盘
      update.bat -Force             同版本也重装（修复被杀软删掉的文件）
      update.bat -Rollback          回滚到上一版
      update.bat -Prerelease        允许预发布版（等同 -Channel beta）
      update.bat -Channel beta      通道：stable（默认，只要正式版）/ beta（含预发布版）
      update.bat -WaitPid <pid>     先等这个进程退出（配置器拉起更新器时用）
      update.bat -Json              输出 JSON 事件（给配置器解析）
      update.bat -ResultFile <path> 把 -Check 的结果另写一份 JSON 文件
      update.bat -KeepOld           保留所有历史版本（默认只留最近一版）

    用户文件策略：
      bot\dist\config.json            保留（新版本字段由配置器补默认）
      bot\dist\rules.txt              保留；新版本规则另存 rules.txt.new
      bot\dist\textmap\custom.json    保留
      bot\data\scoring\*.xlsx         保留；新版本表另存 *.new.xlsx
      .bepinex-installed.json、ui-language.txt、日志/状态/.bak 一律不动

    退出码：0 成功/已最新、10 游戏运行中、11 配置器运行中、12 磁盘不足、
            13 不是 AutoFarm 目录、20 无法查询 Release、21 下载失败、
            22 校验失败、23 解包失败、24 计划异常、25 交换失败、26 文件被占用。
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [string]$FromZip,
    [string]$SumsFile,   # 本地 SHA256SUMS.txt（配合 -FromZip 做离线校验/测试）
    [string]$AppDir,     # 测试接口：对指定的 AutoFarm 副本执行（不传 = 脚本所在目录）
    [switch]$Prerelease,
    [ValidateSet('stable', 'beta')][string]$Channel = 'stable',
    [int]$WaitPid = 0,
    [switch]$Json,
    [switch]$NoCache,
    [string]$ResultFile,
    [switch]$Force,
    [switch]$Rollback,
    [switch]$WhatIf,
    [switch]$KeepOld
)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
# 更新会改自己所在目录的名字：CWD 必须在外面，否则 rename 会被占用。
try { Set-Location $env:TEMP } catch { }
if ($Prerelease) { $Channel = 'beta' }

# 配置器拉起更新器后会立刻退出：先等它真正退出，避免预检把“配置器在运行”当成失败。
if ($WaitPid -gt 0) {
    for ($i = 0; $i -lt 120; $i++) {
        $alive = $false
        try { $alive = [bool](Get-Process -Id $WaitPid -ErrorAction Stop) } catch { $alive = $false }
        if (-not $alive) { break }
        Start-Sleep -Milliseconds 250
    }
}

# 配置器按 UTF-8 读；5.1 的 stdout 默认按控制台代码页，中文路径会变 '?'。
if ($Json) {
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $OutputEncoding = [Console]::OutputEncoding
    } catch { }
}

$script:Repo = 'deeins/MLGG-AutoFarm'
$script:Api  = "https://api.github.com/repos/$($script:Repo)/releases"
$script:UserAgent = 'MLGG-AutoFarm-Update/1.0'

# 开发布局：脚本在 packaging\，AutoFarm 根在上一级；发布布局：脚本就在根部。
$scriptAppDir = $PSScriptRoot
if (-not (Test-Path (Join-Path $scriptAppDir 'bot\dist')) -and
    (Test-Path (Join-Path $scriptAppDir '..\bot\dist'))) {
    $scriptAppDir = (Resolve-Path (Join-Path $scriptAppDir '..')).Path
}
$scriptAppDir = (Resolve-Path -LiteralPath $scriptAppDir).Path
if ($AppDir) {
    if (-not (Test-Path -LiteralPath $AppDir)) { Write-Host "找不到 -AppDir：$AppDir" -ForegroundColor Red; exit 13 }
    $appDir = (Resolve-Path -LiteralPath $AppDir).Path
} else {
    $appDir = $scriptAppDir
}
# 沙箱模式（-AppDir 指向别的目录）：跳过游戏/配置器检查，方便发布前测试。
$sandbox = ($appDir -ine $scriptAppDir)
$logFile = Join-Path $appDir 'update.log'
$marker  = Join-Path $appDir '.bepinex-installed.json'
$stateDir = Join-Path $appDir '.update'
$statePath = Join-Path $stateDir 'state.json'

function Write-Log([string]$m) {
    try { Add-Content -LiteralPath $logFile -Value ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8 } catch { }
}
function Info([string]$m) { Write-Host $m; Write-Log $m }
function Good([string]$m) { Write-Host $m -ForegroundColor Green; Write-Log $m }
function Warn([string]$m) { Write-Host $m -ForegroundColor Yellow; Write-Log ('WARN ' + $m) }
function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan; Write-Log ('== ' + $m) }
function Emit([object]$obj) {
    if (-not $Json) { return }
    Write-Output ($obj | ConvertTo-Json -Compress -Depth 8)
}
function Write-Result($obj) {
    if ($Json) { Emit $obj }
    if ($ResultFile) {
        try {
            [System.IO.File]::WriteAllText($ResultFile, ($obj | ConvertTo-Json -Depth 8),
                (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            Warn ("无法写结果文件：{0}（{1}）" -f $ResultFile, $_.Exception.Message)
        }
    }
}
function Die([string]$m, [int]$code = 1) {
    if ($ResultFile) {
        try {
            [System.IO.File]::WriteAllText($ResultFile,
                ([ordered]@{ ok = $false; error = $m; code = $code } | ConvertTo-Json -Depth 4),
                (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }
    Emit @{ type = 'error'; code = $code; message = $m }
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Log ('ERROR ' + $m)
    Write-Host ''
    exit $code
}

function Get-Sha256([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
}

# 读 sha256sum 格式的清单：`<64 hex>  <文件名>`（文件名前的 * 可选）
function Get-SumsHash([string]$sumsPath, [string]$fileName) {
    if (-not (Test-Path -LiteralPath $sumsPath)) { return $null }
    foreach ($line in [System.IO.File]::ReadAllLines($sumsPath)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $m = [regex]::Match($t, '^([0-9a-fA-F]{64})\s+\*?(.+)$')
        if (-not $m.Success) { continue }
        $name = $m.Groups[2].Value.Trim()
        $name = $name -replace '^\./', ''
        if ($name -ieq $fileName) { return $m.Groups[1].Value.ToLower() }
    }
    return $null
}

function Read-BuildInfo([string]$root) {
    $p = Join-Path $root 'build-info.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return ([System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) }
    catch { return $null }
}

function Get-Manifest($bi) {
    $m = @{}
    if (-not $bi -or -not $bi.files) { return $m }
    foreach ($f in @($bi.files)) {
        if (-not $f -or -not $f.path) { continue }
        $rel = ([string]$f.path).Replace('\', '/').TrimStart('/')
        $m[$rel] = ([string]$f.sha256).ToLower()
    }
    return $m
}

# SemVer 比较：0.5.0-rc.1 < 0.5.0-rc.2 < 0.5.0；0.5.0-rc.1 > 0.4.9；构建元数据(+...)忽略。
function Split-SemVer([string]$v) {
    $s = ([string]$v).Trim() -replace '^[vV]', ''
    $plus = $s.IndexOf('+')
    if ($plus -ge 0) { $s = $s.Substring(0, $plus) }
    $pre = ''
    $dash = $s.IndexOf('-')
    if ($dash -ge 0) { $pre = $s.Substring($dash + 1); $s = $s.Substring(0, $dash) }
    $core = @()
    foreach ($part in ($s -split '\.')) {
        $n = 0
        if ([int]::TryParse($part, [ref]$n)) { $core += $n } else { $core += 0 }
    }
    while ($core.Count -lt 3) { $core += 0 }
    return [pscustomobject]@{ core = $core; pre = $pre }
}

function Compare-Version([string]$a, [string]$b) {
    $x = Split-SemVer $a
    $y = Split-SemVer $b
    $n = [Math]::Max($x.core.Count, $y.core.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $xn = if ($i -lt $x.core.Count) { $x.core[$i] } else { 0 }
        $yn = if ($i -lt $y.core.Count) { $y.core[$i] } else { 0 }
        if ($xn -lt $yn) { return -1 }
        if ($xn -gt $yn) { return 1 }
    }
    if ($x.pre -eq $y.pre) { return 0 }
    if ($x.pre -eq '') { return 1 }    # 正式版 > 同号预发布
    if ($y.pre -eq '') { return -1 }
    $xa = @($x.pre -split '\.')
    $ya = @($y.pre -split '\.')
    $m = [Math]::Min($xa.Count, $ya.Count)
    for ($i = 0; $i -lt $m; $i++) {
        $p = $xa[$i]; $q = $ya[$i]
        $pi = 0; $qi = 0
        $pNum = [int]::TryParse($p, [ref]$pi)
        $qNum = [int]::TryParse($q, [ref]$qi)
        if ($pNum -and $qNum) {
            if ($pi -lt $qi) { return -1 }
            if ($pi -gt $qi) { return 1 }
        } elseif ($pNum) {
            return -1                    # 数字标识符 < 字母标识符
        } elseif ($qNum) {
            return 1
        } else {
            $c = [string]::CompareOrdinal($p, $q)
            if ($c -lt 0) { return -1 }
            if ($c -gt 0) { return 1 }
        }
    }
    if ($xa.Count -lt $ya.Count) { return -1 }
    if ($xa.Count -gt $ya.Count) { return 1 }
    return 0
}

# 文件类别：决定更新时是覆盖还是保留。
function Get-Kind([string]$rel) {
    $p = $rel.Replace('\', '/')
    if ($p -match '^bot/dist/(config\.json|rules\.txt|textmap/custom\.json)$') { return 'user' }
    if ($p -match '^bot/data/scoring/[^/]+\.xlsx$') { return 'userdata' }
    if ($p -match '^bepinex/') { return 'vendor' }
    if ($p -match '(^|/)(armed\.txt|pause\.txt|status\.json|status\.txt)$') { return 'runtime' }
    if ($p -match '(^|/)(textmap_miss\.txt|textmap_unmapped\.txt|ui-language\.txt|\.bepinex-installed\.json)$') { return 'runtime' }
    if ($p -match '(?i)\.(log|bak)$' -or $p -match '\.bak-' -or $p -match '\.new(\.xlsx)?$') { return 'runtime' }
    if ($p -match '^\.update/') { return 'runtime' }
    if ($p -match '^bot/dist/(current_texts|current_buttons|inspect|census|controller_dump|ui_dump|relics_dump|relics_list|relics_table|club_all|character_masters)') { return 'runtime' }
    return 'program'
}

function Invoke-Retry([scriptblock]$Action, [int]$Attempts = 8) {
    $last = $null
    for ($i = 0; $i -lt $Attempts; $i++) {
        try { & $Action; return $null }
        catch {
            $last = $_
            if ($i -lt $Attempts - 1) {
                Start-Sleep -Milliseconds ([int][Math]::Min(2000, 250 * [Math]::Pow(2, $i)))
            }
        }
    }
    return $last
}

function Get-FreeMB([string]$path) {
    try {
        $root = [IO.Path]::GetPathRoot($path)
        $d = New-Object IO.DriveInfo($root)
        return [int]($d.AvailableFreeSpace / 1MB)
    } catch { return -1 }
}

function Get-JunctionTarget([string]$link) {
    try {
        if (-not (Test-Path -LiteralPath $link)) { return '' }
        $i = Get-Item -LiteralPath $link -Force
        if (-not $i.LinkType) { return '' }
        return (($i.Target -join ';') -replace '^(Global|\\\?\?)\\+', '')
    } catch { return '' }
}

function Get-GameDirFromMarker {
    $mk = $null
    try {
        if (Test-Path -LiteralPath $marker) {
            $mk = [System.IO.File]::ReadAllText($marker, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        }
    } catch { }
    if ($mk -and $mk.gameDir) { return [string]$mk.gameDir }
    return ''
}

function Test-GameRunning([string]$g) {
    if (-not $g) { return $false }
    $exeFile = Get-ChildItem -LiteralPath $g -File -Filter 'muv_luv_girlsgarden*.exe' -ErrorAction SilentlyContinue |
               Select-Object -First 1
    if ($exeFile) {
        $name = [IO.Path]::GetFileNameWithoutExtension($exeFile.Name)
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try {
                if (-not $proc.Path) { return $true }
                if ([IO.Path]::GetFullPath($proc.Path) -ieq [IO.Path]::GetFullPath($exeFile.FullName)) { return $true }
            } catch { return $true }
        }
    }
    return $false
}

function Test-ConfiguratorRunning {
    foreach ($p in @(Get-Process -Name 'AutoFarmConfigurator' -ErrorAction SilentlyContinue)) {
        try {
            if ($p.Path -and $p.Path.StartsWith($appDir.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { return $true }
        } catch { return $true }
    }
    return $false
}

# ------------------------------------------------------------------ rules
function Get-RuleIndex([string]$text) {
    $blocks = [ordered]@{}
    $order = @()
    if (-not $text) { return @{ blocks = $blocks; order = $order } }
    $parts = [regex]::Split($text, '(?m)^[ \t]*\[rule\][ \t]*\r?\n')
    for ($i = 1; $i -lt $parts.Count; $i++) {
        $block = $parts[$i]
        $m = [regex]::Match($block, '(?m)^[ \t]*id[ \t]*=[ \t]*(\S+)')
        if (-not $m.Success) { continue }
        $id = $m.Groups[1].Value.Trim()
        $norm = (($block -split "`r?`n") |
                 Where-Object { $_ -notmatch '^\s*(#|//)' -and $_.Trim() -ne '' } |
                 ForEach-Object { $_.Trim() }) -join "`n"
        if (-not $blocks.Contains($id)) {
            $blocks[$id] = $norm
            $order += $id
        }
    }
    return @{ blocks = $blocks; order = $order }
}

function Get-RuleDiff($old, $new) {
    $added = @(); $removed = @(); $modified = @(); $orderChanged = @()
    foreach ($id in @($new.blocks.Keys)) {
        if (-not $old.blocks.Contains($id)) { $added += $id }
        elseif ($old.blocks[$id] -ne $new.blocks[$id]) { $modified += $id }
    }
    foreach ($id in @($old.blocks.Keys)) {
        if (-not $new.blocks.Contains($id)) { $removed += $id }
    }
    $commonOld = @($old.order | Where-Object { $new.blocks.Contains($_) })
    $commonNew = @($new.order | Where-Object { $old.blocks.Contains($_) })
    for ($i = 0; $i -lt [Math]::Min($commonOld.Count, $commonNew.Count); $i++) {
        if ($commonOld[$i] -ne $commonNew[$i]) { $orderChanged += $commonOld[$i]; break }
    }
    return [pscustomobject]@{ Added = $added; Removed = $removed; Modified = $modified; OrderChanged = $orderChanged }
}

function Format-List2([string]$title, $items) {
    if (-not $items -or @($items).Count -eq 0) { return "  $title：无" }
    return "  $title：" + (@($items) -join '、')
}

# ------------------------------------------------------------------ network
# 拉 Release 列表（最多 5 页 × 100 条）。预发布只能从列表里找：/releases/latest 只返回正式版。
function Get-Releases {
    $headers = @{ 'User-Agent' = $script:UserAgent; 'Accept' = 'application/vnd.github+json' }
    $all = @()
    for ($page = 1; $page -le 5; $page++) {
        $batch = @(Invoke-RestMethod -Uri "$($script:Api)?per_page=100&page=$page" -Headers $headers -UseBasicParsing)
        if ($batch.Count -eq 0) { break }
        $all += $batch
        if ($batch.Count -lt 100) { break }
    }
    return $all
}

# 按 SemVer 取版本号最大的候选；stable 只留正式版，beta 允许预发布（稳定版仍然参与）。
function Select-LatestRelease($releases) {
    $best = $null
    foreach ($r in @($releases)) {
        if (-not $r -or $r.draft) { continue }
        if ($Channel -eq 'stable' -and $r.prerelease) { continue }
        if (-not $best -or (Compare-Version ([string]$r.tag_name) ([string]$best.tag_name)) -gt 0) { $best = $r }
    }
    return $best
}

function Get-Asset($rel) {
    $a = @($rel.assets | Where-Object { $_.name -like 'MLGG-AutoFarm-v*-win-x64.zip' })
    if ($a.Count -eq 0) { Die "Release $($rel.tag_name) 里没有 MLGG-AutoFarm-v*-win-x64.zip" 20 }
    return $a[0]
}

function Save-Download([string]$url, [string]$out, [string]$expected) {
    for ($i = 1; $i -le 3; $i++) {
        try {
            if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
            Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing -TimeoutSec 300
            if ($expected) {
                $got = Get-Sha256 $out
                if ($got -ne $expected) { throw "sha256 不符（期望 $expected，实际 $got）" }
            }
            return
        } catch {
            Warn ("下载失败（第 {0}/3 次）：{1}" -f $i, $_.Exception.Message)
            Start-Sleep -Seconds (2 * $i)
        }
    }
    Die "下载失败：$url" 21
}

# ------------------------------------------------------------------ package
function Expand-Package([string]$zipPath, [string]$destRoot) {
    Add-Type -AssemblyName System.IO.Compression | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    $zip = $null
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
        $names = @($zip.Entries | ForEach-Object { $_.FullName })
        $bad = @($names | Where-Object { $_ -like '*\*' })
        if ($bad.Count -gt 0) { Die "压缩包里有反斜杠条目，可能不是本工具的包：$($bad[0])" 23 }
        $roots = @($names | ForEach-Object { ($_ -split '/')[0] } | Sort-Object -Unique)
        if ($roots.Count -ne 1 -or $roots[0] -ne 'AutoFarm') {
            Die ("压缩包顶层应该只有 AutoFarm/，实际：" + ($roots -join ', ')) 23
        }
    } finally {
        if ($zip) { $zip.Dispose() }
    }
    if (Test-Path -LiteralPath $destRoot) { Remove-Item -LiteralPath $destRoot -Recurse -Force }
    New-Item -ItemType Directory -Path $destRoot -Force | Out-Null
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destRoot)
    } catch {
        Die "解包失败：$($_.Exception.Message)" 23
    }
    $pkg = Join-Path $destRoot 'AutoFarm'
    if (-not (Test-Path -LiteralPath (Join-Path $pkg 'build-info.json'))) {
        Die "包里没有 build-info.json，无法判断版本" 23
    }
    return $pkg
}

# ------------------------------------------------------------------ main
Info "=== MLGG AutoFarm 更新器 ==="
Info ("目录：{0}" -f $appDir)

if ($Rollback) {
    Step '回滚到上一版'
    $parent = Split-Path -Parent $appDir
    $oldDirs = @(Get-ChildItem -LiteralPath $parent -Directory -Filter 'AutoFarm.old-*' -ErrorAction SilentlyContinue |
                 Sort-Object LastWriteTime -Descending)
    if ($oldDirs.Count -eq 0) {
        Info '没有可回滚的旧版本（AutoFarm.old-*）。'
        exit 0
    }
    $old = $oldDirs[0]
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $failed = "AutoFarm.failed-$stamp"
    $err = Invoke-Retry { Rename-Item -LiteralPath $appDir -NewName $failed -ErrorAction Stop }
    if ($err) { Die "回滚失败（改名被占用）：$appDir`n$($err.Exception.Message)" 25 }
    $err = Invoke-Retry { Rename-Item -LiteralPath $old.FullName -NewName 'AutoFarm' -ErrorAction Stop }
    if ($err) {
        Invoke-Retry { Rename-Item -LiteralPath (Join-Path $parent $failed) -NewName 'AutoFarm' -ErrorAction Stop } | Out-Null
        Die "回滚失败：$($err.Exception.Message)" 25
    }
    Good ("已回滚到 {0}" -f $old.Name)
    exit 0
}

$bi = Read-BuildInfo $appDir
if ($bi) {
    $curVersion = [string]$bi.version
} elseif ($Check -and (Test-Path -LiteralPath (Join-Path $appDir 'VERSION'))) {
    # 开发目录没有 build-info.json：检查更新时退回到 VERSION 文件（只读，不写盘）。
    $curVersion = ([System.IO.File]::ReadAllText((Join-Path $appDir 'VERSION'), [System.Text.Encoding]::UTF8)).Trim()
    Warn '开发目录：用 VERSION 文件作为当前版本（只用于检查更新）。'
} else {
    Die "这里不是 AutoFarm 目录（找不到 build-info.json）：$appDir" 13
}
Info ("当前版本：{0}" -f $curVersion)

# 预检：游戏/配置器在跑时改目录会失败；沙箱测试（-AppDir）跳过这些检查；
# -Check 只读不写，也不要求退出游戏/配置器。
if ($Check) {
    # 只检查版本，不做进程/磁盘预检
} elseif ($sandbox) {
    Warn ("沙箱模式：对 {0} 执行，跳过游戏/配置器进程检查。" -f $appDir)
} else {
    $gameDir = Get-GameDirFromMarker
    if ($gameDir) {
        $link = Join-Path $gameDir 'BepInEx\plugins\AutoFarm'
        $target = Get-JunctionTarget $link
        if ($target -and -not ($target.TrimEnd('\') -ieq (Join-Path $appDir 'bot\dist').TrimEnd('\'))) {
            Warn ("游戏里的联接指向别处：{0}`n  本次更新只改本目录，不会影响那个副本。" -f $target)
        }
        if (Test-GameRunning $gameDir) { Die "游戏正在运行：$gameDir`n请先退出游戏再更新。" 10 }
    }
    if (Test-ConfiguratorRunning) { Die "AutoFarm 配置器正在运行。`n请先关闭配置器再更新。" 11 }
}
$free = Get-FreeMB $appDir
if (-not $Check -and $free -ge 0 -and $free -lt 500) { Die ("磁盘空间不足：剩余 {0} MB，更新大约需要 500 MB。" -f $free) 12 }

# 取新包：本地 zip 或 GitHub Release
$tmpRoot = $null
$zipPath = $null
$pkgSha = $null
$downloadUrl = $null
$newVersion = $null

function New-TempDir {
    $bases = @()
    foreach ($b in @($env:TEMP, $env:TMP)) { if ($b) { $bases += $b } }
    try { $bases += [IO.Path]::GetTempPath() } catch { }
    $bases += (Join-Path $appDir '.update')
    foreach ($base in $bases) {
        if (-not $base) { continue }
        $dir = Join-Path $base ('MLGG-update-' + [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
            return $dir
        } catch { }
    }
    Die '无法创建临时目录（TEMP / TMP / AppDir 都不可写）。' 24
}

try {
    if ($FromZip) {
        if (-not (Test-Path -LiteralPath $FromZip)) { Die "找不到本地包：$FromZip" 21 }
        $zipPath = (Resolve-Path -LiteralPath $FromZip).Path
        $tmpRoot = New-TempDir
        $pkgSha = Get-Sha256 $zipPath
        Info ("使用本地包：{0}" -f $zipPath)
        if ($SumsFile) {
            if (-not (Test-Path -LiteralPath $SumsFile)) { Die "找不到 SHA256SUMS：$SumsFile" 22 }
            $expect = Get-SumsHash $SumsFile (Split-Path -Leaf $zipPath)
            if (-not $expect) { Die ("SHA256SUMS 里没有 {0} 这一行。" -f (Split-Path -Leaf $zipPath)) 22 }
            if ($expect -ne $pkgSha) {
                Die ("sha256 不符：`n  SHA256SUMS: $expect`n  实际:       $pkgSha") 22
            }
            Good 'SHA256SUMS 校验通过'
        }
    } else {
        Step '检查版本'
        $cachePath = Join-Path $stateDir 'check-cache.json'
        $cache = $null
        $useCache = $false
        if ($Check -and -not $NoCache -and (Test-Path -LiteralPath $cachePath)) {
            try { $cache = [System.IO.File]::ReadAllText($cachePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $cache = $null }
            if ($cache -and ([string]$cache.channel -ne $Channel)) { $cache = $null }
            if ($cache) {
                $age = 9999.0
                try { $age = ((Get-Date) - ([datetime]$cache.checkedAt)).TotalMinutes } catch { }
                if ($age -ge 0 -and $age -lt 15) {
                    $useCache = $true
                    Info ("使用 {0:N0} 分钟前的检查结果（-NoCache 可强制刷新）" -f $age)
                }
            }
        }
        $rel = $null
        if (-not $useCache) {
            try {
                $rels = Get-Releases
                $rel = Select-LatestRelease $rels
                if (-not $rel) { throw '没有可用的 Release。' }
            } catch {
                $apiError = $_.Exception.Message
                if ($Check -and $cache) {
                    Warn ("无法访问 GitHub（{0}），使用上次检查结果。" -f $apiError)
                    $useCache = $true
                } elseif ($apiError -match 'rate limit|403') {
                    Die "GitHub API 限流（匿名每小时 60 次）。稍后再试，或用 -FromZip 本地包更新。`n$apiError" 20
                } else {
                    Die "无法查询 GitHub Release：$apiError`n可以手动下载 zip 后用 -FromZip 参数更新。" 20
                }
            }
        }
        if ($useCache) {
            $latest = [string]$cache.latest
            $isPre = [bool]$cache.prerelease
            $tagName = [string]$cache.tag
            $notes = [string]$cache.notes
            $publishedAt = [string]$cache.publishedAt
            $htmlUrl = [string]$cache.htmlUrl
        } else {
            $latest = ([string]$rel.tag_name) -replace '^[vV]', ''
            $isPre = [bool]$rel.prerelease
            $tagName = [string]$rel.tag_name
            $notes = [string]$rel.body
            $publishedAt = [string]$rel.published_at
            $htmlUrl = [string]$rel.html_url
        }
        $label = "v$latest"
        if ($isPre) { $label += '（预发布）' }
        Info ("最新版本：{0}（通道：{1}）" -f $label, $Channel)
        $cmp = Compare-Version $latest $curVersion
        $updateAvailable = ($cmp -gt 0)
        if ($Check) {
            $result = [ordered]@{
                type = 'result'; ok = $true
                current = $curVersion; latest = $latest; tag = $tagName
                prerelease = $isPre; channel = $Channel; updateAvailable = $updateAvailable
                notes = $notes; publishedAt = $publishedAt; htmlUrl = $htmlUrl
            }
            Write-Result $result
            if (-not $useCache) {
                try {
                    if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
                    $cacheObj = [ordered]@{
                        checkedAt = (Get-Date).ToString('o'); channel = $Channel
                        latest = $latest; tag = $tagName; prerelease = $isPre
                        updateAvailable = $updateAvailable; notes = $notes
                        publishedAt = $publishedAt; htmlUrl = $htmlUrl
                    }
                    [System.IO.File]::WriteAllText($cachePath, ($cacheObj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
                } catch { }
            }
            if ($updateAvailable) { Good ("有可更新的版本：{0} -> {1}" -f $curVersion, $latest) }
            else { Good '已经是最新版本。' }
            exit 0
        }
        if (-not $updateAvailable -and -not $Force) {
            Good '已经是最新版本。'
            exit 0
        }
        $tmpRoot = New-TempDir
        $zipPath = Join-Path $tmpRoot 'pkg.zip'
        $asset = Get-Asset $rel
        $downloadUrl = [string]$asset.browser_download_url
        if ($asset.digest -and ([string]$asset.digest) -match '^sha256:([0-9a-fA-F]{64})$') {
            $pkgSha = $Matches[1].ToLower()
        }
        # 没有 digest 时退回到 Release 附带的 SHA256SUMS.txt（需要和 zip 一起上传）。
        if (-not $pkgSha) {
            $sumsAsset = @($rel.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' }) | Select-Object -First 1
            if ($sumsAsset) {
                $sumsPath = Join-Path $tmpRoot 'SHA256SUMS.txt'
                Info '资产没有 digest，改用 Release 里的 SHA256SUMS.txt 校验'
                Save-Download $sumsAsset.browser_download_url $sumsPath $null
                $pkgSha = Get-SumsHash $sumsPath $asset.name
                if (-not $pkgSha) { Die 'SHA256SUMS.txt 里没有这个 zip 的校验和。' 22 }
            } else {
                Warn 'Release 既没有资产 digest，也没有 SHA256SUMS.txt：本次不校验完整性。建议发布时一并上传 SHA256SUMS.txt。'
            }
        }
        Step '下载'
        Info ("{0}（{1:N1} MB）" -f $asset.name, ($asset.size / 1MB))
        Save-Download $downloadUrl $zipPath $pkgSha
        Good ('sha256 ' + (Get-Sha256 $zipPath))
    }

    Step '解包'
    $pkg = Expand-Package $zipPath $tmpRoot
    $nbi = Read-BuildInfo $pkg
    $newVersion = [string]$nbi.version
    $newMan = Get-Manifest $nbi
    if ($newMan.Count -eq 0) { Die '新包的 build-info.json 里没有文件清单。' 23 }
    Info ("新版本：{0}（{1} 个文件）" -f $newVersion, $newMan.Count)
    if (-not $Force -and (Compare-Version $newVersion $curVersion) -le 0) {
        Good '已经是最新版本。'
        exit 0
    }

    if ($Check) {
        $cmp = Compare-Version $newVersion $curVersion
        $updateAvailable = ($cmp -gt 0)
        Write-Result ([ordered]@{
            type = 'result'; ok = $true; current = $curVersion; latest = $newVersion
            tag = $newVersion; prerelease = $false; channel = $Channel
            updateAvailable = $updateAvailable; notes = ''; publishedAt = ''
        })
        if ($updateAvailable) { Good ("有可更新的版本：{0} -> {1}" -f $curVersion, $newVersion) }
        else { Good '已经是最新版本。' }
        exit 0
    }

    # 基线：state.json 优先，首次用当前 build-info 初始化
    $state = $null
    if (Test-Path -LiteralPath $statePath) {
        try { $state = [System.IO.File]::ReadAllText($statePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { }
    }
    $base = @{}
    if ($state -and $state.baseline) {
        foreach ($p in $state.baseline.PSObject.Properties) {
            $base[$p.Name] = [pscustomobject]@{
                sha256        = ([string]$p.Value.sha256).ToLower()
                origin        = [string]$p.Value.origin
                packageSha256 = if ($p.Value.packageSha256) { ([string]$p.Value.packageSha256).ToLower() } else { $null }
            }
        }
    } else {
        $oldMan = Get-Manifest $bi
        foreach ($k in $oldMan.Keys) {
            $base[$k] = [pscustomobject]@{ sha256 = $oldMan[$k]; origin = 'package'; packageSha256 = $oldMan[$k] }
        }
        if ($base.Count -gt 0) { Warn '首次运行：用当前 build-info.json 作为基线（用户改动会被识别为“已修改”）。' }
    }

    # 现场哈希
    $disk = @{}
    foreach ($rel in @($newMan.Keys + $base.Keys | Sort-Object -Unique)) {
        $full = Join-Path $appDir ($rel.Replace('/', '\'))
        $disk[$rel] = Get-Sha256 $full
    }

    # 计划
    Step '比对'
    $actions = New-Object System.Collections.ArrayList
    $newRulesText = $null
    $rulesPath = Join-Path $pkg 'bot\dist\rules.txt'
    if (Test-Path -LiteralPath $rulesPath) {
        $newRulesText = [System.IO.File]::ReadAllText($rulesPath, [System.Text.Encoding]::UTF8)
    }

    $allRel = @($newMan.Keys + $base.Keys | Sort-Object -Unique)
    foreach ($rel in $allRel) {
        $kind = Get-Kind $rel
        if ($kind -eq 'runtime') { continue }
        $n = $newMan[$rel]
        $c = $disk[$rel]
        $b = $base[$rel]
        $origin = if ($b) { $b.origin } else { 'package' }
        $act = $null

        if ($kind -eq 'user' -or $kind -eq 'userdata') {
            if (-not $n) { $act = 'keep' }
            elseif (-not $c) { $act = 'install' }
            elseif ($origin -eq 'user') { $act = 'keep' }
            elseif ($b -and $c -eq $b.sha256) { $act = 'install' }
            else { $act = 'keep' }
        } else {
            if (-not $n) {
                if ($b -and $c -and $c -eq $b.sha256) { $act = 'delete' }
                elseif ($c) { $act = 'remove' }
                else { $act = 'keep' }
            } else {
                $act = 'install'
            }
        }
        if (-not $act) { continue }

        $newSide = $false
        $wantsNewSide = ($rel -eq 'bot/dist/rules.txt') -or ($kind -eq 'userdata')
        if ($wantsNewSide -and $act -eq 'keep' -and $n -and
            ($c -ne $n) -and (-not $b -or -not $b.packageSha256 -or $n -ne $b.packageSha256)) {
            $newSide = $true
        }
        $backup = $false
        if ($kind -eq 'program' -and $act -eq 'install' -and $c -and $c -ne $n -and
            (-not $b -or $c -ne $b.sha256)) {
            $backup = $true
        }
        [void]$actions.Add([pscustomobject]@{
            rel = $rel; kind = $kind; action = $act; newSha = $n; curSha = $c
            newSide = $newSide; backup = $backup
        })
    }

    $installs = @($actions | Where-Object { $_.action -eq 'install' })
    $keeps    = @($actions | Where-Object { $_.action -eq 'keep' })
    $deletes  = @($actions | Where-Object { $_.action -eq 'delete' })
    $removes  = @($actions | Where-Object { $_.action -eq 'remove' })
    $newSides = @($actions | Where-Object { $_.newSide })
    Info ("新增/覆盖 {0} 个，保留 {1} 个，删除 {2} 个，移出 {3} 个" -f $installs.Count, $keeps.Count, $deletes.Count, $removes.Count)

    $rulesChanged = $false
    $ruleDiff = $null
    if ($newRulesText) {
        $newRules = Get-RuleIndex $newRulesText
        $curRulesText = ''
        $curRulesPath = Join-Path $appDir 'bot\dist\rules.txt'
        if (Test-Path -LiteralPath $curRulesPath) { $curRulesText = [System.IO.File]::ReadAllText($curRulesPath, [System.Text.Encoding]::UTF8) }
        $curRules = Get-RuleIndex $curRulesText
        $ruleDiff = Get-RuleDiff $curRules $newRules
        $rulesChanged = ($ruleDiff.Added.Count + $ruleDiff.Removed.Count + $ruleDiff.Modified.Count + $ruleDiff.OrderChanged.Count) -gt 0
        if ($rulesChanged) {
            Info ''
            Info 'rules.txt 差异（用户版 vs 新版本）：'
            Info (Format-List2 '新增规则' $ruleDiff.Added)
            Info (Format-List2 '修改规则' $ruleDiff.Modified)
            Info (Format-List2 '新版本没有（你的自定义）' $ruleDiff.Removed)
            Info (Format-List2 '顺序变化' $ruleDiff.OrderChanged)
        }
    }

    # 详细计划
    if ($WhatIf) {
        Step '计划（-WhatIf，不写盘）'
        foreach ($a in $actions) {
            if ($a.action -eq 'install') { Info ("  覆盖  {0}" -f $a.rel) }
            elseif ($a.action -eq 'keep' -and $a.newSide) { Info ("  保留  {0}  (+ .new 旁路)" -f $a.rel) }
            elseif ($a.action -eq 'keep') { Info ("  保留  {0}" -f $a.rel) }
            elseif ($a.action -eq 'delete') { Info ("  删除  {0}" -f $a.rel) }
            elseif ($a.action -eq 'remove') { Info ("  移出  {0}  -> .update\removed\" -f $a.rel) }
        }
        exit 0
    }

    # 暂存目录（和 AutoFarm 同一父目录，保证同卷 rename）
    Step '准备更新目录'
    $parent = Split-Path -Parent $appDir
    $staging = Join-Path $parent 'AutoFarm.update-new'
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    & robocopy.exe $appDir $staging /E /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
    $rc = $LASTEXITCODE
    if ($rc -ge 8) { Die "复制现有目录失败（robocopy 退出码 $rc）" 24 }
    Good '已复制现有目录'

    # 应用计划
    $applied = 0
    foreach ($a in $actions) {
        $dst = Join-Path $staging ($a.rel.Replace('/', '\'))
        $src = Join-Path $pkg ($a.rel.Replace('/', '\'))
        switch ($a.action) {
            'install' {
                if (-not (Test-Path -LiteralPath $src)) { Die "新包里缺少文件：$($a.rel)" 23 }
                if ($a.backup -and (Test-Path -LiteralPath $dst)) {
                    $bak = Join-Path $staging ('.update\backup\' + $a.rel.Replace('/', '\'))
                    New-Item -ItemType Directory -Path (Split-Path -Parent $bak) -Force | Out-Null
                    Copy-Item -LiteralPath $dst -Destination $bak -Force
                }
                New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
                Copy-Item -LiteralPath $src -Destination $dst -Force
                $applied++
            }
            'delete' {
                if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Force }
            }
            'remove' {
                if (Test-Path -LiteralPath $dst) {
                    $keep = Join-Path $staging ('.update\removed\' + $a.rel.Replace('/', '\'))
                    New-Item -ItemType Directory -Path (Split-Path -Parent $keep) -Force | Out-Null
                    Move-Item -LiteralPath $dst -Destination $keep -Force
                }
            }
            'keep' {
                if ($a.newSide) {
                    $side = $dst + '.new'
                    if ($a.kind -eq 'userdata') {
                        $side = [System.IO.Path]::ChangeExtension($dst, '.new' + [System.IO.Path]::GetExtension($dst))
                    }
                    New-Item -ItemType Directory -Path (Split-Path -Parent $side) -Force | Out-Null
                    Copy-Item -LiteralPath $src -Destination $side -Force
                }
            }
        }
    }
    Good ("已应用 {0} 个文件" -f $applied)

    # build-info.json 不包含在自己的 files 清单里，必须单独覆盖，否则版本号永远停在旧版。
    Copy-Item -LiteralPath (Join-Path $pkg 'build-info.json') -Destination (Join-Path $staging 'build-info.json') -Force
    if (Test-Path -LiteralPath (Join-Path $pkg 'VERSION')) {
        Copy-Item -LiteralPath (Join-Path $pkg 'VERSION') -Destination (Join-Path $staging 'VERSION') -Force
    }

    # 保留本版本原始 rules，供恢复默认/初始化用
    if ($newRulesText) {
        New-Item -ItemType Directory -Path (Join-Path $staging '.update') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $staging ('.update\rules-' + $newVersion + '.txt')),
            $newRulesText, (New-Object System.Text.UTF8Encoding($false)))
    }

    # 新基线
    $newBase = [ordered]@{}
    foreach ($rel in @($newMan.Keys)) {
        $a = $actions | Where-Object { $_.rel -eq $rel } | Select-Object -First 1
        if ($a -and $a.kind -in @('user', 'userdata') -and $a.action -eq 'keep') {
            $newBase[$rel] = [ordered]@{ sha256 = $a.curSha; origin = 'user'; packageSha256 = $newMan[$rel] }
        } else {
            $newBase[$rel] = [ordered]@{ sha256 = $newMan[$rel]; origin = 'package'; packageSha256 = $newMan[$rel] }
        }
    }
    foreach ($a in $actions) {
        if (-not $newMan.ContainsKey($a.rel) -and $a.action -eq 'keep' -and $a.curSha) {
            $newBase[$a.rel] = [ordered]@{ sha256 = $a.curSha; origin = 'user' }
        }
    }
    $rulesAction = $actions | Where-Object { $_.rel -eq 'bot/dist/rules.txt' } | Select-Object -First 1
    $rulesStatus = 'absent'
    if ($rulesAction) {
        if ($rulesAction.action -eq 'install') { $rulesStatus = 'updated' }
        elseif ($rulesAction.newSide) { $rulesStatus = 'kept-with-new' }
        else { $rulesStatus = 'kept-unchanged' }
    }
    $stateObj = [ordered]@{
        version      = $newVersion
        packageSha256 = $pkgSha
        updatedAt    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
        rules        = [ordered]@{
            status = $rulesStatus
            added = @($ruleDiff.Added); modified = @($ruleDiff.Modified); removed = @($ruleDiff.Removed)
        }
        baseline     = $newBase
    }
    [System.IO.File]::WriteAllText((Join-Path $staging '.update\state.json'),
        ($stateObj | ConvertTo-Json -Depth 8),
        (New-Object System.Text.UTF8Encoding($false)))

    # 校验：更新后必须还能被插件加载
    foreach ($need in @('bot\dist\MLGG.AutoFarm.dll', 'bot\dist\logic.lua', 'bot\dist\config.json')) {
        if (-not (Test-Path -LiteralPath (Join-Path $staging $need))) {
            Die "更新后的目录缺少必需文件：$need（已放弃，原目录未动）" 24
        }
    }
    Good '更新目录校验通过'

    Step '替换目录'
    $oldName = "AutoFarm.old-$curVersion"
    $oldPath = Join-Path $parent $oldName
    if (Test-Path -LiteralPath $oldPath) { $oldPath = Join-Path $parent ("AutoFarm.old-$curVersion-" + (Get-Date -Format 'HHmmss')) }
    $err = Invoke-Retry { Rename-Item -LiteralPath $appDir -NewName (Split-Path -Leaf $oldPath) -ErrorAction Stop }
    if ($err) {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        Die "替换失败（旧目录改不了名，可能有程序占用）：$($err.Exception.Message)" 25
    }
    $err = Invoke-Retry { Rename-Item -LiteralPath $staging -NewName 'AutoFarm' -ErrorAction Stop }
    if ($err) {
        Invoke-Retry { Rename-Item -LiteralPath $oldPath -NewName 'AutoFarm' -ErrorAction Stop } | Out-Null
        Die "替换失败（新目录改名失败，已回滚）：$($err.Exception.Message)" 25
    }
    Good ("已更新到 {0}" -f $newVersion)

    if (-not $KeepOld) {
        $olds = @(Get-ChildItem -LiteralPath $parent -Directory -Filter 'AutoFarm.old-*' -ErrorAction SilentlyContinue |
                  Sort-Object LastWriteTime -Descending)
        for ($i = 1; $i -lt $olds.Count; $i++) {
            Remove-Item -LiteralPath $olds[$i].FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Step '完成'
    Info ("{0} -> {1}" -f $curVersion, $newVersion)
    if ($newSides.Count -gt 0) {
        Info '以下用户文件已保留，新版本放在同名 .new：'
        foreach ($s in $newSides) { Info ("  {0}" -f ($s.rel + '.new')) }
    }
    Info '上一版保留在 AutoFarm.old-*，可运行 update.bat -Rollback 回滚。'
    exit 0
} finally {
    if ($tmpRoot -and (Test-Path -LiteralPath $tmpRoot)) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
