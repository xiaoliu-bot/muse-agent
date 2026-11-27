@echo off
REM stop-all.bat -- kill switch: stop tunnel + screen agent immediately.
REM Other ways to cut the channel: close the agent windows, or remove the
REM tunnel pubkey from authorized_keys on the relay server.

echo [muse-stop] stopping tunnel...
taskkill /F /FI "WINDOWTITLE eq muse-tunnel*" /IM ssh.exe >nul 2>&1
if %ERRORLEVEL% EQU 0 (
  echo [muse-stop] tunnel stopped.
) else (
  echo [muse-stop] no muse-tunnel window found (maybe not running).
)

echo [muse-stop] stopping screen agent...
powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='python.exe'\" | Where-Object { $_.CommandLine -match 'screen-agent.py' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host ('stopped screen-agent.py, PID ' + $_.ProcessId) }"
echo [muse-stop] all stopped. Channel is closed.
pause
