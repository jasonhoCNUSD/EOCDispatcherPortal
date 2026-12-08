@echo off
rem Optional shortcut: RIGHT-CLICK this file and choose "Run as administrator".
rem Runs Install-Release.ps1 -CheckOnly for this release: it changes nothing on the server and lists what is
rem missing and who to ask. Keep this file next to Install-Release.ps1 in the unzipped package.
rem You can name the environment up front: Run-Check.bat Staging
setlocal
cd /d "%~dp0"

if not exist "%~dp0Install-Release.ps1" (
    echo Install-Release.ps1 was not found next to this file. Run this from inside the unzipped release package.
    echo.
    pause
    exit /b 1
)

fltmc >nul 2>&1
if errorlevel 1 (
    echo This needs Administrator rights.
    echo Close this window, then right-click "%~nx0" and choose "Run as administrator".
    echo.
    pause
    exit /b 1
)

set "TARGET=%~1"
if /i "%TARGET%"=="Test" goto :run
if /i "%TARGET%"=="Staging" goto :run
if /i "%TARGET%"=="Production" goto :run

echo Which server is this check for?
echo   1. Test
echo   2. Staging
echo   3. Production
choice /c 123 /n /m "Press 1, 2 or 3 "
set "PICK=%ERRORLEVEL%"
if "%PICK%"=="1" set "TARGET=Test"
if "%PICK%"=="2" set "TARGET=Staging"
if "%PICK%"=="3" set "TARGET=Production"

:run
echo.
echo Checking for %TARGET% - nothing will be changed.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Release.ps1" -Environment %TARGET% -CheckOnly
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo Check finished with no blockers. Warnings, if any, need a person as the report says.
) else (
    echo The check found blockers, or stopped. Send each person their lines from the report, then run this again.
)
echo The log is in the logs folder next to this file.
echo.
pause
exit /b %RC%
