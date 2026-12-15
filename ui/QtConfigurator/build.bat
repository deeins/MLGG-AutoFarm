@echo off
setlocal
cd /d "%~dp0"

rem Locate Qt6 (msvc*_64) and VS2022 vcvars64.bat; env vars AF_QT / AF_VCVARS / QTDIR win.
call "%~dp0env.bat"
if errorlevel 1 goto :fail
set "VC=%AF_VCVARS%"
set "QT=%AF_QT%"

rem %1 = output dir, %2 = version (defaults to ..\..\VERSION)
set "OUT=%~1"
if "%OUT%"=="" set "OUT=build"
set "VER=%~2"
if "%VER%"=="" if exist "%~dp0..\..\VERSION" for /f "usebackq delims=" %%v in ("%~dp0..\..\VERSION") do set "VER=%%v"
if "%VER%"=="" set "VER=0.0.0"

call "%VC%" >nul 2>&1

if exist "%OUT%" rmdir /s /q "%OUT%"
mkdir "%OUT%"

echo === moc ===
"%QT%\bin\moc.exe" src\MainWindow.h -o "%OUT%\moc_MainWindow.cpp"
if errorlevel 1 goto :fail
"%QT%\bin\moc.exe" src\ConnectDialog.h -o "%OUT%\moc_ConnectDialog.cpp"
if errorlevel 1 goto :fail
"%QT%\bin\moc.exe" src\UpdateDialog.h -o "%OUT%\moc_UpdateDialog.cpp"
if errorlevel 1 goto :fail
"%QT%\bin\moc.exe" src\ScoringModel.h -o "%OUT%\moc_ScoringModel.cpp"
if errorlevel 1 goto :fail
"%QT%\bin\moc.exe" src\ScoringClient.h -o "%OUT%\moc_ScoringClient.cpp"
if errorlevel 1 goto :fail
"%QT%\bin\moc.exe" src\ScoringPage.h -o "%OUT%\moc_ScoringPage.cpp"
"%QT%\bin\moc.exe" src\ScoringDelegate.h -o "%OUT%\moc_ScoringDelegate.cpp"
if errorlevel 1 goto :fail

echo === i18n ===
rem .ts files are in the repo; .qm are generated into OUT so the source tree stays clean.
rem They are then embedded next to the Qt translations below.
if exist "i18n\af_ja.ts" (
    "%QT%\bin\lrelease.exe" "i18n\af_ja.ts" -qm "%OUT%\af_ja.qm"
    if errorlevel 1 goto :fail
)
if exist "i18n\af_en.ts" (
    "%QT%\bin\lrelease.exe" "i18n\af_en.ts" -qm "%OUT%\af_en.qm"
    if errorlevel 1 goto :fail
)
if exist "%QT%\translations\qtbase_ja.qm" copy /y "%QT%\translations\qtbase_ja.qm" "%OUT%\" >nul
if exist "%QT%\translations\qtbase_zh_CN.qm" copy /y "%QT%\translations\qtbase_zh_CN.qm" "%OUT%\" >nul

echo === winres ===
powershell -NoProfile -ExecutionPolicy Bypass -File "mkres.ps1" -Version "%VER%" -OutDir "%OUT%"
if errorlevel 1 goto :fail

echo === rcc ===
"%QT%\bin\rcc.exe" -name theme theme.qrc -o "%OUT%\qrc_theme.cpp"
if errorlevel 1 goto :fail
if exist "%OUT%\i18n.qrc" (
    "%QT%\bin\rcc.exe" -name i18n "%OUT%\i18n.qrc" -o "%OUT%\qrc_i18n.cpp"
) else (
    echo // no .qm, i18n resource skipped > "%OUT%\qrc_i18n.cpp"
)
if errorlevel 1 goto :fail
if exist "%OUT%\appicon.qrc" (
    "%QT%\bin\rcc.exe" -name appicon "%OUT%\appicon.qrc" -o "%OUT%\qrc_appicon.cpp"
) else (
    echo // no app.png, icon resource skipped > "%OUT%\qrc_appicon.cpp"
)
if errorlevel 1 goto :fail

echo === cl ===
cl /nologo /std:c++17 /Zc:__cplusplus /permissive- /utf-8 /EHsc /MD /O2 /W3 ^
   /I "%QT%\include" /I "%QT%\include\QtWidgets" /I "%QT%\include\QtCore" /I "%QT%\include\QtGui" ^
   src\main.cpp src\MainWindow.cpp src\ConnectDialog.cpp src\UpdateDialog.cpp src\Config.cpp src\Catalog.cpp src\I18n.cpp src\ScoringModel.cpp src\ScoringClient.cpp src\ScoringPage.cpp src\ScoringDelegate.cpp ^
   "%OUT%\moc_MainWindow.cpp" "%OUT%\moc_ConnectDialog.cpp" "%OUT%\moc_UpdateDialog.cpp" "%OUT%\moc_ScoringModel.cpp" "%OUT%\moc_ScoringClient.cpp" "%OUT%\moc_ScoringPage.cpp" "%OUT%\moc_ScoringDelegate.cpp" "%OUT%\qrc_theme.cpp" "%OUT%\qrc_appicon.cpp" "%OUT%\qrc_i18n.cpp" "%OUT%\app.res" ^
   /Fo"%OUT%\\" /Fe"%OUT%\AutoFarmConfigurator.exe" ^
   /link /LIBPATH:"%QT%\lib" Qt6Widgets.lib Qt6Gui.lib Qt6Core.lib user32.lib /SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup > "%OUT%\cl.log" 2>&1
set "RC=%ERRORLEVEL%"
echo === cl exit=%RC% ===
if not "%RC%"=="0" goto :fail

echo === windeployqt ===
"%QT%\bin\windeployqt.exe" --release --no-translations --no-system-d3d-compiler --no-opengl-sw "%OUT%\AutoFarmConfigurator.exe" > "%OUT%\deploy.log" 2>&1
echo === deploy exit=%ERRORLEVEL% ===

rem windeployqt may be blocked when it cannot spawn qtpaths (locked-down shells).
rem Fall back to copying the exact runtime set this app needs.
if not exist "%OUT%\platforms\qwindows.dll" (
    echo === deploy fallback: copy Qt runtime by hand ===
    copy /y "%QT%\bin\Qt6Core.dll"    "%OUT%\" >nul
    copy /y "%QT%\bin\Qt6Gui.dll"     "%OUT%\" >nul
    copy /y "%QT%\bin\Qt6Widgets.dll" "%OUT%\" >nul
    copy /y "%QT%\bin\Qt6Svg.dll"     "%OUT%\" >nul
    if not exist "%OUT%\platforms" mkdir "%OUT%\platforms"
    copy /y "%QT%\plugins\platforms\qwindows.dll" "%OUT%\platforms\" >nul
    if not exist "%OUT%\styles" mkdir "%OUT%\styles"
    copy /y "%QT%\plugins\styles\qmodernwindowsstyle.dll" "%OUT%\styles\" >nul
)
if not exist "%OUT%\platforms\qwindows.dll" goto :fail

rem App-local VC++ runtime: players without the VC++ redist can still start the app.
echo === VC runtime (app-local) ===
set "CRT=%VCToolsRedistDir%x64\Microsoft.VC143.CRT"
if not exist "%CRT%\vcruntime140.dll" set "CRT=%SystemRoot%\System32"
for %%f in (vcruntime140.dll vcruntime140_1.dll msvcp140.dll msvcp140_1.dll msvcp140_2.dll) do (
    if exist "%CRT%\%%f" if not exist "%OUT%\%%f" copy /y "%CRT%\%%f" "%OUT%\" >nul
)

echo === OK ===
goto :eof

:fail
echo === FAILED ===
type "%OUT%\cl.log" 2>nul | more +1
