@echo off
REM Deploy Qt runtime next to the exe so it can be started by double-click.
REM Qt is located via env.bat (AF_QT / QTDIR / auto-detect).
setlocal
cd /d "%~dp0"
call "%~dp0env.bat"
if errorlevel 1 exit /b 1
set "QT=%AF_QT%"
set "OUT=build"

if not exist "%OUT%\AutoFarmConfigurator.exe" (
    echo [ERROR] Missing %OUT%\AutoFarmConfigurator.exe, run build.bat first
    exit /b 1
)

echo === copy Qt dll ===
copy /y "%QT%\bin\Qt6Core.dll"    "%OUT%\" >nul
copy /y "%QT%\bin\Qt6Gui.dll"     "%OUT%\" >nul
copy /y "%QT%\bin\Qt6Widgets.dll" "%OUT%\" >nul
copy /y "%QT%\bin\Qt6Svg.dll"     "%OUT%\" >nul

echo === copy platform plugin ===
if not exist "%OUT%\platforms" mkdir "%OUT%\platforms"
copy /y "%QT%\plugins\platforms\qwindows.dll" "%OUT%\platforms\" >nul

echo === copy style plugin ===
if not exist "%OUT%\styles" mkdir "%OUT%\styles"
copy /y "%QT%\plugins\styles\qmodernwindowsstyle.dll" "%OUT%\styles\" >nul

echo === done ===
echo You can now double-click %OUT%\AutoFarmConfigurator.exe
exit /b 0
