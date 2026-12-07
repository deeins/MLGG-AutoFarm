# ASCII-safe header note for Windows PowerShell 5.1:
# This file is UTF-8 with BOM (Chinese messages).
#
# 把 bot/scripts/ 下的模块按 build_order.txt 合成 dist/logic.lua。
# 为什么是“合成”而不是 require：
#   - 引擎只加载 dist/logic.lua，改成多文件 require 需要改 C# 并重启游戏；
#   - 合成后仍是一个 Lua chunk，模块之间可以直接引用前面定义的 local，
#     写法和单文件完全一样，热加载也照旧（dist/logic.lua 的 mtime 变化即重载）。
#
# 用法：
#   pwsh -File bot/tools/sync_scripts.ps1              # 合成 + 语法检查 + 部署
#   pwsh -File bot/tools/sync_scripts.ps1 -CheckOnly   # 只合成并检查，不写 dist
param(
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$root    = Split-Path -Parent $PSScriptRoot          # bot/
$src     = Join-Path $root 'scripts'
$dist    = Join-Path $root 'dist'
$order   = Join-Path $src 'build_order.txt'
$checker = Join-Path (Split-Path -Parent $root) 'research\luacheck\out\luacheck.exe'
$target  = Join-Path $dist 'logic.lua'

if (-not (Test-Path $src))   { throw "找不到脚本目录: $src" }
if (-not (Test-Path $order)) { throw "找不到模块顺序文件: $order" }
if (-not (Test-Path $dist))  { throw "找不到部署目录: $dist" }

$modules = Get-Content -LiteralPath $order -Encoding UTF8 |
    ForEach-Object { $_.Trim() } |
    Where-Object { $_ -and -not $_.StartsWith('#') }

if ($modules.Count -eq 0) { throw "build_order.txt 里没有模块" }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('-- ============================================================')
[void]$sb.AppendLine('-- 自动生成：请勿直接编辑这个文件（dist/logic.lua）')
[void]$sb.AppendLine('-- 源文件：bot/scripts/  合成顺序：build_order.txt')
[void]$sb.AppendLine('-- 生成时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
[void]$sb.AppendLine('-- ============================================================')

$missing = @()
foreach ($rel in $modules) {
    $p = Join-Path $src $rel
    if (-not (Test-Path $p)) { $missing += $rel; continue }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('-- ===== ' + $rel + ' =====')
    [void]$sb.AppendLine((Get-Content -LiteralPath $p -Raw -Encoding UTF8).TrimEnd())
}
if ($missing.Count -gt 0) { throw ("缺少模块: " + ($missing -join ', ')) }

$tmp = Join-Path $dist ('.logic.' + [guid]::NewGuid().ToString('N') + '.tmp')
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($tmp, $sb.ToString(), $utf8)

try {
    if (-not $CheckOnly -and (Test-Path $checker)) {
        $out = & $checker $tmp 2>&1 | Out-String
        if ($out -match 'SYNTAX:') {
            Write-Host "语法错误，已保留旧的 dist/logic.lua：" -ForegroundColor Red
            Write-Host $out
            return
        }
        Write-Host ("语法检查通过（{0} 个模块，{1:N0} 字节）" -f $modules.Count, (Get-Item $tmp).Length) -ForegroundColor Green
    }

    if ($CheckOnly) {
        Write-Host ("check only：{0} 个模块，{1:N0} 字节，未写入 dist" -f $modules.Count, (Get-Item $tmp).Length) -ForegroundColor Cyan
        return
    }

    Move-Item -LiteralPath $tmp -Destination $target -Force
    Write-Host ("已部署 dist/logic.lua：{0} 个模块，{1:N0} 字节" -f $modules.Count, (Get-Item $target).Length) -ForegroundColor Green
    Write-Host "在配置器里点「停止」再点「开始」即可让脚本重新加载。" -ForegroundColor Cyan
}
finally {
    if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
