# uninstall.ps1 - Connection Pack v3. Removes the three scheduled
# tasks (tunnel, tray, screen) and stops their processes. Log files
# and the screen agent's token/config are kept.
$ErrorActionPreference = 'Continue'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')

foreach ($TaskName in @($ConnectConfig.TaskName, $ConnectConfig.TrayTaskName, $ConnectConfig.ScreenTaskName)) {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "[muse-connect] removed task: $TaskName"
    }
}
Start-Sleep -Seconds 2
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'tunnel-watchdog\.ps1|tray\.ps1') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
$marker = [regex]::Escape($ConnectConfig.Forwards[0])
Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match $marker) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match 'screen-agent\.py') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Write-Host '[muse-connect] uninstalled. Tunnel, tray icon and screen agent are OFF'
Write-Host '[muse-connect] until you install again or fall back to start-all.bat.'
Write-Host '[muse-connect] log files and the screen token were kept in %USERPROFILE%\muse-agent\.'
