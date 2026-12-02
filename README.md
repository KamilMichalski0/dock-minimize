# DockMinimize

Dock w macOS, który zachowuje się jak pasek zadań w Windowsie. Mały program na
pasku menu, napisany w Swifcie, bez zależności.

*A tiny macOS menu bar app that makes the Dock behave like the Windows taskbar:
click to minimize, scroll to show/hide windows, hover for window previews.*

## Co robi

- **Klik w ikonę aktywnej aplikacji** minimalizuje wszystkie jej okna. Kolejny
  klik przywraca **wszystkie** (macOS sam przywraca tylko jedno).
- **Kółko myszy / dwa palce na ikonie**: w górę pokazuje wszystkie okna
  aplikacji, w dół je minimalizuje. Jedna akcja na gest.
- **Podgląd okien po najechaniu**: po zatrzymaniu kursora na ikonie (0,4 s)
  pojawia się panel z miniaturami okien. Klik w miniaturę wyciąga okno (także
  zminimalizowane), krzyżyk je zamyka.
- Przeciąganie i przytrzymanie ikon działa jak zwykle. Klik z Cmd, Option, Ctrl
  albo Shift trafia do Docku bez zmian (Option + klik nadal ukrywa aplikację).
- Ikona na pasku menu: włącz/wyłącz minimalizowanie, włącz/wyłącz podgląd, zakończ.

## Instalacja

Wymaga macOS 14+ i narzędzi Xcode (`xcode-select --install`).

```sh
git clone https://github.com/KamilMichalski0/dock-minimize.git
cd dock-minimize
./make-cert.sh   # jednorazowo: lokalny certyfikat, żeby uprawnienia przetrwały przebudowę
./build.sh       # buduje i instaluje do /Applications
open /Applications/DockMinimize.app
```

Przy pierwszym uruchomieniu nadaj uprawnienia w Ustawieniach systemowych →
Prywatność i ochrona:

- **Dostępność** - przechwytywanie kliknięć i sterowanie oknami (wymagane),
- **Nagrywanie ekranu** - obrazy w podglądzie okien (bez niego podgląd pokazuje
  tytuły i ikonę aplikacji).

Autostart przy logowaniu:

```sh
cp pl.spartcom.dockminimize.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/pl.spartcom.dockminimize.plist
```

Po zmianach w kodzie wystarczy `./build.sh` - program sam się zrestartuje.

## Jak to działa

- `CGEventTap` przechwytuje kliknięcia i przewijanie nad Dockiem.
- API Dostępności (`AXUIElementCopyElementAtPosition`) mówi, która ikona leży
  pod kursorem, i steruje oknami (`AXMinimized`, `AXRaise`).
- Miniatury robi ScreenCaptureKit (`SCScreenshotManager`).
- Kod: `Sources/main.swift` (klik, kółko, menu), `Sources/Previews.swift` (podgląd).

## Ograniczenia

- Podgląd pokazuje okna z bieżącego biurka (Spaces).
- Zminimalizowane okno ma miniaturę tylko wtedy, gdy program widział je wcześniej
  na ekranie; inaczej ikonę aplikacji.

## Licencja

MIT
