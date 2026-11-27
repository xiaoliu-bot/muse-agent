@echo off
REM start-all.bat -- start screen agent + tunnel. Keep both windows open.
setlocal
set AGENTDIR=%USERPROFILE%\muse-agent
set PY=python
if exist "%AGENTDIR%\python-path.txt" set /p PY=<"%AGENTDIR%\python-path.txt"
start "muse-screen" cmd /k ""%PY%" "%AGENTDIR%\screen-agent.py""
start "muse-tunnel" cmd /k "%AGENTDIR%\start-tunnel.bat"
echo Started. Two windows opened (muse-screen + muse-tunnel). Keep them open.
echo To stop everything: run stop-all.bat in the muse-agent folder.
pause
