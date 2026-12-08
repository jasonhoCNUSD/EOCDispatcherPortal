@echo off
rem Optional shortcut: double-click this to build the release package (runs _framework\deploy\New-ReleasePackage.ps1).
rem Administrator is NOT needed. Add options after the name if a developer asks, e.g. Run-Package.bat -AllowDirty -SkipTests
setlocal
cd /d "%~dp0"

if not exist "%~dp0New-ReleasePackage.ps1" (
    echo New-ReleasePackage.ps1 was not found next to this file. Keep this file in the project's deploy folder.
    echo.
    pause
    exit /b 1
)

fltmc >nul 2>&1
if not errorlevel 1 (
    echo Note: this window is running as Administrator, which packaging does not need.
    echo If Git complains about ownership, close this and double-click the file instead.
    echo.
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-ReleasePackage.ps1" %*
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo Finished. The package folder opens in Explorer; the log is in its logs folder.
) else (
    echo The script stopped with code %RC%. Read the messages above, then tell the developer.
)
echo.
pause
exit /b %RC%
