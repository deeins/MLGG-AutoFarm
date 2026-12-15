@echo off
setlocal
rem 更新会重命名 AutoFarm 目录，CWD 必须离开它，否则 rename 会失败。
cd /d "%TEMP%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" %*
set RC=%ERRORLEVEL%
if not "%RC%"=="0" (
    echo.
    echo [FAILED] exit=%RC%
)
echo.
echo Press any key to close this window.
pause >nul
exit /b %RC%
