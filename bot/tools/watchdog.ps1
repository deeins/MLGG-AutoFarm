# ASCII-only watchdog: keep the maze farm alive (re-arm, relaunch game, recover from blank UI).
$ErrorActionPreference = 'SilentlyContinue'
$bot = Split-Path -Parent $PSScriptRoot          # ...\tool\bot
$dist = Join-Path $bot 'dist'
$log = Join-Path $bot 'logs\watchdog.log'
$armed = Join-Path $dist 'armed.txt'
$status = Join-Path $dist 'status.json'
$buttons = Join-Path $dist 'current_buttons.txt'
$lastRearm = (Get-Date).AddMinutes(-10)
$lastStart = (Get-Date).AddMinutes(-10)
$blankSince = $null

function Log($m) {
    Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format 'MM-dd HH:mm:ss'), $m) -Encoding UTF8
}

function EnsureArmed() {
    if (-not (Test-Path $armed)) {
        Set-Content -Path $armed -Value 'watchdog' -NoNewline -Encoding UTF8
        Log "armed.txt re-created"
    }
}

function StartGame() {
    $script:lastStart = Get-Date
    Start-Process 'steam://rungameid/4789870'
    Log "launch game via steam"
    Start-Sleep -Seconds 90
    EnsureArmed
}

Log "watchdog v2 start"
while ($true) {
    $running = (Get-Process -Name muv_luv_girlsgarden_cl -ErrorAction SilentlyContinue) -ne $null
    if (-not $running) {
        if (((Get-Date) - $lastStart).TotalSeconds -gt 180) { StartGame }
        Start-Sleep -Seconds 20
        continue
    }

    $st = $null
    try { $st = Get-Content $status -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }

    # 3) 主循环 loop 长时间不增长 = 卡死（例如 Lua 协程死锁），重启游戏
    if ($st -and $null -ne $st.loop) {
        if ($null -eq $script:lastLoop -or $st.loop -ne $script:lastLoop) {
            $script:lastLoop = $st.loop
            $script:lastLoopAt = Get-Date
        } elseif ($script:lastLoopAt -and ((Get-Date) - $script:lastLoopAt).TotalSeconds -gt 240) {
            Log "loop stuck at $($st.loop) over 4min -> restart game"
            Stop-Process -Name muv_luv_girlsgarden_cl -Force
            Start-Sleep -Seconds 5
            StartGame
            $script:lastLoopAt = Get-Date
            Start-Sleep -Seconds 20
            continue
        }
    }

    # 1) 脚本自行 stop（跑完/卡死）→ 重新 arm
    if ($st -and $st.stop -and $st.stop -ne '') {
        if (((Get-Date) - $lastRearm).TotalSeconds -gt 60) {
            $lastRearm = Get-Date
            EnsureArmed
            Log ("stopped: {0} -> re-arm" -f $st.stop)
        }
    }

    # 2) 空界面（掉线重连/黑屏）超过 4 分钟 → 重启游戏
    $nBtn = 0
    if (Test-Path $buttons) { $nBtn = (Get-Content $buttons -ErrorAction SilentlyContinue | Measure-Object -Line).Lines }
    if ($nBtn -lt 3) {
        if ($null -eq $blankSince) { $blankSince = Get-Date; Log "blank UI detected" }
        elseif (((Get-Date) - $blankSince).TotalSeconds -gt 360) {
            Log "blank UI over 6min -> restart game"
            Stop-Process -Name muv_luv_girlsgarden_cl -Force
            Start-Sleep -Seconds 5
            $blankSince = $null
            StartGame
        }
    }
    else { $blankSince = $null }

    Start-Sleep -Seconds 20
}
