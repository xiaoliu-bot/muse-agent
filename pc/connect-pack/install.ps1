# install.ps1 - Connection Pack installer.
# Runs inside the single INSTALL.bat window. Every step checks itself
# and stops with a plain-language reason if something is wrong.
# Before running: edit connect-config.ps1, and optionally place the
# relay's host public key in relay-hostkey.txt (one line, format:
# [host]:port ssh-ed25519 AAAA...) to pin it. Without that file the
# first connection uses accept-new (trust on first use).

$ErrorActionPreference = 'Stop'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')
$TaskName = $ConnectConfig.TaskName

function Fail([string]$Msg) {
    Write-Host ''
    Write-Host "INSTALL STOPPED: $Msg" -ForegroundColor Red
    Write-Host 'Take a photo of this window and send it to your agent.'
    exit 1
}
function Step([string]$Msg) { Write-Host "[muse-connect] $Msg" }

try {
    Step "Connection Pack - tunnel to $($ConnectConfig.Relay)."

    if ($ConnectConfig.Relay -eq 'relay.example.com') {
        Fail 'connect-config.ps1 still has the placeholder relay. Edit it first (see README.txt in this folder).'
    }

    # ---- files, key, ssh.exe ---------------------------------------------
    foreach ($f in @('tunnel-watchdog.ps1', 'run-hidden.vbs', 'connect-config.ps1')) {
        if (-not (Test-Path (Join-Path $Dir $f))) { Fail "pack file missing: $f - extract the whole folder and retry." }
    }
    $keyFile = Join-Path $env:USERPROFILE ".ssh\$($ConnectConfig.KeyName)"
    if (-not (Test-Path $keyFile)) {
        Fail "tunnel key not found: $keyFile - generate keys with tools/ and finish docs/SETUP.md first."
    }
    $sshExe = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
    if (-not (Test-Path $sshExe)) {
        $c = Get-Command ssh.exe -ErrorAction SilentlyContinue
        if ($c) { $sshExe = $c.Source } else { Fail 'ssh.exe not found. Install OpenSSH first (docs/SETUP.md).' }
    }
    Step "key and ssh.exe found ($sshExe)"

    # ---- optional host key pinning ----------------------------------------
    $hkFile = Join-Path $Dir 'relay-hostkey.txt'
    if (Test-Path $hkFile) {
        $line = (Get-Content $hkFile -Raw).Trim()
        if ($line -match '^\\[.+\\]:\\d+ ssh-') {
            Set-Content -Path (Join-Path $env:USERPROFILE '.ssh\muse-known-hosts') -Value $line -Encoding ASCII
            Step 'relay host key pinned (muse-known-hosts).'
        } else {
            Fail 'relay-hostkey.txt does not look like a host key line ([host]:port ssh-ed25519 AAAA...). Fix or delete it.'
        }
    } else {
        Step 'no relay-hostkey.txt - first connection will use accept-new.'
    }

    # ---- replace any older tunnel task -------------------------------------
    $old = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($old) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Step 'removed previous version of the task.'
    }

    # ---- create the task: at logon, hidden, restart on failure -------------
    $vbs = Join-Path $Dir 'run-hidden.vbs'
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "//B //NoLogo `"$vbs`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
        -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Force | Out-Null
    Step "scheduled task created: $TaskName (starts at logon, no window)"

    # ---- start now and verify ------------------------------------------------
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 6
    $task = Get-ScheduledTask -TaskName $TaskName
    $logFile = Join-Path $env:USERPROFILE 'muse-agent\tunnel-watchdog.log'
    $logOk = $false
    if (Test-Path $logFile) {
        $tail = Get-Content $logFile -Tail 5 -ErrorAction SilentlyContinue
        if ($tail -match 'attempt') { $logOk = $true }
    }
    Write-Host ''
    if ($task.State -eq 'Running' -and $logOk) {
        Write-Host '============================================================' -ForegroundColor Green
        Write-Host ' DONE. The tunnel now runs by itself - no window to keep open.'
        Write-Host " Log: $logFile"
        Write-Host ' If the manual start-tunnel window is still open, close it:'
        Write-Host ' the task owns the tunnel from here on.'
        Write-Host '============================================================' -ForegroundColor Green
    } else {
        Write-Host "Task state: $($task.State); log check: $logOk" -ForegroundColor Yellow
        Fail 'the task was created but the tunnel did not start cleanly. The log file above says why.'
    }
} catch {
    Fail $_.Exception.Message
}
