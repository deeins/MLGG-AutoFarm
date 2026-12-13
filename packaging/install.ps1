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
      .\install.bat -RemoveLink         # 只删插件联接，保留 bot\dist / 配置 / BepInEx
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$NoShortcut,
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Detect,     # 只探测游戏目录，输出 JSON，不改动任何文件
    [switch]$RemoveLink, # 只删除 BepInEx\plugins\AutoFarm 联接，不动 bot\dist / 配置 / BepInEx
    [switch]$Json        # 结构化输出：事件按行 JSON，给配置器解析
)

$ErrorActionPreference = 'Stop'

$appDir    = $PSScriptRoot
# 开发布局：本脚本在仓库的 packaging\ 下，运行时目录是上一级的 bot\dist。
# 发布包布局：install.ps1 和 bot\dist 并排放在 AutoFarm\ 里，不会走这个分支。
if (-not (Test-Path (Join-Path $appDir 'bot\dist')) -and
    (Test-Path (Join-Path $appDir '..\bot\dist'))) {
    $appDir = (Resolve-Path (Join-Path $appDir '..')).Path
}
$dist      = Join-Path $appDir 'bot\dist'
$exe       = Join-Path $appDir 'AutoFarmConfigurator.exe'
$bepBundle = Join-Path $appDir 'bepinex'
$marker    = Join-Path $appDir '.bepinex-installed.json'

$ManifestFiles = New-Object System.Collections.ArrayList
$FrameworkOwned = $false
$script:Platform = 'manual'

# Windows PowerShell 5.1 的 stdout 默认按控制台代码页编码，日文/中文路径过管道会变 '?'。
# 配置器按 UTF-8 读，所以 -Json 时先固定编码；人类模式保持原样。
if ($Json) {
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $OutputEncoding = [Console]::OutputEncoding
    } catch { }
}

# 给配置器的结构化事件：一行一个 JSON 对象。人类可读输出仍走 Write-Host，
# 配置器把解析不了的行当普通日志显示，所以两种输出可以混在同一个管道里。
function Emit([object]$obj) {
    if (-not $Json) { return }
    Write-Output ($obj | ConvertTo-Json -Compress -Depth 8)
}

function Fail([string]$m, [int]$Code = 1) {
    Emit @{ type = 'error'; code = $Code; message = $m }
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit $Code
}

function Step([string]$m) {
    Emit @{ type = 'step'; text = $m }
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

function Write-Marker([string]$path, [string]$g, [bool]$owned, [string]$beVersion, [string]$doorstop,
                      [string]$platform = 'manual', [string]$linkMode = 'junction') {
    $obj = [ordered]@{
        tool          = 'MLGG AutoFarm'
        bepinex       = $beVersion
        doorstop      = $doorstop
        installedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        gameDir       = $g
        platform      = $platform
        linkMode      = $linkMode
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

# ---------------------------------------------------------------- 游戏目录探测
# Steam 版是 muv_luv_girlsgarden_cl_Data；DMM e 服是 muv_luv_girlsgardenx_cl_Data。
# 用通配，避免以后再加版本时又认不出来。
# Steam AppID：Muv-Luv Girls Garden（本机 appmanifest 实测 4789870）。
$script:SteamAppId = '4789870'

# 我们的插件联接是否已经指向本副本的 bot\dist（复制 AutoFarm 文件夹后这里会指向旧副本）。
function Test-OurLink([string]$g) {
    $target = Join-Path $g 'BepInEx\plugins\AutoFarm'
    $item = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    if ($item.LinkType -ne 'Junction' -and $item.LinkType -ne 'SymbolicLink') { return $false }
    $t = @($item.Target)[0]
    if (-not $t) { return $false }
    # New-Item -ItemType Junction 在某些系统上把目标读成 "Global\E:\..." 或 "\??\E:\..."
    if ($t -match '^(?:Global|\\\?\?)\\(.+)$') { $t = $Matches[1] }
    try { $t = (Resolve-Path -LiteralPath $t -ErrorAction Stop).Path } catch { }
    return ($t.TrimEnd('\') -ieq $dist.TrimEnd('\'))
}

# 游戏是否正在运行：按 exe 名匹配进程；读不到进程路径（提权运行）时按“在跑”处理。
# 故意不再打开插件 DLL 做锁探测：那会触发杀软扫描，紧接着删/建联接就可能被拒绝。
function Test-GameRunning([string]$g) {
    $exeFile = Get-ChildItem -LiteralPath $g -File -Filter 'muv_luv_girlsgarden*.exe' -ErrorAction SilentlyContinue |
               Select-Object -First 1
    if ($exeFile) {
        $name = [IO.Path]::GetFileNameWithoutExtension($exeFile.Name)
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try {
                if (-not $proc.Path) { return $true }
                if ([IO.Path]::GetFullPath($proc.Path) -ieq [IO.Path]::GetFullPath($exeFile.FullName)) {
                    return $true
                }
            } catch { return $true }   # 读不到路径 = 提权进程，保守算在跑
        }
    }
    return $false
}

# 联接的创建/删除很常见地被瞬时占用（杀软扫描、刚退出的进程、资源管理器）：
# 重试窗口给到 ~10 秒再报错，别让用户看到一句裸的 "access denied"。
function Invoke-Retry([scriptblock]$Action, [int]$Attempts = 8) {
    $last = $null
    for ($i = 0; $i -lt $Attempts; $i++) {
        try { & $Action; return $null }
        catch {
            $last = $_
            if ($i -lt $Attempts - 1) {
                $ms = [int][Math]::Min(2000, 250 * [Math]::Pow(2, $i))
                Start-Sleep -Milliseconds $ms
            }
        }
    }
    return $last
}

# 失败时给出“可能是谁占着”：按 exe 名 + 进程路径两条线索找。
function Get-GameProcessNames([string]$g) {
    $root = $g.TrimEnd('\') + '\'
    $names = New-Object System.Collections.Generic.HashSet[string]
    $exeFile = Get-ChildItem -LiteralPath $g -File -Filter 'muv_luv_girlsgarden*.exe' -ErrorAction SilentlyContinue |
               Select-Object -First 1
    if ($exeFile) {
        $base = [IO.Path]::GetFileNameWithoutExtension($exeFile.Name)
        foreach ($p in @(Get-Process -Name $base -ErrorAction SilentlyContinue)) {
            [void]$names.Add([string]$p.ProcessName)
        }
    }
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try {
            if ($p.Path -and $p.Path.StartsWith($root, 'OrdinalIgnoreCase')) { [void]$names.Add([string]$p.ProcessName) }
        } catch { }
    }
    return @($names)
}

function Format-OccupiedHint([string]$g) {
    $names = @(Get-GameProcessNames $g)
    if ($names.Count -gt 0) { return ('检测到该目录下的进程：' + ($names -join ', ') + '，请先退出它们。') }
    return '没检测到该目录下的游戏进程，可能是杀软实时扫描或资源管理器占用；稍等几秒重试通常就好。'
}

# ---------------------------------------------------------------- 删目录联接
# 只删联接本身（reparse point），绝不跟进目标目录。
# 三种方式轮着来：.NET Delete() / cmd rmdir（不带 /s）/ 句柄 + FileDispositionInfoEx。
# 最后一种绕过路径解析，杀软/外壳扩展卡住 rmdir 时通常还能成功。
$script:LinkNativeReady = $null
function Initialize-LinkNative {
    if ($script:LinkNativeReady -ne $null) { return $script:LinkNativeReady }
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class AfLinkNative
{
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateFileW(string name, uint access, uint share,
        IntPtr sa, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(IntPtr handle, int infoClass,
        ref FILE_DISPOSITION_INFO_EX info, uint size);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(IntPtr handle, int infoClass,
        ref FILE_DISPOSITION_INFO info, uint size);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [StructLayout(LayoutKind.Sequential)]
    private struct FILE_DISPOSITION_INFO { public byte DeleteFile; }

    [StructLayout(LayoutKind.Sequential)]
    private struct FILE_DISPOSITION_INFO_EX { public uint Flags; }

    // 返回 0 = 成功，否则是 Win32 错误码
    public static int DeleteReparsePoint(string path)
    {
        const uint DELETE = 0x00010000;
        const uint SHARE_ALL = 0x00000007;
        const uint OPEN_EXISTING = 3;
        const uint BACKUP_SEMANTICS = 0x02000000;
        const uint OPEN_REPARSE_POINT = 0x00200000;

        IntPtr h = CreateFileW(path, DELETE, SHARE_ALL, IntPtr.Zero, OPEN_EXISTING,
            BACKUP_SEMANTICS | OPEN_REPARSE_POINT, IntPtr.Zero);
        if (h == new IntPtr(-1)) return Marshal.GetLastWin32Error();

        // FILE_DISPOSITION_INFO_EX: DELETE | POSIX 语义 | 忽略只读属性
        var ex = new FILE_DISPOSITION_INFO_EX();
        ex.Flags = 0x1 | 0x2 | 0x10;
        bool ok = SetFileInformationByHandle(h, 21, ref ex, (uint)Marshal.SizeOf(ex));
        int err = ok ? 0 : Marshal.GetLastWin32Error();

        if (!ok && err == 87)   // 老系统不认 FileDispositionInfoEx：退回普通 disposition
        {
            var info = new FILE_DISPOSITION_INFO();
            info.DeleteFile = 1;
            ok = SetFileInformationByHandle(h, 4, ref info, (uint)Marshal.SizeOf(info));
            err = ok ? 0 : Marshal.GetLastWin32Error();
        }
        CloseHandle(h);
        return err;
    }
}
'@ -ErrorAction Stop
        $script:LinkNativeReady = $true
    } catch {
        $script:LinkNativeReady = $false
    }
    return $script:LinkNativeReady
}

function Test-DirWritable([string]$dir) {
    try {
        $f = Join-Path $dir ('.autofarm-write-test-' + [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($f, 'x')
        Remove-Item -LiteralPath $f -Force -ErrorAction Stop
        return $true
    } catch { return $false }
}

# 删除失败时把“为什么”说清楚：权限/沙盒、还是联接本身被占。
function Get-LinkDeleteDiagnosis([string]$gameDir) {
    $lines = New-Object System.Collections.ArrayList
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $admin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        $adminText = if ($admin) { '是' } else { '否' }
        [void]$lines.Add(("当前用户：{0}（管理员：{1}）" -f $id.Name, $adminText))
    } catch { }
    $writable = Test-DirWritable $gameDir
    $writeText = if ($writable) { '是' } else { '否' }
    [void]$lines.Add(("游戏目录可写：{0}" -f $writeText))
    try { [void]$lines.Add(("进程当前目录：{0}" -f (Get-Location).Path)) } catch { }

    if (-not $writable) {
        [void]$lines.Add('当前进程对游戏目录没有写权限：多半是从受限终端/沙盒启动，或被安全软件拦截。')
        [void]$lines.Add('请直接双击 AutoFarmConfigurator.exe（或桌面快捷方式）再试；必要时右键「以管理员身份运行」。')
    } else {
        [void]$lines.Add('游戏目录能写，但联接本身被拒绝删除：先退出游戏 / DMM GAME PLAYER，关掉打开该目录的资源管理器窗口；')
        [void]$lines.Add('安全软件的实时防护也可能拦住，临时加排除或等扫描结束后重试。')
    }
    return ($lines -join "`n")
}

# 成功返回 $null；失败返回最后一次错误（多行）。rounds 轮 × 3 种方式。
function Remove-DirectoryLink([string]$path, [int]$Rounds = 3) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    if (-not $item.LinkType) { return "$path 不是目录联接，为安全起见不自动删除。" }

    $errors = New-Object System.Collections.ArrayList
    for ($round = 0; $round -lt $Rounds; $round++) {
        # A) DirectoryInfo.Delete()
        try {
            $item.Delete()
            if (-not (Test-Path -LiteralPath $path)) { return $null }
        } catch { [void]$errors.Add('Delete(): ' + $_.Exception.Message) }

        # B) cmd rmdir（不带 /s：/s 会跟进目标目录）
        try {
            $null = & cmd.exe /c "rmdir `"$path`"" 2>&1
            if (-not (Test-Path -LiteralPath $path)) { return $null }
        } catch { [void]$errors.Add('rmdir: ' + $_.Exception.Message) }

        # C) 句柄方式
        if (Initialize-LinkNative) {
            try {
                $code = [AfLinkNative]::DeleteReparsePoint($path)
                if ($code -eq 0 -and -not (Test-Path -LiteralPath $path)) { return $null }
                [void]$errors.Add(("FileDispositionInfoEx: Win32={0}" -f $code))
            } catch { [void]$errors.Add('FileDispositionInfoEx: ' + $_.Exception.Message) }
        }

        # D) 先摘掉 reparse point（变成空目录），再删空目录；fsutil 不需要管理员
        try {
            $null = & fsutil.exe reparsepoint delete "$path" 2>&1
            $still = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            if ($still -and -not $still.LinkType) {
                [IO.Directory]::Delete($path, $false)
                if (-not (Test-Path -LiteralPath $path)) { return $null }
            }
        } catch { [void]$errors.Add('fsutil: ' + $_.Exception.Message) }

        if ($round -lt $Rounds - 1) {
            Start-Sleep -Milliseconds ([int](300 * [Math]::Pow(2, $round)))
        }
    }
    return (($errors | Select-Object -Unique) -join "`n")
}

function Get-GameInfo([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    try { $full = (Resolve-Path -LiteralPath $p -ErrorAction Stop).Path } catch { return $null }
    $data = Get-ChildItem -LiteralPath $full -Directory -Filter 'muv_luv_girlsgarden*_Data' -ErrorAction SilentlyContinue |
            Select-Object -First 1
    if (-not $data) { return $null }
    $exeFile = Get-ChildItem -LiteralPath $full -File -Filter 'muv_luv_girlsgarden*.exe' -ErrorAction SilentlyContinue |
               Select-Object -First 1
    return [pscustomobject]@{
        path    = $full
        dataDir = $data.Name
        exe     = if ($exeFile) { $exeFile.FullName } else { $null }
        bepinex = [bool]((Test-BepInEx6 $full) -or (Test-BepInEx5 $full))
        linked  = [bool](Test-OurLink $full)
        running = [bool](Test-GameRunning $full)
    }
}

function Get-MarkerGameDir {
    $m = Read-Marker $marker
    if ($m -and $m.gameDir) { return [string]$m.gameDir }
    return ''
}

function New-Candidate([string]$platform, $info, [string]$source) {
    $markerDir = Get-MarkerGameDir
    [pscustomobject]@{
        platform = $platform
        path     = $info.path
        source   = $source
        dataDir  = $info.dataDir
        exe      = $info.exe
        bepinex  = [bool]$info.bepinex
        linked   = [bool]$info.linked
        running  = [bool]$info.running
        marker   = [bool]($markerDir -and ($markerDir -ieq $info.path))
    }
}

function Merge-Candidate($list, $seen, $c) {
    $k = $c.path.ToLower()
    if ($seen.ContainsKey($k)) { return }
    $seen[$k] = $true
    [void]$list.Add($c)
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
    $steam = $steam -replace '/', '\'
    $libs = New-Object System.Collections.ArrayList
    [void]$libs.Add($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        try {
            $txt = [IO.File]::ReadAllText($vdf, [Text.Encoding]::UTF8)
            foreach ($m in [regex]::Matches($txt, '"path"\s+"([^"]+)"')) {
                $p = $m.Groups[1].Value.Replace('\\', '\')
                if ($p -and -not ($libs -contains $p)) { [void]$libs.Add($p) }
            }
        } catch { }
    }
    return $libs
}

function Find-SteamGames {
    $out = New-Object System.Collections.ArrayList
    foreach ($lib in @(Get-SteamLibraries)) {
        # vdf 里可能记着已经拔掉的移动盘（如 F:），Join-Path 遇到不存在的盘符会抛异常
        if (-not (Test-Path -LiteralPath $lib)) { continue }
        $common = Join-Path $lib 'steamapps\common'
        if (-not (Test-Path -LiteralPath $common)) { continue }
        $fromManifest = $false
        $acf = Join-Path $lib ("steamapps\appmanifest_{0}.acf" -f $script:SteamAppId)
        if (Test-Path -LiteralPath $acf) {
            try {
                # installdir 是日文，5.1 的 Get-Content 默认按 ANSI 读会乱码，必须显式 UTF-8
                $txt = [IO.File]::ReadAllText($acf, [Text.Encoding]::UTF8)
                $m = [regex]::Match($txt, '"installdir"\s+"([^"]+)"')
                if ($m.Success) {
                    $info = Get-GameInfo (Join-Path $common $m.Groups[1].Value)
                    if ($info) {
                        [void]$out.Add((New-Candidate 'steam' $info ('appmanifest:' + $script:SteamAppId)))
                        $fromManifest = $true
                    }
                }
            } catch { }
        }
        if ($fromManifest) { continue }
        # 兜底：appmanifest 缺失/改名（家庭共享、绿色版、手工移动）时扫这个库
        foreach ($dir in @(Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue)) {
            $info = Get-GameInfo $dir.FullName
            if ($info) { [void]$out.Add((New-Candidate 'steam' $info 'scan:steamapps')) }
        }
    }
    return $out
}

function Find-DmmGames {
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    $cnfs = New-Object System.Collections.ArrayList
    foreach ($root in @($env:APPDATA, $env:LOCALAPPDATA)) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        # 客户端目录名随版本变（dmmgameplayer5 / DMMGamePlayer…），不写死
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                         Where-Object { $_.Name -match '^dmm' })) {
            foreach ($f in @((Join-Path $d.FullName 'dmmgame.cnf'), (Join-Path $d.FullName 'game.cnf'))) {
                if ((Test-Path -LiteralPath $f) -and -not ($cnfs -contains $f)) { [void]$cnfs.Add($f) }
            }
        }
    }
    foreach ($cnf in $cnfs) {
        $json = $null
        try { $json = [IO.File]::ReadAllText($cnf, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { continue }
        if (-not $json) { continue }
        foreach ($c in @($json.contents)) {
            if (-not $c -or -not $c.detail) { continue }
            if ($c.productId -notlike 'muv_luv_girlsgarden*') { continue }
            if ($c.detail.installed -ne $true) { continue }
            $info = Get-GameInfo ([string]$c.detail.path)
            if (-not $info) { continue }
            Merge-Candidate $out $seen (New-Candidate 'dmm' $info ('dmmgame.cnf:' + $c.productId))
        }
        # 兜底：默认安装目录（cnf 里没登记时还能找到）
        if ($json.defaultInstallDir -and (Test-Path -LiteralPath $json.defaultInstallDir)) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $json.defaultInstallDir -Directory -ErrorAction SilentlyContinue)) {
                $info = Get-GameInfo $dir.FullName
                if (-not $info) { continue }
                Merge-Candidate $out $seen (New-Candidate 'dmm' $info 'scan:defaultInstallDir')
            }
        }
    }
    return $out
}

# 工具解压在游戏目录里时，往上找是最可靠的一条（Steam / DMM / e服 都适用）。
function Find-WalkUpGame {
    $d = $appDir
    for ($i = 0; $i -lt 4; $i++) {
        $d = Split-Path -Parent $d
        if (-not $d) { break }
        $info = Get-GameInfo $d
        if ($info) { return (New-Candidate 'local' $info 'walk-up') }
    }
    return $null
}

function Find-GameCandidates {
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($c in @(Find-SteamGames)) { Merge-Candidate $out $seen $c }
    foreach ($c in @(Find-DmmGames))  { Merge-Candidate $out $seen $c }

    $local = Find-WalkUpGame
    if ($local -and -not $seen.ContainsKey($local.path.ToLower())) {
        [void]$out.Add($local)
    }
    # preferred：工具就放在这个游戏目录里，双击安装时就该装它，不用再问
    return [pscustomobject]@{
        candidates = $out
        preferred  = if ($local) { $local.path } else { '' }
    }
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
    Write-Marker $marker $g $true $ver $doorstop $script:Platform 'junction'
    Write-Host "  已安装 BepInEx $ver（文件清单 $($ManifestFiles.Count) 项，卸载时按清单精确删除）" -ForegroundColor Green
}

# 目录联接（Junction）只在 NTFS 上可用；取不到卷信息时按支持处理，交给实际建联接时报错。
function Test-NtfsVolume([string]$path) {
    try {
        $root = [IO.Path]::GetPathRoot($path)
        $letter = $root.Substring(0, 1)
        $vol = Get-Volume -DriveLetter $letter -ErrorAction Stop
        return ($vol.FileSystem -eq 'NTFS')
    } catch { return $true }
}

# ---------------------------------------------------------------- main
Write-Host '=== MLGG AutoFarm 安装 ===' -ForegroundColor Cyan

if (-not (Test-Path $dist))  { Fail "安装包不完整：找不到 $dist（请把整个 AutoFarm 文件夹解压出来）" }

# -Detect：只探测，输出候选，不改动任何文件（配置器用它填充「连接游戏」列表）。
if ($Detect) {
    $found = Find-GameCandidates
    $root = [ordered]@{
        ok         = $true
        appDir     = $appDir
        dist       = $dist
        preferred  = $found.preferred
        candidates = @($found.candidates)
    }
    if ($Json) { Emit $root } else { $root | ConvertTo-Json -Depth 6 }
    exit 0
}

if (-not $NoShortcut -and -not (Test-Path $exe)) { Fail '安装包不完整：找不到 AutoFarmConfigurator.exe' }
if (-not (Test-Path (Join-Path $dist 'MLGG.AutoFarm.dll'))) { Fail '安装包不完整：bot\dist 里没有 MLGG.AutoFarm.dll' }

$explicitGameDir = [bool]$GameDir
$found = Find-GameCandidates
if (-not $GameDir) {
    # 工具就放在某个游戏目录里 → 直接装它（双击 install.bat 的常见情况）
    if ($found.preferred) {
        $GameDir = $found.preferred
    } elseif (@($found.candidates).Count -eq 0) {
        Fail @'
找不到游戏目录。请手动指定，例如：
  .\install.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"
'@ 13
    } elseif (@($found.candidates).Count -gt 1) {
        $lines = (@($found.candidates) | ForEach-Object { '  [{0}] {1}' -f $_.platform, $_.path }) -join "`n"
        Fail ("检测到多个游戏安装，请用 -GameDir 指定要连接哪一个：`n" + $lines) 16
    } else {
        $GameDir = @($found.candidates)[0].path
    }
}
if ($explicitGameDir -and -not (Test-GameData $GameDir)) {
    Fail "你指定的目录里没有 muv_luv_girlsgarden*_Data：$GameDir（不是这个游戏的根目录？）" 13
}
if (-not (Test-GameData $GameDir)) {
    Write-Host "  注意：$GameDir 里没看到 muv_luv_girlsgarden*_Data，请确认没选错目录" -ForegroundColor Yellow
}
# 统一成绝对路径：清单里的相对路径、联接目标都依赖它
try { $GameDir = (Resolve-Path -LiteralPath $GameDir -ErrorAction Stop).Path }
catch { Fail "游戏目录不存在或不可访问：$GameDir" 13 }
# 平台只用来写安装记录（steam / dmm / local / manual），认不出就是手输的 e服
foreach ($c in @($found.candidates)) {
    if ($c.path -ieq $GameDir) { $script:Platform = $c.platform; break }
}
Write-Host "游戏目录：$GameDir" -ForegroundColor Green

# 游戏运行时 DLL/联接被占用，装到一半会留下半新半旧的文件，直接拒绝。
if (Test-GameRunning $GameDir) {
    Fail "游戏正在运行：$GameDir`n请先退出游戏，再安装 / 修复联接。" 10
}

# ---------------------------------------------------------------- 只删联接
# 「删除联接」：只移除 BepInEx\plugins\AutoFarm，保留 bot\dist、config.json、rules.txt、BepInEx。
if ($RemoveLink) {
    Step '删除联接'
    $link = Join-Path $GameDir 'BepInEx\plugins\AutoFarm'
    $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if (-not $item) {
        Write-Host "  没有找到联接（可能已经删过了）：$link" -ForegroundColor Yellow
        Emit @{ type = 'done'; mode = 'remove-link'; gameDir = $GameDir; removed = $false }
        exit 0
    }
    if (-not $item.LinkType) {
        Fail ("$link 不是目录联接（可能是手动复制的），为安全起见不自动删除。`n请确认后自己删掉这个目录。") 17
    }
    $oldTarget = ($item.Target -join ';')
    $delErr = Remove-DirectoryLink $link
    if ($delErr) {
        Fail ("联接删不掉：$link`n$(Format-OccupiedHint $GameDir)`n$(Get-LinkDeleteDiagnosis $GameDir)`n技术细节：`n$delErr`n如果还失败，可以在资源管理器里右键删除这个目录联接。") 17
    }
    Write-Host "  已删除联接：$link" -ForegroundColor Green
    Write-Host "  原指向：$oldTarget（bot\dist、config.json、rules.txt 都没有动）" -ForegroundColor DarkGray
    Emit @{ type = 'done'; mode = 'remove-link'; gameDir = $GameDir; removed = $true; target = $oldTarget }
    exit 0
}

# 已有安装记录：保留“这个 BepInEx 是不是我们装的”这一所有权信息
$oldMarker = Read-Marker $marker
if ($oldMarker -and $oldMarker.gameDir -and ($oldMarker.gameDir -ine $GameDir)) {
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
        Write-Marker $marker $GameDir $owned $beVersion $doorstop $script:Platform 'junction'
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
    Emit @{ type = 'done'; gameDir = $GameDir; platform = $script:Platform; mode = 'dry-run' }
    return
}

# 目录联接只支持 NTFS；e服放在 exFAT/移动盘时这里会失败，给明确提示而不是一句 "New-Item 失败"。
if (-not (Test-NtfsVolume $GameDir)) {
    Fail @"
游戏目录所在磁盘不是 NTFS，无法建立目录联接：$GameDir
（e服放在 exFAT/移动硬盘或网络盘时常见）
请把游戏和 AutoFarm 都放到 NTFS 分区，或手动把 bot\dist 复制到 BepInEx\plugins\AutoFarm。
"@ 15
}

if (-not (Test-Path $plugins)) { New-Item -ItemType Directory -Path $plugins -Force | Out-Null }
if ($existing) {
    if ($existing.LinkType) {
        # 刚退出的游戏/扫描中的杀软会短暂占着联接：换几种删除方式并重试，别直接抛 access denied。
        $delErr = Remove-DirectoryLink $target
        if ($delErr) {
            Fail ("旧联接删不掉：$target`n$(Format-OccupiedHint $GameDir)`n$(Get-LinkDeleteDiagnosis $GameDir)`n技术细节：`n$delErr`n可以先用「删除联接」重试，或稍后再安装。") 17
        }
    } else {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        Rename-Item -LiteralPath $target -NewName "AutoFarm.autofarm-bak-$stamp"
    }
    if (Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue) {
        Fail "旧的 AutoFarm 目录删不掉（可能有程序正在占用）：$target" 17
    }
}

# 删除成功后名字可能还处于“删除挂起”，立刻创建会同名冲突；重试即可。
$createErr = Invoke-Retry { New-Item -ItemType Junction -Path $target -Target $dist -ErrorAction Stop | Out-Null }
if ($createErr) {
    Fail ("建立目录联接失败：$target`n$($createErr.Exception.Message)`n$(Format-OccupiedHint $GameDir)`n已自动重试 5 次；仍失败可以稍后再点一次安装。") 15
}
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

Emit @{ type = 'done'; gameDir = $GameDir; platform = $script:Platform; mode = 'junction' }
