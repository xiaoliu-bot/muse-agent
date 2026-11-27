# generate-keys.ps1 -- Windows version: create the two ed25519 key pairs.
# Run it yourself on the PC. Nothing is uploaded anywhere.
#
#   id_agent_tunnel   PC -> relay (private key stays on the PC)
#   id_agent_windows  agent host -> PC sshd (only the .pub stays on the PC;
#                     the private key goes to the agent host via a secure channel)
#
# Output goes to .\keys\ -- deliver private keys only through a secure
# channel, never chat or Git.

$ErrorActionPreference = "Stop"
$Out = Join-Path (Get-Location) "keys"
New-Item -ItemType Directory -Force -Path $Out | Out-Null

foreach ($name in @("id_agent_tunnel", "id_agent_windows")) {
    $path = Join-Path $Out $name
    if (Test-Path $path) {
        Write-Error "refusing to overwrite existing $path -- move it away first if you really want to rotate"
        exit 1
    }
    ssh-keygen -t ed25519 -N '""' -C "muse-agent-$name" -f $path
}

Write-Host ""
Write-Host "Done. Public keys (safe to share):"
Write-Host "  $Out\id_agent_tunnel.pub   -> relay authorized_keys (restricted, see relay/)"
Write-Host "  $Out\id_agent_windows.pub  -> this PC's authorized_keys"
Write-Host "Private keys (never share, never commit):"
Write-Host "  $Out\id_agent_tunnel       -> stays on this PC in %USERPROFILE%\.ssh\"
Write-Host "  $Out\id_agent_windows      -> agent host ~/.ssh/ (secure channel only)"
