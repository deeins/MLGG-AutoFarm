#Requires -Version 5.1
<#
    发布前测试更新器：把「已安装的 AutoFarm」复制到临时沙箱，用本地候选包跑一遍
    update.ps1，检查版本、用户配置保留、rules.txt.new、state.json、回滚。

    为什么需要它：正式更新走 GitHub Release，但发版前新包还没上传。
    这个脚本不联网、不碰真实安装目录，只操作 %TEMP% 下的副本。

    用法：
      .\tools\test_update.ps1 -InstalledDir "D:\test\AutoFarm" -PackageZip "D:\out\pkg.zip"
      .\tools\test_update.ps1 ... -Apply          # 不只 -WhatIf，真正替换沙箱目录
      .\tools\test_update.ps1 ... -Apply -Rollback # 再测回滚
      .\tools\test_update.ps1 ... -Keep           # 保留沙箱便于排查
      .\tools\test_update.ps1 ... -SumsFile "...\SHA256SUMS.txt"
      .\tools\test_update.ps1 ... -Force          # 同版本也重装（修复）

    退出码：0 全部通过；1 有检查失败；2 参数/环境问题。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$InstalledDir,
    [Parameter(Mandatory = $true)][string]$PackageZip,
    [string]$SumsFile,
    [switch]$Apply,
    [switch]$Rollback,
    [switch]$Keep,
    [switch]$Force,
    [string[]]$Preserve = @('bot\dist\config.json', 'bot\dist\rules.txt', 'bot\dist\textmap\custom.json')
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$updateScript = Join-Path $root 'packaging\update.ps1'
if (-not (Test-Path -LiteralPath $updateScript)) { Write-Host "找不到 $updateScript" -ForegroundColor Red; exit 2 }
if (-not (Test-Path -LiteralPath $InstalledDir)) { Write-Host "找不到 -InstalledDir：$InstalledDir" -ForegroundColor Red; exit 2 }
if (-not (Test-Path -LiteralPath $PackageZip)) { Write-Host "找不到 -PackageZip：$PackageZip" -ForegroundColor Red; exit 2 }
$InstalledDir = (Resolve-Path -LiteralPath $InstalledDir).Path
$PackageZip = (Resolve-Path -LiteralPath $PackageZip).Path
if (-not (Test-Path (Join-Path $InstalledDir 'build-info.json'))) { Write-Host "-InstalledDir 不是 AutoFarm 目录" -ForegroundColor Red; exit 2 }

$failures = New-Object System.Collections.ArrayList
function Check([bool]$ok, [string]$what, [string]$detail = '') {
    if ($ok) { Write-Host ("  [PASS] " + $what) -ForegroundColor Green }
    else {
        Write-Host ("  [FAIL] " + $what + $(if ($detail) { "  -> $detail" } else { '' })) -ForegroundColor Red
        [void]$failures.Add($what)
    }
}
function HashOf([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
}
function Get-PkgVersion([string]$zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $e = $z.GetEntry('AutoFarm/build-info.json')
        if (-not $e) { return $null }
        $sr = New-Object IO.StreamReader($e.Open())
        try { return ([string](($sr.ReadToEnd() | ConvertFrom-Json).version)) } finally { $sr.Dispose() }
    } finally { $z.Dispose() }
}

function Get-PkgManifest([string]$zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $e = $z.GetEntry('AutoFarm/build-info.json')
        if (-not $e) { return @{} }
        $sr = New-Object IO.StreamReader($e.Open())
        try { $bi = $sr.ReadToEnd() | ConvertFrom-Json } finally { $sr.Dispose() }
        $m = @{}
        foreach ($f in @($bi.files)) {
            if ($f -and $f.path) { $m[([string]$f.path).Replace('\', '/')] = ([string]$f.sha256).ToLower() }
        }
        return $m
    } finally { $z.Dispose() }
}

$pkgVersion = Get-PkgVersion $PackageZip
if (-not $pkgVersion) { Write-Host "候选包里没有 AutoFarm/build-info.json" -ForegroundColor Red; exit 2 }
$pkgMan = Get-PkgManifest $PackageZip
$beforeVersion = [string]((Get-Content (Join-Path $InstalledDir 'build-info.json') -Raw | ConvertFrom-Json).version)

$sandboxRoot = Join-Path $env:TEMP ('mlgg-update-test-' + [guid]::NewGuid().ToString('N'))
$sandbox = Join-Path $sandboxRoot 'AutoFarm'
Write-Host ''
Write-Host '=== 更新器发布前测试 ===' -ForegroundColor Cyan
Write-Host ("安装副本：{0}（{1}）" -f $InstalledDir, $beforeVersion)
Write-Host ("候选包：  {0}（{1}）" -f $PackageZip, $pkgVersion)
Write-Host ("沙箱：    {0}" -f $sandbox)

function Invoke-Update([string[]]$extra) {
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $updateScript,
              '-AppDir', $sandbox, '-FromZip', $PackageZip) + $extra
    if ($SumsFile) { $args += @('-SumsFile', $SumsFile) }
    & powershell.exe @args 2>&1 | ForEach-Object { Write-Host $_ }
    return $LASTEXITCODE
}

try {
    New-Item -ItemType Directory -Path $sandboxRoot -Force | Out-Null
    robocopy $InstalledDir $sandbox /E /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { Write-Host "复制安装副本失败（robocopy $LASTEXITCODE）" -ForegroundColor Red; exit 2 }

    # 记录更新前的用户文件哈希
    $beforeHash = @{}
    foreach ($rel in $Preserve) { $beforeHash[$rel] = HashOf (Join-Path $sandbox $rel) }

    Write-Host ''
    Write-Host '--- 1) -WhatIf 计划 ---' -ForegroundColor Cyan
    $code = Invoke-Update @('-WhatIf')
    Check ($code -eq 0) '计划生成（-WhatIf）' "exit=$code"

    if ($Apply) {
        Write-Host ''
        Write-Host '--- 2) 应用更新 ---' -ForegroundColor Cyan
        $forceArgs = @()
        if ($Force) { $forceArgs += '-Force' }
        $code = Invoke-Update $forceArgs
        Check ($code -eq 0) '应用更新' "exit=$code"

        $afterVersion = [string]((Get-Content (Join-Path $sandbox 'build-info.json') -Raw | ConvertFrom-Json).version)
        Check ($afterVersion -eq $pkgVersion) '版本号已更新' "实际 $afterVersion"

        foreach ($rel in $Preserve) {
            $after = HashOf (Join-Path $sandbox $rel)
            if ($null -eq $beforeHash[$rel]) { continue }
            # 只有“用户改过、且新包内容不同”的文件才要求原样保留；
            # 其余情况更新覆盖是预期行为。
            $pkgHash = $pkgMan[$rel.Replace('\', '/')]
            $userModified = ($pkgHash -and $beforeHash[$rel] -ne $pkgHash)
            if ($userModified -and $pkgVersion -ne $beforeVersion) {
                Check ($after -eq $beforeHash[$rel]) ("保留用户文件：$rel")
                if ($rel -match 'rules\.txt$') {
                    Check (Test-Path -LiteralPath (Join-Path $sandbox ($rel + '.new'))) '冲突时生成 rules.txt.new'
                }
            }
        }

        $statePath = Join-Path $sandbox '.update\state.json'
        Check (Test-Path -LiteralPath $statePath) '生成 .update\state.json'
        if (Test-Path -LiteralPath $statePath) {
            $state = Get-Content $statePath -Raw | ConvertFrom-Json
            Check ($state.version -eq $pkgVersion) 'state.version 正确' ("实际 " + $state.version)
        }
        $olds = @(Get-ChildItem -Path $sandboxRoot -Directory -Filter 'AutoFarm.old-*' -ErrorAction SilentlyContinue)
        Check ($olds.Count -ge 1) '保留上一版目录（AutoFarm.old-*）'

        if ($Rollback) {
            Write-Host ''
            Write-Host '--- 3) 回滚 ---' -ForegroundColor Cyan
            $code = Invoke-Update @('-Rollback')
            Check ($code -eq 0) '回滚' "exit=$code"
            $backVersion = [string]((Get-Content (Join-Path $sandbox 'build-info.json') -Raw | ConvertFrom-Json).version)
            Check ($backVersion -eq $beforeVersion) '回滚后的版本正确' "实际 $backVersion"
            foreach ($rel in $Preserve) {
                if ($null -eq $beforeHash[$rel]) { continue }
                Check ((HashOf (Join-Path $sandbox $rel)) -eq $beforeHash[$rel]) ("回滚后用户文件未变：$rel")
            }
        }
    }
} finally {
    if (-not $Keep -and (Test-Path -LiteralPath $sandboxRoot)) {
        Remove-Item -LiteralPath $sandboxRoot -Recurse -Force -ErrorAction SilentlyContinue
    } elseif ($Keep) {
        Write-Host ''
        Write-Host ("沙箱保留在：{0}" -f $sandboxRoot) -ForegroundColor Yellow
    }
}

Write-Host ''
if ($failures.Count -eq 0) {
    Write-Host '结果：全部通过' -ForegroundColor Green
    exit 0
}
Write-Host ("结果：{0} 项失败" -f $failures.Count) -ForegroundColor Red
$failures | ForEach-Object { Write-Host ("  - " + $_) -ForegroundColor Red }
exit 1
