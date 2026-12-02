# DockMinimize

Klik w ikonę aktywnej aplikacji w Docku minimalizuje jej okna, kolejny klik
przywraca wszystkie (jak pasek zadań w Windowsie). Ikona na pasku menu:
włącz/wyłącz, zakończ.

- Budowanie i instalacja: `./build.sh` (do `/Applications`, podpis certyfikatem
  "DockMinimize Local" z pęku kluczy, więc uprawnienie Dostępności przetrwa przebudowę).
- Autostart: `pl.spartcom.dockminimize.plist` w `~/Library/LaunchAgents`.
  Restart: `launchctl kickstart -k gui/$(id -u)/pl.spartcom.dockminimize`.
- Klik z Cmd/Option/Ctrl/Shift oraz aplikacje bez okien lub ukryte (Cmd+H)
  przechodzą do Docku bez zmian.
