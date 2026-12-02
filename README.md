# DockMinimize

Make the macOS Dock behave like the Windows taskbar. A tiny menu bar app written
in Swift, with no dependencies.

## Features

- **Click the active app's icon** to minimize all of its windows. Click again to
  restore **all** of them (macOS on its own restores only one).
- **Scroll on an icon** (mouse wheel or two fingers): up shows all of the app's
  windows, down minimizes them. One action per gesture.
- **Window previews on hover**: rest the cursor on an icon for 0.4 s and a panel
  with window thumbnails appears. Click a thumbnail to bring that window to the
  front (minimized windows too); the × button closes it.
- Dragging and press-and-hold on icons work as usual. Clicks with Cmd, Option,
  Ctrl or Shift go straight to the Dock (Option-click still hides the app).
- Menu bar icon: toggle minimizing, toggle previews, quit. The menu follows the
  system language (English and Polish included; add a `Resources/<lang>.lproj`
  to translate).

## Installation

Requires macOS 14+ and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/KamilMichalski0/dock-minimize.git
cd dock-minimize
./make-cert.sh   # once: a local signing certificate, so permissions survive rebuilds
./build.sh       # builds and installs to /Applications
open /Applications/DockMinimize.app
```

On first launch, grant the permissions in System Settings → Privacy & Security:

- **Accessibility** - intercepting clicks and controlling windows (required),
- **Screen Recording** - images in window previews (without it, previews show
  window titles and the app icon).

Start at login:

```sh
cp pl.spartcom.dockminimize.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/pl.spartcom.dockminimize.plist
```

After changing the code, just run `./build.sh` - the app restarts itself.

## How it works

- A `CGEventTap` intercepts clicks and scrolling over the Dock.
- The Accessibility API (`AXUIElementCopyElementAtPosition`) tells which icon is
  under the cursor and controls windows (`AXMinimized`, `AXRaise`).
- Thumbnails come from ScreenCaptureKit (`SCScreenshotManager`).
- Code: `Sources/main.swift` (click, scroll, menu), `Sources/Previews.swift`
  (previews).

## Limitations

- Previews show windows from the current Space only.
- A minimized window has a thumbnail only if the app saw it on screen before it
  was minimized; otherwise the app icon is shown.

## License

MIT
