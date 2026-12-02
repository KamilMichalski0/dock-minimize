// Podgląd okien po najechaniu na ikonę w Docku (jak miniatury na pasku zadań Windows).
// Okna bierzemy z Dostępności (AX): tytuł, stan zminimalizowania, przycisk zamknięcia.
// Obrazy okien z ScreenCaptureKit - wymaga uprawnienia "Nagrywanie ekranu"; bez niego
// panel pokazuje ikonę aplikacji i tytuły.
import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Prywatne, ale stabilne od lat API (używają go AltTab, DockDoor): numer okna dla elementu AX.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

func windowID(_ w: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    return _AXUIElementGetWindow(w, &id) == .success && id != 0 ? id : nil
}

// MARK: - Układ współrzędnych

/// AX i CGEvent liczą od lewego górnego rogu głównego ekranu, AppKit od lewego dolnego.
enum Coords {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    static func toCocoa(_ r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
    static func mouseAX() -> CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x, y: primaryHeight - m.y)
    }
}

// MARK: - Akcje na pojedynczym oknie

func focusWindow(_ w: AXUIElement, of app: NSRunningApplication) {
    if app.isHidden { app.unhide() }
    if isMinimized(w) { setMinimized(w, false) }
    // AXFrontmost działa także wtedy, gdy macOS odrzuca activate() z aplikacji w tle.
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                 kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    app.activate()
}

func closeWindow(_ w: AXUIElement) {
    if let button: AXUIElement = axAttr(w, kAXCloseButtonAttribute) {
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }
}

// MARK: - Panel

final class PreviewPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.state = .active
        blur.blendingMode = .behindWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        contentView = blur
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Jedna miniatura: tytuł u góry, obraz okna, krzyżyk po najechaniu.
final class ThumbView: NSView {
    let window_: AXUIElement
    let id: CGWindowID?
    let minimized: Bool
    var onClick: (() -> Void)?
    var onClose: (() -> Void)?

    private let image = NSImageView()
    private let title: NSTextField
    private let close = NSButton()
    private var hovered = false { didSet { updateHover() } }

    static let pad: CGFloat = 8, titleH: CGFloat = 16, gap: CGFloat = 6

    init(window w: AXUIElement, title text: String, minimized: Bool, placeholder: NSImage) {
        window_ = w
        id = windowID(w)
        self.minimized = minimized
        title = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        title.font = .systemFont(ofSize: 11, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.textColor = .labelColor
        addSubview(title)

        image.imageScaling = .scaleProportionallyUpOrDown
        image.image = placeholder
        image.alphaValue = minimized ? 0.55 : 1
        image.wantsLayer = true
        image.layer?.cornerRadius = 4
        addSubview(image)

        close.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: NSLocalizedString("preview.close", comment: ""))
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        close.target = self
        close.action = #selector(closeTapped)
        close.isHidden = true
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setImage(_ cg: CGImage) {
        image.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    override func layout() {
        super.layout()
        let p = Self.pad, b = bounds
        let top = b.height - p - Self.titleH
        title.frame = NSRect(x: p, y: top, width: b.width - 2 * p - 20, height: Self.titleH)
        close.frame = NSRect(x: b.width - p - 16, y: top, width: 16, height: 16)
        image.frame = NSRect(x: p, y: p, width: b.width - 2 * p, height: top - Self.gap - p)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    private func updateHover() {
        layer?.backgroundColor = hovered ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        close.isHidden = !hovered
    }
    @objc private func closeTapped() { onClose?() }
}

// MARK: - Sterowanie

final class PreviewController {
    var enabled = true { didSet { if !enabled { hide() } } }

    private let panel = PreviewPanel()
    private var timer: Timer?

    private var shownPid: pid_t?
    private var shownIcon = CGRect.zero              // współrzędne AX
    private var candidate: (pid: pid_t, since: Date)?
    private var hideAt: Date?
    private var suppressedPid: pid_t?                // po kliknięciu ikony - nie pokazuj, dopóki kursor nie zejdzie
    private var thumbs: [ThumbView] = []
    private var cache: [CGWindowID: CGImage] = [:]   // ostatni obraz okna - przydaje się dla zminimalizowanych
    private var askedForCapture = false

    static let showDelay: TimeInterval = 0.4         // zatrzymanie kursora na ikonie
    static let switchDelay: TimeInterval = 0.1       // przejście na sąsiednią ikonę przy otwartym panelu
    static let hideDelay: TimeInterval = 0.3
    static let thumbW: CGFloat = 220

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in self?.tick() }
    }

    func dockInteraction(at p: CGPoint) {
        hide()
        suppressedPid = Dock.item(at: p)?.app.processIdentifier
        candidate = nil
    }

    private func tick() {
        guard enabled else { return }
        let mouse = NSEvent.mouseLocation

        if let item = Dock.item(at: Coords.mouseAX()) {
            let pid = item.app.processIdentifier
            if pid == suppressedPid { return }
            suppressedPid = nil
            hideAt = nil
            if pid == shownPid { return }
            if let c = candidate, c.pid == pid {
                let delay = panel.isVisible ? Self.switchDelay : Self.showDelay
                if Date().timeIntervalSince(c.since) >= delay { show(item.app, icon: item.icon) }
            } else {
                candidate = (pid, Date())
            }
            return
        }

        suppressedPid = nil
        candidate = nil
        guard panel.isVisible else { return }
        // Kursor w panelu albo w szczelinie między ikoną a panelem - zostaw.
        let keep = panel.frame.union(Coords.toCocoa(shownIcon)).insetBy(dx: -10, dy: -10)
        if keep.contains(mouse) { hideAt = nil; return }
        if hideAt == nil { hideAt = Date().addingTimeInterval(Self.hideDelay) }
        if let t = hideAt, Date() >= t { hide() }
    }

    func hide() {
        panel.orderOut(nil)
        shownPid = nil
        hideAt = nil
        thumbs = []
    }

    // MARK: Budowanie panelu

    private func show(_ app: NSRunningApplication, icon: CGRect) {
        let windows = standardWindows(of: app.processIdentifier)
        guard !windows.isEmpty else { hide(); return }

        let appIcon = app.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)!
        thumbs = windows.map { w in
            let t = (axAttr(w, kAXTitleAttribute) as String?).flatMap { $0.isEmpty ? nil : $0 }
                ?? app.localizedName ?? ""
            let view = ThumbView(window: w, title: t, minimized: isMinimized(w), placeholder: appIcon)
            if let id = view.id, let img = cache[id] { view.setImage(img) }
            view.onClick = { [weak self] in
                self?.hide()
                self?.suppressedPid = app.processIdentifier
                focusWindow(w, of: app)
            }
            view.onClose = { [weak self, weak view] in
                closeWindow(w)
                guard let self, let view else { return }
                self.thumbs.removeAll { $0 === view }
                if self.thumbs.isEmpty { self.hide() } else { self.layoutPanel() }
            }
            return view
        }
        shownPid = app.processIdentifier
        shownIcon = icon
        candidate = nil
        layoutPanel()
        panel.orderFrontRegardless()
        capture(for: app.processIdentifier)
    }

    private func layoutPanel() {
        guard let content = panel.contentView else { return }
        content.subviews.forEach { $0.removeFromSuperview() }

        let iconC = Coords.toCocoa(shownIcon)
        let screen = NSScreen.screens.first { $0.frame.intersects(iconC) } ?? NSScreen.main!
        let dock = Dock.frame.map(Coords.toCocoa) ?? iconC
        let vertical = dock.height > dock.width
        let n = CGFloat(thumbs.count), spacing: CGFloat = 6, outer: CGFloat = 8

        // Miniatury zmniejszają się, gdy okien jest dużo, żeby panel zmieścił się na ekranie.
        let avail = (vertical ? screen.frame.height : screen.frame.width) - 40
        var w = Self.thumbW, h = w * 0.62 + ThumbView.titleH + ThumbView.gap
        let along = vertical ? h : w
        let needed = n * along + (n - 1) * spacing + 2 * outer
        if needed > avail {
            let s = max(0.45, (avail - (n - 1) * spacing - 2 * outer) / (n * along))
            w *= s; h = w * 0.62 + ThumbView.titleH + ThumbView.gap
        }

        let size = vertical
            ? NSSize(width: w + 2 * outer, height: n * h + (n - 1) * spacing + 2 * outer)
            : NSSize(width: n * w + (n - 1) * spacing + 2 * outer, height: h + 2 * outer)
        for (i, t) in thumbs.enumerated() {
            let k = CGFloat(i)
            t.frame = vertical
                ? NSRect(x: outer, y: size.height - outer - (k + 1) * h - k * spacing, width: w, height: h)
                : NSRect(x: outer + k * (w + spacing), y: outer, width: w, height: h)
            content.addSubview(t)
        }

        var origin: NSPoint
        let g: CGFloat = 8
        if !vertical {
            origin = NSPoint(x: iconC.midX - size.width / 2, y: iconC.maxY + g)
        } else if dock.midX < screen.frame.midX {
            origin = NSPoint(x: iconC.maxX + g, y: iconC.midY - size.height / 2)
        } else {
            origin = NSPoint(x: iconC.minX - g - size.width, y: iconC.midY - size.height / 2)
        }
        let f = screen.frame.insetBy(dx: 8, dy: 8)
        origin.x = min(max(origin.x, f.minX), f.maxX - size.width)
        origin.y = min(max(origin.y, f.minY), f.maxY - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: Obrazy okien

    private func capture(for pid: pid_t) {
        guard CGPreflightScreenCaptureAccess() else {
            if !askedForCapture { askedForCapture = true; CGRequestScreenCaptureAccess() }
            return
        }
        // Zminimalizowanych nie fotografujemy - zostaje ostatni obraz z pamięci podręcznej.
        let wanted = Set(thumbs.filter { !$0.minimized }.compactMap(\.id))
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let maxPx = Self.thumbW * scale

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, _ in
            guard let content else { return }
            for scw in content.windows where wanted.contains(scw.windowID) {
                let f = min(1, maxPx / max(scw.frame.width, scw.frame.height, 1))
                let cfg = SCStreamConfiguration()
                cfg.width = max(1, Int(scw.frame.width * scale * f))
                cfg.height = max(1, Int(scw.frame.height * scale * f))
                cfg.showsCursor = false
                cfg.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: scw)
                let id = scw.windowID
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { [weak self] img, _ in
                    guard let img else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.cache[id] = img
                        if self.shownPid == pid { self.thumbs.first { $0.id == id }?.setImage(img) }
                    }
                }
            }
        }
    }
}
