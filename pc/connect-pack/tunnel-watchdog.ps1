# tunnel-watchdog.ps1 - Connection Pack (self-healing tunnel)
# Runs hidden under a Scheduled Task (see install.ps1). Do not run by
# hand; use STATUS.bat to look, UNINSTALL.bat to remove.
#
# Why this exists: the plain start-tunnel.bat window gives up after 5
# retries and has to stay open. This watchdog keeps the reverse tunnel
# alive across network drops, with no window at all.
#
# Design rules, each from a real failure mode:
# - PROCESS-EXIT-DRIVEN: ssh is restarted only when the ssh process
#   this script started has actually exited. A running tunnel is never
#   probed and never killed, so load jitter on the PC (sshd answering
#   slowly, an interactive session dying with "Broken pipe") cannot
#   trigger a spurious restart.
# - SINGLE INSTANCE: a named mutex plus a check for an already-running
#   ssh carrying the same forwards. Two tunnels fighting over the same
#   relay ports is the worst failure mode of the manual setup.
# - BACKOFF: 5/15/30/60/120s cap, +/-20% jitter, reset after 10 minutes
#   of stable connection. If the relay answers "remote port forwarding
#   failed" it is still holding the previous (zombie) session; the
#   minimum wait becomes 30s and the log says so in plain words -
#   retrying faster cannot free a held port. See relay/README.md
#   section 5 for the server-side cure (ClientAlive for the tunnel
#   user).
# - KEEPALIVE: ServerAliveInterval=20 x CountMax=3 judges a half-open
#   connection dead within ~60s so a dropped network is noticed and
#   the retry loop takes over. ExitOnForwardFailure=yes makes a failed
#   forwarding request exit at once instead of looking connected.

$ErrorActionPreference = 'Continue'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')

$Server     = $ConnectConfig.Relay
$ServerPort = [int]$ConnectConfig.RelayPort
$TunnelUser = $ConnectConfig.TunnelUser
$KeyFile    = Join-Path $env:USERPROFILE ".ssh\$($ConnectConfig.KeyName)"
$Forwards   = $ConnectConfig.Forwards
$FwdMarker  = $Forwards[0]
$LogDir     = Join-Path $env:USERPROFILE 'muse-agent'
$LogFile    = Join-Path $LogDir 'tunnel-watchdog.log'
$KnownHosts = Join-Path $env:USERPROFILE '.ssh\muse-known-hosts'

function Write-Log([string]$Msg) {
    try {
        if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
        if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 1MB)) {
            Move-Item $LogFile "$LogFile.old" -Force
        }
        $line = '[{0}] [muse-tunnel] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Msg
        Add-Content -Path $LogFile -Value $line -Encoding ASCII
    } catch { }
}

# ---- single instance ------------------------------------------------------
$Mutex = New-Object System.Threading.Mutex($false, 'Local\MuseAgentTunnelWatchdog')
if (-not $Mutex.WaitOne(0)) { exit 0 }

function Find-TunnelSsh {
    try {
        Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" -ErrorAction Stop |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match [regex]::Escape($FwdMarker)) }
    } catch { @() }
}

# ---- ssh.exe location -------------------------------------------------------
$SshExe = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
if (-not (Test-Path $SshExe)) {
    $cmd = Get-Command ssh.exe -ErrorAction SilentlyContinue
    if ($cmd) { $SshExe = $cmd.Source }
}

Write-Log "watchdog started (relay $Server`:$ServerPort)"

if (-not (Test-Path $SshExe)) {
    Write-Log 'ERROR: ssh.exe not found. Install OpenSSH Client/Server first (see docs/SETUP.md).'
    exit 1
}
if (-not (Test-Path $KeyFile)) {
    Write-Log "ERROR: tunnel key not found at $KeyFile. Generate keys with tools/ first."
    exit 1
}

# ---- main loop --------------------------------------------------------------
$BackoffSteps = @(5, 15, 30, 60, 120)
$Step = 0
$Attempt = 0

while ($true) {
    $existing = @(Find-TunnelSsh)
    if ($existing.Count -gt 0) {
        Write-Log 'a tunnel ssh is already running (maybe the manual window). Not starting a second one; re-check in 30s.'
        Start-Sleep -Seconds 30
        continue
    }

    $Attempt++
    $errFile = Join-Path $env:TEMP 'muse-agent-tunnel.err'
    if (Test-Path $errFile) { Remove-Item $errFile -Force }

    $args = @('-N', '-T',
        '-o', 'ServerAliveInterval=20',
        '-o', 'ServerAliveCountMax=3',
        '-o', 'TCPKeepAlive=yes',
        '-o', 'ExitOnForwardFailure=yes',
        '-o', 'ConnectTimeout=15',
        '-o', 'ConnectionAttempts=3',
        '-o', 'IdentitiesOnly=yes',
        '-i', $KeyFile,
        '-p', "$ServerPort")
    if (Test-Path $KnownHosts) {
        $args += @('-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$KnownHosts")
    } else {
        $args += @('-o', 'StrictHostKeyChecking=accept-new')
    }
    foreach ($f in $Forwards) { $args += @('-R', $f) }
    $args += "$TunnelUser@$Server"

    Write-Log "attempt $Attempt`: connecting..."
    $started = Get-Date
    $proc = Start-Process -FilePath $SshExe -ArgumentList $args -NoNewWindow -PassThru `
                -RedirectStandardError $errFile
    $proc.WaitForExit()
    $ranSec = [int]((Get-Date) - $started).TotalSeconds
    $stderr = ''
    if (Test-Path $errFile) { $stderr = (Get-Content $errFile -Raw -ErrorAction SilentlyContinue) }
    if ($null -eq $stderr) { $stderr = '' }

    $minWait = 0
    if ($stderr -match 'remote port forwarding failed') {
        Write-Log "disconnected after ${ranSec}s: relay is still holding the old session (port busy). Waiting for it to clear."
        $minWait = 30
    } elseif ($stderr -match 'Permission denied') {
        Write-Log "disconnected after ${ranSec}s: relay rejected the tunnel key (account or key not set up on the relay yet)."
        $minWait = 120
    } elseif ($ranSec -lt 20) {
        Write-Log "disconnected after ${ranSec}s (exit $($proc.ExitCode)). Network or relay not reachable yet."
    } else {
        Write-Log "disconnected after ${ranSec}s (exit $($proc.ExitCode))."
    }
    if ($stderr.Trim().Length -gt 0) {
        Write-Log ("ssh said: " + ($stderr.Trim() -replace '\s+', ' '))
    }

    if ($ranSec -ge 600) { $Step = 0 }
    $wait = $BackoffSteps[[Math]::Min($Step, $BackoffSteps.Count - 1)]
    if ($Step -lt $BackoffSteps.Count - 1) { $Step++ }
    if ($wait -lt $minWait) { $wait = $minWait }
    $jitter = [int]($wait * 0.2 * ((Get-Random -Minimum -100 -Maximum 101) / 100.0))
    $wait = [Math]::Max(3, $wait + $jitter)
    Write-Log "retry in ${wait}s."
    Start-Sleep -Seconds $wait
}
