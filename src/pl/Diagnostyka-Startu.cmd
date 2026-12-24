@echo off
cd /d "%~dp0"
echo Uzyj tylko gdy po normalnym starcie nie pojawia sie ikona Relay.
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Relay-Tray.ps1" -ShowSettings
pause
