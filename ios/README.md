# relay. for iPhone • prototype / prototyp

Requires iOS 27, Xcode 27 and Relay Music for Windows 0.2.7. The Windows app and PWA remain independent. No audio streams to the iPhone. The initial interface uses English.

## Build from Windows
Push a change under `ios/` on an `ios/**` branch. Open GitHub Actions → iOS prototype → build. The hosted Xcode runner generates the project with XcodeGen, builds for iPhone and checks for both extensions. Download Relay-unsigned from the successful run. Manual dispatch is available after the workflow reaches the default branch.

This archive cannot install directly. For a signed build choose a unique RELAY_ID, register its .activity and .remote IDs too, and provision all three with the same team and shared Keychain group. Use a macOS CI signing environment with certificates and profiles stored as secrets. Archive the Relay scheme and export for your distribution method. No signing credentials, TestFlight upload or App Store assets are included.

## Testy na telefonie
1. W Windows włącz wiele połączeń przed parowaniem, jeśli chcesz zachować sesję PWA. Wpisz w aplikacji adres IPv4 z portem z ustawień Relay i ośmiocyfrowy PIN. Zezwól na dostęp do sieci lokalnej. HTTP stosuj wyłącznie w zaufanej sieci lub przez Tailscale. Nie przekierowuj portów.
2. Uruchom utwór na PC. Sprawdź okładkę, zmianę utworu, przewijanie, pauzę i wznowienie. Porównaj stan z PWA. Sprawdź zamykanie i otwieranie Apple Music.
3. Na pierwszym planie wybierz System Now Playing. Zablokuj ekran i sprawdź sterowanie, również po ręcznym wstrzymaniu na PC. iOS decyduje o wyświetleniu sesji.
4. Wybierz Dynamic Island & Lock Screen. Przytrzymaj wyspę i przetestuj przyciski. Ponowny wybór aktywnego trybu wyłącza go. Live Activity pokazuje tekst i symbole. Okładka jest pobierana w aplikacji i w rozszerzeniu Now Playing.
5. Zmień utwór na PC przy zablokowanym telefonie. Bez APNs nie ma stałej synchronizacji po uśpieniu. Po 45 sekundach bez aktualizacji aktywność sygnalizuje możliwą nieaktualność. Otwórz aplikację, aby odświeżyć stan.
6. Sprawdź utratę sieci, cofnięcie parowania i ponowne połączenie. Unpair usuwa lokalny token. Jeśli PC był offline, usuń autoryzację również w Windows.

The foreground poll runs every three seconds. Commands refresh state on demand. No background audio workaround. The server exposes a toggle, so simultaneous changes from another controller can still race. Library browsing and automatic background push updates are outside this prototype.
