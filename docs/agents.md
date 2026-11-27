# agents.md —— agent 身份索引表

> 每个 agent 一份独立档案在 `agents/{id}.md`（frontmatter：id、能力、tags、maxTurns；
> 正文：角色定义、擅长与不擅长、输出格式、验收标准）。
> 本文件只是索引表，调度员路由时读档案全文，而不是只看这张表。
> 新 agent 加入时由用户指定 id，在 `agents/` 下写一份档案，再在这里登记一行。
> 每次调屏幕 agent 必须带 `X-Agent-Id` 头；每次 SSH 命令必须走
> `agent-run.ps1` 并传 `-AgentId`。
>
> 诚实说明：当前设计用**一个共享 Bearer token + 各自诚实上报 agent_id**。
> 这防的是“两个 agent 同时操作撞车”这种事故，不是防“某个 agent 恶意
> 冒充另一个”。升级路径是每 agent 一个独立 token（用户签发、agent
> 配置里各存各的），等需要时再上。
>
> 调度员：由 `agent-coordinator` 担任（项目所有者指定；见 `scheduler.md`）。调度员只排活、不直接操作电脑；
> 干活时以执行 agent 身份认领租约。任务队列见 `tasks.jsonl`。
> 本表是唯一在用的登记表。

| agent id | 档案 | 能力摘要 | 用途 |
|---|---|---|---|
| agent-coordinator | agents/agent-coordinator.md | 调度、规划、分析、研究、写代码、远程操作 | 示例调度员；亦可按租约下场执行 |
| agent-worker | agents/agent-worker.md | 本地编译执行、现场操作 | 执行 agent；与调度员接力执行项目任务 |
