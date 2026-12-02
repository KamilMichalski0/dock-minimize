#!/bin/zsh
# Builds DockMinimize.app and installs it to /Applications.
# Signing with the stable local certificate "DockMinimize Local" (see make-cert.sh) keeps
# the Accessibility permission across rebuilds; without it the build is ad-hoc signed
# and the permission has to be granted again.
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
# Restart through launchd (a plain pkill gets relaunched by launchd at once, sometimes from the old binary).
launchctl kickstart -k gui/$(id -u)/pl.spartcom.dockminimize 2>/dev/null || open /Applications/DockMinimize.app
echo "Installed /Applications/DockMinimize.app"
