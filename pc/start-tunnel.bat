@echo off
REM start-tunnel.bat -- reverse tunnel: PC -> your relay server
REM Forwards (bound to 127.0.0.1 on the relay only, never public):
REM   2222  -> PC port 22    (OpenSSH Server)
REM   18792 -> PC port 18792 (screen agent)
REM Optional (uncomment in the ssh line): 15900 -> PC port 5900 (VNC, loopback only)
REM Auto-reconnect up to 5 times, then stop with an error. Do not loop forever.
REM Tunnel key: %USERPROFILE%\.ssh\id_agent_tunnel (private key, never share)
REM Set RELAY / RELAY_PORT / TUNNEL_USER to your own relay before first use.

setlocal
title muse-tunnel
set RELAY=relay.example.com
set RELAY_PORT=443
set TUNNEL_USER=tunnel
set MAX_RETRIES=5
set ATTEMPT=0

:retry
set /a ATTEMPT+=1
echo [muse-tunnel] attempt %ATTEMPT% of %MAX_RETRIES% ...
ssh.exe -N -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -i %USERPROFILE%\.ssh\id_agent_tunnel -p %RELAY_PORT% -R 2222:127.0.0.1:22 -R 18792:127.0.0.1:18792 %TUNNEL_USER%@%RELAY%

echo [muse-tunnel] disconnected (exit code %ERRORLEVEL%).
if %ATTEMPT% GEQ %MAX_RETRIES% (
  echo [muse-tunnel] failed %MAX_RETRIES% times, stopping.
  echo [muse-tunnel] check: 1) network up? 2) relay still running? 3) tunnel pubkey still on relay? 4) outbound SSH blocked?
  pause
  exit /b 1
)
echo [muse-tunnel] retry in 10 seconds...
timeout /t 10 /nobreak >nul
goto retry
