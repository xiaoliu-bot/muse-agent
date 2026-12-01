# status.ps1 - Connection Pack, display only. Changes nothing.
# Anti-jitter rule: the relay reachability check runs 3 times, 20
# seconds apart, and only "all 3 failed" is reported as "looks down".
# One failed probe while the PC is busy means nothing.
$ErrorActionPreference = 'Continue'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')
$TaskName = $ConnectConfig.TaskName
$Server = $ConnectConfig.Relay
$Port = [int]$ConnectConfig.RelayPort

$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) { Write-Host "[muse-connect] task $TaskName state: $($task.State)" }
else { Write-Host "[muse-connect] task $TaskName NOT found - pack not installed." }

$marker = [regex]::Escape($ConnectConfig.Forwards[0])
$ssh = @(Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and ($_.CommandLine -match $marker) })
Write-Host "[muse-connect] tunnel ssh processes: $($ssh.Count)"

Write-Host '[muse-connect] checking relay reachability (3 checks, 20s apart)...'
$ok = 0
for ($i = 1; $i -le 3; $i++) {
    $r = Test-NetConnection -ComputerName $Server -Port $Port -WarningAction SilentlyContinue
    if ($r.TcpTestSucceeded) { $ok++ }
    Write-Host "[muse-connect] check $i of 3: $(if ($r.TcpTestSucceeded) {'reachable'} else {'no answer'})"
    if ($i -lt 3) { Start-Sleep -Seconds 20 }
}
if ($ok -eq 3) { Write-Host '[muse-connect] relay: reachable (3/3).' }
elseif ($ok -gt 0) { Write-Host "[muse-connect] relay: reachable but flaky ($ok/3). The watchdog handles this by itself." }
else { Write-Host '[muse-connect] relay: no answer (0/3). Network down, or the relay is down.' }

$logFile = Join-Path $env:USERPROFILE 'muse-agent\tunnel-watchdog.log'
if (Test-Path $logFile) {
    Write-Host ''
    Write-Host "[muse-connect] last log lines from $logFile"
    Get-Content $logFile -Tail 10
} else {
    Write-Host '[muse-connect] no watchdog log yet.'
}
