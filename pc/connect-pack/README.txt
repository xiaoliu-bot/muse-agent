Connection Pack v3 - tunnel + tray icon + screen agent, no windows
====================================================================

The plain start-all.bat works, but it has sharp edges: windows have
to stay open forever, the tunnel gives up after 5 retries, and the
screen agent has no auto-start at all - so after a reboot the tunnel
may be back while the screen channel silently is not. This pack is
the hardened version, for a PC that should simply stay reachable:

- ONE double-click: INSTALL.bat. That window is the only window.
  (Or build the single-file muse-connect.exe - see exe/BUILD.md -
  and double-click that instead; same installer inside.)
- After install there are NO windows. Three scheduled tasks start
  at every logon and run hidden:
    1. TUNNEL  - the self-healing reverse tunnel (below).
    2. TRAY    - a small icon at the bottom-right of the screen.
                 Color = tunnel connected, gray = not connected.
                 Right-click menu: Status details / Open tunnel log /
                 Disconnect / Reconnect / Hide icon.
                 "Disconnect" really disconnects: it stops the
                 tunnel task, the watchdog and the ssh process.
                 It reconnects automatically at next logon, or
                 immediately via "Reconnect".
    3. SCREEN  - the screen agent (screenshots / input for the
                 agent), listening on 127.0.0.1 only, reached
                 through the tunnel. Never exposed to the network.
- The tunnel reconnects by itself if the network drops: waits 5s,
  15s, 30s, 60s, then up to 2 minutes between tries, forever.
- It never runs two tunnels at once (a mutex plus a check for an
  existing tunnel ssh), so it cannot fight the manual window or a
  second copy of itself over the relay ports.
- The installer verifies each channel at the end with real evidence
  (a live ssh process, a live tray process, a real HTTP answer from
  the screen agent) and prints a TUNNEL / TRAY / SCREEN result
  block. OK is only printed when the channel actually answers.

Setup
-----
1. Finish docs/SETUP.md first (relay account, keys, PC sshd, and
   Python + pc/requirements.txt for the screen agent).
2. Edit connect-config.ps1: your relay, port, tunnel user, key
   name, forwards, and (if needed) the screen port and task names.
   The installer refuses to run with the placeholder relay.
3. Optional but recommended: pin the relay host key. Get the relay's
   host public key line (on the relay: the /etc/ssh/ssh_host_ed25519_key.pub
   content, or ssh-keyscan from a trusted network), format it as
   "[relay-host]:port ssh-ed25519 AAAA..." in relay-hostkey.txt next
   to INSTALL.bat. The installer stores it as a dedicated known-hosts
   file and the watchdog then requires an exact match.
4. Double-click INSTALL.bat and read the RESULT block. If the manual
   start-all.bat windows are still open, close them afterwards -
   the tasks own the three channels from here on.

Tray icons
----------
If muse.ico and muse-gray.ico sit next to tray.ps1 they are used
as the connected / disconnected icons. They are binary files and
are not distributed with this repository snapshot; without them the
tray falls back to a stock system icon (the tooltip text and the
menu still work exactly the same).

Files
-----
- INSTALL.bat / STATUS.bat / UNINSTALL.bat - the only entry points
- install.ps1 / status.ps1 / uninstall.ps1 - what the .bat files run
- tunnel-watchdog.ps1  the self-healing loop (runs hidden)
- run-hidden.vbs       starts the watchdog without a window
- tray.ps1             the tray icon (runs hidden via run-tray.vbs)
- run-tray.vbs         starts the tray without a window
- screen-agent.py      copied into %USERPROFILE%\muse-agent at
                       install time (its token.txt / config.json
                       live there and are never overwritten)
- connect-config.ps1   all deployment-specific values, in one place
- exe/                 optional single-file .exe builder (Go)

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

STATUS.bat shows all three channels. Its relay reachability check
runs 3 times, 20 seconds apart, before it dares to say "looks down" -
one failed probe while the PC is busy (a game, a build) says nothing
about the tunnel.

If the relay itself is down or gone, the log shows endless retries.
That is the signal to fix the relay; retrying cannot fix a dead
server. The manual start-all.bat remains as a fallback.
