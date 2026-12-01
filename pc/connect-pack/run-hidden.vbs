' run-hidden.vbs - Connection Pack
' Starts the tunnel watchdog with NO window. Used by the scheduled task.
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\tunnel-watchdog.ps1"""
sh.Run cmd, 0, False
