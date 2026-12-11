#Requires -Version 5.1
<#
.SYNOPSIS
    对比工作区（当前目录）和正式仓库（另一个 git 仓库），列出 / 同步差异。

.DESCRIPTION
    工作区通常是游戏目录下的开发副本，没有 git；正式仓库是 E:\work\... 这种
    独立 git 仓库。这个脚本充当两者之间的 diff 工具：

      1. 按「源码范围」过滤工作区（排除构建产物、日志、发布包、72MB 内置 BepInEx 等）；
      2. 与目标仓库逐文件比对哈希，输出 A（新增）/ M（修改）/ D（目标多出）；
      3. 加 -Apply 才真正复制/删除；加 -Commit 再 git add + commit。

    默认是 dry-run，只报告不改动。差异存在时退出码为 2（方便脚本判断）。

.PARAMETER Target
    正式仓库目录（必须是 git 仓库）。也可以设置环境变量 MLGG_REPO_DIR。

.PARAMETER Apply
    把 A/M 复制过去，并按 -Prune 的规则删除多余文件。

.PARAMETER Prune
    配合 -Apply：删除目标里「源码范围内但工作区已不存在」的文件。
    目标里不在源码范围的文件（例如 LICENSE）默认不动。

.PARAMETER Commit
    配合 -Apply：git add -A 后提交，提交说明由 -Message 指定。

.PARAMETER Keep
    目标里允许存在、但工作区没有的文件（默认 LICENSE），不会被判成 D。

.EXAMPLE
    pwsh -File tools\sync_to_repo.ps1 -Target E:\work\OtherWork\MLGG-AutoFarm
    pwsh -File tools\sync_to_repo.ps1 -Target ... -Patch        # 同时打印修改文件的文本 diff
    pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply         # 同步文件（不删多余）
    pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Prune  # 同步并删除已移除的文件
    pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Prune -Commit -Message "feat: ..."
#>
[CmdletBinding()]
param(
    [string]$Target = $env:MLGG_REPO_DIR,
    [switch]$Apply,
    [switch]$Prune,
    [switch]$Commit,
    [string]$Message,
    [string[]]$Keep = @('LICENSE'),
    [switch]$Patch,
    [switch]$ShowExcluded
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# 仓库根用标记定位（VERSION + bot\），不依赖脚本自己所在的目录层级/名字
$root = Get-RepoRoot -StartPath $PSScriptRoot

function Step([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "   $m" -ForegroundColor DarkGray }
function Good([string]$m) { Write-Host "   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   ! $m" -ForegroundColor Yellow }
# 调 git：把 stderr 的 warning/hint 过滤掉，避免 $ErrorActionPreference='Stop' 把
# "LF will be replaced by CRLF" 这类提示当成致命错误（PowerShell 5.1 的已知行为）。
function Invoke-Git {
    param([string[]]$GitArgs)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & git @GitArgs 2>&1
        return @($out | Where-Object { "$_" -notmatch '^(warning|hint):' })
    } finally {
        $ErrorActionPreference = $prev
    }
}
function Fail([string]$m) {
    Write-Host ''
    Write-Host $m -ForegroundColor Red
    Write-Host ''
    exit 1
}

if (-not $Target) {
    Fail @'
缺少目标仓库。用 -Target 指定，或设置环境变量：
  $env:MLGG_REPO_DIR = "E:\work\OtherWork\MLGG-AutoFarm"
'@
}
if (-not (Test-Path -LiteralPath $Target)) { Fail "目标不存在：$Target" }
$Target = (Resolve-Path -LiteralPath $Target).Path.TrimEnd('\')
if (-not (Test-Path (Join-Path $Target '.git'))) { Fail "$Target 不是 git 仓库（缺 .git）" }

# ---------------------------------------------------------------- 收集两侧
Step "对比：$root  ->  $Target"

$srcFiles = @(Get-RepoSourceFiles -RepoRoot $root)
$srcHash = @{}
foreach ($f in $srcFiles) {
    $rel = $f.FullName.Substring($root.Length + 1)
    $srcHash[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
}

$allTarget = @(Get-ChildItem -LiteralPath $Target -Recurse -File -Force |
               Where-Object { $_.FullName -notmatch '\\\.git\\' })
$tgtHash = @{}
foreach ($f in $allTarget) {
    $tgtHash[$f.FullName.Substring($Target.Length + 1)] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
}

$added = @($srcHash.Keys | Where-Object { -not $tgtHash.ContainsKey($_) } | Sort-Object)
$modified = @($srcHash.Keys | Where-Object { $tgtHash.ContainsKey($_) -and $srcHash[$_] -ne $tgtHash[$_] } | Sort-Object)
$removedAll = @($tgtHash.Keys | Where-Object { -not $srcHash.ContainsKey($_) } | Sort-Object)
$extra = @($removedAll | Where-Object { -not ($Keep -contains $_) -and -not ($Keep -contains (Split-Path -Leaf $_)) } | Sort-Object)

# 统计被过滤掉的东西（给个规模感，证明没漏拷源码）
$allSrc = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue)
$excluded = @($allSrc | Where-Object { -not (Test-SourcePath ($_.FullName.Substring($root.Length + 1))) })

Info ("工作区：{0} 个文件，源码范围内 {1} 个；被过滤 {2} 个（构建产物/日志/发布包）" -f $allSrc.Count, $srcFiles.Count, $excluded.Count)
Info ("目标：  {0} 个文件（不含 .git）" -f $allTarget.Count)

if ($added.Count -eq 0 -and $modified.Count -eq 0 -and $extra.Count -eq 0) {
    if (-not $Commit) {
        Good '两边一致，没有需要同步的改动'
        exit 0
    }
    # 文件层面一致，但目标仓库可能还有之前遗留的未提交改动：交给下面的 git 段处理
    Good '文件层面已一致；检查目标仓库的 git 是否有待提交改动'
}

Write-Host ''
Write-Host ("新增 {0} · 修改 {1} · 待删除 {2}" -f $added.Count, $modified.Count, $extra.Count) -ForegroundColor Magenta

if ($added.Count) {
    Write-Host "`n--- A 新增（工作区有、目标没有）---" -ForegroundColor Green
    foreach ($rel in $added) { Write-Host ("  + {0}  ({1:N0} B)" -f $rel, (Get-Item (Join-Path $root $rel)).Length) }
}
if ($modified.Count) {
    Write-Host "`n--- M 修改 ---" -ForegroundColor Yellow
    foreach ($rel in $modified) {
        $s = Get-Item (Join-Path $root $rel)
        $t = Get-Item (Join-Path $Target $rel)
        Write-Host ("  * {0}  {1:N0} B  {2}  (目标里是 {3}, {4})" -f `
            $rel, $s.Length, $s.LastWriteTime.ToString('MM-dd HH:mm'), $t.LastWriteTime.ToString('MM-dd HH:mm'), ("{0:N0} B" -f $t.Length))
    }
}
if ($extra.Count) {
    Write-Host "`n--- D 目标多出（工作区已删除，-Apply -Prune 时才会删）---" -ForegroundColor DarkYellow
    foreach ($rel in $extra) { Write-Host "  - $rel" }
}
$kept = @($removedAll | Where-Object { $extra -notcontains $_ })
if ($kept.Count) {
    Write-Host "`n--- 保留（目标独有，不在源码范围）---" -ForegroundColor DarkGray
    foreach ($rel in $kept) { Write-Host "  = $rel" }
}

if ($ShowExcluded) {
    Write-Host "`n--- 被过滤、不会同步的文件（前 40 个）---" -ForegroundColor DarkGray
    $excluded | Select-Object -First 40 | ForEach-Object { Write-Host ("  x " + $_.FullName.Substring($root.Length + 1)) -ForegroundColor DarkGray }
}

if ($Patch) {
    foreach ($rel in $modified) {
        if ($rel -match '\.(dll|png|ico|xlsx|zip|pdf)$') { Info "跳过二进制：$rel"; continue }
        if ((Get-Item (Join-Path $root $rel)).Length -gt 200KB) { Info "跳过过大的文件：$rel"; continue }
        Write-Host "`n--- diff $rel ---" -ForegroundColor Cyan
        # 先收进数组再截断，避免管道提前关闭把 git 杀掉
        $lines = @(Invoke-Git @('-c','core.autocrlf=false','diff','--no-index','--no-color','--', (Join-Path $Target $rel), (Join-Path $root $rel)))
        $body = @($lines | Select-Object -Skip 4)
        foreach ($l in @($body | Select-Object -First 80)) { Write-Host "  $l" }
        if ($body.Count -gt 80) { Info ("... 省略 {0} 行" -f ($body.Count - 80)) }
    }
}

# ---------------------------------------------------------------- 落盘
if (-not $Apply) {
    Write-Host ''
    Write-Host '以上只是预览。要真正同步就加 -Apply（删除多余文件还需 -Prune）：' -ForegroundColor DarkGray
    Write-Host ("  pwsh -File tools\sync_to_repo.ps1 -Target `"{0}`" -Apply -Prune" -f $Target) -ForegroundColor DarkGray
    exit 2
}

Step '同步文件'
foreach ($rel in ($added + $modified)) {
    $dst = Join-Path $Target $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $root $rel) -Destination $dst -Force
}
if ($added.Count + $modified.Count -gt 0) { Good ("已复制 {0} 个文件" -f ($added.Count + $modified.Count)) }

if ($Prune -and $extra.Count -gt 0) {
    foreach ($rel in $extra) {
        Remove-Item -LiteralPath (Join-Path $Target $rel) -Force -ErrorAction SilentlyContinue
        # 顺手清掉空目录
        $dir = Split-Path -Parent (Join-Path $Target $rel)
        while ($dir -and $dir.StartsWith($Target) -and (Test-Path $dir) -and
               @(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0) {
            Remove-Item -LiteralPath $dir -Force
            $dir = Split-Path -Parent $dir
        }
    }
    Good ("已删除 {0} 个多余文件" -f $extra.Count)
} elseif ($extra.Count -gt 0) {
    Warn ("有 {0} 个目标多出的文件没删；要删加 -Prune" -f $extra.Count)
}

# ---------------------------------------------------------------- git
Step '目标仓库 git 状态'
Invoke-Git @('-C', $Target, 'status', '--short') | ForEach-Object { Write-Host "   $_" }
$pending = @(Invoke-Git @('-C', $Target, 'status', '--porcelain'))

if ($Commit) {
    if ($pending.Count -eq 0) { Good '没有变更，无需提交'; exit 0 }
    if (-not $Message) { Fail '加 -Commit 时必须给 -Message "提交说明"' }
    Invoke-Git @('-C', $Target, 'add', '-A')
    if ($LASTEXITCODE -ne 0) { Fail 'git add 失败' }
    Invoke-Git @('-C', $Target, 'commit', '-m', $Message)
    if ($LASTEXITCODE -ne 0) { Fail 'git commit 失败' }
    Write-Host ''
    Invoke-Git @('-C', $Target, 'log', '--oneline', '-1')
} else {
    Write-Host ''
    Write-Host '确认无误后提交：' -ForegroundColor DarkGray
    Write-Host ("  git -C `"{0}`" add -A; git -C `"{0}`" commit -m `"chore: 同步工作区改动`"" -f $Target) -ForegroundColor DarkGray
}
