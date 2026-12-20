' Starts DeskHider with no console window. Double-click this file to run it.
Set fso = CreateObject("Scripting.FileSystemObject")
root = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & root & "\DeskHider.ps1"""
CreateObject("WScript.Shell").Run cmd, 0, False
