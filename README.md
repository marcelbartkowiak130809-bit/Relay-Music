<p align="center">
  <img src="src/en/web/icon.png" width="92" alt="Relay Music icon">
</p>

<h1 align="center">Relay Music</h1>
<p align="center"><b>Apple Music on Windows. Controlled from your phone.</b></p>

<p align="center">Windows 10 / 11 · iPhone &amp; other mobile browsers · Free and open source (MIT)</p>

Relay is an independent, lightweight remote for the **official Apple Music app on Windows**. Change tracks, pause, seek, adjust volume, see album artwork and browse your playlists from your phone without interrupting what you are doing on your computer. It works alongside AMWin-RP.

**Made in Poland 🇵🇱** — English is the main edition. A complete Polish edition is also available.

## Download

Open the [latest release](../../releases/latest) and choose one ZIP under **Assets**:

| Edition | File |
|---|---|
| **English (recommended)** | `Relay-Music-vX.Y.Z-EN.zip` |
| **Polski 🇵🇱** | `Relay-Music-vX.Y.Z-PL.zip` |

Do not download the automatically generated “Source code” ZIP if you only want to use Relay. No separate Relay app installation on iPhone is required.

## Setup in 3 steps

### 1. Start Relay on Windows
1. Download and extract the release ZIP to a permanent folder.
2. Open the **app** folder and run **Relay Music.exe**. The icon appears near the Windows clock, and a **Relay Music** shortcut is created in the main folder for future launches. Double-click the tray icon for settings. You do not need the legacy CMD file.
3. Open Apple Music and play a track.

### 2. Connect your phone
- **Same home network:** connect the phone to Wi-Fi and use the local-network address shown in Relay settings. The PC may use Ethernet.
- **Away from home, on 5G, or on unreliable Wi-Fi (recommended):** install [Tailscale for Windows](https://tailscale.com/download/windows) and [Tailscale for iPhone](https://tailscale.com/download/ios). Sign in to the **same personal Tailscale network** on both devices, connect them, and copy Relay's Tailscale address.

If the connection is blocked, click **Allow in firewall** in Relay settings and approve Windows' administrator prompt. It adds narrow private-LAN and Tailscale rules, not a public internet port. **Never forward port 8765 on your router or expose Relay publicly.**

### 3. Pair once
Open the copied address in the phone's browser. Enter the eight-digit PIN shown in Relay settings. Optionally add Relay to your Home Screen: Safari → Share → Add to Home Screen.

That's it. Pairing is remembered for the same browser and address. The Windows tray app can start automatically with Windows; enable Autostart in settings.

## Features
- Now playing, cover art, play/pause, skip, seek and master volume.
- Shuffle and repeat when supported by the Windows media session.
- Experimental playlist browsing and track selection; Relay prepares the regular Apple Music window in the background when needed.
- Private pairing. A new pairing replaces the previous one by default. Enable **Allow multiple connections** for more devices.
- Optional album artwork fallback: AMWin-RP logs or Apple's public catalog. Both are off until enabled.
- Open or close the official Apple Music app on your PC from the phone; Relay stays connected.
- Tray app with optional automatic Windows startup and a graphical, console-free launcher.
- Automatic update checks; choose whether to install, or enable automatic installation in Settings.

## Updates

Relay checks its official GitHub Releases at startup and every 4 hours. When an update is available, it displays a notification. Right-click the tray icon → **Check for updates** / **Install update**. To install future updates automatically, open Settings and tick **Install updates automatically**. Uncheck it to return to confirmation before installation. The setting is remembered after restart, and Settings shows current update status.

The updater downloads the ZIP for your current language, verifies the release's SHA-256 digest/checksum and attempts to replace the application folder. It keeps the old version until the updated server starts; if startup fails, it attempts rollback. Music continues playing in Apple Music while Relay restarts. Pairing and settings are stored separately and remain intact. Always extract the ZIP first.

Manual fallback: exit Relay, extract the latest ZIP, and run app/Relay Music.exe. Existing autostart shortcuts are automatically migrated to the graphical launcher.

## Privacy and limitations

Relay does not stream music, ask for your Apple ID password, or send audio to the phone. Music plays on the PC; this is a remote, not a native iOS player, so it does not provide Dynamic Island or Lock Screen playback controls. The complete iCloud music library is not synchronized. Apple Music updates, minimized/locked desktops, MiniPlayer and localized UI controls may affect playlist/seek support.

Remote communication is encrypted by Tailscale when you use its private network. The local LAN mode uses HTTP, so only use it on a trusted network. No router port forwarding or public tunnels. An optional Apple catalog artwork lookup sends track title and artist to Apple; the optional AMWin-RP fallback reads matching artwork URLs from local logs, without uploading those logs. No telemetry service. Update checking contacts only GitHub; no Apple Music credentials or playback metadata are sent in update requests.

**Beta:** Windows PowerShell 5.1 is included in Windows. Relay is a portable application with an unsigned graphical launcher. Windows may show an unknown-publisher or SmartScreen warning; only download from the official release page, and report a warning if you are unsure. Relay does not disable Windows security checks. Features that depend on the native app require testing on the relevant Windows and Apple Music versions. If something fails, use **Diagnostics** in settings and review the report before sharing, because it may contain private track/playlist names or your computer name.

## Polska instrukcja 🇵🇱

1. Pobierz plik `-PL.zip` z [najnowszego wydania](../../releases/latest), rozpakuj, wejdź do folderu **app** i uruchom **Relay Music.exe**. Przy kolejnych uruchomieniach możesz używać skrótu Relay Music w głównym folderze.
2. Na komputerze uruchom Apple Music. W ustawieniach Relay skopiuj adres lokalny (ta sama sieć) lub adres Tailscale. Jeśli telefon jest na 5G, zainstaluj Tailscale na obu urządzeniach i zaloguj oba do własnej sieci Tailscale.
3. Otwórz adres w Safari lub Chrome, wpisz kod parowania. Safari → Udostępnij → Dodaj do ekranu początkowego. Opcjonalnie włącz autostart i okładki z katalogu Apple w ustawieniach.

Na panelu telefonu użyj **Uruchom/Zamknij Apple Music**, aby włączyć lub zamknąć odtwarzacz na PC. Relay nadal działa w tle.

Aktualizacje: kliknij prawym przyciskiem ikonę Relay przy zegarze. Sprawdzanie odbywa się przy starcie i co 4 godziny. Jeśli chcesz automatycznie instalować nowe wersje, zaznacz opcję **Instaluj aktualizacje automatycznie** w ustawieniach. Nie musisz ponownie parować po zwykłej aktualizacji.

## Development

[Maintainer guide](CONTRIBUTING.md) · [MIT License](LICENSE)

Interoperability reference: [windows-apple-music-remote](https://github.com/ahmetberber/windows-apple-music-remote) (MIT), whose documented accessibility identifiers informed Relay's independent PowerShell bridge.

Relay Music is an independent project. Not affiliated with Apple, Tailscale, AMWin-RP, or Spotify.
