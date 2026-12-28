@echo off
setlocal
chcp 65001 >nul

set "SCRIPT=%~dp0Repair-RyujinIII-GIFs.ps1"
if not exist "%SCRIPT%" (
    echo ERROR: Repair-RyujinIII-GIFs.ps1 was not found.
    echo Keep the BAT and PS1 files in the same folder.
    pause
    exit /b 1
)

net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo Requesting administrator permission...
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList '-NoLogo -NoProfile -ExecutionPolicy Bypass -File ""%SCRIPT%""'"
    exit /b
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
echo.
pause
endlocal
