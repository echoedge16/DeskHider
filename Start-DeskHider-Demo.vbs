' Starts DeskHider with the music spectrum driven by a made-up signal, so it can be seen
' moving without playing anything. Double-click this file to run it. Sound is not captured
' in this mode; use Start-DeskHider.vbs for the real thing.
Set fso = CreateObject("Scripting.FileSystemObject")
root = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & root & "\DeskHider.ps1"" -SpectrumDemo"
CreateObject("WScript.Shell").Run cmd, 0, False
