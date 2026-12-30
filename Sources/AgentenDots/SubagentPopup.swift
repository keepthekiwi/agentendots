import AppKit
import AgentenDotsCore

/// Die kleine Liste der Subagenten: je Zeile Punkt, Name und Zustand, wie bei den Sitzungen.
final class SubagentListView: NSView {
    var items: [SubRow] = [] {
        didSet { if items != oldValue { needsDisplay = true } }
    }
    /// Überschrift, wenn die Liste keine Subagenten zeigt (zum Beispiel "Unterhaltungen in T3 Code").
    var heading: String? {
        didSet { if heading != oldValue { needsDisplay = true } }
    }
    /// Laufzeit statt "arbeitet" zeigen.
    var showTime = false {
        didSet { if showTime != oldValue { needsDisplay = true } }
    }
    /// Zeilen lassen sich anklicken (Sitzungen einer Sammelzeile). Subagenten nicht.
    var clickable = false {
        didSet { if clickable != oldValue { hoveredIndex = nil } }
    }
    private(set) var hoveredIndex: Int? {
        didSet { if hoveredIndex != oldValue { needsDisplay = true } }
    }
    /// Die Maus ist auf die Liste gekommen (`true`) oder hat sie verlassen.
    var onHover: ((Bool) -> Void)?
    var onClick: ((SubRow) -> Void)?
    private var tracking: NSTrackingArea?

    private func rowRect(_ i: Int) -> NSRect {
        NSRect(x: 8, y: 30 + CGFloat(i) * 24, width: bounds.width - 16, height: 24)
    }

    private func index(at event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        return items.indices.first { rowRect($0).contains(p) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Nur für Prüfungen ("--ohne-maus"): Die echte Maus zählt nicht. Geht die Liste zufällig unter ihr auf,
    /// hielte sie Liste und Insel sonst offen.
    var ignoresHover = false

    override func mouseEntered(with event: NSEvent) {
        guard clickable, !ignoresHover else { return }
        onHover?(true)
    }

    override func mouseMoved(with event: NSEvent) {
        guard clickable, !ignoresHover else { return }
        hoveredIndex = index(at: event)
    }

    override func mouseExited(with event: NSEvent) {
        guard clickable, !ignoresHover else { return }
        leave()
    }

    /// Die Maus ist weg, oder die Liste wird geschlossen.
    func leave() {
        hoveredIndex = nil
        onHover?(false)
    }

    /// Die Sitzung unter der Maus beim Drücken. Rückt bis zum Loslassen eine andere nach, ist das kein Klick.
    private var pressedTarget: String?

    override func mouseDown(with event: NSEvent) {
        pressedTarget = clickable ? index(at: event).flatMap { items[$0].target } : nil
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedTarget = nil }
        guard clickable, let i = index(at: event), let target = items[i].target, target == pressedTarget else { return }
        onClick?(items[i])
    }

    /// Nur für Prüfungen: Maus kommt auf die Liste, klickt auf eine Zeile, geht wieder.
    func enterForTesting() { onHover?(true) }
    /// `meanwhile` läuft zwischen Drücken und Loslassen.
    func clickForTesting(_ i: Int, meanwhile: () -> Void = {}) {
        let rect = rowRect(i), point = convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        mouseDown(with: down)
        meanwhile()
        mouseUp(with: up)
    }
    func leaveForTesting() { leave() }
    /// Die Uhrzeit, mit der die Laufzeiten berechnet werden (Sekunden seit 1970). Jede Sekunde neu gesetzt,
    /// solange die Liste zu sehen ist. Neu gezeichnet wird nur, wenn sich dadurch ein Text ändert.
    var now: Double = 0 {
        didSet { if statusTexts(at: now) != statusTexts(at: oldValue) { needsDisplay = true } }
    }

    /// Ziffern gleicher Breite, damit die laufende Zeit nicht zittert.
    private static let statusFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    private static func statusText(_ item: SubRow, now: Double, showTime: Bool) -> String {
        ElapsedTime.statusText(status: item.status, started: item.started, now: now, enabled: showTime)
    }

    private func statusTexts(at time: Double) -> [String] {
        items.map { Self.statusText($0, now: time, showTime: showTime) }
    }

    /// Ob gerade mindestens eine Laufzeit zu sehen ist.
    var isTicking: Bool {
        items.contains { ElapsedTime.isTicking(status: $0.status, started: $0.started, enabled: showTime) }
    }

    /// Breite der Spalte "Zustand". Für eine Laufzeit wird immer Platz für "00:00" freigehalten,
    /// damit die Liste nicht breiter wird, wenn ein Subagent die zehnte Minute erreicht.
    private static func statusWidth(for items: [SubRow], now: Double, showTime: Bool) -> CGFloat {
        items.map { item -> CGFloat in
            let text = statusText(item, now: now, showTime: showTime)
            let ticking = ElapsedTime.isTicking(status: item.status, started: item.started, enabled: showTime)
            return max(Draw.width(text, font: statusFont), ticking ? Draw.width("00:00", font: statusFont) : 0)
        }.max() ?? 0
    }

    /// So viel Platz bekommt der Name höchstens, und so viel bleibt ihm mindestens, wenn die Liste
    /// schmaler werden muss, um rechts neben die Insel zu passen. Längere Namen werden mit "…" gekürzt.
    static let nameLimit: CGFloat = 230
    static let nameMinimum: CGFloat = 110

    /// Breite der Liste: schmal ohne Zusatzangaben, breiter mit Modell, Reasoning-Stufe und Balken.
    static func width(for items: [SubRow], now: Double = 0, showTime: Bool = false, nameLimit: CGFloat = nameLimit) -> CGFloat {
        let nameFont = Theme.font(12, .medium), smallFont = Theme.font(11)
        let name = min(nameLimit, items.map { Draw.width($0.name, font: nameFont) }.max() ?? 0)
        let detail = items.compactMap(\.detail).map { Draw.width($0, font: smallFont) + 12 }.max() ?? 0
        let status = statusWidth(for: items, now: now, showTime: showTime)
        let bar: CGFloat = items.contains { $0.context != nil } ? 26 + 8 : 0
        return max(250, ceil(8 + 26 + name + 14 + detail + status + 6 + bar + 8))
    }
    static func height(for count: Int) -> CGFloat { 12 + 18 + CGFloat(max(1, count)) * 24 + 10 }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: b, xRadius: 12, yRadius: 12)
        Theme.surface.setFill()
        shape.fill()
        Theme.border.setStroke()
        shape.lineWidth = 1
        shape.stroke()
        Draw.text(heading.map { "\(items.count) \($0)" } ?? (items.count == 1 ? L("1 subagent", "1 Subagent") : L("\(items.count) subagents", "\(items.count) Subagenten")),
                  in: NSRect(x: 14, y: 10, width: bounds.width - 28, height: 16),
                  font: Theme.font(11, .medium), color: Theme.textSecondary)
        let smallFont = Theme.font(11)
        // Feste Spalten von rechts: Balken, Zustand, dann Art, Modell und Reasoning-Stufe. Der Name bekommt den Rest.
        let hasBar = items.contains { $0.context != nil }
        let statusColumn = Self.statusWidth(for: items, now: now, showTime: showTime)
        for (i, item) in items.enumerated() {
            let row = rowRect(i)
            if clickable, hoveredIndex == i { Draw.roundedFill(row, radius: 8, color: Theme.hover) }
            Draw.dot(center: CGPoint(x: row.minX + 12, y: row.midY), status: item.status, scale: 0.9)
            var right = row.maxX - 6
            if hasBar {
                if let fraction = item.context {
                    Draw.contextBar(NSRect(x: right - 26, y: row.midY - 3, width: 26, height: 6), fraction: fraction)
                }
                right -= 26 + 8
            }
            Draw.text(Self.statusText(item, now: now, showTime: showTime),
                      in: NSRect(x: right - statusColumn, y: row.minY, width: statusColumn, height: row.height),
                      font: Self.statusFont, color: item.status == .needsDecision ? Theme.decision : Theme.textSecondary, alignment: .right)
            right -= statusColumn + 12
            if let detail = item.detail {
                let w = Draw.width(detail, font: smallFont)
                Draw.text(detail, in: NSRect(x: right - w, y: row.minY, width: w, height: row.height),
                          font: smallFont, color: Theme.textSecondary.withAlphaComponent(0.75), alignment: .right)
                right -= w + 12
            }
            Draw.text(item.name, in: NSRect(x: row.minX + 26, y: row.minY, width: max(20, right - (row.minX + 26)), height: row.height),
                      font: Theme.font(12, .medium), color: Theme.textPrimary)
        }
    }
}

/// Zeigt die Liste neben der Insel, auf Höhe der Zeile. Bei Subagenten nimmt das Fenster keine Mausklicks an.
/// Bei den Sitzungen einer Sammelzeile lässt sich jede Zeile anklicken.
@MainActor
final class SubagentPopup: NSObject {
    private var panel: NSPanel?
    let view = SubagentListView(frame: .zero)
    /// Die Sammelzeile, deren Sitzungen gerade gezeigt werden.
    private var group: Row?
    /// Die Maus steht auf der Liste oder hat sie verlassen.
    var onHover: ((Bool) -> Void)?
    /// Klick auf eine Sitzung der Liste: (Sammelzeile, Kennung der Sitzung).
    var onClick: ((Row, String) -> Void)?

    override init() {
        super.init()
        view.ignoresHover = CommandLine.arguments.contains("--ohne-maus")
        view.onHover = { [weak self] in self?.onHover?($0) }
        view.onClick = { [weak self] item in
            guard let self, let group = self.group, let target = item.target else { return }
            self.onClick?(group, target)
        }
    }
    /// Wo die Liste zuletzt stehen sollte: Zeile und Insel in Bildschirmkoordinaten.
    private var anchor: (rowFrame: NSRect, islandFrame: NSRect)?
    /// Läuft nur, solange die Liste zu sehen ist und mindestens eine Laufzeit zeigt.
    private var clock: Timer?

    func show(row: Row, rowFrame: NSRect, islandFrame: NSRect) {
        let items = row.subagents, heading = row.childHeading
        guard !items.isEmpty else {
            hide()
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        view.heading = heading
        // Die Laufzeit gilt für Subagenten. Unterhaltungen einer Sammelzeile zeigen ihren Zustand.
        view.showTime = heading == nil && Prefs.shared.showSubagentTime
        view.now = Date().timeIntervalSince1970
        view.items = Array(items.prefix(12))
        group = row
        view.clickable = view.items.contains { $0.target != nil }
        panel.ignoresMouseEvents = !view.clickable || view.ignoresHover
        anchor = (rowFrame, islandFrame)
        layout()
        if !panel.isVisible { panel.orderFrontRegardless() }
        setClockRunning(view.isTicking)
    }

    func hide() {
        setClockRunning(false)
        panel?.orderOut(nil)
        group = nil
    }

    /// Größe und Stelle des Fensters. Angefasst wird es nur, wenn sich etwas ändert.
    private func layout() {
        guard let panel, let anchor else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor.islandFrame) } ?? NSScreen.main
        let area = screen?.frame ?? anchor.islandFrame
        let placement = SubagentListPlacement.beside(
            full: SubagentListView.width(for: view.items, now: view.now, showTime: view.showTime),
            minimum: SubagentListView.width(for: view.items, now: view.now, showTime: view.showTime,
                                            nameLimit: SubagentListView.nameMinimum),
            island: anchor.islandFrame, area: area)
        let size = NSSize(width: placement.width, height: SubagentListView.height(for: view.items.count))
        let x = placement.x
        var y = anchor.rowFrame.maxY - size.height
        if y < area.minY + 8 { y = area.minY + 8 }
        let frame = NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // MARK: Laufzeit

    /// Ein Takt von einer Sekunde, nur solange die Liste offen ist. Er zeichnet nur diese kleine Liste neu.
    private func setClockRunning(_ running: Bool) {
        guard running != (clock != nil) else { return }
        clock?.invalidate()
        clock = nil
        guard running else { return }
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(clockTick), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    @objc private func clockTick() {
        guard panel?.isVisible == true else {
            setClockRunning(false)
            return
        }
        view.now = Date().timeIntervalSince1970
        // Ab einer Stunde wird die Zeit länger ("1:00:00"), dann braucht die Liste etwas mehr Breite.
        layout()
    }

    /// Nur für Prüfungen: ob der Sekundentakt läuft und welche Texte in der Spalte "Zustand" stehen.
    var clockRunningForTesting: Bool { clock != nil }
    /// Platz der Liste auf dem Bildschirm, solange sie zu sehen ist.
    var frame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }
    var frameForTesting: NSRect? { frame }
    var statusTextsForTesting: [String] {
        view.items.map { ElapsedTime.statusText(status: $0.status, started: $0.started, now: view.now, enabled: view.showTime) }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        if Hidden.on { panel.alphaValue = 0 }
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        return panel
    }
}
