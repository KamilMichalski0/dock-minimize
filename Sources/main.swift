// DockMinimize - klik w ikonę aktywnej aplikacji w Docku minimalizuje jej okna,
// kolejny klik przywraca wszystkie. Działa jak pasek zadań w Windowsie.
// Kółko myszy na ikonie: w górę pokazuje wszystkie okna aplikacji, w dół je minimalizuje.
import AppKit
import ApplicationServices

// MARK: - Dostępność (AX)

func axAttr<T>(_ el: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func axFrame(_ el: AXUIElement) -> CGRect? {
    var posRef: CFTypeRef?, sizeRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
          AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success
    else { return nil }
    var pos = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
    return CGRect(origin: pos, size: size)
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

// MARK: - Dock

/// Prostokąt Docku, odświeżany co 2 s. Pozwala tanio odrzucić zdarzenia daleko od Docku
/// (kółko myszy generuje ich dziesiątki na sekundę).
enum Dock {
    private static var cached: CGRect?
    private static var cachedAt = Date.distantPast

    static var frame: CGRect? {
        if Date().timeIntervalSince(cachedAt) < 2 { return cached }
        cachedAt = Date()
        cached = nil
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return nil }
        let children: [AXUIElement] = axAttr(AXUIElementCreateApplication(dock.processIdentifier),
                                             kAXChildrenAttribute) ?? []
        if let list = children.first(where: { (axAttr($0, kAXRoleAttribute) as String?) == "AXList" }) {
            cached = axFrame(list)?.insetBy(dx: -4, dy: -4)
        }
        return cached
    }

    /// Aplikacja, której ikona w Docku leży pod punktem `p` (współrzędne ekranu, góra-lewo).
    static func app(at p: CGPoint) -> NSRunningApplication? { item(at: p)?.app }

    /// Uruchomiona aplikacja pod punktem `p` razem z prostokątem jej ikony (współrzędne AX).
    static func item(at p: CGPoint) -> (app: NSRunningApplication, icon: CGRect)? {
        if let f = frame, !f.contains(p) { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success,
              let el = hit else { return nil }

        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock",
              (axAttr(el, kAXSubroleAttribute) as String?) == "AXApplicationDockItem",
              let url: URL = axAttr(el, kAXURLAttribute) else { return nil }

        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == target
        }), let icon = axFrame(el) else { return nil }
        return (app, icon)
    }
}

// MARK: - Akcje na oknach

enum Action { case minimizeAll, restoreAll }

/// Co zrobić po kliknięciu ikony. nil = zostaw kliknięcie Dockowi.
func decideClick(for app: NSRunningApplication) -> Action? {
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
        if app.isHidden { app.unhide() }
        windows.forEach { setMinimized($0, false) }
        app.activate(options: [.activateAllWindows])
    }
}

// MARK: - Przechwytywanie zdarzeń

/// Wywoływane przy każdym kliknięciu i przewinięciu nad Dockiem (podgląd okien się wtedy chowa).
var onDockInteraction: ((CGPoint) -> Void)?

/// Znacznik zdarzeń, które sami odsyłamy do Docku - tap ma je przepuścić bez zmian.
private let replayMarker: Int64 = 0x444D_494E  // "DMIN"

final class EventTap {
    var enabled = true
    fileprivate var tap: CFMachPort?

    /// Naciśnięcie na ikonie aktywnej aplikacji, wstrzymane do czasu, aż wiadomo,
    /// czy to kliknięcie (minimalizuj), czy przeciąganie / przytrzymanie (oddaj Dockowi).
    private struct Pending {
        let down: CGEvent
        let app: NSRunningApplication
        let action: Action
        var timer: Timer?
    }
    private var pending: Pending?

    private var lastScrollAction = Date.distantPast

    static let dragThreshold: CGFloat = 5    // px ruchu, od którego to przeciąganie
    static let holdDelay: TimeInterval = 0.4 // dłuższe przytrzymanie = menu Docku
    static let scrollCooldown: TimeInterval = 0.5

    func start() -> Bool {
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel, .rightMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: tapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        if event.getIntegerValueField(.eventSourceUserData) == replayMarker { return event }
        if type == .leftMouseDown || type == .rightMouseDown || type == .scrollWheel,
           let f = Dock.frame, f.contains(event.location) {
            onDockInteraction?(event.location)
        }

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return event
        case .leftMouseDown:   return mouseDown(event)
        case .leftMouseDragged: return mouseDragged(event)
        case .leftMouseUp:     return mouseUp(event)
        case .scrollWheel:     return scroll(event)
        default:               return event
        }
    }

    // MARK: Kliknięcie i przeciąganie

    private func mouseDown(_ event: CGEvent) -> CGEvent? {
        cancelPending()
        guard enabled,
              event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty,
              event.getIntegerValueField(.mouseEventClickState) == 1,
              let app = Dock.app(at: event.location),
              let action = decideClick(for: app),
              let copy = event.copy() else { return event }

        var p = Pending(down: copy, app: app, action: action)
        p.timer = Timer.scheduledTimer(withTimeInterval: Self.holdDelay, repeats: false) { [weak self] _ in
            self?.replayDown()               // przytrzymanie - Dock pokaże swoje menu
        }
        pending = p
        return nil
    }

    private func mouseDragged(_ event: CGEvent) -> CGEvent? {
        guard let p = pending else { return event }
        let a = p.down.location, b = event.location
        guard hypot(b.x - a.x, b.y - a.y) >= Self.dragThreshold else { return nil }
        // Przeciąganie: najpierw wstrzymane naciśnięcie, potem ten ruch - w tej kolejności.
        replayDown()
        post(event)
        return nil
    }

    private func mouseUp(_ event: CGEvent) -> CGEvent? {
        if let p = pending {
            cancelPending()
            perform(p.action, on: p.app)
            return nil
        }
        return event
    }

    private func replayDown() {
        guard let p = pending else { return }
        cancelPending()
        post(p.down)
    }

    private func cancelPending() {
        pending?.timer?.invalidate()
        pending = nil
    }

    private func post(_ event: CGEvent) {
        guard let e = event.copy() else { return }
        e.setIntegerValueField(.eventSourceUserData, value: replayMarker)
        e.post(tap: .cgSessionEventTap)
    }

    // MARK: Kółko myszy

    private func scroll(_ event: CGEvent) -> CGEvent? {
        guard enabled, let app = Dock.app(at: event.location) else { return event }

        // Bezwładność gładzika (rozpędzone przewijanie po oderwaniu palców) i ciąg zdarzeń
        // jednego ruchu - jedna akcja na gest.
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 { return nil }
        if Date().timeIntervalSince(lastScrollAction) < Self.scrollCooldown { return nil }

        let delta = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        guard abs(delta) >= 1 else { return nil }
        // Przy "naturalnym" przewijaniu znak jest odwrócony; liczy się fizyczny ruch palców / kółka.
        let inverted = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice ?? false
        let up = (inverted ? -delta : delta) > 0

        lastScrollAction = Date()
        DispatchQueue.main.async { perform(up ? .restoreAll : .minimizeAll, on: app) }
        return nil
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                         refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let me = Unmanaged<EventTap>.fromOpaque(refcon!).takeUnretainedValue()
    guard let out = me.handle(type, event) else { return nil }
    return Unmanaged.passUnretained(out)
}

// MARK: - Aplikacja na pasku menu

final class AppDelegate: NSObject, NSApplicationDelegate {
    let events = EventTap()
    let previews = PreviewController()
    var item: NSStatusItem!
    var toggle: NSMenuItem!
    var previewToggle: NSMenuItem!

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "dock.arrow.down.rectangle",
                                     accessibilityDescription: "DockMinimize")
        let menu = NSMenu()
        toggle = NSMenuItem(title: NSLocalizedString("menu.enabled", comment: ""), action: #selector(flip), keyEquivalent: "")
        toggle.target = self
        toggle.state = .on
        menu.addItem(toggle)
        previewToggle = NSMenuItem(title: NSLocalizedString("menu.previews", comment: ""), action: #selector(flipPreviews), keyEquivalent: "")
        previewToggle.target = self
        previewToggle.state = .on
        menu.addItem(previewToggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: NSLocalizedString("menu.quit", comment: ""), action: #selector(NSApp.terminate), keyEquivalent: "q"))
        item.menu = menu

        onDockInteraction = { [weak self] p in self?.previews.dockInteraction(at: p) }
        startWhenTrusted()
    }

    /// Bez uprawnienia Dostępności tap się nie utworzy - pytamy raz i czekamy, aż użytkownik je da.
    func startWhenTrusted() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts), events.start() { previews.start(); return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self, AXIsProcessTrusted(), self.events.start() else { return }
            t.invalidate()
            self.previews.start()
        }
    }

    @objc func flip() {
        events.enabled.toggle()
        toggle.state = events.enabled ? .on : .off
    }

    @objc func flipPreviews() {
        previews.enabled.toggle()
        previewToggle.state = previews.enabled ? .on : .off
    }
}

// Jedna kopia naraz (np. "Zakończ i otwórz ponownie" z okna uprawnień plus autostart).
if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    .contains(where: { $0.processIdentifier != getpid() }) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
