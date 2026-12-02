// muse-connect.exe -- single-file installer for the Muse connect pack.
// Double-click it: it unpacks the pack into
// %USERPROFILE%\muse-agent\connect-pack (a permanent home, because the
// logon tasks point at those files) and then runs the PowerShell
// installer, which sets up all three channels -- tunnel, tray icon,
// screen agent -- and verifies each one before reporting OK.
package main

import (
	"embed"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
)

//go:embed files
var pack embed.FS

func main() {
	fmt.Println("== Muse connect pack (tunnel + tray + screen) ==")
	fmt.Println(" Unpacking and installing. This window shows the result;")
	fmt.Println(" if anything says FAIL, send Muse a screenshot of it.")
	fmt.Println()

	home, err := os.UserHomeDir()
	if err != nil {
		fatal("cannot find your user folder: " + err.Error())
	}
	dir := filepath.Join(home, "muse-agent", "connect-pack")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		fatal("cannot create folder " + dir + ": " + err.Error())
	}

	err = fs.WalkDir(pack, "files", func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		data, err := pack.ReadFile(p)
		if err != nil {
			return err
		}
		name := filepath.Base(p)
		return os.WriteFile(filepath.Join(dir, name), data, 0o644)
	})
	if err != nil {
		fatal("unpacking failed: " + err.Error())
	}
	fmt.Println(" Unpacked to " + dir)

	installer := filepath.Join(dir, "install.ps1")
	cmd := exec.Command("powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", installer)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Stdin = os.Stdin
	runErr := cmd.Run()

	fmt.Println()
	if runErr != nil {
		fmt.Println(" Installer reported a problem (see above).")
	} else {
		fmt.Println(" Installer finished.")
	}
	fmt.Print(" Press Enter to close this window...")
	var line string
	fmt.Scanln(&line)
	if runErr != nil {
		os.Exit(1)
	}
}

func fatal(msg string) {
	fmt.Println(" STOPPED: " + msg)
	fmt.Print(" Press Enter to close this window...")
	var line string
	fmt.Scanln(&line)
	os.Exit(1)
}
