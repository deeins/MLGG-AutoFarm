@echo off
rem Debug launcher: keeps a console open and redirects stdout/stderr to run.log.
rem Use this only when the configurator fails to start (Qt plugin path problems).
setlocal
cd /d "%~dp0"
call "%~dp0env.bat"
if errorlevel 1 pause & exit /b 1
set "QT=%AF_QT%"
set "PATH=%QT%\bin;%PATH%"
set "QT_PLUGIN_PATH=%QT%\plugins"
set "QT_DEBUG_PLUGINS=1"
"build\AutoFarmConfigurator.exe" > "run.log" 2>&1
echo EXIT=%ERRORLEVEL% >> "run.log"
type "run.log"
pause
