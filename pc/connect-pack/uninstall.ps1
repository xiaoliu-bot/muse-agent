# uninstall.ps1 - Connection Pack. Removes the scheduled task and
# stops the watchdog + its tunnel ssh. The log file is kept.
$ErrorActionPreference = 'Continue'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')
$TaskName = $ConnectConfig.TaskName

$t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($t) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "[muse-connect] removed task: $TaskName"
}
Start-Sleep -Seconds 2
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'tunnel-watchdog\.ps1') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
$marker = [regex]::Escape($ConnectConfig.Forwards[0])
Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match $marker) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Write-Host '[muse-connect] uninstalled. The tunnel is OFF until you install again'
Write-Host '[muse-connect] or fall back to the manual start-tunnel.bat window.'
Write-Host '[muse-connect] log files were kept in %USERPROFILE%\muse-agent\.'
