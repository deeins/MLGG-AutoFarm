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
      .\uninstall.bat -Json           # 给配置器解析的事件流

    只删联接（保留 bot\dist 与配置）用 install.bat -RemoveLink。
#>
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$KeepBepInEx,
    [switch]$DryRun,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

# 配置器按 UTF-8 读 stdout；5.1 默认用控制台代码页，日文/中文路径会变 '?'。
if ($Json) {
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $OutputEncoding = [Console]::OutputEncoding
    } catch { }
}

function Emit([object]$obj) {
    if (-not $Json) { return }
    Write-Output ($obj | ConvertTo-Json -Compress -Depth 8)
}

function Step([string]$m) {
    Emit @{ type = 'step'; text = $m }
    Write-Host ''
    Write-Host "== $m" -ForegroundColor Cyan
}

function Fail([string]$m, [int]$Code = 1) {
    Emit @{ type = 'error'; code = $Code; message = $m }
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit $Code
}

# 卸载结束（保留 BepInEx / 已移除 / DryRun）：统一从配置器能看到一个 done 事件。
function Finish([string]$state) {
    Emit @{ type = 'done'; mode = 'uninstall'; gameDir = $GameDir; bepinex = $state }
    Write-Host ''
    Write-Host '卸载完成。' -ForegroundColor Cyan
    exit 0
}

# 联接删除会被瞬时占用（杀软扫描、刚退出的进程）：重试窗口给到 ~10 秒。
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
# 和 install.ps1 里同一套逻辑：.NET Delete() / cmd rmdir / 句柄 + FileDispositionInfoEx。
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

        var ex = new FILE_DISPOSITION_INFO_EX();
        ex.Flags = 0x1 | 0x2 | 0x10;
        bool ok = SetFileInformationByHandle(h, 21, ref ex, (uint)Marshal.SizeOf(ex));
        int err = ok ? 0 : Marshal.GetLastWin32Error();
        if (!ok && err == 87)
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
        [void]$lines.Add('请直接双击 AutoFarmConfigurator.exe 再试；必要时右键「以管理员身份运行」。')
    } else {
        [void]$lines.Add('游戏目录能写，但联接本身被拒绝删除：先退出游戏 / DMM GAME PLAYER，关掉打开该目录的资源管理器窗口；')
        [void]$lines.Add('安全软件的实时防护也可能拦住，临时加排除或等扫描结束后重试。')
    }
    return ($lines -join "`n")
}

function Remove-DirectoryLink([string]$path, [int]$Rounds = 3) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    if (-not $item.LinkType) { return "$path 不是目录联接，为安全起见不自动删除。" }

    $errors = New-Object System.Collections.ArrayList
    for ($round = 0; $round -lt $Rounds; $round++) {
        try {
            $item.Delete()
            if (-not (Test-Path -LiteralPath $path)) { return $null }
        } catch { [void]$errors.Add('Delete(): ' + $_.Exception.Message) }

        try {
            $null = & cmd.exe /c "rmdir `"$path`"" 2>&1
            if (-not (Test-Path -LiteralPath $path)) { return $null }
        } catch { [void]$errors.Add('rmdir: ' + $_.Exception.Message) }

        if (Initialize-LinkNative) {
            try {
                $code = [AfLinkNative]::DeleteReparsePoint($path)
                if ($code -eq 0 -and -not (Test-Path -LiteralPath $path)) { return $null }
                [void]$errors.Add(("FileDispositionInfoEx: Win32={0}" -f $code))
            } catch { [void]$errors.Add('FileDispositionInfoEx: ' + $_.Exception.Message) }
        }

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
            } catch { return $true }
        }
    }
    return $false
}

$appDir = $PSScriptRoot
# 开发布局：脚本在 packaging\，运行时目录是上一级（和 install.ps1 一致）。
if (-not (Test-Path (Join-Path $appDir 'bot\dist')) -and
    (Test-Path (Join-Path $appDir '..\bot\dist'))) {
    $appDir = (Resolve-Path (Join-Path $appDir '..')).Path
}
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
    Fail @'
找不到游戏目录，请用 -GameDir 指定，例如：
  .\uninstall.bat -GameDir "X:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン"
'@ 13
}
try { $GameDir = (Resolve-Path -LiteralPath $GameDir -ErrorAction Stop).Path }
catch { Fail "游戏目录不存在或不可访问：$GameDir" 13 }
if (Test-GameRunning $GameDir) {
    Fail "游戏正在运行：$GameDir`n请先退出游戏，再卸载。" 10
}

Step '检查补丁 / 联接'
$patches = @(Get-PatchInfo $GameDir)
if ($patches.Count -gt 0) {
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
        $delErr = Remove-DirectoryLink $target
        if ($delErr) {
            Fail ("联接删不掉：$target`n$(Format-OccupiedHint $GameDir)`n$(Get-LinkDeleteDiagnosis $GameDir)`n技术细节：`n$delErr") 17
        }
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
Step '清理 BepInEx'

if ($KeepBepInEx) {
    Write-Host '  -KeepBepInEx：保留 BepInEx 及其文件不动' -ForegroundColor DarkGray
    Finish 'kept'
}
if (-not $m) {
    Write-Host '  BepInEx 不是本安装包装的（没有安装记录），保持不动' -ForegroundColor DarkGray
    Finish 'kept'
}
if ($m.frameworkOwned -ne $true) {
    Write-Host '  BepInEx 是安装前就有的（安装记录里 frameworkOwned=false），保持不动' -ForegroundColor DarkGray
    Finish 'kept'
}
if (-not (Test-BepInEx6 $GameDir)) {
    Write-Host '  游戏里已经没有 BepInEx 6 了，只清理安装记录' -ForegroundColor DarkGray
    if (-not $DryRun) { Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue }
    Finish 'kept'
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
    Finish 'kept'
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
    Finish 'kept-foreign'
}

# 到这里说明：BepInEx 是我们装的、没有别的插件、共享文件也没被改过 —— 可以精确删
if ($DryRun) {
    Write-Host "  [DryRun] 将按清单删除 $($manifest.Count) 个文件，并清掉 interop\cache\ 等运行期产物" -ForegroundColor Yellow
    Write-Host "  [DryRun] 不会动游戏本体和 AutoFarm 文件夹" -ForegroundColor Yellow
    Finish 'dry-run'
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
    Finish 'kept-changed'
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
    Write-Host "  如果不再需要，直接删除整个 AutoFarm 文件夹即可：$appDir" -ForegroundColor DarkGray
    Finish 'removed'
}
