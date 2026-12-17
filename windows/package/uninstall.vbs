' uninstall.vbs - what the deck's "Apps & features" entry runs (install.ps1 step 4b: UninstallString, and with /quiet
' QuietUninstallString). It starts uninstall.ps1 beside it with NO console window (a PowerShell started by wscript with
' window style 0 never shows one; "powershell -WindowStyle Hidden" would flash a console first) and waits for it.
' uninstall.ps1 -Gui then says in a message box what it removed and where your settings and sessions stay; /quiet: no box.
' (wscript does not hold this file open: uninstall.ps1 removes it with the rest of the program folder.)
Option Explicit
Dim sh, fso, here, ps, cmd, mode, rc
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
here = fso.GetParentFolderName(WScript.ScriptFullName)
mode = "-Gui"
If WScript.Arguments.Count > 0 Then
  If LCase(WScript.Arguments(0)) = "/quiet" Then mode = "-Quiet"
End If
ps = sh.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
cmd = """" & ps & """ -NoProfile -ExecutionPolicy Bypass -File """ & here & "\uninstall.ps1"" -Destination """ & here & """ " & mode
rc = sh.Run(cmd, 0, True)
WScript.Quit rc
