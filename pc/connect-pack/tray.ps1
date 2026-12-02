# tray.ps1 - Tunnel tray indicator (Connection Pack v3)
# Shows an icon in the system tray (bottom-right). Color = tunnel up,
# gray = tunnel down. Polls every 10 seconds. Right-click menu: status,
# log, Disconnect (stops the tunnel task + watchdog + ssh), Reconnect
# (starts the tunnel task again), Hide icon (indicator only).
# All deployment values come from connect-config.ps1.
# Icons: if muse.ico / muse-gray.ico sit next to this file they are
# used; otherwise a stock system icon is shown (text still updates).

$ErrorActionPreference = 'SilentlyContinue'

# Single instance: if the tray is already running, exit quietly.
$mutex = New-Object System.Threading.Mutex($false, 'MuseTrayIconMutex')
if (-not $mutex.WaitOne(0)) { exit 0 }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Dir 'connect-config.ps1')
$Server     = $ConnectConfig.Relay
$TunnelTask = $ConnectConfig.TaskName
$IcoOn  = Join-Path $Dir 'muse.ico'
$IcoOff = Join-Path $Dir 'muse-gray.ico'

function Get-Icon([bool]$up) {
    $path = if ($up) { $IcoOn } else { $IcoOff }
    if (Test-Path $path) { return New-Object System.Drawing.Icon($path) }
    return [System.Drawing.SystemIcons]::Application
}

function Get-TunnelState {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" |
        Where-Object { $_.CommandLine -and ($_.CommandLine -match [regex]::Escape($Server)) })
    return $procs.Count
}

function Get-LogFile {
    $p = Join-Path $env:USERPROFILE 'muse-agent\tunnel-watchdog.log'
    if (Test-Path $p) { return $p }
    return $null
}

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = Get-Icon $false
$notify.Text = 'Muse tunnel: checking...'
$notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$itemStatus = $menu.Items.Add('Status details')
$itemLog    = $menu.Items.Add('Open tunnel log')
[void]$menu.Items.Add('-')
$itemDisc   = $menu.Items.Add('Disconnect')
$itemRecon  = $menu.Items.Add('Reconnect')
[void]$menu.Items.Add('-')
$itemQuit   = $menu.Items.Add('Hide icon (tunnel keeps running)')
$notify.ContextMenuStrip = $menu

function Show-StatusBalloon {
    $n = Get-TunnelState
    $log = Get-LogFile
    $tail = ''
    if ($log) {
        $last = Get-Content $log -Tail 1
        if ($last) { $tail = "`nLast log: $last" }
    }
    if ($n -ge 1) {
        $notify.ShowBalloonTip(4000, 'Muse tunnel', "Connected (ssh processes: $n).$tail", [System.Windows.Forms.ToolTipIcon]::Info)
    } else {
        $notify.ShowBalloonTip(4000, 'Muse tunnel', "Not connected. The watchdog keeps retrying on its own.$tail", [System.Windows.Forms.ToolTipIcon]::Warning)
    }
}

function Disconnect-Tunnel {
    Stop-ScheduledTask -TaskName $TunnelTask -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -and ($_.CommandLine -match 'tunnel-watchdog') } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" |
        Where-Object { $_.CommandLine -and ($_.CommandLine -match [regex]::Escape($Server)) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 1
    Update-State $false
    $notify.ShowBalloonTip(4000, 'Muse tunnel', 'Disconnected. It will reconnect automatically at next logon, or use Reconnect in this menu.', [System.Windows.Forms.ToolTipIcon]::Info)
}

function Reconnect-Tunnel {
    $task = Get-ScheduledTask -TaskName $TunnelTask -ErrorAction SilentlyContinue
    if ($task) {
        Start-ScheduledTask -TaskName $TunnelTask
        $notify.ShowBalloonTip(3000, 'Muse tunnel', 'Reconnecting... the icon turns color when it is up.', [System.Windows.Forms.ToolTipIcon]::Info)
    } else {
        $notify.ShowBalloonTip(3000, 'Muse tunnel', 'No tunnel task found on this PC.', [System.Windows.Forms.ToolTipIcon]::Warning)
    }
}

$itemStatus.add_Click({ Show-StatusBalloon })
$itemLog.add_Click({
    $log = Get-LogFile
    if ($log) { Start-Process notepad.exe $log }
    else { $notify.ShowBalloonTip(3000, 'Muse tunnel', 'No watchdog log found yet.', [System.Windows.Forms.ToolTipIcon]::Warning) }
})
$itemDisc.add_Click({ Disconnect-Tunnel })
$itemRecon.add_Click({ Reconnect-Tunnel })
$itemQuit.add_Click({
    $notify.Visible = $false
    $notify.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
$notify.add_DoubleClick({ Show-StatusBalloon })

$state = $null
function Update-State([bool]$announce) {
    $n = Get-TunnelState
    $up = $n -ge 1
    if ($up -ne $script:state) {
        $script:state = $up
        if ($up) {
            $notify.Icon = Get-Icon $true
            $notify.Text = 'Muse tunnel: connected'
            if ($announce) { $notify.ShowBalloonTip(3000, 'Muse tunnel', 'Connected.', [System.Windows.Forms.ToolTipIcon]::Info) }
        } else {
            $notify.Icon = Get-Icon $false
            $notify.Text = 'Muse tunnel: not connected (retrying)'
            if ($announce) { $notify.ShowBalloonTip(3000, 'Muse tunnel', 'Connection lost. The watchdog keeps retrying on its own.', [System.Windows.Forms.ToolTipIcon]::Warning) }
        }
    }
}

Update-State $false
# One greeting balloon so the user sees the indicator is alive.
if ($state) { $notify.ShowBalloonTip(3000, 'Muse tunnel', 'Connected. Right-click the icon for options.', [System.Windows.Forms.ToolTipIcon]::Info) }
else { $notify.ShowBalloonTip(3000, 'Muse tunnel', 'Not connected yet. The watchdog keeps retrying on its own.', [System.Windows.Forms.ToolTipIcon]::Warning) }

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 10000
$timer.add_Tick({ Update-State $true })
$timer.Start()

[System.Windows.Forms.Application]::Run()
