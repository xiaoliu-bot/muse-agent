@echo off
REM STATUS.bat - show tunnel status. Display only, changes nothing.
setlocal
cd /d %~dp0
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0status.ps1"
echo.
pause
