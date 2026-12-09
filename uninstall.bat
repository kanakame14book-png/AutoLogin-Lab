@echo off
chcp 65001 >nul
set "AUTOLOGIN_DIR=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$d=$env:AUTOLOGIN_DIR.TrimEnd('\'); $s=[System.IO.File]::ReadAllText((Join-Path $d 'setup.ps1'),[System.Text.Encoding]::UTF8); & ([scriptblock]::Create($s)) -Uninstall -BaseDir $d"
echo.
pause
