# DockMinimize

Klik w ikonę aktywnej aplikacji w Docku minimalizuje jej okna, kolejny klik
przywraca wszystkie (jak pasek zadań w Windowsie). Ikona na pasku menu:
włącz/wyłącz, zakończ.

- Kółko myszy / dwa palce na ikonie: w górę pokazuje wszystkie okna aplikacji,
  w dół je minimalizuje (jedna akcja na gest).
- Przeciąganie i przytrzymanie ikony aktywnej aplikacji działa normalnie: naciśnięcie
  jest wstrzymywane i oddawane Dockowi po ruchu o 5 px albo po 0,4 s.

- Budowanie i instalacja: `./build.sh` (do `/Applications`, podpis certyfikatem
  "DockMinimize Local" z pęku kluczy, więc uprawnienie Dostępności przetrwa przebudowę).
- Autostart: `pl.spartcom.dockminimize.plist` w `~/Library/LaunchAgents`.
  Restart: `launchctl kickstart -k gui/$(id -u)/pl.spartcom.dockminimize`.
- Klik z Cmd/Option/Ctrl/Shift oraz aplikacje bez okien lub ukryte (Cmd+H)
  przechodzą do Docku bez zmian.
