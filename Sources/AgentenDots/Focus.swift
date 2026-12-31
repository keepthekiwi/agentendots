import AppKit
import AgentenDotsCore

/// Die schwarze Fläche über einem Bildschirm. Sie nimmt nie den Fokus und fängt Klicks ab, damit niemand blind etwas trifft.
final class CurtainPanel: NSPanel {
    var onDoubleClick: (() -> Void)?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Eine einfarbige Ebene statt gezeichneter Fläche: Ein Bild in Bildschirmgröße bräuchte viel Speicher.
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = .black
        contentView = view
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        ignoresMouseEvents = Hidden.on
        alphaValue = 0
        // Über Fenstern, Dock und Menüleiste, aber unter Menüs und unter der Insel mit ihren Punkten.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2 { onDoubleClick?() }
        super.sendEvent(event)
    }

    func fade(to alpha: CGFloat, then done: (@MainActor @Sendable () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            animator().alphaValue = alpha
        } completionHandler: { MainActor.assumeIsolated { done?() } }
    }
}

/// Setzt den Fokus-Knopf um: schwarze Flächen, Takt und die Frage, ob der Bildschirm gerade benutzt wird.
///
/// Gemessen wird ohne besondere Erlaubnis: wie lange die letzte Maus- und Tastenbenutzung her ist (nie, welche Taste),
/// wo die Maus steht und auf welchem Bildschirm das vorderste Fenster liegt.
@MainActor
final class FocusController: NSObject {
    private(set) var mode = FocusMode()
    private var curtains: [CurtainPanel] = []
    private var timer: Timer?
    /// Der Knopf soll seinen neuen Stand zeigen.
    var onChange: (() -> Void)?
    /// Nur für Prüfungen: vorgegebene Benutzung statt der gemessenen.
    var usageForTesting: (() -> (mouse: Double?, keys: Double?))?

    /// Ohne zweiten Bildschirm gibt es nichts abzuschirmen: Der einzige bliebe sonst schwarz.
    static var isPossible: Bool { NSScreen.screens.count > 1 }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private var covered: [NSScreen] {
        let choice = Prefs.shared.focusScreen
        return Self.isPossible ? NSScreen.screens.enumerated().filter { choice.covers(isMainScreen: $0.offset == 0) }.map(\.element) : []
    }

    func toggle() {
        guard mode.isOn || Self.isPossible else { return }
        mode.toggle(now: now)
        sync()
    }

    func stop() {
        guard mode.isOn else { return }
        mode.stop()
        sync()
    }

    /// Eine Sitzung wurde gewählt oder etwas geöffnet: Der Bildschirm wird hell.
    func lift() {
        guard mode.isOn else { return }
        mode.lift(now: now)
        sync()
    }

    /// Ein Bildschirm kam, ging oder wurde anders gewählt: Die Flächen neu aufbauen.
    func rebuild() {
        for c in curtains { c.orderOut(nil) }
        curtains = []
        sync()
    }

    /// Bringt Flächen und Takt auf den Stand der Logik.
    private func sync() {
        if mode.isDark {
            if curtains.isEmpty {
                curtains = covered.map { screen in
                    let c = CurtainPanel(screen: screen)
                    c.onDoubleClick = { [weak self] in self?.lift() }
                    return c
                }
            }
            for c in curtains {
                c.orderFrontRegardless()
                c.fade(to: Hidden.on ? 0 : 1)
            }
        } else {
            let old = curtains
            curtains = []
            for c in old {
                c.ignoresMouseEvents = true
                c.fade(to: 0) { c.orderOut(nil) }
            }
        }
        if mode.isOn, timer == nil {
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !mode.isOn {
            timer?.invalidate()
            timer = nil
        }
        onChange?()
    }

    @objc private func tick() {
        let screens = covered
        guard !screens.isEmpty else { return }
        let before = mode, usage = usageForTesting?() ?? Self.usage(of: screens)
        mode.update(now: now, mouse: usage.mouse, keys: usage.keys, pause: Prefs.shared.focusPause)
        if mode.isDark != before.isDark { sync() }
    }

    // MARK: Messen

    private static func age(_ types: [CGEventType]) -> Double {
        types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    private static func usage(of screens: [NSScreen]) -> (mouse: Double?, keys: Double?) {
        let point = NSEvent.mouseLocation
        let mouse = screens.contains { NSMouseInRect(point, $0.frame, false) }
            ? age([.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .scrollWheel]) : nil
        // Die Fensterliste kostet mehr als alles andere. Sie wird nur gelesen, wenn eben getippt wurde.
        let keys = age([.keyDown])
        guard keys < 2, let window = frontWindow() else { return (mouse, nil) }
        let middle = NSPoint(x: window.midX, y: window.midY)
        return (mouse, screens.contains { $0.frame.contains(middle) } ? keys : nil)
    }

    /// Platz des vordersten Fensters der aktiven App, in den Koordinaten von `NSScreen`. Gelesen wird nur die Lage.
    private static func frontWindow() -> NSRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, let height = NSScreen.screens.first?.frame.height,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list where w[kCGWindowOwnerPID as String] as? pid_t == pid && w[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bounds) else { continue }
            return NSRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
        }
        return nil
    }

    // MARK: Nur für Prüfungen

    var curtainsForTesting: [CurtainPanel] { curtains }
    func tickForTesting() { tick() }
}
