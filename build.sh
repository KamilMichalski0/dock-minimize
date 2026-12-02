#!/bin/zsh
# Buduje DockMinimize.app i instaluje do /Applications.
# Podpis stałym lokalnym certyfikatem "DockMinimize Local" sprawia, że uprawnienie
# Dostępności przetrwa przebudowę; bez niego podpis ad-hoc i uprawnienie trzeba dać od nowa.
set -e
cd "${0:A:h}"
APP=build/DockMinimize.app
rm -rf build && mkdir -p $APP/Contents/MacOS
swiftc -O -swift-version 5 -o $APP/Contents/MacOS/DockMinimize Sources/*.swift
cp Info.plist $APP/Contents/Info.plist
mkdir -p $APP/Contents/Resources && cp -R Resources/ $APP/Contents/Resources/
if security find-certificate -c "DockMinimize Local" >/dev/null 2>&1; then
  codesign --force --sign "DockMinimize Local" $APP
else
  codesign --force --sign - $APP
fi
rm -rf /Applications/DockMinimize.app
ditto $APP /Applications/DockMinimize.app
# Restart przez launchd (zwykłe pkill launchd od razu podnosi, czasem jeszcze stary plik).
launchctl kickstart -k gui/$(id -u)/pl.spartcom.dockminimize 2>/dev/null || open /Applications/DockMinimize.app
echo "Zainstalowano /Applications/DockMinimize.app"
