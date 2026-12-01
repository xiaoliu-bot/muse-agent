@echo off
REM INSTALL.bat - Connection Pack. Double-click this ONE file.
REM Edit connect-config.ps1 first. This window is the only window
REM the pack ever opens; afterwards the tunnel runs hidden.
setlocal
cd /d %~dp0
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
pause
