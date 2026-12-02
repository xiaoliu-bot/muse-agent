# Setup guide

A checklist, in order. Every step changes security-relevant state, so
there is deliberately no one-click installer in this repo: do each
step yourself and check the result before moving on.

## 0. Prerequisites

- A Windows PC you own, with admin rights for the install steps.
- A relay server you control (see `relay/README.md`).
- An agent host (Linux/macOS) where your AI agent runs.
- Python 3.12+ on the PC (from python.org — the Microsoft Store stub
  does not count), and OpenSSH Client on the PC.

## 1. Keys (yourself, once)

Run `tools/generate-keys.sh` (agent host / any trusted machine) or
`tools/generate-keys.ps1` (PC). You get two ed25519 pairs:

- `id_agent_tunnel` — private key goes to the PC only.
- `id_agent_windows` — private key goes to the agent host only.

Deliver private keys through a secure channel. Public keys are safe
to share. Never paste a private key or token into chat or Git.

## 2. Relay

Follow `relay/README.md`: create the `tunnel` account, install the
tunnel **public** key with the restricted `authorized_keys` line,
and confirm the firewall exposes only your SSH entry port.

## 3. PC: OpenSSH Server, loopback only

1. Install the Windows OpenSSH Server capability (Settings →
   Optional features, or your own offline OpenSSH-Win64 install).
2. Set its startup type to Automatic and start it.
3. In `C:\ProgramData\ssh\sshd_config`, put `ListenAddress 127.0.0.1`
   in the **global section at the top of the file** — appending it at
   the end can land it inside a trailing `Match` block, and sshd will
   refuse to start.
4. Install `id_agent_windows.pub` as the login key: for an admin
   account it goes in `C:\ProgramData\ssh\administrators_authorized_keys`
   (ACL: Administrators + SYSTEM only); also into the user's
   `~/.ssh/authorized_keys`.
5. Put `id_agent_tunnel` (private) in `%USERPROFILE%\.ssh\` with
   inheritance removed and access limited to the user + SYSTEM.
6. Restart sshd and verify from the PC itself: `ssh 127.0.0.1` works,
   and `netstat` shows port 22 on `127.0.0.1` only.

## 4. PC: program files

1. Copy `pc/*` to `%USERPROFILE%\muse-agent\` (an ASCII-only path is
   strongly recommended — some tooling breaks on non-ASCII paths).
2. Copy `examples/config.json` next to `screen-agent.py` (defaults
   are fine: `exec_enabled: false`, port 18792, host 127.0.0.1).
3. Copy `docs/agents.md`, `docs/scheduler.md` into the same folder,
   copy `examples/STATUS.md` to `STATUS.md`, and register your agents
   (see `docs/onboarding.md`).
4. Install the screen agent's Python deps:
   `pip install -r requirements.txt`.
5. Run `detect-env.ps1 -ProjectRoot "C:\path\to\your-project"` and
   review the generated `env.json` once.
6. Edit `start-tunnel.bat`: set `RELAY`, `RELAY_PORT`, `TUNNEL_USER`
   to your relay.

## 5. Agent host

1. Create `~/.config/muse-agent/` (mode 700). Copy
   `agent-side/config.example.env` to `config.env`, fill it in,
   `chmod 600`.
2. Copy `agent-side/ssh_config.example` to the path your config
   names, fill in your relay and key paths, `chmod 600`.
3. Install `id_agent_windows` (private) in `~/.ssh/`, mode 600.
4. Start the PC side first (next step), then read the screen token
   from the screen agent's first-start console output and save it to
   the token file your config names, mode 600 — via a secure channel.

## 6. Start and verify (three checks)

On the PC, run `start-all.bat` and keep both windows open. Then from
the agent host:

1. Relay: forwarded ports 2222 / 18792 listen on `127.0.0.1` only.
2. `win-ssh "hostname"` prints the PC's hostname.
3. `win-screen /status` returns `ok: true`; claim a lease, take a
   screenshot, release the lease — all three should appear in the
   PC's `ops.jsonl`.

Daily use: `start-all.bat` when you want the agent to have access,
`stop-all.bat` when you don't. Nothing here auto-starts the tunnel.

Optional: `pc/connect-pack/` deliberately changes that last point.
It installs all three channels as hidden scheduled tasks (start at
logon, one-window install): the tunnel (reconnects with backoff,
single instance), a tray icon with the connection state and a
Disconnect/Reconnect menu, and the screen agent. It is for setups
where the PC should simply stay reachable.
See `pc/connect-pack/README.txt`, and section 5 of `relay/README.md`
for the matching relay-side setting.

## 7. Optional: VNC

If you also want interactive remote desktop for yourself, install a
VNC server bound to `127.0.0.1:5900` only, add `-R 15900:127.0.0.1:5900`
to the tunnel, and add `permitlisten="localhost:15900"` on the relay.
Never expose 5900 directly.
