# install.ps1 - Connection Pack v3 installer (tunnel + tray + screen).
# Runs inside the single INSTALL.bat window. Every step checks itself
# and stops with a plain-language reason if something is wrong.
# Before running: edit connect-config.ps1, and optionally place the
# relay's host public key in relay-hostkey.txt (one line, format:
# [host]:port ssh-ed25519 AAAA...) to pin it. Without that file the
# first connection uses accept-new (trust on first use).
#
# Installs three logon tasks, all hidden:
#   tunnel task (config TaskName)     self-healing reverse tunnel
#   tray task   (config TrayTaskName) tray icon: color = connected,
#                                     right-click Disconnect/Reconnect
#   screen task (config ScreenTaskName) screen agent on 127.0.0.1
# The screen agent file is copied into %USERPROFILE%\muse-agent where
# its token.txt and config.json live; those two are NEVER overwritten.
# Final verification is per-channel and evidence-based (live process /
# real HTTP answer), never just the task's State column.

$ErrorActionPreference = 'Stop'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')
$TaskName       = $ConnectConfig.TaskName
$TrayTaskName   = $ConnectConfig.TrayTaskName
$ScreenTaskName = $ConnectConfig.ScreenTaskName
$ScreenPort     = [int]$ConnectConfig.ScreenPort

function Fail([string]$Msg) {
    Write-Host ''
    Write-Host "INSTALL STOPPED: $Msg" -ForegroundColor Red
    Write-Host 'Take a photo of this window and send it to your agent.'
    exit 1
}
function Step([string]$Msg) { Write-Host "[muse-connect] $Msg" }

try {
    Step "Connection Pack v3 - tunnel + tray + screen, relay $($ConnectConfig.Relay)."

    if ($ConnectConfig.Relay -eq 'relay.example.com') {
        Fail 'connect-config.ps1 still has the placeholder relay. Edit it first (see README.txt in this folder).'
    }

    # ---- files, key, ssh.exe ---------------------------------------------
    foreach ($f in @('tunnel-watchdog.ps1', 'run-hidden.vbs', 'connect-config.ps1',
                     'tray.ps1', 'run-tray.vbs', 'screen-agent.py')) {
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
        if ($line -match '^\[.+\\]:\d+ ssh-') {
            Set-Content -Path (Join-Path $env:USERPROFILE '.ssh\muse-known-hosts') -Value $line -Encoding ASCII
            Step 'relay host key pinned (muse-known-hosts).'
        } else {
            Fail 'relay-hostkey.txt does not look like a host key line ([host]:port ssh-ed25519 AAAA...). Fix or delete it.'
        }
    } else {
        Step 'no relay-hostkey.txt - first connection will use accept-new.'
    }

    # ---- screen agent placement -------------------------------------------
    $AgentDir = Join-Path $env:USERPROFILE 'muse-agent'
    if (-not (Test-Path $AgentDir)) { New-Item -ItemType Directory -Path $AgentDir | Out-Null }
    $DstAgent = Join-Path $AgentDir 'screen-agent.py'
    $SrcAgent = Join-Path $Dir 'screen-agent.py'
    if (Test-Path $DstAgent) {
        if ((Get-FileHash $DstAgent).Hash -ne (Get-FileHash $SrcAgent).Hash) {
            Copy-Item $DstAgent "$DstAgent.bak" -Force
            Copy-Item $SrcAgent $DstAgent -Force
            Step 'screen agent updated (old one kept as screen-agent.py.bak).'
        } else { Step 'screen agent already up to date.' }
    } else {
        Copy-Item $SrcAgent $DstAgent
        Step 'screen agent installed into the muse-agent folder.'
    }
    $CfgPath = Join-Path $AgentDir 'config.json'
    if (-not (Test-Path $CfgPath)) {
        $cfg = @{ exec_enabled = $false; port = $ScreenPort; host = '127.0.0.1' } | ConvertTo-Json
        Set-Content -Path $CfgPath -Value $cfg -Encoding ASCII
        Step "wrote screen config.json (port $ScreenPort)."
    } else {
        try {
            $existing = Get-Content $CfgPath -Raw | ConvertFrom-Json
            if ($existing.port) { $ScreenPort = [int]$existing.port }
        } catch { }
        Step "screen config.json already exists (port $ScreenPort); left untouched, same as token.txt."
    }

    # ---- python for the screen agent ---------------------------------------
    $Py = $null
    $PyPathFile = Join-Path $AgentDir 'python-path.txt'
    if (Test-Path $PyPathFile) {
        $cand = (Get-Content $PyPathFile -Raw).Trim()
        if ($cand -and (Test-Path $cand)) { $Py = $cand }
    }
    if (-not $Py) { $c = Get-Command python.exe -ErrorAction SilentlyContinue; if ($c) { $Py = $c.Source } }
    if (-not $Py) { $c = Get-Command py.exe -ErrorAction SilentlyContinue; if ($c) { $Py = $c.Source } }
    if (-not $Py) { Fail 'no Python found (checked muse-agent\python-path.txt, python.exe, py.exe). The screen agent needs Python 3.12+ with mss, pyautogui, Pillow (pc/requirements.txt).' }
    Step "python for screen agent: $Py"

    $RunScreen = Join-Path $Dir 'run-screen.vbs'
    $vbs = @(
        'Set sh = CreateObject("WScript.Shell")',
        ('sh.Run """" & "' + $Py + '" & """ """ & "' + $DstAgent + '" & """", 0, False')
    ) -join "`r`n"
    Set-Content -Path $RunScreen -Value $vbs -Encoding ASCII
    Step 'wrote run-screen.vbs'

    # ---- replace older tasks, stop stale processes -------------------------
    foreach ($t in @($TaskName, $TrayTaskName, $ScreenTaskName)) {
        $old = Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
        if ($old) {
            Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $t -Confirm:$false
            Step "removed previous task: $t"
        }
    }
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and ($_.CommandLine -match 'tray\.ps1') } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and ($_.CommandLine -match 'screen-agent\.py') } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 1

    # ---- create the three tasks: at logon, hidden, restart on failure -------
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
        -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

    function New-HiddenTask([string]$Name, [string]$VbsPath) {
        $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "//B //NoLogo `"$VbsPath`""
        Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger `
            -Settings $settings -Principal $principal -Force | Out-Null
        Step "scheduled task created: $Name (starts at logon, no window)"
    }

    New-HiddenTask $TaskName (Join-Path $Dir 'run-hidden.vbs')
    New-HiddenTask $TrayTaskName (Join-Path $Dir 'run-tray.vbs')
    New-HiddenTask $ScreenTaskName $RunScreen

    # ---- start now ------------------------------------------------------------
    Start-ScheduledTask -TaskName $TaskName
    Start-ScheduledTask -TaskName $TrayTaskName
    Start-ScheduledTask -TaskName $ScreenTaskName
    Step 'started all three tasks. Verifying each channel...'

    # ---- verify TUNNEL: watchdog log attempt + live ssh process ----------------
    $tunnelOK = $false
    $LogFile = Join-Path $AgentDir 'tunnel-watchdog.log'
    $marker = [regex]::Escape($ConnectConfig.Forwards[0])
    for ($i = 0; $i -lt 8 -and -not $tunnelOK; $i++) {
        Start-Sleep -Seconds 2
        $logTail = ''
        if (Test-Path $LogFile) { $logTail = (Get-Content $LogFile -Tail 3 -ErrorAction SilentlyContinue) -join ' ' }
        $sshCount = @(Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match $marker) }).Count
        if (($logTail -match 'attempt') -and $sshCount -ge 1) { $tunnelOK = $true }
    }

    # ---- verify TRAY: tray.ps1 process alive ------------------------------------
    $trayOK = $false
    for ($i = 0; $i -lt 5 -and -not $trayOK; $i++) {
        Start-Sleep -Seconds 1
        $n = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match 'tray\.ps1') }).Count
        if ($n -ge 1) { $trayOK = $true }
    }

    # ---- verify SCREEN: real HTTP answer from the agent ---------------------------
    $screenOK = $false
    $TokenFile = Join-Path $AgentDir 'token.txt'
    for ($i = 0; $i -lt 10 -and -not $screenOK; $i++) {
        Start-Sleep -Seconds 2
        if (Test-Path $TokenFile) {
            $tok = (Get-Content $TokenFile -Raw).Trim()
            try {
                $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$ScreenPort/status" `
                    -Headers @{ Authorization = "Bearer $tok"; 'X-Agent-Id' = 'installer' } `
                    -UseBasicParsing -TimeoutSec 3
                if ($resp.StatusCode -eq 200) { $screenOK = $true }
            } catch { }
        }
    }

    # ---- summary ---------------------------------------------------------------------
    Write-Host ''
    Write-Host '================ RESULT ================' -ForegroundColor Green
    Write-Host (" TUNNEL : {0}" -f $(if ($tunnelOK) { 'OK - connected, auto-reconnect on, starts at logon' } else { 'FAIL - see the watchdog log; take a photo of this window' }))
    Write-Host (" TRAY   : {0}" -f $(if ($trayOK) { 'OK - icon is in the bottom-right tray' } else { 'FAIL - icon process not running' }))
    Write-Host (" SCREEN : {0}" -f $(if ($screenOK) { 'OK - screen agent answering on 127.0.0.1' } else { 'FAIL - screen agent not answering' }))
    Write-Host '========================================'
    if ($tunnelOK -and $trayOK -and $screenOK) {
        Write-Host ' DONE. All three channels run by themselves - no window to keep open.'
    } else {
        Fail 'some channels did not come up (see RESULT above). The log files say why.'
    }
} catch {
    Fail $_.Exception.Message
}
