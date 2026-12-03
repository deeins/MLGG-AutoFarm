@echo off
setlocal
cd /d "%~dp0"

set "VC=D:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
set "QT=D:\QT\6.12.1\msvc2022_64"
set "OUT=build"

call "%VC%" >nul 2>&1

if exist "%OUT%" rmdir /s /q "%OUT%"
mkdir "%OUT%"

echo === moc ===
"%QT%\bin\moc.exe" src\MainWindow.h -o "%OUT%\moc_MainWindow.cpp"
if errorlevel 1 goto :fail

echo === rcc ===
"%QT%\bin\rcc.exe" theme.qrc -o "%OUT%\qrc_theme.cpp"
if errorlevel 1 goto :fail

echo === cl ===
cl /nologo /std:c++17 /Zc:__cplusplus /permissive- /utf-8 /EHsc /MD /O2 /W3 ^
   /I "%QT%\include" /I "%QT%\include\QtWidgets" /I "%QT%\include\QtCore" /I "%QT%\include\QtGui" ^
   src\main.cpp src\MainWindow.cpp src\Config.cpp ^
   "%OUT%\moc_MainWindow.cpp" "%OUT%\qrc_theme.cpp" ^
   /Fo"%OUT%\\" /Fe"%OUT%\AutoFarmConfigurator.exe" ^
   /link /LIBPATH:"%QT%\lib" Qt6Widgets.lib Qt6Gui.lib Qt6Core.lib /SUBSYSTEM:CONSOLE > "%OUT%\cl.log" 2>&1
set "RC=%ERRORLEVEL%"
echo === cl exit=%RC% ===
if not "%RC%"=="0" goto :fail

echo === windeployqt ===
"%QT%\bin\windeployqt.exe" --release --no-translations --no-system-d3d-compiler --no-opengl-sw "%OUT%\AutoFarmConfigurator.exe" > "%OUT%\deploy.log" 2>&1
echo === deploy exit=%ERRORLEVEL% ===
echo === OK ===
goto :eof

:fail
echo === FAILED ===
type "%OUT%\cl.log" 2>nul | more +1

