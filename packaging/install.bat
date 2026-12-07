@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if errorlevel 1 (
    echo.
    echo [FAILED] Read the message above.
) else (
    echo.
    echo [OK] Installation finished.
)
echo.
echo Press any key to close this window.
pause >nul
