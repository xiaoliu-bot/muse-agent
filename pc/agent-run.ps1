# agent-run.ps1 —— SSH 命令唯一入口
#
# 用法：powershell -File agent-run.ps1 -Command "Build.bat" -AgentId agent-coordinator
#      powershell -File agent-run.ps1 -Command "git status" -AgentId agent-coordinator -Cwd "C:\path\to\your-project"
#
# 流程：验租约 → 记开始日志 → 在 env.json 的 project_root 执行命令
#       → 记结束日志（退出码 + 一句话 summary + 完整输出落盘 runs/）。
# 任何 agent 不许绕开本包装器直接裸跑命令——绕开的动作不会进日志，
# 事后能从日志缺口发现（日志是审计依据，缺口本身就是违规信号）。
#
# 危险命令拦截清单（命中直接拒绝并记日志，改由用户手动确认后再放行）：
#   删大目录的 Remove-Item -Recurse、Format-Volume、改注册表启动项、
#   关杀毒软件、下载并执行远程脚本（IEX (Invoke-WebRequest …) 之类）。

param(
    [Parameter(Mandatory = $true)][string]$Command,   # 要执行的完整命令
    [Parameter(Mandatory = $true)][string]$AgentId,   # 调用方 agent id
    [string]$Cwd = ""                                 # 覆盖默认工作目录
)

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# 路径（本文件所在目录就是 muse-agent 目录）
# ---------------------------------------------------------------------------
$AgentDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$EnvFile   = Join-Path $AgentDir "env.json"
$LeaseFile = Join-Path $AgentDir "lease.json"
$OpsLog    = Join-Path $AgentDir "ops.jsonl"
$RunsDir   = Join-Path $AgentDir "runs"

# ---------------------------------------------------------------------------
# 操作日志 ops.jsonl（字段见 docs/scheduler.md；summary 必填一句话，不许只写 ok）
# ---------------------------------------------------------------------------
function Write-OpsLog {
    param(
        [string]$Agent, [string]$Action, [string]$Summary,
        [string]$Cmd = $null, [string]$WorkingDir = $null,
        [Nullable[int]]$ExitCode = $null, [string]$OutputFile = $null,
        [string]$Note = $null
    )
    if (-not $Summary -or $Summary.Trim().ToLower() -in @("ok", "ok。", "完成")) {
        throw "summary 必须是一句话结果，不许只写 ok"
    }
    # 轮转：超过 10MB 或跨月时归档为 ops-YYYY-MM.jsonl（归档永久保留）
    if (Test-Path $OpsLog) {
        $needRotate = $false
        if ((Get-Item $OpsLog).Length -ge 10MB) { $needRotate = $true }
        else {
            $lastLine = Get-Content $OpsLog -Tail 1 -ErrorAction SilentlyContinue
            if ($lastLine) {
                $lastTs = ($lastLine | ConvertFrom-Json).ts
                if ($lastTs -and $lastTs.Substring(0, 7) -ne (Get-Date -Format "yyyy-MM")) {
                    $needRotate = $true
                }
            }
        }
        if ($needRotate) {
            $month = Get-Date -Format "yyyy-MM"
            $target = Join-Path $AgentDir "ops-$month.jsonl"
            $n = 1
            while (Test-Path $target) { $n++; $target = Join-Path $AgentDir "ops-$month-$n.jsonl" }
            Move-Item $OpsLog $target
        }
    }
    $record = [ordered]@{
        ts         = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz")
        agent      = $Agent
        action     = $Action
        cmd        = $Cmd
        cwd        = $WorkingDir
        exit_code  = $ExitCode
        summary    = $Summary
        output_file = $OutputFile
        note       = $Note
    }
    ($record | ConvertTo-Json -Compress) | Out-File -FilePath $OpsLog -Append -Encoding utf8
}

# ---------------------------------------------------------------------------
# 租约检查：必须是当前持有者，且未过期
# ---------------------------------------------------------------------------
function Test-Lease {
    param([string]$Agent)
    if (-not (Test-Path $LeaseFile)) { return $null }
    try { $lease = Get-Content $LeaseFile -Raw | ConvertFrom-Json }
    catch { return $null }
    if (-not $lease.holder -or -not $lease.expires) { return $null }
    $expires = [DateTimeOffset]::Parse($lease.expires)
    if ([DateTimeOffset]::Now -ge $expires) { return $null }  # 已过期
    if ($lease.holder -ne $Agent) { return $lease }           # 被别人持有
    return $lease
}

$lease = Test-Lease -Agent $AgentId
if (-not $lease -or $lease.holder -ne $AgentId) {
    $holder = if ($lease) { $lease.holder } else { "（无有效租约）" }
    Write-OpsLog -Agent $AgentId -Action "lease_denied" `
        -Summary "命令被拒绝：租约不在该 agent 手里，当前持有者：$holder" `
        -Cmd $Command -Note "先用 agent-lease.ps1 claim 认领租约"
    Write-Error "租约不在你手里（当前持有者：$holder）。先认领租约再执行命令。"
    exit 3
}

# ---------------------------------------------------------------------------
# 危险命令拦截清单（命中直接拒绝并记日志）
# ---------------------------------------------------------------------------
function Test-DangerousCommand {
    param([string]$Cmd)
    # 1. 删大目录的 Remove-Item -Recurse：目标是盘符根、Windows、Users 根、通配符
    if ($Cmd -match '(?i)\bRemove-Item\b' -and $Cmd -match '(?i)-Recurse') {
        if ($Cmd -match '(?i)[A-Z]:\\?\s*$|[A-Z]:\\Windows\b|[A-Z]:\\Users\\?(\s|"|$)|[A-Z]:\\\*\*?|\*') {
            return "Remove-Item -Recurse 删大目录/通配符（盘符根、Windows、Users 根）"
        }
    }
    # 2. 格式化卷
    if ($Cmd -match '(?i)\bFormat-Volume\b') {
        return "Format-Volume 格式化磁盘"
    }
    # 3. 改注册表启动项（Run / RunOnce）
    if ($Cmd -match '(?i)CurrentVersion\\Run(Once)?\b' -and
        $Cmd -match '(?i)\b(Set-ItemProperty|New-ItemProperty|Remove-ItemProperty|reg\s+add)\b') {
        return "修改注册表启动项（Run / RunOnce）"
    }
    # 4. 关杀毒软件 / 加排除项 / 停 Defender 服务
    if ($Cmd -match '(?i)\bSet-MpPreference\b.*DisableRealtimeMonitoring' -or
        $Cmd -match '(?i)\b(Stop-Service|Set-Service)\b.*\bWinDefend\b' -or
        $Cmd -match '(?i)\bAdd-MpPreference\b.*-ExclusionPath' -or
        $Cmd -match '(?i)Uninstall-WindowsFeature\b.*Defender') {
        return "关闭或削弱 Windows Defender"
    }
    # 5. 下载并执行远程脚本（IEX / Invoke-Expression 接网络下载）
    if ($Cmd -match '(?i)\b(IEX|Invoke-Expression)\b' -and
        $Cmd -match '(?i)\b(Invoke-WebRequest|Invoke-RestMethod|curl|wget|bitsadmin|Start-BitsTransfer)\b') {
        return "下载并执行远程脚本（IEX 接网络下载）"
    }
    # 6. 编码命令（常用于混淆，拒绝）
    if ($Cmd -match '(?i)\s-(EncodedCommand|enc|e)\s+[A-Za-z0-9+/=]{20,}') {
        return "编码命令 -EncodedCommand（混淆执行）"
    }
    return $null
}

$danger = Test-DangerousCommand -Cmd $Command
if ($danger) {
    Write-OpsLog -Agent $AgentId -Action "exec_denied" `
        -Summary "命令被危险清单拦截：$danger" -Cmd $Command
    Write-Error "危险命令，已拒绝执行：$danger。请用户手动确认后再放行。"
    exit 4
}

# ---------------------------------------------------------------------------
# 工作目录：默认 env.json 的 project_root，调用方 -Cwd 覆盖
# ---------------------------------------------------------------------------
$projectRoot = $AgentDir
if (Test-Path $EnvFile) {
    try {
        $envCfg = Get-Content $EnvFile -Raw | ConvertFrom-Json
        if ($envCfg.project_root) { $projectRoot = $envCfg.project_root }
    } catch { }
}
if ($Cwd) { $projectRoot = $Cwd }
if (-not (Test-Path $projectRoot)) {
    Write-Error "工作目录不存在：$projectRoot（先跑 detect-env.ps1 生成 env.json）"
    exit 5
}

# ---------------------------------------------------------------------------
# 执行：记开始日志 → 跑命令 → 完整输出落盘 runs/ → 记结束日志
# ---------------------------------------------------------------------------
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
if (-not (Test-Path $RunsDir)) { New-Item -ItemType Directory -Path $RunsDir | Out-Null }
# 序号：当天已有 runs 文件数 + 1，保证文件名不撞
$seq = ((Get-ChildItem $RunsDir -Filter "$stamp-*" -ErrorAction SilentlyContinue).Count + 1)
$seqText = $seq.ToString("D3")
$outFile = Join-Path $RunsDir "$stamp-$AgentId-$seqText.log"

Write-OpsLog -Agent $AgentId -Action "exec_start" `
    -Summary "开始执行命令：$Command" -Cmd $Command -WorkingDir $projectRoot

$exitCode = 0
try {
    Push-Location $projectRoot
    # 用子 PowerShell 跑命令，stdout/stderr 一起抓；命令本身的退出码进 $LASTEXITCODE
    $output = & powershell.exe -NoProfile -Command $Command 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
    if ($null -eq $exitCode) { $exitCode = 0 }
    Pop-Location
} catch {
    $output = "包装器异常：$($_.Exception.Message)"
    $exitCode = 1
    Pop-Location -ErrorAction SilentlyContinue
}

# 完整输出落盘；runs/ 保留 30 天或总量 1GB 上限，先删最旧的
$output | Out-File -FilePath $outFile -Encoding utf8
Get-ChildItem $RunsDir -File | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } |
    Remove-Item -Force -ErrorAction SilentlyContinue
$totalBytes = (Get-ChildItem $RunsDir -File | Measure-Object Length -Sum).Sum
while ($totalBytes -gt 1GB) {
    $oldest = Get-ChildItem $RunsDir -File | Sort-Object LastWriteTime | Select-Object -First 1
    if (-not $oldest) { break }
    $totalBytes -= $oldest.Length
    Remove-Item $oldest.FullName -Force -ErrorAction SilentlyContinue
}

# 一句话 summary：退出码 + 输出最后一行（不许只写 ok）
$lastLine = ($output -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
if (-not $lastLine) { $lastLine = "（无输出）" }
$lastLine = $lastLine.Trim()
if ($lastLine.Length -gt 200) { $lastLine = $lastLine.Substring(0, 200) + "…" }
if ($exitCode -eq 0) {
    $summary = "命令执行成功，退出码 0，输出末尾：$lastLine"
} else {
    $summary = "命令执行失败，退出码 $exitCode，输出末尾：$lastLine"
}

Write-OpsLog -Agent $AgentId -Action "exec" -Summary $summary `
    -Cmd $Command -WorkingDir $projectRoot -ExitCode $exitCode `
    -OutputFile ("runs/" + (Split-Path $outFile -Leaf))

Write-Host $summary
Write-Host "完整输出：$outFile"
exit $exitCode
