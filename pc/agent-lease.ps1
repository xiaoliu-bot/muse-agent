# agent-lease.ps1 —— 租约管理：claim / renew / release / status
#
# 用法：
#   powershell -File agent-lease.ps1 claim   -AgentId agent-coordinator -Task "ExampleProject 首次编译"
#   powershell -File agent-lease.ps1 renew   -AgentId agent-coordinator
#   powershell -File agent-lease.ps1 release -AgentId agent-coordinator -StatusUpdated
#   powershell -File agent-lease.ps1 status
#
# 租约文件 lease.json：holder / task / since / expires / heartbeat，TTL 30 分钟。
# 认领原子写入：写临时文件再改名。持有者工作期间至少每 5 分钟续一次。
# 释放前必须先更新 STATUS.md：release 时必须传 -StatusUpdated 确认，否则拒绝。
# 读操作（status、读 STATUS.md / ops.jsonl）永远不需要租约。
# 用户可在 PC 上直接删 lease.json 强制解除（kill switch 的一部分）。

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("claim", "renew", "release", "status")][string]$Action,
    [string]$AgentId = "",
    [string]$Task = "",
    [switch]$StatusUpdated   # release 时的确认参数：STATUS.md 已更新
)

$ErrorActionPreference = "Stop"
$AgentDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$LeaseFile = Join-Path $AgentDir "lease.json"
$OpsLog    = Join-Path $AgentDir "ops.jsonl"
$LeaseTTLMinutes = 30

function Write-OpsLog {
    param([string]$Agent, [string]$ActionName, [string]$Summary, [string]$Note = $null)
    if (-not $Summary -or $Summary.Trim().ToLower() -in @("ok", "ok。", "完成")) {
        throw "summary 必须是一句话结果，不许只写 ok"
    }
    # 轮转：超过 10MB 时归档（归档永久保留；跨月轮转由 agent-run 负责）
    if ((Test-Path $OpsLog) -and ((Get-Item $OpsLog).Length -ge 10MB)) {
        $month = Get-Date -Format "yyyy-MM"
        $target = Join-Path $AgentDir "ops-$month.jsonl"
        $n = 1
        while (Test-Path $target) { $n++; $target = Join-Path $AgentDir "ops-$month-$n.jsonl" }
        Move-Item $OpsLog $target
    }
    $record = [ordered]@{
        ts = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz"); agent = $Agent
        action = $ActionName; cmd = $null; cwd = $null; exit_code = $null
        summary = $Summary; output_file = $null; note = $Note
    }
    ($record | ConvertTo-Json -Compress) | Out-File -FilePath $OpsLog -Append -Encoding utf8
}

function Read-Lease {
    if (-not (Test-Path $LeaseFile)) { return $null }
    try { return Get-Content $LeaseFile -Raw | ConvertFrom-Json }
    catch { return $null }
}

function Test-LeaseValid {
    param($Lease)
    if (-not $Lease -or -not $Lease.holder -or -not $Lease.expires) { return $false }
    return ([DateTimeOffset]::Now -lt [DateTimeOffset]::Parse($Lease.expires))
}

function Write-LeaseAtomic {
    param($Lease)
    # 原子写入：先写临时文件，再改名覆盖，避免半截文件
    $tmp = "$LeaseFile.tmp"
    ($Lease | ConvertTo-Json -Depth 4) | Out-File -FilePath $tmp -Encoding utf8
    Move-Item $tmp $LeaseFile -Force
}

function Show-Lease {
    param($Lease)
    if (-not $Lease) { Write-Host "当前无租约。"; return }
    $valid = Test-LeaseValid -Lease $Lease
    Write-Host "持有者：  $($Lease.holder)"
    Write-Host "任务：    $($Lease.task)"
    Write-Host "开始：    $($Lease.since)"
    Write-Host "过期：    $($Lease.expires)（$(if ($valid) { '有效' } else { '已过期，可接管' })）"
    Write-Host "心跳：    $($Lease.heartbeat)"
}

switch ($Action) {
    "status" {
        Show-Lease -Lease (Read-Lease)
    }

    "claim" {
        if (-not $AgentId) { Write-Error "claim 需要 -AgentId"; exit 2 }
        $lease = Read-Lease
        if (Test-LeaseValid -Lease $lease) {
            Write-OpsLog -Agent $AgentId -ActionName "lease_claim_denied" `
                -Summary "认领被拒：租约已被 $($lease.holder) 持有到 $($lease.expires)" `
                -Note "任务：$Task"
            Write-Error "认领失败：租约已被 $($lease.holder) 持有到 $($lease.expires)，任务：$($lease.task)。请等待或干不冲突的活（读 STATUS.md / ops.jsonl 不需要租约）。"
            exit 3
        }
        if ($lease) {
            # 旧租约已过期：接管时记一笔 takeover（含原持有者）
            Write-OpsLog -Agent $AgentId -ActionName "lease_takeover" `
                -Summary "接管过期租约：原持有者 $($lease.holder)，任务 $($lease.task)" `
                -Note "原租约过期时间：$($lease.expires)"
        }
        $now = [DateTimeOffset]::Now
        $newLease = [ordered]@{
            holder    = $AgentId
            task      = $Task
            since     = $now.ToString("yyyy-MM-ddTHH:mm:sszzz")
            expires   = $now.AddMinutes($LeaseTTLMinutes).ToString("yyyy-MM-ddTHH:mm:sszzz")
            heartbeat = $now.ToString("yyyy-MM-ddTHH:mm:sszzz")
        }
        Write-LeaseAtomic -Lease $newLease
        Write-OpsLog -Agent $AgentId -ActionName "lease_claim" `
            -Summary "$AgentId 认领租约，任务：$Task，到 $($now.AddMinutes($LeaseTTLMinutes).ToString('HH:mm')) 过期"
        Write-Host "认领成功：$AgentId，任务：$Task，到 $($now.AddMinutes($LeaseTTLMinutes).ToString('HH:mm')) 过期。"
        Write-Host "记得工作期间至少每 5 分钟 renew 一次，完工后先更新 STATUS.md 再 release。"
    }

    "renew" {
        if (-not $AgentId) { Write-Error "renew 需要 -AgentId"; exit 2 }
        $lease = Read-Lease
        if (-not (Test-LeaseValid -Lease $lease) -or $lease.holder -ne $AgentId) {
            Write-Error "续租失败：租约不在你手里（当前持有者：$(if ($lease) { $lease.holder } else { '无' }））。先 claim。"
            exit 3
        }
        $now = [DateTimeOffset]::Now
        $lease.expires = $now.AddMinutes($LeaseTTLMinutes).ToString("yyyy-MM-ddTHH:mm:sszzz")
        $lease.heartbeat = $now.ToString("yyyy-MM-ddTHH:mm:sszzz")
        Write-LeaseAtomic -Lease $lease
        Write-OpsLog -Agent $AgentId -ActionName "lease_renew" `
            -Summary "$AgentId 续租到 $($now.AddMinutes($LeaseTTLMinutes).ToString('HH:mm'))"
        Write-Host "续租成功，到 $($now.AddMinutes($LeaseTTLMinutes).ToString('HH:mm')) 过期。"
    }

    "release" {
        if (-not $AgentId) { Write-Error "release 需要 -AgentId"; exit 2 }
        # 释放前必须先更新 STATUS.md：没有 -StatusUpdated 确认就拒绝
        if (-not $StatusUpdated) {
            Write-Error "拒绝释放：请先更新 STATUS.md（做到哪了、卡在哪、下一步是什么），再加 -StatusUpdated 参数重新释放。"
            exit 4
        }
        $lease = Read-Lease
        if (-not (Test-LeaseValid -Lease $lease) -or $lease.holder -ne $AgentId) {
            Write-Error "释放失败：租约不在你手里（当前持有者：$(if ($lease) { $lease.holder } else { '无' }））。"
            exit 3
        }
        Remove-Item $LeaseFile -Force
        Write-OpsLog -Agent $AgentId -ActionName "lease_release" `
            -Summary "$AgentId 释放租约（STATUS.md 已更新），原任务：$($lease.task)"
        Write-Host "已释放租约。下一个 agent 读 STATUS.md + ops.jsonl 最后 50 行就能接上。"
    }
}
