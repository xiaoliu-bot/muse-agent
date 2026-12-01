Connection Pack - self-healing tunnel, no window
==================================================

The plain start-tunnel.bat works, but it has two sharp edges: the
window has to stay open forever, and it gives up after 5 retries, so
any longer network outage needs a human to restart it. This pack is
the hardened version, for a PC whose tunnel should simply stay up:

- ONE double-click: INSTALL.bat. That window is the only window.
- After install there are NO windows. A scheduled task runs the
  tunnel hidden and starts it at every logon.
- If the network drops, it reconnects by itself: waits 5s, 15s, 30s,
  60s, then up to 2 minutes between tries, forever, until it is back.
- It never runs two tunnels at once (a mutex plus a check for an
  existing tunnel ssh), so it cannot fight the manual window or a
  second copy of itself over the relay ports.

Setup
-----
1. Finish docs/SETUP.md first (relay account, keys, PC sshd).
2. Edit connect-config.ps1: your relay, port, tunnel user, key name,
   forwards. The installer refuses to run with the placeholder relay.
3. Optional but recommended: pin the relay host key. Get the relay's
   host public key line (on the relay: the /etc/ssh/ssh_host_ed25519_key.pub
   content, or ssh-keyscan from a trusted network), format it as
   "[relay-host]:port ssh-ed25519 AAAA..." in relay-hostkey.txt next
   to INSTALL.bat. The installer stores it as a dedicated known-hosts
   file and the watchdog then requires an exact match.
4. Double-click INSTALL.bat. It verifies each step and ends with a
   green DONE block. If the manual start-tunnel window is still open,
   close it afterwards - the task owns the tunnel now.

Files
-----
- INSTALL.bat / STATUS.bat / UNINSTALL.bat - the only entry points
- install.ps1 / status.ps1 / uninstall.ps1 - what the .bat files run
- tunnel-watchdog.ps1  the self-healing loop (runs hidden)
- run-hidden.vbs       starts the watchdog without a window
- connect-config.ps1   all deployment-specific values, in one place

Log
---
%USERPROFILE%\muse-agent\tunnel-watchdog.log
- "attempt N: connecting..."           trying now
- "retry in Ns."                       waiting between tries (normal)
- "relay is still holding the old      the relay has not noticed the
  session (port busy)"                 old connection died yet; the
                                        pack waits longer on purpose.
                                        See relay/README.md section 5
                                        for the server-side cure.
- "relay rejected the tunnel key"      the relay side is not set up
                                        for this PC yet

STATUS.bat checks the relay 3 times, 20 seconds apart, before it
dares to say "looks down" - one failed probe while the PC is busy
(a game, a build) says nothing about the tunnel.

If the relay itself is down or gone, the log shows endless retries.
That is the signal to fix the relay; retrying cannot fix a dead
server. The manual start-tunnel.bat remains as a fallback.
