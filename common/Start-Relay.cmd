@echo off
cd /d "%~dp0"
start "" /min "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0app\Relay-Tray.ps1" -ShowSettings
exit /b
