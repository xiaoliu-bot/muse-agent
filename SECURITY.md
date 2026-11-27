# Security model & notes

This system gives an AI agent shell and screen access to a PC. Treat
every part of it as security-critical, and read this file before use.

## Trust boundaries

- **Owner**: the human who owns the PC, the relay and the agent
  account. Only the owner authorizes agents, holds UAC, and rotates
  or revokes keys.
- **Relay**: a server the owner controls. It only forwards loopback
  ports inside SSH tunnels. It must never expose the forwarded ports
  (2222 / 18792 / optional 15900) publicly.
- **PC**: sshd listens on `127.0.0.1` only. The screen agent listens
  on `127.0.0.1` only. If either binding changes, the design is void.
- **Agent host**: holds the Windows login private key and the screen
  token. Whoever holds those, plus relay access, can operate the PC
  within the guardrails. Protect that host accordingly.

## Keys & tokens

- Generate all keys yourself (`tools/`). This repo ships none.
- Private keys and token files: mode `0600`, never in chat, never in
  Git, never in screenshots. `.gitignore` blocks the usual names, but
  that is a backstop, not a guarantee — run `tools/scan-secrets.sh`.
- The tunnel account on the relay is key-only, has no shell
  (`/bin/false`), and its `authorized_keys` line is restricted with
  `restrict,port-forwarding,permitlisten="localhost:2222"` (plus
  `18792`, and `15900` only if you enable VNC). Note: `permitlisten`
  must say `localhost`, not `127.0.0.1`, or sshd refuses the forward.
- The screen agent's token is shown once at first start. Rotate it by
  deleting `token.txt` on the PC and restarting the screen agent,
  then updating the agent host through a secure channel.
- Current limitation, stated honestly: all agents share one screen
  token and self-report their `X-Agent-Id`. That prevents accidents
  (two agents acting at once), not impersonation. Per-agent tokens
  are the documented upgrade path if your threat model needs them.

## Guardrails are not a sandbox

`agent-run.ps1`'s blocklist and the lease reduce accidents and create
an audit trail. They do not make arbitrary commands safe: a leased
agent can still run any non-blocked command as the Windows user.
Keep human oversight, review `ops.jsonl`, and use a Windows account
with only the privileges the work needs.

## Kill switches (any one is enough)

1. Run `pc/stop-all.bat` on the PC, or close the tunnel/screen windows.
2. Delete `lease.json` on the PC to force-release a stuck lease.
3. Remove the tunnel public key from the relay's `authorized_keys`.
4. Rotate the screen token and the Windows login key.

## Reporting

This is a personal open-source project, not a product. If you find a
flaw that would let someone bypass the lease, the blocklist, or the
loopback-only design, please open an issue describing the class of
problem without posting anyone's real infrastructure details.
