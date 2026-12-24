@echo off
cd /d "%~dp0"
echo Open the regular Apple Music window, play a track, and expand Playlists.
echo The report may contain track and playlist names. Review it before sharing.
echo Generating report... Notepad will open shortly.
if not exist "%LOCALAPPDATA%\RelayMusic" mkdir "%LOCALAPPDATA%\RelayMusic"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -MTA -ExecutionPolicy Bypass -File "%~dp0Relay.ps1" -Diagnose > "%LOCALAPPDATA%\RelayMusic\diagnostics.txt" 2>&1
if exist "%LOCALAPPDATA%\RelayMusic\relay-error.log" (
  echo.>> "%LOCALAPPDATA%\RelayMusic\diagnostics.txt"
  echo --- Server log --- >> "%LOCALAPPDATA%\RelayMusic\diagnostics.txt"
  type "%LOCALAPPDATA%\RelayMusic\relay-error.log" >> "%LOCALAPPDATA%\RelayMusic\diagnostics.txt"
)
start "" notepad.exe "%LOCALAPPDATA%\RelayMusic\diagnostics.txt"
exit /b
