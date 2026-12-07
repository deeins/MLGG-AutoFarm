# ASCII-only: Windows PowerShell 5.1 decodes BOM-less UTF-8 as ANSI.
# 用仓库自身位置定位 stage2/dist，不再按游戏目录猜。
param(
    [int]$Minutes = 8
)
$root = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'bot'
$stage = Join-Path $root 'stage2'
$dist = Join-Path $root 'dist'
$log = Join-Path $root 'swap.log'

Add-Type @'
using System;using System.Text;using System.Runtime.InteropServices;
public class WG3 {
 public delegate bool EnumProc(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
}
'@
function GameRunning {
  $script:found = $false
  $cb = [WG3+EnumProc]{ param($h,$l)
    $sb = New-Object System.Text.StringBuilder 256
    [void][WG3]::GetWindowTextW($h,$sb,256)
    if ($sb.ToString() -match 'MUV-LUV GIRLS GARDEN') { $script:found = $true }
    return $true }
  [void][WG3]::EnumWindows($cb,[IntPtr]::Zero)
  return $script:found
}

"watch start $(Get-Date -Format HH:mm:ss) running=$(GameRunning) root=$root" | Set-Content $log -Encoding UTF8
$deadline = (Get-Date).AddMinutes($Minutes)
while ((Get-Date) -lt $deadline) {
  if (-not (GameRunning)) { break }
  Start-Sleep -Milliseconds 400
}
if (GameRunning) { "TIMEOUT_STILL_RUNNING" | Add-Content $log -Encoding UTF8; return }

"game closed $(Get-Date -Format HH:mm:ss), copying" | Add-Content $log -Encoding UTF8
Start-Sleep -Milliseconds 1500
Get-ChildItem $stage -Filter *.dll | Copy-Item -Destination $dist -Force
"copied size=$((Get-Item (Join-Path $dist 'MLGG.AutoFarm.dll')).Length)" | Add-Content $log -Encoding UTF8
"DONE_SWAP" | Add-Content $log -Encoding UTF8

