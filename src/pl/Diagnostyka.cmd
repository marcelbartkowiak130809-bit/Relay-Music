@echo off
cd /d "%~dp0"
echo Otworz pelne okno Apple Music, wlacz utwor i rozwin Playlisty.
echo Raport moze zawierac nazwy utworow i playlist. Sprawdz przed udostepnieniem.
echo Tworzenie raportu... Za chwile otworzy sie Notatnik.
if not exist "%LOCALAPPDATA%\RelayMusic" mkdir "%LOCALAPPDATA%\RelayMusic"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -MTA -ExecutionPolicy Bypass -File "%~dp0Relay.ps1" -Diagnose > "%LOCALAPPDATA%\RelayMusic\diagnostyka.txt" 2>&1
if exist "%LOCALAPPDATA%\RelayMusic\relay-error.log" (
  echo.>> "%LOCALAPPDATA%\RelayMusic\diagnostyka.txt"
  echo --- Log serwera --- >> "%LOCALAPPDATA%\RelayMusic\diagnostyka.txt"
  type "%LOCALAPPDATA%\RelayMusic\relay-error.log" >> "%LOCALAPPDATA%\RelayMusic\diagnostyka.txt"
)
start "" notepad.exe "%LOCALAPPDATA%\RelayMusic\diagnostyka.txt"
exit /b
