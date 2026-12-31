import AppKit
import AgentenDotsCore

/// Fenster des Widgets: liegt auf dem Schreibtisch, also hinter allen normalen Fenstern.
final class WidgetPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Das Widget in klein (nur Punkte und Zusammenfassung) oder breit (mit Titeln).
///
/// Wie bei der Insel sind die Zeilen eigene kleine Teile. Die Fläche selbst zeichnet nur die Kachel
/// und, im kleinen Format, Punkte und Zusammenfassung.
final class WidgetView: NSView {
    var rows: [Row] = [] {
        didSet {
            guard rows != oldValue else { return }
            if rows.map(\.id) != oldValue.map(\.id) || rows.map(\.line?.id) != oldValue.map(\.line?.id) {
                if rowDrag?.active == true { dragCancelled = true }
                rowDrag = nil
            }
            list.rows = shownRows
            relayout()
        }
    }
    var wide = true {
        didSet {
            guard wide != oldValue else { return }
            list.rows = shownRows
            relayout()
        }
    }

    var onLayout: (() -> Void)?
    var onJump: ((Row) -> Void)?
    var onMove: ((String, Int) -> Void)?
    var onSettings: (() -> Void)?
    var onDismiss: ((String) -> Void)?
    /// Rechtsklick auf den Statustext, "Ausblenden": Zeile kommt in die Ausblendliste.
    var onHide: ((String) -> Void)?
    var onQuit: (() -> Void)?
    var onMoved: (() -> Void)?
    var onSizeChoice: ((Bool) -> Void)?
    /// Rechtsklick auf eine Sitzung: lila Markierung eine Stufe weiterschalten.
    var onMark: ((String) -> Void)?

    /// Doppelklick auf den Namen: Er soll bearbeitet werden.
    var onRename: ((Row) -> Void)?
    /// Trennlinien: neue über dieser Zeile, Namen bearbeiten, entfernen.
    var onAddLine: ((String) -> Void)?
    var onRenameLine: ((Row.Line) -> Void)?
    var onRemoveLine: ((String) -> Void)?
    private let clicks = TitleClicks()

    private var hovered: Int? {
        didSet {
            guard hovered != oldValue else { return }
            for (i, v) in list.rowViews.enumerated() { v.hovered = hovered == i }
        }
    }
    private var tracking: NSTrackingArea?
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint = .zero
    private var dragged = false
    private var rowDrag: RowDrag?
    /// Wie bei der Insel: abgebrochenes Ziehen ist kein Klick, und ein Klick gilt nur für die gedrückte Sitzung.
    private var dragCancelled = false
    private var pressedRow: String?
    private let header = TextStripView(frame: .zero)
    private let more = TextStripView(frame: .zero)
    private lazy var list = LineList(host: self, rowHeight: Self.rowHeight, lineHeight: 18, gap: Self.rowGap)
    private var pressedHint: String?

    private static let rowHeight: CGFloat = 26
    private static let rowGap: CGFloat = 2
    /// Das breite Widget hat immer Platz für genau sechs Zeilen. Trennlinien machen es höher.
    private static let wideSlots = 6
    private static let smallDots = 8
    private static let smallSide: CGFloat = 170
    private static let wideWidth: CGFloat = 340

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        header.isHidden = true
        more.isHidden = true
        addSubview(header)
        addSubview(more)
        list.place = { [unowned self] in (NSPoint(x: 8, y: 34), bounds.width - 16) }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Passen nicht alle Sitzungen hinein, zeigt die letzte Zeile "+N weitere".
    private var shownRows: [Row] {
        if wide { return Array(rows.prefix(rows.count > Self.wideSlots ? Self.wideSlots - 1 : Self.wideSlots)) }
        return Array(rows.prefix(Self.smallDots))
    }
    private var hiddenCount: Int { rows.count - shownRows.count }

    var preferredSize: NSSize {
        guard wide else { return NSSize(width: Self.smallSide, height: Self.smallSide) }
        let n = CGFloat(Self.wideSlots), lines = CGFloat(shownRows.count { $0.line != nil })
        return NSSize(width: Self.wideWidth, height: 12 + 22 + n * Self.rowHeight + (n - 1) * Self.rowGap + lines * (18 + Self.rowGap) + 12)
    }

    private func rowRects() -> [NSRect] {
        wide ? list.rowRects() : []
    }

    /// Mittelpunkte der großen Punkte im kleinen Widget.
    private func gridCenters() -> [CGPoint] {
        let size: CGFloat = 24, gap: CGFloat = 8, perRow = 4
        return shownRows.indices.map { i in
            CGPoint(x: 16 + size / 2 + CGFloat(i % perRow) * (size + gap), y: 46 + size / 2 + CGFloat(i / perRow) * (size + gap))
        }
    }

    // MARK: Sichtbarkeit

    /// Ist das Widget von anderen Fenstern verdeckt, wird nichts gezeichnet. Das wird nachgeholt, sobald es wieder sichtbar ist.
    private var dirtyWhileHidden = false
    /// Ein Fenster, das noch nie gezeichnet hat, gilt für macOS als unsichtbar. Das erste Bild muss also immer entstehen.
    private var hasDrawn = false
    /// Woran die Fläche erkennt, ob sie selbst neu zeichnen muss.
    private var chromeSignature = ""

    func invalidate() {
        if !hasDrawn || (window?.occlusionState.contains(.visible) ?? true) {
            sync()
        } else {
            dirtyWhileHidden = true
        }
    }

    func becameVisible() {
        guard dirtyWhileHidden else { return }
        dirtyWhileHidden = false
        sync()
    }

    private func sync() {
        let signature = wide
            ? "breit|\(rows.isEmpty)|\(Language.current)"
            : "klein|\(Language.current)|" + shownRows.map { "\($0.status.rawValue)\($0.mark)" }.joined(separator: ",") + "|\(hiddenCount)"
        if signature != chromeSignature || !hasDrawn {
            // Im kleinen Format wechseln die Punkte ihre Farbe weich.
            if hasDrawn, !wide, chromeSignature.hasPrefix("klein|") { fadeNextChange() }
            chromeSignature = signature
            needsDisplay = true
        }
        syncSubviews()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        invalidate()
    }

    private func syncSubviews() {
        let shown = shownRows
        guard wide, bounds.width > 1 else {
            header.isHidden = true
            more.isHidden = true
            list.hide()
            return
        }
        list.sync(columns: RowColumns.of(shown), hovered: hovered, drag: rowDrag)

        header.isHidden = false
        header.frame = NSRect(x: 18, y: 12, width: bounds.width - 36, height: 20)
        header.left = .init(text: L("Agents", "Agenten"), weight: .semibold, color: Theme.textSecondary)
        header.right = rows.isEmpty ? nil : .init(text: L("\(rows.count) active", "\(rows.count) aktiv"), color: Theme.textSecondary)

        if hiddenCount > 0, let last = rowRects().last {
            more.isHidden = false
            more.frame = NSRect(x: 18, y: last.maxY + Self.rowGap, width: bounds.width - 36, height: Self.rowHeight)
            more.left = .init(text: L("+\(hiddenCount) more", "+\(hiddenCount) weitere"), color: Theme.textSecondary)
        } else {
            more.isHidden = true
        }
    }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard b.width > 1 else { return }
        hasDrawn = true
        let shape = NSBezierPath(roundedRect: b, xRadius: 22, yRadius: 22)
        Theme.surface.setFill()
        shape.fill()
        Theme.border.setStroke()
        shape.lineWidth = 1
        shape.stroke()

        if wide {
            if rows.isEmpty {
                Draw.text(L("No active agents", "Keine aktiven Agenten"), in: NSRect(x: 18, y: 34, width: bounds.width - 36, height: Self.rowHeight),
                          font: Theme.font(13), color: Theme.textSecondary)
            }
        } else {
            drawSmall(StatusSummary(statuses: rows.map(\.status)))
        }
    }

    private func drawSmall(_ summary: StatusSummary) {
        Draw.text(L("Agents", "Agenten"), in: NSRect(x: 16, y: 14, width: bounds.width - 32, height: 16),
                  font: Theme.font(12, .semibold), color: Theme.textSecondary)
        for (i, c) in gridCenters().enumerated() {
            Draw.dot(center: c, status: shownRows[i].status, scale: 1.2, mark: shownRows[i].mark, idle: shownRows[i].suggestClose)
        }
        let detail = hiddenCount > 0 ? L("+\(hiddenCount) more", "+\(hiddenCount) weitere") : summary.detail
        let headlineColor = summary.waiting > 0 ? Theme.decision : (rows.isEmpty ? Theme.textSecondary : Theme.textPrimary)
        let baseY = bounds.height - 14
        if detail.isEmpty {
            Draw.text(summary.headline, in: NSRect(x: 16, y: baseY - 18, width: bounds.width - 32, height: 18),
                      font: Theme.font(13, .semibold), color: headlineColor)
        } else {
            Draw.text(summary.headline, in: NSRect(x: 16, y: baseY - 34, width: bounds.width - 32, height: 18),
                      font: Theme.font(13, .semibold), color: headlineColor)
            Draw.text(detail, in: NSRect(x: 16, y: baseY - 16, width: bounds.width - 32, height: 16),
                      font: Theme.font(12), color: Theme.textSecondary)
        }
    }

    // MARK: Maus

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hovered = rowRects().firstIndex { $0.contains(p) }
        if wide { list.moved(to: p) }
    }

    override func mouseExited(with event: NSEvent) {
        list.left()
        hovered = nil
    }

    private func row(at p: NSPoint) -> Row? {
        if wide {
            guard let i = rowRects().firstIndex(where: { $0.contains(p) }) else { return nil }
            return shownRows[i]
        }
        for (i, c) in gridCenters().enumerated() where hypot(c.x - p.x, c.y - p.y) <= 15 {
            return shownRows[i]
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        dragged = false
        rowDrag = nil
        dragCancelled = false
        // Auf einer Zeile beginnt das Umsortieren, daneben das Verschieben des ganzen Widgets.
        let p = convert(event.locationInWindow, from: nil)
        dragStartMouse = nil
        pressedHint = wide ? list.hintTarget(at: p) : nil
        pressedRow = pressedHint == nil ? row(at: p)?.id : nil
        if pressedHint != nil { return }
        if wide, let i = list.item(at: p) {
            rowDrag = RowDrag(index: i, startY: p.y)
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        if var d = rowDrag {
            d.offset = convert(event.locationInWindow, from: nil).y - d.startY
            if !d.active, abs(d.offset) < 4 { return }
            d.active = true
            rowDrag = d
            hovered = nil
            list.left()
            // Nur die Bilder der Zeilen werden verschoben, gezeichnet wird dabei nichts.
            list.arrange(rowDrag)
            return
        }
        guard let start = dragStartMouse, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if !dragged, hypot(dx, dy) < 4 { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        let pressed = pressedRow, hint = pressedHint
        (pressedRow, pressedHint) = (nil, nil)
        defer { dragStartMouse = nil }
        if dragCancelled {
            dragCancelled = false
            return
        }
        if let d = rowDrag {
            rowDrag = nil
            if d.active {
                if let move = list.drop(d) { onMove?(move.id, move.target) }
                sync()
                return
            }
        }
        if dragged {
            onMoved?()
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if let hint {
            // Klick auf den Vorschlag: Die Trennlinie bleibt stehen.
            if list.hintTarget(at: p) == hint { onAddLine?(hint) }
            return
        }
        if wide, let hit = list.line(at: p) {
            if hit.close { onRemoveLine?(hit.line.id) } else if event.clickCount == 2 { onRenameLine?(hit.line) }
            return
        }
        if let row = row(at: p), row.id == pressed {
            // Klick auf den Vorschlag "close" schließt den Punkt, statt zur Sitzung zu springen.
            if wide, row.suggestClose, let i = shownRows.firstIndex(of: row),
               Draw.closeBubbleRect(in: rowRects()[i]).insetBy(dx: -5, dy: -5).contains(p) {
                onDismiss?(row.id)
            } else if wide, row.renamable, let i = shownRows.firstIndex(of: row), Row.nameRect(in: rowRects()[i]).contains(p) {
                clicks.click(count: event.clickCount, single: { [weak self] in self?.onJump?(row) }, double: { onRename?(row) })
            } else {
                onJump?(row)
            }
        }
    }

    /// Platz des Namens dieser Zeile auf dem Bildschirm, zum Bearbeiten.
    func nameFrame(of id: String) -> NSRect? {
        guard wide, let window, let i = shownRows.firstIndex(where: { $0.id == id && $0.renamable }) else { return nil }
        return window.convertToScreen(convert(Row.nameRect(in: rowRects()[i]).insetBy(dx: 0, dy: 1), to: nil))
    }

    /// Nur für Prüfungen: Zeilen und Trennlinien des breiten Widgets.
    var listForTesting: LineList { list }

    /// Platz für den Namen dieser Trennlinie auf dem Bildschirm, zum Bearbeiten.
    func lineNameFrame(of id: String) -> NSRect? {
        guard wide, let window, let frame = list.nameFrame(of: id) else { return nil }
        return window.convertToScreen(convert(frame, to: nil))
    }

    /// Was ein Rechtsklick an dieser Stelle bewirkt.
    func rightClickTarget(at p: NSPoint) -> RightClickTarget {
        if wide, let i = rowRects().firstIndex(where: { $0.contains(p) }) {
            return p.x >= rowRects()[i].maxX - RightClickTarget.statusZone ? .close(shownRows[i].id) : .mark(shownRows[i].id)
        }
        if let row = row(at: p) { return .mark(row.id) }
        return .menu
    }

    /// Rechtsklick auf Punkt oder Titel schaltet die lila Markierung weiter, auf dem Statustext bietet er
    /// "Schließen" an, daneben öffnet er das allgemeine Menü.
    override func rightMouseDown(with event: NSEvent) {
        switch rightClickTarget(at: convert(event.locationInWindow, from: nil)) {
        case .mark(let id):
            onMark?(id)
        case .close(let id):
            NSMenu.popUpContextMenu(statusMenu(for: id), with: event, for: self)
        case .menu, .quiet, .focus:
            super.rightMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, checked: Bool = false, object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            item.representedObject = object
            menu.addItem(item)
        }
        if !rows.isEmpty {
            let remove = NSMenuItem(title: L("Remove dot", "Punkt entfernen"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for row in rows {
                let item = NSMenuItem(title: row.title, action: #selector(dismissClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = row.id
                sub.addItem(item)
            }
            remove.submenu = sub
            menu.addItem(remove)
            menu.addItem(.separator())
        }
        add(L("Small", "Klein"), #selector(smallClicked), checked: !wide)
        add(L("Wide", "Breit"), #selector(wideClicked), checked: wide)
        menu.addItem(.separator())
        add(L("Settings …", "Einstellungen …"), #selector(settingsClicked))
        add(L("Quit AgentenDots", "AgentenDots beenden"), #selector(quitClicked))
        return menu
    }

    /// Menü beim Rechtsklick auf den Statustext: "Schließen" und darunter, sofern die Ausblendliste
    /// eingeschaltet ist, "Ausblenden".
    func statusMenu(for id: String) -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: L("Close", "Schließen"), action: #selector(dismissClicked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        menu.addItem(item)
        if Prefs.shared.useHideList {
            let hide = NSMenuItem(title: L("Hide", "Ausblenden"), action: #selector(hideClicked(_:)), keyEquivalent: "")
            hide.target = self
            hide.representedObject = id
            hide.toolTip = L("Stays hidden until you show it again in the settings", "Bleibt weg, bis du es in den Einstellungen wieder einblendest")
            menu.addItem(hide)
        }
        return menu
    }

    @objc private func dismissClicked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onDismiss?(id) }
    }
    @objc private func hideClicked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onHide?(id) }
    }
    @objc private func smallClicked() { onSizeChoice?(false) }
    @objc private func wideClicked() { onSizeChoice?(true) }
    @objc private func settingsClicked() { onSettings?() }
    @objc private func quitClicked() { onQuit?() }

    private func relayout() {
        hovered = nil
        onLayout?()
        invalidate()
    }
}

@MainActor
final class WidgetController: NSObject {
    private var panel: WidgetPanel?
    private var view: WidgetView?
    var onJump: ((Row) -> Void)?
    var onMove: ((String, Int) -> Void)?
    var onSettings: ((NSRect) -> Void)?
    var onDismiss: ((String) -> Void)?
    /// Rechtsklick auf den Statustext, "Ausblenden": Zeile kommt in die Ausblendliste.
    var onHide: ((String) -> Void)?
    var onQuit: (() -> Void)?
    var onMark: ((String) -> Void)?
    /// Doppelklick auf den Namen einer Zeile. Dazu das Widget, in dem er steht.
    var onRename: ((Row, WidgetView) -> Void)?
    /// Trennlinien: neue über dieser Zeile, Namen bearbeiten (dazu das Widget), entfernen.
    var onAddLine: ((String, WidgetView) -> Void)?
    var onRenameLine: ((Row.Line, WidgetView) -> Void)?
    var onRemoveLine: ((String) -> Void)?

    var rows: [Row] = [] {
        didSet { view?.rows = rows }
    }

    var enabled = false {
        didSet { if enabled != oldValue { enabled ? show() : hide() } }
    }

    /// Platz des Widgets auf dem Bildschirm. Darunter öffnen sich die Einstellungen. Ohne Widget `nil`.
    var settingsAnchor: NSRect? { panel?.frame }

    private func show() {
        let panel = WidgetPanel()
        let view = WidgetView(frame: .zero)
        view.wide = Prefs.shared.widgetWide
        view.rows = rows
        view.onJump = { [weak self] in self?.onJump?($0) }
        view.onMove = { [weak self] in self?.onMove?($0, $1) }
        view.onDismiss = { [weak self] in self?.onDismiss?($0) }
        view.onHide = { [weak self] in self?.onHide?($0) }
        view.onQuit = { [weak self] in self?.onQuit?() }
        view.onMark = { [weak self] in self?.onMark?($0) }
        view.onRename = { [weak self, weak view] in if let view { self?.onRename?($0, view) } }
        view.onAddLine = { [weak self, weak view] in if let view { self?.onAddLine?($0, view) } }
        view.onRenameLine = { [weak self, weak view] in if let view { self?.onRenameLine?($0, view) } }
        view.onRemoveLine = { [weak self] in self?.onRemoveLine?($0) }
        view.onSettings = { [weak self, weak panel] in
            if let panel { self?.onSettings?(panel.frame) }
        }
        view.onSizeChoice = { [weak view] wide in
            Prefs.shared.widgetWide = wide
            view?.wide = wide
        }
        view.onMoved = { [weak panel] in
            if let f = panel?.frame { Prefs.shared.widgetTopLeft = NSPoint(x: f.minX, y: f.maxY) }
        }
        view.onLayout = { [weak self] in self?.layout() }
        panel.contentView = view
        // Nur für Prüfungen: Widget über alle Fenster legen.
        if CommandLine.arguments.contains("--widget-oben") { panel.level = .floating }
        if Hidden.on {
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
        }
        self.panel = panel
        self.view = view
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        layout()
        view.invalidate()
        panel.orderFrontRegardless()
    }

    @objc private func occlusionChanged(_ note: Notification) {
        if panel?.occlusionState.contains(.visible) == true { view?.becameVisible() }
    }

    private func hide() {
        if let panel {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        }
        panel?.orderOut(nil)
        panel = nil
        view = nil
    }

    /// Die linke obere Ecke bleibt fest.
    private func layout() {
        guard let panel, let view else { return }
        let size = view.preferredSize
        var topLeft = Prefs.shared.widgetTopLeft ?? defaultTopLeft()
        // Nur für Prüfungen: feste Stelle über "--widget-bei x,y".
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--widget-bei"), i + 1 < args.count {
            let parts = args[i + 1].split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { topLeft = NSPoint(x: parts[0], y: parts[1]) }
        }
        // Liegt die gemerkte Stelle auf keinem Bildschirm mehr, zurück an die Standardstelle.
        let probe = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        if !NSScreen.screens.contains(where: { $0.frame.intersects(probe) }) { topLeft = defaultTopLeft() }
        let frame = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// Nur für Prüfungen: das Widget selbst.
    var viewForTesting: WidgetView? { view }

    /// Nur für Prüfungen: wie ein Doppelklick auf den Namen dieser Zeile.
    func renameForTesting(id: String) {
        if let row = rows.first(where: { $0.id == id }) { view?.onRename?(row) }
    }

    func screensChanged() {
        layout()
    }

    private func defaultTopLeft() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        return NSPoint(x: visible.minX + 40, y: visible.maxY - 40)
    }
}
