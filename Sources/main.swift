// DockMinimize - klik w ikonę aktywnej aplikacji w Docku minimalizuje jej okna,
// kolejny klik przywraca wszystkie. Działa jak pasek zadań w Windowsie.
import AppKit
import ApplicationServices

// MARK: - Dostępność (AX)

func axAttr<T>(_ el: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
    return value as? T
}

/// Okna aplikacji, którymi warto się zajmować (zwykłe okna, bez paneli i popoverów).
func standardWindows(of pid: pid_t) -> [AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    let windows: [AXUIElement] = axAttr(app, kAXWindowsAttribute) ?? []
    return windows.filter { w in
        let subrole: String? = axAttr(w, kAXSubroleAttribute)
        return subrole == (kAXStandardWindowSubrole as String)
    }
}

func isMinimized(_ w: AXUIElement) -> Bool {
    (axAttr(w, kAXMinimizedAttribute) as Bool?) ?? false
}

func setMinimized(_ w: AXUIElement, _ on: Bool) {
    AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, on as CFBoolean)
}

/// Aplikacja, której ikona w Docku leży pod punktem `p` (współrzędne ekranu, góra-lewo).
func dockApp(at p: CGPoint) -> NSRunningApplication? {
    let system = AXUIElementCreateSystemWide()
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success,
          let el = hit else { return nil }

    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" else { return nil }
    guard (axAttr(el, kAXSubroleAttribute) as String?) == "AXApplicationDockItem" else { return nil }

    guard let url: URL = axAttr(el, kAXURLAttribute) else { return nil }
    let target = url.standardizedFileURL.resolvingSymlinksInPath()
    return NSWorkspace.shared.runningApplications.first {
        $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == target
    }
}

// MARK: - Decyzja dla kliknięcia

enum Action { case minimizeAll, restoreAll }

func decide(for app: NSRunningApplication) -> Action? {
    if app.isHidden { return nil }                       // Cmd+H - niech Dock zrobi swoje
    let windows = standardWindows(of: app.processIdentifier)
    guard !windows.isEmpty else { return nil }           // brak okien - Dock otworzy nowe
    let visible = windows.filter { !isMinimized($0) }

    if app.isActive && !visible.isEmpty { return .minimizeAll }
    if visible.isEmpty { return .restoreAll }            // wszystko zminimalizowane - przywróć wszystko
    return nil                                           // aplikacja w tle z oknami - zwykłe przełączenie
}

func perform(_ action: Action, on app: NSRunningApplication) {
    let windows = standardWindows(of: app.processIdentifier)
    switch action {
    case .minimizeAll:
        windows.filter { !isMinimized($0) }.forEach { setMinimized($0, true) }
    case .restoreAll:
        app.activate()
        windows.forEach { setMinimized($0, false) }
    }
}

// MARK: - Przechwytywanie kliknięć

final class ClickTap {
    var enabled = true
    fileprivate var tap: CFMachPort?
    fileprivate var swallowNextMouseUp = false

    func start() -> Bool {
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: tapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return event
        case .leftMouseUp:
            if swallowNextMouseUp { swallowNextMouseUp = false; return nil }
            return event
        case .leftMouseDown:
            guard enabled, event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty,
                  event.getIntegerValueField(.mouseEventClickState) == 1,
                  let app = dockApp(at: event.location),
                  let action = decide(for: app) else { return event }
            swallowNextMouseUp = true
            DispatchQueue.main.async { perform(action, on: app) }
            return nil
        default:
            return event
        }
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                         refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let me = Unmanaged<ClickTap>.fromOpaque(refcon!).takeUnretainedValue()
    guard let out = me.handle(type, event) else { return nil }
    return Unmanaged.passUnretained(out)
}

// MARK: - Aplikacja na pasku menu

final class AppDelegate: NSObject, NSApplicationDelegate {
    let clicks = ClickTap()
    var item: NSStatusItem!
    var toggle: NSMenuItem!

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "dock.arrow.down.rectangle",
                                     accessibilityDescription: "DockMinimize")
        let menu = NSMenu()
        toggle = NSMenuItem(title: "Włączone", action: #selector(flip), keyEquivalent: "")
        toggle.target = self
        toggle.state = .on
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Zakończ DockMinimize", action: #selector(NSApp.terminate), keyEquivalent: "q"))
        item.menu = menu

        startWhenTrusted()
    }

    /// Bez uprawnienia Dostępności tap się nie utworzy - pytamy raz i czekamy, aż użytkownik je da.
    func startWhenTrusted() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts), clicks.start() { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self, AXIsProcessTrusted(), self.clicks.start() else { return }
            t.invalidate()
        }
    }

    @objc func flip() {
        clicks.enabled.toggle()
        toggle.state = clicks.enabled ? .on : .off
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
