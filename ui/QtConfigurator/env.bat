@echo off
rem Locate MSVC 2022 (VC Tools) and Qt 6 (msvc*_64) without hard-coded machine paths.
rem Priority: AF_VCVARS / AF_QT / QTDIR, then auto-detect (vswhere, common install roots).
rem On success sets AF_VCVARS and AF_QT. Returns errorlevel 1 if either is missing.
rem Usage from another .bat:  call "%~dp0env.bat" || goto :fail

if not defined AF_VCVARS (
    for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2^>nul`) do set "AF_VCVARS=%%i\VC\Auxiliary\Build\vcvars64.bat"
)
if not defined AF_VCVARS (
    for /d %%i in ("%ProgramFiles%\Microsoft Visual Studio\2022\*" "%ProgramFiles(x86)%\Microsoft Visual Studio\2022\*") do (
        if exist "%%~i\VC\Auxiliary\Build\vcvars64.bat" set "AF_VCVARS=%%~i\VC\Auxiliary\Build\vcvars64.bat"
    )
)

if not defined AF_QT if defined QTDIR set "AF_QT=%QTDIR%"
if not defined AF_QT (
    for /d %%v in ("D:\QT\6*" "D:\Qt\6*" "C:\Qt\6*" "%USERPROFILE%\Qt\6*") do (
        for /d %%k in ("%%~v\msvc*_64") do (
            if not defined AF_QT if exist "%%~k\bin\moc.exe" set "AF_QT=%%~k"
        )
    )
)

if not defined AF_VCVARS (
    echo [env] Visual Studio 2022 C++ tools not found.
    echo [env]   set AF_VCVARS=^<path to vcvars64.bat^>
)
if not defined AF_QT (
    echo [env] Qt6 msvc2022_64 not found.
    echo [env]   set AF_QT=^<Qt kit dir containing bin\moc.exe^>
)
if not defined AF_VCVARS exit /b 1
if not defined AF_QT exit /b 1
exit /b 0
