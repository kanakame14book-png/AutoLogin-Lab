Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
shell.Environment("PROCESS")("AUTOLOGIN_DIR") = scriptDir
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command ""$d=$env:AUTOLOGIN_DIR.TrimEnd('\'); $s=[System.IO.File]::ReadAllText((Join-Path $d 'login.ps1'),[System.Text.Encoding]::UTF8); & ([scriptblock]::Create($s)) -BaseDir $d"""
shell.Run cmd, 0, False
