@echo off
rem ==========================================================================
rem  Practice environment check / setup launcher (Windows)
rem
rem  - Double-click to run. "Run as administrator" is NOT needed;
rem    a UAC prompt appears only for the step that needs it.
rem  - Options are passed through to setup-env.ps1:
rem      setup-env.cmd -CheckOnly    check only, change nothing
rem      setup-env.cmd -Yes          install/configure without asking
rem      setup-env.cmd -SkipProxy    skip proxy settings (outside company network)
rem      setup-env.cmd -Undo         revert proxy/certificate settings
rem ==========================================================================
setlocal
set "SCRIPT=%~dp0setup-env.ps1"
if not exist "%SCRIPT%" goto :missing

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%

:missing
echo [ERROR] setup-env.ps1 was not found next to this file.
echo         Extract the whole ZIP file first, then run setup-env.cmd again.
pause
exit /b 2
