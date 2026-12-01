@echo off
REM UNINSTALL.bat - remove the Connection Pack tunnel task.
setlocal
cd /d %~dp0
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
