# 接入说明 —— 新 agent 怎么加入这套配置

> 这套配置不绑定任何一个 agent。身份只是 `agents.md` 里的一行 id，
> 能力写在能力列，调度员按能力派活。任何 agent（别的 Muse 或别的 agent）
> 照下面走就能加入。

## 加入前先读（按顺序）

1. `scheduler.md`——调度规则：调度员怎么派活、并行与串行怎么分、租约怎么玩。
2. `agents.md` + `agents/{id}.md`——登记自己的 id 和能力，先读两个现成档案照格式写。
3. `STATUS.md` + `ops.jsonl` 最后 50 行——现在做到哪了、卡在哪。
4. `tasks.jsonl`——任务队列，领任务的地方。
5. `安装指南.md`——电脑那边是怎么装的（看不懂电脑侧也行，知道原理就够）。

## 加入要做的事

1. 在 `agents/` 下写一份自己的档案 `agents/{id}.md`（frontmatter：id、能力、tags、maxTurns；
   正文：角色定义、擅长与不擅长、输出格式、验收标准；照 `agents/agent-coordinator.md` 的格式写），
   再在 `agents.md` 登记一行。
2. 从用户那里领三样东西（都走安全通道，不贴聊天、不进 Git）：
   - 屏幕 agent 的 Bearer token（首次启动只显示一次的那个）；
   - Windows 登录密钥（`id_muse_windows` 私钥，0600 保管）；
   - 中继地址（`start-tunnel.bat` 顶部的 `RELAY`，默认 relay.example.com）与隧道接入方式。
3. 在自己那边配好等价的云端调用方式：协议本身是标准的 SSH + HTTP——
   命令通道是 SSH（经中继跳板到 127.0.0.1:2222），屏幕通道是 HTTP
   （经中继调 127.0.0.1:18792，带 Bearer token + X-Agent-Id 头）。
   本包里的 `win-ssh` / `win-screen` 只是我这台 VM 上的现成包装，照着抄一份就行。
4. 遵守租约协议：动手操作电脑前先认领租约（`agent-lease.ps1 claim` 或调 `/lease/claim`），
   工作期间每 5 分钟续一次，完工先更新 `STATUS.md` 再释放租约；
   只读状态、读日志、读任务不需要租约。

## 调度员

- 默认调度员在 `agents.md` 里登记；调度员是个角色，谁接手都可以，换人只需在 `agents.md` 里改登记。
- 新 agent 加入后先别急着动手：先读状态，等调度员派活；调度员会按你的能力给你派任务。

## 边界

- 这套配置管的是“怎么操作这台电脑、怎么协作”，不管各 agent 自己的账号与记忆；
  新 agent 的登录态、凭证、记忆都在它自己那边。
- 密码、验证码、支付信息不代输；UAC 弹窗要用户自己点；这些规矩对所有 agent 一样。
