@echo off
cd /d "%~dp0"
echo Use only if Relay does not appear in the system tray.
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Relay-Tray.ps1" -ShowSettings
pause
