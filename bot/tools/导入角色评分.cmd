@echo off
rem ============================================================
rem  Character scoring: import bot\data\scoring\characters.xlsx
rem  -> bot\scripts\maze\45_helper_meta.lua (HELPER_META + HELPER_SCORE_CFG)
rem  Location: tool\bot\tools\  -> cds up to the project root (tool\)
rem
rem  Shows what will be generated, press y to write and rebuild dist.
rem
rem  Keep this file ASCII-only (cmd mangles non-ASCII in .bat/.cmd).
rem ============================================================
setlocal
cd /d "%~dp0..\.."

set "PY="
call :try "%~dp0python\python.exe"
if defined PY goto :found
call :try "%~dp0..\..\.venv\Scripts\python.exe"
if defined PY goto :found
for /d %%D in ("%USERPROFILE%\.dsh\dsh-runtimes\*") do (
    if not defined PY call :try "%%~D\dependencies\python\python.exe"
)
if defined PY goto :found
for /f "delims=" %%P in ('where python 2^>nul') do (
    if not defined PY call :try "%%~P"
)
if defined PY goto :found

echo.
echo [ERROR] No Python with openpyxl found.
echo         Expected the bundled runtime at: bot\tools\python\python.exe
echo         Or run: python -m pip install openpyxl
echo.
pause
exit /b 1

:found
echo Python: %PY%
"%PY%" "bot\tools\scoring\char_apply.py" --ask
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" echo [ERROR] char_apply.py exited with code %RC%
echo Press any key to close this window...
pause >nul
exit /b %RC%

rem ---------- helper: %1 = python path, keep only if openpyxl imports ----------
:try
if defined PY exit /b 0
if not exist "%~1" exit /b 0
"%~1" -c "import openpyxl" >nul 2>&1
if not errorlevel 1 set "PY=%~1"
exit /b 0
