#!/usr/bin/env bash
# generate-keys.sh -- create the two ed25519 key pairs this system needs.
# Run it yourself, on a machine you trust. Nothing is uploaded anywhere.
#
#   id_agent_tunnel   PC -> relay, tunnel account (PC holds the private key)
#   id_agent_windows  agent host -> PC sshd (agent host holds the private key,
#                     PC gets only the .pub in authorized_keys)
#
# Private keys are written mode 0600 into ./keys/ (git-ignored). Deliver
# each private key to its holder through a secure channel; public keys
# are safe to share.
set -euo pipefail

OUT="${1:-./keys}"
mkdir -p "$OUT"
chmod 700 "$OUT"

for name in id_agent_tunnel id_agent_windows; do
  if [ -e "$OUT/$name" ]; then
    echo "refusing to overwrite existing $OUT/$name -- move it away first if you really want to rotate" >&2
    exit 1
  fi
  ssh-keygen -t ed25519 -N "" -C "muse-agent-$name" -f "$OUT/$name"
  chmod 600 "$OUT/$name"
done

echo
echo "Done. Public keys (safe to share):"
echo "  $OUT/id_agent_tunnel.pub   -> relay: ~tunnel/.ssh/authorized_keys (restricted, see relay/)"
echo "  $OUT/id_agent_windows.pub  -> PC: authorized_keys for the Windows user / administrators_authorized_keys"
echo "Private keys (never share, never commit):"
echo "  $OUT/id_agent_tunnel       -> PC: %USERPROFILE%\\.ssh\\"
echo "  $OUT/id_agent_windows      -> agent host: ~/.ssh/"
