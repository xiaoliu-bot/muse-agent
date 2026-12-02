# Optional: build the pack as ONE double-click .exe

`main.go` is a tiny self-extracting launcher. Built as
`muse-connect.exe`, it unpacks the pack files into
`%USERPROFILE%\muse-agent\connect-pack` (a permanent home — the
scheduled tasks point at those files, so they cannot live in a temp
folder) and then runs `install.ps1` in a console window, so the user
sees the per-channel RESULT block and can screenshot it on failure.

Build (any OS with a Go toolchain; cross-compiles for Windows):

```sh
mkdir build && cp main.go go.mod build/
cp -r ../* build/files/        # the whole connect-pack folder
rm -rf build/files/exe         # not part of the pack itself
cd build
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -ldflags "-s -w" -o muse-connect.exe .
```

The user then needs exactly one file: `muse-connect.exe`.
Double-click, read the RESULT block, press Enter to close.
The unzipped folder + INSTALL.bat route keeps working unchanged;
the .exe is a convenience wrapper, not a different installer.
