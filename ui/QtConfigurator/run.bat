@echo off
REM Run the configurator with the Qt runtime from AF_QT (located by env.bat).
setlocal
cd /d "%~dp0"
call "%~dp0env.bat"
if errorlevel 1 exit /b 1
set "QT=%AF_QT%"
set "PATH=%QT%\bin;%PATH%"
set "QT_PLUGIN_PATH=%QT%\plugins"
set "QT_DEBUG_PLUGINS=1"
"build\AutoFarmConfigurator.exe" > "run.log" 2>&1
echo EXIT=%ERRORLEVEL% >> "run.log"
