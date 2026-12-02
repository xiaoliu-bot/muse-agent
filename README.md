# muse-agent

Let an AI agent operate **your own** Windows PC — run commands and see/use
the screen — through a relay you control, with guardrails that make the
access auditable and revocable.

This is not a remote-access product and it is not affiliated with Meta.
It is a set of scripts and protocols that grew out of one person's setup
for letting their personal agent (Muse) help with builds on their home PC.
You bring your own agent, your own relay server, and your own keys.

## How it works

```
 agent host (Linux/macOS)            relay (your VPS)            Windows PC (yours)
 ┌──────────────────────┐           ┌───────────────┐           ┌────────────────────┐
 │ win-ssh / win-screen │──SSH────▶ │ 127.0.0.1:2222 │ ◀──reverse│ sshd (loopback only)│
 │ (agent-side/)        │  ProxyJump│ 127.0.0.1:18792│   tunnel  │ screen-agent.py     │
 └──────────────────────┘           └───────────────┘           │ agent-run.ps1       │
                                                                 │ agent-lease.ps1     │
                                                                 └────────────────────┘
```

- The PC dials **out** to the relay and holds a reverse tunnel open
  (`pc/start-tunnel.bat`). For an always-on setup, `pc/connect-pack/`
  replaces those windows with hidden scheduled tasks: the tunnel
  (reconnects forever with backoff, refuses to ever run two tunnels
  at once), a tray icon that shows the connection state and can
  disconnect/reconnect it, and the screen agent on auto-start.
  Nothing on the PC listens on the network:
  sshd is bound to `127.0.0.1`, the screen agent binds `127.0.0.1` only,
  and the forwarded ports on the relay bind loopback only.
- The agent host reaches the PC through the relay (`agent-side/win-ssh`,
  `agent-side/win-screen`). Closing the tunnel windows, running
  `pc/stop-all.bat`, or removing the tunnel public key on the relay
  cuts access immediately.

## Guardrails (the actual point of this repo)

Remote shell access for an AI agent is easy to improvise and easy to get
wrong. This setup adds, on the PC side:

- **Single-writer lease** (`pc/agent-lease.ps1`, also via the screen
  agent): only one agent may act at a time. TTL 30 minutes, heartbeat
  renewals, atomic claim, expired leases can be taken over — and the
  takeover is logged.
- **One command entry point** (`pc/agent-run.ps1`): every mutating
  command goes through it. It verifies the lease, then appends to an
  append-only audit log (`ops.jsonl`) and stores full output under
  `runs/`. Bypassing it leaves a visible gap in the log.
- **Hard blocklist**: recursive deletes of drive roots / `Windows` /
  `Users`, `Format-Volume`, registry Run/RunOnce changes, disabling
  Defender, download-and-execute (`IEX` + web fetch), and
  `-EncodedCommand` are refused and logged. They need the PC's owner
  to run them manually.
- **Screen channel with auth** (`pc/screen-agent.py`): screenshots and
  mouse/keyboard over HTTP on loopback, Bearer token + `X-Agent-Id`
  on every request, lease required for every action. `POST /exec` is
  disabled by default — commands belong on the SSH channel.
- **Human-only steps stay human**: passwords, one-time codes and
  payment details are never typed by agents, and UAC prompts are
  clicked by the owner at the PC. The screen agent can type text
  flagged `sensitive`, but logs only that a secret was typed, never
  the secret.
- **Multi-agent coordination** (`docs/scheduler.md`, `docs/agents.md`):
  a scheduler role assigns self-contained, verifiable tasks through
  files (`tasks.jsonl`, `STATUS.md`, `ops.jsonl`); agents never talk
  to each other directly.

Human oversight is a design requirement, not a slogan: review the ops
log, keep the lease/approval flow in place, and do not market or use
this as unattended, unsupervised control of someone else's machine.
Only ever connect PCs and accounts you own or are explicitly
authorized to operate.

## Layout

| Path | What |
|---|---|
| `pc/` | Runs on the Windows PC: command wrapper, lease, screen agent, env probe, start/stop scripts, and `connect-pack/` (windowless self-healing tunnel + tray icon + screen agent, one installer) |
| `agent-side/` | Runs where your agent lives: `win-ssh`, `win-screen`, config templates |
| `relay/` | How to provision the restricted tunnel account on your relay |
| `docs/` | Scheduler protocol, agent registry, onboarding, setup guide |
| `examples/` | Example agent profiles, `STATUS.md`, `config.json`, task line |
| `tools/` | Key generation (run it yourself — no keys ship with this repo) and a secret scanner |

## Quick start

1. Read `docs/SETUP.md` end to end. It is a checklist, deliberately not
   a one-click installer: every step changes security-relevant state
   on your machines and you should see each one.
2. Provision the relay (`relay/README.md`), generate your own keys
   (`tools/generate-keys.sh` / `tools/generate-keys.ps1`).
3. Install the PC side, run `pc/detect-env.ps1`, then
   `pc/start-all.bat` and keep both windows open.
4. Fill in `agent-side/config.example.env` → your private config,
   verify with the three checks in `docs/SETUP.md`, then register
   your agent in `docs/agents.md`.

## What is NOT in this repo

- No keys, tokens, passwords, IP addresses, hostnames or usernames —
  every deployment-specific value is a placeholder or a config file
  you create. Run `tools/scan-secrets.sh` before you commit anything.
- No relay that exposes an AI model as an API to other products.
  This repo is only about an agent reaching a PC its owner authorized.
- No binaries. Python and OpenSSH come from their official sources.

## License

MIT — see `LICENSE`. Security notes: `SECURITY.md`.
