import AppKit
import AgentenDotsCore

/// Maße des oberen Bildschirmrands: mit Kamera-Aussparung (Notch) oder ohne.
struct ScreenGeometry: Equatable {
    var hasNotch: Bool
    var notchWidth: CGFloat
    var barHeight: CGFloat

    @MainActor
    static func of(_ screen: NSScreen) -> ScreenGeometry {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = screen.frame.width - left.width - right.width
            if notch > 20 {
                return ScreenGeometry(hasNotch: true, notchWidth: ceil(notch), barHeight: ceil(top))
            }
        }
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        return ScreenGeometry(hasNotch: false, notchWidth: 0, barHeight: bar > 10 ? ceil(bar) : 24)
    }
}

/// Fenster der Insel: randlos, nimmt nie den Fokus, liegt über allen Fenstern und auf allen Spaces.
final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        // Über Menüleiste und Vollbild-Fenstern. Nach allen anderen Einstellungen setzen,
        // weil manche davon die Ebene zurückstellen.
        level = .screenSaver
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// macOS schiebt Fenster sonst unter die Menüleiste. Die Insel gehört an den oberen Bildschirmrand.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Ein runder Knopf in der Fußzeile der aufgeklappten Insel.
struct FooterButton: Equatable {
    let id: String
    let symbol: String
    let help: String
    /// Gelb hervorgehoben, zum Beispiel wenn die Festplatte fast voll ist.
    var warn = false

    static var settings: FooterButton { FooterButton(id: "settings", symbol: "gearshape", help: L("Settings", "Einstellungen")) }
    static var newChat: FooterButton { FooterButton(id: "chat", symbol: "bubble.left", help: L("New Claude chat", "Neuer Claude-Chat")) }
    static var newCode: FooterButton { FooterButton(id: "code", symbol: "chevron.left.forwardslash.chevron.right", help: L("New Claude Code session", "Neue Claude-Code-Sitzung")) }
    /// Schließt überflüssige Fenster der Claude-App und öffnet fehlende.
    static let tidyID = "windows"
    static func tidy(help: String) -> FooterButton {
        FooterButton(id: tidyID, symbol: "macwindow.on.rectangle", help: help)
    }
    /// Hält die zugeklappte Insel schwarz. Das durchgestrichene Auge heißt: Die Punkte sind gerade ausgeblendet.
    static let quietID = "quiet"
    static func quiet(active: Bool, remaining: Double?) -> FooterButton {
        FooterButton(id: quietID, symbol: active ? "eye.slash" : "eye", help: QuietMode.help(active: active, remaining: remaining))
    }
    /// Macht einen Bildschirm schwarz. Der durchgestrichene Bildschirm heißt: Der Fokus läuft.
    static let focusID = "focus"
    static func focus(on: Bool, screen: FocusMode.Screen) -> FooterButton {
        FooterButton(id: focusID, symbol: on ? "tv.slash" : "tv", help: FocusMode.help(on: on, screen: screen))
    }
}

/// Die Insel: in Ruhe nur Punkte, beim Überfahren mit der Maus die Liste der Sitzungen.
///
/// Die Fläche selbst zeichnet nur Form, Punkte (in Ruhe) und Knöpfe. Zeilen und Texte der aufgeklappten
/// Liste sind eigene kleine Teile (siehe `PieceView`), damit eine Änderung nie die ganze Liste neu zeichnet.
final class IslandView: NSView {
    var rows: [Row] = [] {
        didSet {
            guard rows != oldValue else { return }
            // Kommen oder gehen Sitzungen während des Ziehens, wird das Ziehen abgebrochen.
            if rows.map(\.id) != oldValue.map(\.id) || rows.map(\.line?.id) != oldValue.map(\.line?.id) {
                if drag?.active == true { dragCancelled = true }
                drag = nil
            }
            list.rows = rows
            if rows.isEmpty != oldValue.isEmpty { needsDisplay = true }
            // Eine offene Subagenten-Liste folgt den Änderungen oder schließt sich, wenn keiner mehr läuft.
            if let shown = subagentListShown {
                if let i = hovered, i < rows.count, rows[i].id == shown, !rows[i].subagents.isEmpty {
                    perform(#selector(showSubagentsNow), with: nil, afterDelay: 0)
                } else {
                    hideSubagents()
                }
            }
            // Punkte in Ruhe wechseln ihre Farbe weich. Bei geänderter Anzahl ändert sich die Breite, dann ohne Überblendung.
            // Bleibt die Insel schwarz, gibt es nichts zu zeichnen: Größe und Bild sind unabhängig von den Sitzungen.
            if !expanded, quiet { return }
            if !expanded, rows.count == oldValue.count { fadeNextChange() }
            relayout()
        }
    }
    /// Zugeklappt bleibt die Insel schwarz: keine Punkte, keine Blase, gleichbleibende Breite.
    /// Aufgeklappt sieht sie aus wie immer.
    var quiet = false {
        didSet {
            guard quiet != oldValue, !expanded else { return }
            relayout()
        }
    }
    /// Kleine Systemwerte rechts in der Fußzeile, zum Beispiel "RAM 78 % · 59 °C".
    var readouts = "" {
        didSet { if readouts != oldValue { syncSubviews() } }
    }
    /// Zusätzliche Knöpfe links neben dem Zahnrad.
    var extraButtons: [FooterButton] = [] {
        didSet {
            guard extraButtons != oldValue else { return }
            needsDisplay = true
            relayout()
        }
    }
    var geometry = ScreenGeometry(hasNotch: false, notchWidth: 0, barHeight: 24)
    private(set) var expanded = false
    private var hovered: Int? {
        didSet {
            guard hovered != oldValue else { return }
            for (i, v) in list.rowViews.enumerated() { v.hovered = hovered == i }
            // Über einer Zeile mit Subagenten erscheint nach kurzem Verweilen deren Liste.
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showSubagentsNow), object: nil)
            if let i = hovered, i < rows.count, !rows[i].subagents.isEmpty, drag?.active != true, !editHeld {
                perform(#selector(showSubagentsNow), with: nil, afterDelay: subagentListShown == nil ? 0.6 : 0)
            } else {
                hideSubagents()
            }
        }
    }
    /// Sitzung, deren Subagenten-Liste gerade angezeigt wird.
    private var subagentListShown: String?
    /// Platz der Liste neben der Insel auf dem Bildschirm, solange sie zu sehen ist.
    var listFrame: NSRect?
    /// Für den Weg der Maus zur Liste: letzte beurteilte Stelle (Bildschirm), das Urteil dazu (läuft auf die Liste zu)
    /// und die letzte Stelle der Maus in der Insel.
    private var aimAnchor: NSPoint?
    private var aiming = false
    private var lastMouse = NSPoint.zero
    /// So lange darf die Maus zwischen Insel und Liste unterwegs sein oder auf dem Weg dorthin stehen bleiben.
    private static let listGrace = 0.4
    /// Zeigt (Zeile, Platz der Zeile und des Fensters auf dem Bildschirm) oder verbirgt (nil) die Liste der Subagenten.
    var onSubagents: (((row: Row, rowFrame: NSRect, islandFrame: NSRect)?) -> Void)?
    private var drag: RowDrag?
    /// Das Ziehen wurde abgebrochen, die Maustaste ist aber noch gedrückt: Das Loslassen ist dann kein Klick.
    private var dragCancelled = false
    /// Sitzung, auf der die Maustaste gedrückt wurde. Rückt beim Loslassen eine andere unter die Maus, gilt der Klick nicht.
    private var pressedRow: String?
    private var pressedBubble: String?
    private var tracking: NSTrackingArea?
    /// Knopf, über dem die Maus gerade steht, und der Knopf, dessen Erklärung gerade in der Fußzeile steht.
    private var hoveredButton: String?
    private var hintButton: String? {
        didSet { if hintButton != oldValue { syncSubviews() } }
    }
    private let header = TextStripView(frame: .zero)
    private let footer = TextStripView(frame: .zero)
    private lazy var list = LineList(host: self, rowHeight: Self.rowHeight, lineHeight: 20, gap: Self.rowGap)
    /// Zeile, über deren Vorschlag für eine neue Trennlinie die Maustaste gedrückt wurde.
    private var pressedHint: String?

    var onLayout: (() -> Void)?
    var onJump: ((Row) -> Void)?
    var onMove: ((String, Int) -> Void)?
    var onSettings: (() -> Void)?
    var onButton: ((String) -> Void)?
    var onDismiss: ((String) -> Void)?
    /// Rechtsklick auf den Statustext, "Ausblenden": Zeile kommt in die Ausblendliste.
    var onHide: ((String) -> Void)?
    var onQuit: (() -> Void)?
    /// Rechtsklick auf eine Sitzung: lila Markierung eine Stufe weiterschalten.
    var onMark: ((String) -> Void)?
    /// Doppelklick auf den Namen: Er soll bearbeitet werden.
    var onRename: ((Row) -> Void)?
    /// Trennlinien: neue über dieser Zeile, Namen bearbeiten, entfernen.
    var onAddLine: ((String) -> Void)?
    var onRenameLine: ((Row.Line) -> Void)?
    var onRemoveLine: ((String) -> Void)?
    private let clicks = TitleClicks()
    /// Der Name einer Zeile wird gerade bearbeitet: Die Insel bleibt so lange offen.
    private var editHeld = false
    /// Im Menü des Augen-Knopfs gewählt: Dauer in Minuten (null = unendlich) oder Bildschirme (`true` = alle).
    var onQuietMinutes: ((Int) -> Void)?
    var onQuietScreens: ((QuietMode.Screens) -> Void)?
    /// Im Menü des Fokus-Knopfs wurde ein anderer Bildschirm gewählt.
    var onFocusScreen: (() -> Void)?
    /// Meldet Auf- und Zuklappen, damit Systemwerte nur gemessen werden, solange die Liste offen ist.
    var onExpandedChange: ((Bool) -> Void)?

    private static let rowHeight: CGFloat = 34
    private static let rowGap: CGFloat = 2
    private static let dotSlot: CGFloat = 16
    private static let dotGap: CGFloat = 7
    private static let wingPad: CGFloat = 14
    private static let footerHeight: CGFloat = 30

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        header.isHidden = true
        footer.isHidden = true
        addSubview(header)
        addSubview(footer)
        list.place = { [unowned self] in (NSPoint(x: 10, y: geometry.barHeight + 2), bounds.width - 20) }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Maße

    private func wingWidth(_ count: Int) -> CGFloat {
        count <= 0 ? 0 : Self.wingPad * 2 + CGFloat(count) * Self.dotSlot + CGFloat(count - 1) * Self.dotGap
    }

    /// Breite der Insel selbst in Ruhe, ohne die Blase daneben.
    private var restIslandWidth: CGFloat {
        // Schwarz: immer gleich breit, damit auch kommende und gehende Sitzungen nichts bewegen.
        if quiet { return geometry.hasNotch ? geometry.notchWidth + 2 * wingWidth(1) : wingWidth(3) }
        if geometry.hasNotch {
            let split = IslandLayout.split(count: rows.count)
            return geometry.notchWidth + 2 * wingWidth(max(split.left, split.right))
        }
        return wingWidth(rows.count)
    }

    /// Der Teil, der mittig am Bildschirm sitzt. Die Blase "ready" hängt rechts daneben.
    var centeredWidth: CGFloat {
        expanded ? preferredSize.width : restIslandWidth
    }

    private var readyRows: [Row] { rows.filter(\.ready) }

    /// Platz der Blase "ready" rechts neben der Insel, nur in Ruhe und nur wenn eine markierte Sitzung fertig ist.
    private var bubbleRect: NSRect? {
        let count = readyRows.count
        guard !expanded, !quiet, count > 0, restIslandWidth > 0 else { return nil }
        let height: CGFloat = 20
        return NSRect(x: restIslandWidth + 8, y: round((geometry.barHeight - height) / 2),
                      width: Draw.readyBubbleWidth(count: count), height: height)
    }

    var preferredSize: NSSize {
        if expanded { return expandedSize }
        let bubble = bubbleRect.map { $0.width + 8 } ?? 0
        return NSSize(width: restIslandWidth + bubble, height: geometry.barHeight)
    }

    /// Größe der aufgeklappten Liste, auch wenn die Insel gerade zugeklappt ist.
    /// Unter diesem Platz öffnen sich die Einstellungen, damit sie die Liste nicht verdecken.
    var expandedSize: NSSize {
        // Ab dem zweiten Zusatzknopf wird die Liste etwas breiter, damit Text und Systemwerte Platz behalten.
        // Stehen Modell oder Reasoning-Stufe in den Zeilen, kommt dafür weitere Breite dazu.
        let detailWidth = rows.compactMap(\.detail).map { Draw.width($0, font: Theme.font(11)) + 12 }.max() ?? 0
        // Der freie Festplattenspeicher verlängert die Fußzeile. Reicht die Spalte für Modell und
        // Reasoning-Stufe dafür nicht schon aus, wird die Insel entsprechend breiter.
        let diskWidth: CGFloat = Prefs.shared.showDisk ? 84 : 0
        let width = 400 + CGFloat(max(0, extraButtons.count - 1)) * 34 + max(detailWidth, diskWidth)
        return NSSize(width: max(width, geometry.notchWidth + 220), height: max(expandedHeight, expandedFloor))
    }

    private var expandedHeight: CGFloat {
        geometry.barHeight + 2 + max(Self.rowHeight, list.height) + 8 + Self.footerHeight + 10
    }

    /// Solange die Liste offen ist, wird sie nur höher, nie niedriger. So springt sie unter der Maus nicht,
    /// und das Fenster ändert seine Größe selten (jede Größenänderung kostet kurzzeitig Grafikspeicher).
    private var expandedFloor: CGFloat = 0

    /// Mittelpunkte der Punkte in Ruhe, in der Reihenfolge der Sitzungen.
    private func restDotCenters() -> [CGPoint] {
        let y = geometry.barHeight / 2
        let step = Self.dotSlot + Self.dotGap
        guard geometry.hasNotch else {
            return rows.indices.map { CGPoint(x: Self.wingPad + Self.dotSlot / 2 + CGFloat($0) * step, y: y) }
        }
        let split = IslandLayout.split(count: rows.count)
        let wing = wingWidth(max(split.left, split.right))
        var centers: [CGPoint] = []
        // Links: rechtsbündig an der Aussparung.
        let leftStart = wing - Self.wingPad - (CGFloat(split.left) * Self.dotSlot + CGFloat(max(0, split.left - 1)) * Self.dotGap)
        for i in 0..<split.left {
            centers.append(CGPoint(x: leftStart + Self.dotSlot / 2 + CGFloat(i) * step, y: y))
        }
        let rightStart = wing + geometry.notchWidth + Self.wingPad
        for i in 0..<split.right {
            centers.append(CGPoint(x: rightStart + Self.dotSlot / 2 + CGFloat(i) * step, y: y))
        }
        return centers
    }

    private func rowRects() -> [NSRect] { list.rowRects() }

    private var footerRect: NSRect {
        NSRect(x: 10, y: bounds.height - 10 - Self.footerHeight, width: bounds.width - 20, height: Self.footerHeight)
    }

    /// Knöpfe der Fußzeile von links nach rechts. Das Zahnrad steht immer ganz rechts.
    private func footerButtons() -> [(button: FooterButton, rect: NSRect)] {
        let f = footerRect
        var x = f.maxX - 10 - 28
        var result: [(button: FooterButton, rect: NSRect)] = []
        for button in (extraButtons + [.settings]).reversed() {
            result.append((button, NSRect(x: x, y: f.midY - 14, width: 28, height: 28)))
            x -= 34
        }
        return result.reversed()
    }

    // MARK: Teile der aufgeklappten Liste

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        syncSubviews()
    }

    /// Bringt Zeilen und Texte auf den aktuellen Stand. Gezeichnet wird nur, was sich geändert hat.
    private func syncSubviews() {
        guard expanded, bounds.width > 1 else {
            header.isHidden = true
            footer.isHidden = true
            list.hide()
            // Zugeklappt gibt es keine Knöpfe, also auch keine Tooltips.
            syncToolTips([])
            return
        }
        list.sync(columns: RowColumns.of(rows), hovered: hovered, drag: drag)

        header.isHidden = false
        header.frame = NSRect(x: 18, y: 0, width: bounds.width - 36, height: geometry.barHeight)
        header.left = .init(text: L("Agents", "Agenten"), weight: .semibold, color: Theme.textPrimary)
        header.right = rows.isEmpty ? nil : .init(text: L("\(rows.count) active", "\(rows.count) aktiv"), color: Theme.textSecondary)

        let f = footerRect
        let firstButton = footerButtons().first?.rect.minX ?? f.maxX
        footer.isHidden = false
        footer.frame = NSRect(x: f.minX + 10, y: f.minY, width: max(0, firstButton - 10 - (f.minX + 10)), height: f.height)
        if let hint = footerButtons().first(where: { $0.button.id == hintButton })?.button.help {
            // Die Maus steht länger über einem Knopf: Die Fußzeile erklärt, wofür er da ist.
            footer.left = .init(text: hint, weight: .medium, color: Theme.textPrimary)
            footer.right = nil
        } else {
            footer.left = rows.isEmpty ? nil : .init(text: StatusSummary(statuses: rows.map(\.status)).headline, color: Theme.textSecondary)
            footer.right = readouts.isEmpty ? nil : .init(text: readouts, color: Theme.textSecondary)
        }

        syncToolTips(footerButtons().map(\.rect))
    }

    /// Flächen, für die gerade ein Tooltip angemeldet ist.
    private var toolTipRects: [NSRect] = []

    /// Meldet die Tooltips der Knöpfe an. Besitzer ist die Insel selbst: macOS hält den Besitzer eines
    /// Tooltips nicht fest. Ein eigens dafür erzeugter Text wäre schon wieder freigegeben, wenn der Tooltip
    /// erscheinen soll, und die App stürzt ab. Den Text liefert `view(_:stringForToolTip:point:userData:)`.
    private func syncToolTips(_ rects: [NSRect]) {
        guard rects != toolTipRects else { return }
        toolTipRects = rects
        removeAllToolTips()
        for rect in rects { addToolTip(rect, owner: self, userData: nil) }
    }

    /// Text des Tooltips an dieser Stelle, leer außerhalb der Knöpfe und bei zugeklappter Insel.
    func toolTipText(at point: NSPoint) -> String {
        guard expanded else { return "" }
        return footerButtons().first { $0.rect.contains(point) }?.button.help ?? ""
    }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        // In Ruhe gehört nur der linke Teil zur Insel, rechts daneben kann die Blase "ready" stehen.
        let b = expanded ? bounds : NSRect(x: 0, y: 0, width: min(bounds.width, restIslandWidth), height: bounds.height)
        guard b.width > 1 else { return }
        let radius = min(expanded ? 24 : (geometry.hasNotch ? 16 : 14), b.height / 2, b.width / 2)
        let k = radius * 0.5523

        let shape = NSBezierPath()
        shape.move(to: NSPoint(x: b.minX, y: b.minY))
        shape.line(to: NSPoint(x: b.maxX, y: b.minY))
        shape.line(to: NSPoint(x: b.maxX, y: b.maxY - radius))
        shape.curve(to: NSPoint(x: b.maxX - radius, y: b.maxY),
                    controlPoint1: NSPoint(x: b.maxX, y: b.maxY - radius + k), controlPoint2: NSPoint(x: b.maxX - radius + k, y: b.maxY))
        shape.line(to: NSPoint(x: b.minX + radius, y: b.maxY))
        shape.curve(to: NSPoint(x: b.minX, y: b.maxY - radius),
                    controlPoint1: NSPoint(x: b.minX + radius - k, y: b.maxY), controlPoint2: NSPoint(x: b.minX, y: b.maxY - radius + k))
        shape.close()
        Theme.island.setFill()
        shape.fill()

        // Feine Kante an den Seiten und unten, nicht am oberen Bildschirmrand.
        let i: CGFloat = 0.5
        let edge = NSBezierPath()
        edge.move(to: NSPoint(x: b.minX + i, y: b.minY))
        edge.line(to: NSPoint(x: b.minX + i, y: b.maxY - radius))
        edge.curve(to: NSPoint(x: b.minX + radius, y: b.maxY - i),
                   controlPoint1: NSPoint(x: b.minX + i, y: b.maxY - radius + k), controlPoint2: NSPoint(x: b.minX + radius - k, y: b.maxY - i))
        edge.line(to: NSPoint(x: b.maxX - radius, y: b.maxY - i))
        edge.curve(to: NSPoint(x: b.maxX - i, y: b.maxY - radius),
                   controlPoint1: NSPoint(x: b.maxX - radius + k, y: b.maxY - i), controlPoint2: NSPoint(x: b.maxX - i, y: b.maxY - radius + k))
        edge.line(to: NSPoint(x: b.maxX - i, y: b.minY))
        edge.lineWidth = 1
        Theme.islandBorder.setStroke()
        edge.stroke()

        if expanded { drawExpandedChrome() } else { drawRest() }
    }

    private func drawRest() {
        guard !quiet else { return }
        for (i, center) in restDotCenters().enumerated() where i < rows.count {
            Draw.dot(center: center, status: rows[i].status, mark: rows[i].mark, idle: rows[i].suggestClose)
        }
        if let bubble = bubbleRect { Draw.readyBubble(in: bubble, count: readyRows.count) }
    }

    /// Was sich in der offenen Liste selten ändert: Hinweis bei leerer Liste und die Knöpfe.
    private func drawExpandedChrome() {
        if rows.isEmpty {
            let empty = NSRect(x: 20, y: geometry.barHeight + 2, width: bounds.width - 40, height: Self.rowHeight)
            Draw.text(L("No active agents", "Keine aktiven Agenten"), in: empty, font: Theme.font(13), color: Theme.textSecondary)
        }
        for item in footerButtons() {
            let warn = item.button.warn
            Draw.roundedFill(item.rect, radius: 14, color: warn ? Theme.working.withAlphaComponent(0.22) : Theme.raised)
            Draw.symbol(item.button.symbol, in: item.rect, pointSize: 13, color: warn ? Theme.working : Theme.textSecondary)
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

    private func scheduleExpand() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(collapseNow), object: nil)
        guard !expanded else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(expandNow), object: nil)
        // Kurze Verzögerung, damit ein schneller Klick auf einen Punkt noch den Punkt trifft.
        perform(#selector(expandNow), with: nil, afterDelay: 0.35)
    }

    /// Nur für Prüfungen ("--ohne-maus"): Die Insel klappt nicht auf, wenn die Maus darüber steht.
    /// Das Fenster allein für Klicks zu sperren reicht nicht, denn das Überfahren meldet macOS trotzdem.
    var ignoresHover = false

    override func mouseEntered(with event: NSEvent) {
        guard !ignoresHover else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(leaveList), object: nil)
        aimAnchor = nil
        aiming = false
        scheduleExpand()
    }

    override func mouseExited(with event: NSEvent) {
        guard !ignoresHover else { return }
        mouseLeft()
    }

    private func mouseLeft() {
        list.left()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(expandNow), object: nil)
        setHoveredButton(nil)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settleHover), object: nil)
        if clickableListShown {
            // Der Weg zur Liste daneben führt aus der Insel heraus: kurz warten, ob die Maus dort ankommt.
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(leaveList), object: nil)
            perform(#selector(leaveList), with: nil, afterDelay: Self.listGrace)
            return
        }
        hovered = nil
        if expanded, drag?.active != true { perform(#selector(collapseNow), with: nil, afterDelay: 0.3) }
    }

    /// Die Liste neben der Insel zeigt gerade Sitzungen, die sich anklicken lassen.
    private var clickableListShown: Bool {
        guard let shown = subagentListShown else { return false }
        return rows.first { $0.id == shown }?.subagents.contains { $0.target != nil } == true
    }

    /// Die Maus steht auf der Liste neben der Insel: Insel und Liste bleiben so lange offen.
    private var listHeld = false

    /// Die Maus ist auf die Liste neben der Insel gekommen (`true`) oder hat sie verlassen.
    func holdList(_ held: Bool) {
        guard subagentListShown != nil || listHeld else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(collapseNow), object: nil)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(leaveList), object: nil)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settleHover), object: nil)
        aimAnchor = nil
        aiming = false
        listHeld = held
        if !held { perform(#selector(leaveList), with: nil, afterDelay: Self.listGrace) }
    }

    /// Die Maus hat Insel und Liste verlassen: Liste schließen, Insel zuklappen.
    @objc private func leaveList() {
        guard !listHeld else { return }
        hovered = nil
        collapseNow()
    }

    override func mouseMoved(with event: NSEvent) {
        guard !ignoresHover else { return }
        mouseMoved(to: convert(event.locationInWindow, from: nil))
    }

    private func mouseMoved(to p: NSPoint) {
        guard expanded else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(collapseNow), object: nil)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(leaveList), object: nil)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settleHover), object: nil)
        listHeld = false
        lastMouse = p
        setHoveredButton(footerButtons().first { $0.rect.insetBy(dx: -3, dy: -3).contains(p) }?.button.id)
        let heading = headingToList(p)
        if heading { list.left() } else { list.moved(to: p) }
        let target = rowRects().firstIndex { $0.contains(p) }
        if heading, target != hovered {
            // Unterwegs zur Liste daneben, über den Rand der Insel oder schräg über andere Zeilen: Die Liste bleibt
            // stehen. Bleibt die Maus unterwegs stehen, gilt nach kurzer Zeit wieder die Zeile unter ihr.
            perform(#selector(settleHover), with: nil, afterDelay: Self.listGrace)
            return
        }
        hovered = target
    }

    /// Ob die Maus gerade auf die anklickbare Liste neben der Insel zuläuft (siehe `ListAim`).
    private func headingToList(_ p: NSPoint) -> Bool {
        guard let window else { return false }
        let point = window.convertPoint(toScreen: convert(p, to: nil))
        guard clickableListShown, let listFrame, let anchor = aimAnchor else {
            aimAnchor = point
            aiming = false
            return false
        }
        let heading = ListAim.isHeading(from: anchor, to: point, list: listFrame)
        // Sehr kurze Wege können Zittern sein: Das letzte Urteil gilt weiter.
        guard hypot(point.x - anchor.x, point.y - anchor.y) >= ListAim.step else { return aiming || heading }
        aimAnchor = point
        aiming = heading
        return heading
    }

    /// Die Maus ist auf dem Weg zur Liste stehen geblieben: Es gilt wieder die Zeile unter der Maus.
    @objc private func settleHover() {
        guard expanded, !listHeld else { return }
        aiming = false
        hovered = rowRects().firstIndex { $0.contains(lastMouse) }
    }

    /// Nach einer halben Sekunde über einem Knopf erscheint seine Erklärung. Verlässt die Maus den Knopf, verschwindet sie.
    private func setHoveredButton(_ id: String?) {
        guard id != hoveredButton else { return }
        hoveredButton = id
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showHint), object: nil)
        if id == nil {
            hintButton = nil
        } else if hintButton != nil {
            // Von Knopf zu Knopf ohne Wartezeit.
            hintButton = id
        } else {
            perform(#selector(showHint), with: nil, afterDelay: 0.5)
        }
    }

    @objc private func showHint() {
        hintButton = hoveredButton
    }

    @objc private func showSubagentsNow() {
        guard expanded, let i = hovered, i < rows.count, !rows[i].subagents.isEmpty, let window else {
            hideSubagents()
            return
        }
        subagentListShown = rows[i].id
        onSubagents?((rows[i], window.convertToScreen(convert(rowRects()[i], to: nil)), window.frame))
    }

    private func hideSubagents() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(showSubagentsNow), object: nil)
        guard subagentListShown != nil else { return }
        subagentListShown = nil
        onSubagents?(nil)
        // Verschwindet die Liste unter der Maus, gilt die Maus als gegangen.
        if listHeld {
            listHeld = false
            perform(#selector(leaveList), with: nil, afterDelay: Self.listGrace)
        }
    }

    override func mouseDown(with event: NSEvent) {
        drag = nil
        dragCancelled = false
        let p = convert(event.locationInWindow, from: nil)
        pressedHint = expanded ? list.hintTarget(at: p) : nil
        pressedRow = pressedHint == nil ? row(at: p)?.id : nil
        pressedBubble = bubbleTarget(at: p)?.id
        guard expanded, pressedHint == nil else { return }
        if let i = list.item(at: p) { drag = RowDrag(index: i, startY: p.y) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = drag, expanded else { return }
        d.offset = convert(event.locationInWindow, from: nil).y - d.startY
        if !d.active, abs(d.offset) < 4 { return }
        d.active = true
        drag = d
        hovered = nil
        list.left()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(collapseNow), object: nil)
        // Nur die Bilder der Zeilen werden verschoben, gezeichnet wird dabei nichts.
        list.arrange(drag)
    }

    /// Die Sitzung, zu der ein Klick auf die Blase "ready" springt: die erste fertige, markierte.
    private func bubbleTarget(at p: NSPoint) -> Row? {
        guard let bubble = bubbleRect, bubble.insetBy(dx: -4, dy: -4).contains(p) else { return nil }
        return readyRows.first
    }

    private func row(at p: NSPoint) -> Row? {
        if expanded {
            guard let i = rowRects().firstIndex(where: { $0.contains(p) }) else { return nil }
            return rows[i]
        }
        guard !quiet, p.x <= restIslandWidth else { return nil }
        for (i, c) in restDotCenters().enumerated() where i < rows.count && abs(c.x - p.x) <= 11 {
            return rows[i]
        }
        return nil
    }

    /// Was ein Rechtsklick an dieser Stelle bewirkt.
    func rightClickTarget(at p: NSPoint) -> RightClickTarget {
        if expanded, let i = rowRects().firstIndex(where: { $0.contains(p) }) {
            return p.x >= rowRects()[i].maxX - RightClickTarget.statusZone ? .close(rows[i].id) : .mark(rows[i].id)
        }
        if let row = row(at: p) { return .mark(row.id) }
        guard expanded, let button = footerButtons().first(where: { $0.rect.insetBy(dx: -3, dy: -3).contains(p) })?.button else { return .menu }
        switch button.id {
        case FooterButton.quietID: return .quiet
        case FooterButton.focusID: return .focus
        default: return .menu
        }
    }

    /// Rechtsklick auf Punkt oder Titel schaltet die lila Markierung weiter, auf dem Statustext bietet er
    /// "Schließen" an, daneben öffnet er das allgemeine Menü.
    override func rightMouseDown(with event: NSEvent) {
        switch rightClickTarget(at: convert(event.locationInWindow, from: nil)) {
        case .mark(let id):
            onMark?(id)
        case .close(let id):
            NSMenu.popUpContextMenu(statusMenu(for: id), with: event, for: self)
        case .quiet:
            NSMenu.popUpContextMenu(quietMenu(), with: event, for: self)
        case .focus:
            NSMenu.popUpContextMenu(focusMenu(), with: event, for: self)
        case .menu:
            super.rightMouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let pressed = pressedRow, hint = pressedHint
        (pressedRow, pressedHint) = (nil, nil)
        defer { pressedBubble = nil }
        if dragCancelled {
            dragCancelled = false
            if !bounds.contains(p) { perform(#selector(collapseNow), with: nil, afterDelay: 0.3) }
            return
        }
        if let d = drag {
            drag = nil
            if d.active {
                // Losgelassen nach dem Ziehen: Reihenfolge ändern, kein Sprung.
                if let move = list.drop(d) { onMove?(move.id, move.target) }
                syncSubviews()
                if !bounds.contains(p) { perform(#selector(collapseNow), with: nil, afterDelay: 0.3) }
                return
            }
        }
        if let hint {
            // Klick auf den Vorschlag: Die Trennlinie bleibt stehen.
            if list.hintTarget(at: p) == hint { onAddLine?(hint) }
            return
        }
        if expanded, let hit = list.line(at: p) {
            if hit.close { onRemoveLine?(hit.line.id) } else if event.clickCount == 2 { onRenameLine?(hit.line) }
            return
        }
        if let target = bubbleTarget(at: p) {
            // Hat die Blase seit dem Drücken das Ziel gewechselt, ist das kein Klick.
            if target.id == pressedBubble { onJump?(target) }
            return
        }
        if expanded {
            for item in footerButtons() where item.rect.insetBy(dx: -3, dy: -3).contains(p) {
                if item.button == .settings {
                    onSettings?()
                } else {
                    onButton?(item.button.id)
                }
                return
            }
        }
        if let row = row(at: p), row.id == pressed {
            // Klick auf den Vorschlag "close" schließt den Punkt, statt zur Sitzung zu springen.
            if expanded, row.suggestClose, let i = rows.firstIndex(of: row),
               Draw.closeBubbleRect(in: rowRects()[i]).insetBy(dx: -5, dy: -6).contains(p) {
                onDismiss?(row.id)
            } else if expanded, row.renamable, let i = rows.firstIndex(of: row), Row.nameRect(in: rowRects()[i]).contains(p) {
                clicks.click(count: event.clickCount, single: { [weak self] in self?.onJump?(row) }, double: { onRename?(row) })
            } else {
                onJump?(row)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if !rows.isEmpty {
            // Der Rechtsklick auf eine Sitzung gehört der Markierung, deshalb steht das Entfernen hier als Liste.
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
        let settings = NSMenuItem(title: L("Settings …", "Einstellungen …"), action: #selector(settingsClicked), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: L("Quit AgentenDots", "AgentenDots beenden"), action: #selector(quitClicked), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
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

    /// Menü beim Rechtsklick auf das Auge: wie lange und auf welchen Bildschirmen die Insel schwarz bleibt.
    func quietMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: L("Hide the dots for", "Punkte ausblenden für")))
        for minutes in QuietMode.choices {
            let item = NSMenuItem(title: QuietMode.title(minutes: minutes), action: #selector(quietMinutesClicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            item.state = Prefs.shared.quietMinutes == minutes ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Applies to", "Gilt für")))
        for screens in QuietMode.Screens.allCases {
            let item = NSMenuItem(title: screens.title, action: #selector(quietScreensClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = screens.rawValue
            item.state = Prefs.shared.quietScreens == screens ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// Menü beim Rechtsklick auf den Fokus-Knopf: welcher Bildschirm schwarz wird und wann er es nach dem Benutzen wieder wird.
    func focusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: L("Turn black", "Schwarz wird")))
        for screen in FocusMode.Screen.allCases {
            let item = NSMenuItem(title: screen.title, action: #selector(focusScreenClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = screen.rawValue
            item.state = Prefs.shared.focusScreen == screen ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Black again when unused for", "Wieder schwarz ohne Benutzung nach")))
        for seconds in FocusMode.choices {
            let item = NSMenuItem(title: FocusMode.title(pause: seconds), action: #selector(focusPauseClicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            item.state = Prefs.shared.focusPause == seconds ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func focusScreenClicked(_ sender: NSMenuItem) {
        guard let screen = (sender.representedObject as? String).flatMap(FocusMode.Screen.init) else { return }
        Prefs.shared.focusScreen = screen
        onFocusScreen?()
    }

    @objc private func focusPauseClicked(_ sender: NSMenuItem) { Prefs.shared.focusPause = sender.tag }

    @objc private func quietMinutesClicked(_ sender: NSMenuItem) {
        onQuietMinutes?(sender.tag)
    }

    @objc private func quietScreensClicked(_ sender: NSMenuItem) {
        if let screens = (sender.representedObject as? String).flatMap(QuietMode.Screens.init) { onQuietScreens?(screens) }
    }

    @objc private func dismissClicked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onDismiss?(id) }
    }
    @objc private func hideClicked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onHide?(id) }
    }

    @objc private func settingsClicked() {
        onSettings?()
    }

    @objc private func quitClicked() {
        onQuit?()
    }

    @objc private func expandNow() {
        guard !expanded else { return }
        expanded = true
        needsDisplay = true
        relayout()
        onExpandedChange?(true)
    }

    @objc private func collapseNow() {
        guard expanded, drag?.active != true, !editHeld else { return }
        expanded = false
        hovered = nil
        hideSubagents()
        needsDisplay = true
        relayout()
        onExpandedChange?(false)
    }

    /// Platz des Namens dieser Zeile auf dem Bildschirm, zum Bearbeiten.
    func nameFrame(of id: String) -> NSRect? {
        guard expanded, let window, let i = rows.firstIndex(where: { $0.id == id && $0.renamable }) else { return nil }
        return window.convertToScreen(convert(Row.nameRect(in: rowRects()[i]).insetBy(dx: 0, dy: 5), to: nil))
    }

    /// Platz für den Namen dieser Trennlinie auf dem Bildschirm, zum Bearbeiten.
    func lineNameFrame(of id: String) -> NSRect? {
        guard expanded, let window, let frame = list.nameFrame(of: id) else { return nil }
        return window.convertToScreen(convert(frame, to: nil))
    }

    /// Der Name wird bearbeitet (`true`) oder nicht mehr. Danach klappt die Insel zu, wenn die Maus woanders steht.
    func holdForEditing(_ held: Bool) {
        editHeld = held
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(collapseNow), object: nil)
        if held {
            hideSubagents()
        } else if let window, !window.frame.contains(NSEvent.mouseLocation) {
            perform(#selector(collapseNow), with: nil, afterDelay: 0.6)
        }
    }

    /// Die Insel wird abgebaut (Bildschirm gewechselt oder ausgeschaltet): alles Ausstehende absagen.
    func shutDown() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        clicks.cancel()
        list.left()
        onLayout = nil
        onExpandedChange = nil
        hideSubagents()
        onSubagents = nil
    }

    private func relayout() {
        // In Ruhe zeichnet die Fläche die Punkte selbst. Aufgeklappt übernehmen das die Zeilen.
        if !expanded { needsDisplay = true }
        expandedFloor = expanded ? max(expandedFloor, expandedHeight) : 0
        onLayout?()
        syncSubviews()
    }

    // MARK: Prüfhilfen

    /// Nur für Prüfungen: Die Maus verlässt die Insel.
    func leaveForTesting() {
        mouseLeft()
    }

    /// Für Bildschirmfotos: zeigt die Liste der Subagenten der ersten Zeile, die welche hat.
    func showSubagentsForTesting() {
        guard expanded, let i = rows.firstIndex(where: { !$0.subagents.isEmpty }) else { return }
        hovered = i
        showSubagentsNow()
    }

    /// Nur für Prüfungen: Die Maus wandert in der Insel. Start ist die Zeile mit der offenen Liste, 40 Punkte vor
    /// ihrem rechten Ende, auf halber Höhe. Jeder Schritt ist ein Versatz dazu (x nach rechts, y nach unten).
    func travelForTesting(_ offsets: [(x: CGFloat, y: CGFloat)]) {
        guard let i = rows.firstIndex(where: { $0.id == subagentListShown }) else { return }
        let row = rowRects()[i]
        for o in offsets { mouseMoved(to: NSPoint(x: row.maxX - 40 + o.x, y: row.midY + o.y)) }
    }

    /// Nur für Prüfungen: ein Klick in die Zeile, ohne `x` auf den Namen.
    func clickNameForTesting(id: String, clickCount: Int, x: CGFloat?) {
        guard let window, let i = rows.firstIndex(where: { $0.id == id }) else { return }
        let r = rowRects()[i], p = convert(NSPoint(x: r.minX + (x ?? 60), y: r.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1) else { return }
            if type == .leftMouseDown { mouseDown(with: event) } else { mouseUp(with: event) }
        }
    }

    /// Nur für Prüfungen: Zeilen und Trennlinien der offenen Liste.
    var listForTesting: LineList { list }

    /// Nur für Prüfungen: klappt die Insel ohne Maus auf.
    func showExpandedForTesting() {
        expandNow()
    }

    /// Nur für Prüfungen: klappt die Insel ohne Maus zu.
    func showCollapsedForTesting() {
        collapseNow()
    }

    /// Nur für Prüfungen: spielt mit künstlichen Mausereignissen ein Ziehen und einen Klick durch
    /// und meldet, ob Reihenfolge und Sprung stimmen. Es wird dabei nicht wirklich gesprungen.
    func dragSelfTest() -> [String] {
        expandNow()
        guard rows.count >= 3, let window else { return ["FEHLER zu wenige Zeilen für den Selbsttest"] }
        var report: [String] = []
        // 0. Subagenten: Über einer Zeile mit Subagenten erscheint ihre Liste, beim Verlassen verschwindet sie.
        if let i = rows.firstIndex(where: { !$0.subagents.isEmpty }) {
            let realSubagents = onSubagents
            var shown: [Int?] = []
            onSubagents = { shown.append($0?.row.subagents.count) }
            hovered = i
            showSubagentsNow()
            hovered = nil
            onSubagents = realSubagents
            report.append((shown == [rows[i].subagents.count, nil] ? "ok    " : "FEHLER ")
                + "Liste der Subagenten erscheint beim Verweilen (\(rows[i].subagents.map(\.name).joined(separator: ", "))) und verschwindet wieder")
        } else {
            report.append("FEHLER keine Sitzung mit Subagenten für den Selbsttest")
        }
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func center(_ i: Int) -> NSPoint { let r = rowRects()[i]; return NSPoint(x: r.midX, y: r.midY) }
        let realJump = onJump
        var jumped: [String] = []
        onJump = { jumped.append($0.id) }
        defer { onJump = realJump }
        // Ein Klick auf den Namen wartet kurz, ob ein zweiter folgt. In dieser Zeit kann die Insel zuklappen, weil die
        // künstliche Maus sie beim Ziehen verlassen hat.
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(TitleClicks.delay + 0.1))
            expandNow()
        }

        // 1. Erste Zeile auf die dritte Stelle ziehen.
        let before = rows.map(\.id)
        mouseDown(with: event(.leftMouseDown, center(0)))
        mouseDragged(with: event(.leftMouseDragged, center(1)))
        mouseDragged(with: event(.leftMouseDragged, center(2)))
        let liftedWhileDragging = list.rowViews.first?.lifted == true
        mouseUp(with: event(.leftMouseUp, center(2)))
        var expected = before
        expected.insert(expected.remove(at: 0), at: 2)
        report.append((rows.map(\.id) == expected ? "ok    " : "FEHLER ") + "Ziehen von Zeile 1 auf Zeile 3 ändert die Reihenfolge")
        report.append((jumped.isEmpty ? "ok    " : "FEHLER ") + "Ziehen löst keinen Sprung aus")
        report.append((liftedWhileDragging && list.rowViews.allSatisfy { !$0.lifted } ? "ok    " : "FEHLER ")
            + "gezogene Zeile ist währenddessen angehoben und danach wieder eingereiht")
        let inPlace = zip(list.rowViews, rowRects()).allSatisfy { $0.frame == $1 } && zip(list.rowViews, rows).allSatisfy { $0.row == $1 }
        report.append((inPlace ? "ok    " : "FEHLER ") + "nach dem Loslassen steht jede Zeile an ihrem Platz")

        // 2. Letzte Zeile ganz nach oben ziehen, über den Rand hinaus.
        let last = rows.count - 1
        let lastID = rows[last].id
        mouseDown(with: event(.leftMouseDown, center(last)))
        mouseDragged(with: event(.leftMouseDragged, NSPoint(x: center(0).x, y: -200)))
        mouseUp(with: event(.leftMouseUp, NSPoint(x: center(0).x, y: -200)))
        report.append((rows.first?.id == lastID ? "ok    " : "FEHLER ") + "Ziehen über den oberen Rand landet auf Platz 1")

        // 3. Klick mit zwei Punkten Zittern bleibt ein Klick.
        let orderBeforeClick = rows.map(\.id)
        let target = rows[1].id
        mouseDown(with: event(.leftMouseDown, center(1)))
        mouseDragged(with: event(.leftMouseDragged, NSPoint(x: center(1).x + 1, y: center(1).y + 2)))
        mouseUp(with: event(.leftMouseUp, NSPoint(x: center(1).x + 1, y: center(1).y + 2)))
        settle()
        report.append((jumped == [target] ? "ok    " : "FEHLER ") + "Klick springt weiterhin zur angeklickten Sitzung")
        report.append((rows.map(\.id) == orderBeforeClick ? "ok    " : "FEHLER ") + "Klick ändert die Reihenfolge nicht")

        // 3b. Verschwindet während des Ziehens eine Sitzung, ist das Loslassen kein Klick auf die Zeile darunter.
        jumped.removeAll()
        let allRows = rows
        mouseDown(with: event(.leftMouseDown, center(0)))
        mouseDragged(with: event(.leftMouseDragged, center(1)))
        rows = Array(allRows.dropLast())
        mouseUp(with: event(.leftMouseUp, center(1)))
        // Rückt zwischen Drücken und Loslassen eine andere Sitzung unter die Maus, gilt der Klick ebenfalls nicht.
        mouseDown(with: event(.leftMouseDown, center(0)))
        rows = Array(allRows.dropFirst())
        mouseUp(with: event(.leftMouseUp, center(0)))
        rows = allRows
        settle()
        report.append((jumped.isEmpty ? "ok    " : "FEHLER ") + "Ändert sich die Liste beim Ziehen oder Klicken, springt nichts zur falschen Sitzung")

        // 4. Jeder Knopf der Fußzeile meldet sich mit seinem eigenen Namen, ohne zu einer Sitzung zu springen.
        let realButton = onButton, realSettings = onSettings
        var pressed: [String] = []
        onButton = { pressed.append($0) }
        onSettings = { pressed.append("settings") }
        defer { onButton = realButton; onSettings = realSettings }
        jumped.removeAll()
        for item in footerButtons() {
            let p = NSPoint(x: item.rect.midX, y: item.rect.midY)
            mouseDown(with: event(.leftMouseDown, p))
            mouseUp(with: event(.leftMouseUp, p))
        }
        let expectedButtons = (extraButtons + [.settings]).map(\.id)
        report.append((pressed == expectedButtons && jumped.isEmpty ? "ok    " : "FEHLER ")
            + "Knöpfe der Fußzeile reagieren einzeln (\(expectedButtons.joined(separator: ", ")))")

        // 4b. Rechtsklick: auf dem Statustext "Schließen", auf Punkt und Titel die Markierung, daneben das Menü.
        let firstRect = rowRects()[0]
        let zones = rightClickTarget(at: NSPoint(x: firstRect.maxX - 30, y: firstRect.midY)) == .close(rows[0].id)
            && rightClickTarget(at: NSPoint(x: firstRect.minX + 18, y: firstRect.midY)) == .mark(rows[0].id)
            && rightClickTarget(at: NSPoint(x: firstRect.minX + 120, y: firstRect.midY)) == .mark(rows[0].id)
            && rightClickTarget(at: NSPoint(x: 30, y: 6)) == .menu
        report.append((zones ? "ok    " : "FEHLER ") + "Rechtsklick: Statustext bietet Schließen an, Punkt und Titel markieren, daneben das Menü")

        if let eye = footerButtons().first(where: { $0.button.id == FooterButton.quietID }) {
            let hits = footerButtons().filter { rightClickTarget(at: NSPoint(x: $0.rect.midX, y: $0.rect.midY)) == .quiet }.map(\.button.id)
            report.append((hits == [eye.button.id] ? "ok    " : "FEHLER ") + "Rechtsklick auf das Auge öffnet dessen Menü, auf den anderen Knöpfen nicht")
        }
        if footerButtons().contains(where: { $0.button.id == FooterButton.focusID }) {
            let hits = footerButtons().filter { rightClickTarget(at: NSPoint(x: $0.rect.midX, y: $0.rect.midY)) == .focus }.map(\.button.id)
            report.append((hits == [FooterButton.focusID] ? "ok    " : "FEHLER ") + "Rechtsklick auf den Fokus-Knopf öffnet dessen Menü, auf den anderen Knöpfen nicht")
        }

        // 4c. Erklärung beim Verweilen über einem Knopf: erscheint in der Fußzeile und verschwindet wieder.
        let summaryText = footer.left?.text
        if let item = footerButtons().first {
            mouseMoved(with: event(.mouseMoved, NSPoint(x: item.rect.midX, y: item.rect.midY)))
            showHint()
            let shown = footer.left?.text == item.button.help && footer.right == nil
            mouseMoved(with: event(.mouseMoved, center(0)))
            report.append((shown && footer.left?.text == summaryText ? "ok    " : "FEHLER ")
                + "Erklärung zum Knopf erscheint beim Verweilen (\"\(item.button.help)\") und verschwindet wieder")
        }

        // 4d. Tooltips der Knöpfe: Besitzer ist die Insel selbst (ein eigens erzeugter Text als Besitzer wird
        //     von macOS nicht festgehalten und führte zum Absturz). Jeder Knopf liefert seinen eigenen Text.
        let tips = footerButtons().map { toolTipText(at: NSPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        let tipsOK = tips == footerButtons().map(\.button.help) && toolTipRects == footerButtons().map(\.rect)
            && toolTipText(at: center(0)).isEmpty
            && view(self, stringForToolTip: 0, point: NSPoint(x: footerButtons()[0].rect.midX, y: footerButtons()[0].rect.midY), userData: nil) == tips[0]
        report.append((tipsOK ? "ok    " : "FEHLER ") + "Tooltips der Knöpfe kommen von der Insel selbst (\(tips.count) Knöpfe)")
        collapseNow()
        let tipsGone = toolTipRects.isEmpty && toolTipText(at: .zero).isEmpty
        expandNow()
        report.append((tipsGone && toolTipRects.count == footerButtons().count ? "ok    " : "FEHLER ")
            + "Zugeklappt sind keine Tooltips angemeldet, aufgeklappt wieder alle")

        // 5. Lila Markierung: Rechtsklick schaltet aus → ein Ring → zwei Ringe → aus.
        func rightClick(_ i: Int) { rightMouseDown(with: event(.rightMouseDown, center(i))) }
        guard let doneIndex = rows.firstIndex(where: { $0.status == .done }) else {
            report.append("FEHLER keine fertige Sitzung für den Markierungstest")
            return report
        }
        let doneID = rows[doneIndex].id
        func markOf(_ id: String) -> Int { rows.first { $0.id == id }?.mark ?? 0 }
        // Ausgangszustand herstellen, falls von einem früheren Lauf noch eine Markierung steht.
        for _ in 0..<3 where markOf(doneID) != 0 { rightClick(doneIndex) }
        var levels: [Int] = []
        for _ in 0..<3 {
            rightClick(doneIndex)
            levels.append(rows.first { $0.id == doneID }?.mark ?? -1)
        }
        report.append((levels == [1, 2, 0] ? "ok    " : "FEHLER ") + "Rechtsklick schaltet die Markierung weiter (\(levels))")

        // 6. Markiert und fertig: In Ruhe erscheint die Blase, ein Klick darauf springt zur Sitzung.
        rightClick(doneIndex)
        let readyBefore = rows.first { $0.id == doneID }?.ready == true
        collapseNow()
        jumped.removeAll()
        if let bubble = bubbleRect {
            let p = NSPoint(x: bubble.midX, y: bubble.midY)
            mouseDown(with: event(.leftMouseDown, p))
            mouseUp(with: event(.leftMouseUp, p))
        }
        report.append((readyBefore && jumped == [doneID] ? "ok    " : "FEHLER ") + "Blase \"ready\" erscheint und springt beim Klick zur Sitzung")
        // Aufräumen: Markierung wieder entfernen.
        expandNow()
        if let i = rows.firstIndex(where: { $0.id == doneID }) {
            for _ in 0..<3 where markOf(doneID) != 0 { rightClick(i) }
        }
        return report
    }

    /// Nur für Prüfungen: zeigt die erste Zeile so, als würde sie gerade nach unten gezogen.
    func showDragForTesting() {
        expandNow()
        guard rows.count > 1 else { return }
        drag = RowDrag(index: 0, startY: 0, offset: (Self.rowHeight + Self.rowGap) * 1.4, active: true)
        syncSubviews()
    }
}

extension IslandView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        toolTipText(at: point)
    }
}

/// Verwaltet je Bildschirm eine Insel.
@MainActor
final class IslandController {
    private struct Entry {
        let panel: IslandPanel
        let view: IslandView
        let screen: NSScreen
    }

    private var entries: [Entry] = []
    var onJump: ((Row) -> Void)?
    var onMove: ((String, Int) -> Void)?
    var onSettings: ((NSRect) -> Void)?
    var onButton: ((String) -> Void)?
    var onDismiss: ((String) -> Void)?
    /// Rechtsklick auf den Statustext, "Ausblenden": Zeile kommt in die Ausblendliste.
    var onHide: ((String) -> Void)?
    var onQuit: (() -> Void)?
    var onMark: ((String) -> Void)?
    /// Doppelklick auf den Namen einer Zeile. Dazu die Insel, in der er steht.
    var onRename: ((Row, IslandView) -> Void)?
    /// Trennlinien: neue über dieser Zeile, Namen bearbeiten (dazu die Insel), entfernen.
    var onAddLine: ((String, IslandView) -> Void)?
    var onRenameLine: ((Row.Line, IslandView) -> Void)?
    var onRemoveLine: ((String) -> Void)?
    var onQuietMinutes: ((Int) -> Void)?
    var onQuietScreens: ((QuietMode.Screens) -> Void)?
    /// Im Menü des Fokus-Knopfs wurde ein anderer Bildschirm gewählt.
    var onFocusScreen: (() -> Void)?
    var onSubagents: (((row: Row, rowFrame: NSRect, islandFrame: NSRect)?) -> Void)?
    /// Ob gerade irgendeine Insel aufgeklappt ist.
    var onExpandedChange: ((Bool) -> Void)?

    var enabled = true {
        didSet { if enabled != oldValue { rebuild() } }
    }

    var rows: [Row] = [] {
        didSet { for e in entries { e.view.rows = rows } }
    }

    var readouts = "" {
        didSet { for e in entries { e.view.readouts = readouts } }
    }

    var extraButtons: [FooterButton] = [] {
        didSet { for e in entries { e.view.extraButtons = extraButtons } }
    }

    /// Ob die zugeklappten Inseln schwarz bleiben, und für welche Bildschirme das gilt.
    var quiet = (active: false, screens: QuietMode.Screens.main) {
        didSet { for e in entries { e.view.quiet = isQuiet(on: e.screen) } }
    }

    /// Hauptbildschirm ist der in den Systemeinstellungen gewählte: macOS führt ihn immer an erster Stelle.
    private func isQuiet(on screen: NSScreen) -> Bool {
        quiet.active && quiet.screens.covers(isMainScreen: screen == NSScreen.screens.first)
    }

    var anyExpanded: Bool { entries.contains { $0.view.expanded } }

    /// Baut die Inseln neu auf, zum Beispiel wenn ein Monitor an- oder abgesteckt wird.
    func rebuild() {
        // War eine Insel offen, verschwinden mit ihr auch die Liste daneben und der Takt der Systemwerte.
        let wasExpanded = anyExpanded
        for e in entries {
            e.view.shutDown()
            e.panel.orderOut(nil)
        }
        entries.removeAll()
        if wasExpanded { onExpandedChange?(false) }
        guard enabled else { return }
        for screen in NSScreen.screens {
            let panel = IslandPanel()
            let view = IslandView(frame: .zero)
            view.geometry = ScreenGeometry.of(screen)
            view.extraButtons = extraButtons
            view.readouts = readouts
            view.quiet = isQuiet(on: screen)
            view.rows = rows
            view.onJump = { [weak self] in self?.onJump?($0) }
            view.onMove = { [weak self] in self?.onMove?($0, $1) }
            view.onSettings = { [weak self, weak view] in
                guard let self, let view else { return }
                self.onSettings?(self.expandedFrame(of: view, on: screen))
            }
            view.onButton = { [weak self] in self?.onButton?($0) }
            view.onDismiss = { [weak self] in self?.onDismiss?($0) }
            view.onHide = { [weak self] in self?.onHide?($0) }
            view.onQuit = { [weak self] in self?.onQuit?() }
            view.onMark = { [weak self] in self?.onMark?($0) }
            view.onRename = { [weak self, weak view] in if let view { self?.onRename?($0, view) } }
            view.onAddLine = { [weak self, weak view] in if let view { self?.onAddLine?($0, view) } }
            view.onRenameLine = { [weak self, weak view] in if let view { self?.onRenameLine?($0, view) } }
            view.onRemoveLine = { [weak self] in self?.onRemoveLine?($0) }
            view.onQuietMinutes = { [weak self] in self?.onQuietMinutes?($0) }
            view.onQuietScreens = { [weak self] in self?.onQuietScreens?($0) }
            view.onFocusScreen = { [weak self] in self?.onFocusScreen?() }
            view.onSubagents = { [weak self] in self?.onSubagents?($0) }
            view.onExpandedChange = { [weak self] _ in
                guard let self else { return }
                self.onExpandedChange?(self.anyExpanded)
            }
            panel.contentView = view
            // Nur für Prüfungen: Die Insel der Testfassung liegt genau über der echten. Fährt der Nutzer mit der Maus
            // über seine Insel, klappt sonst auch die Testfassung auf und verfälscht Messungen im zugeklappten Zustand.
            if CommandLine.arguments.contains("--ohne-maus") {
                panel.ignoresMouseEvents = true
                view.ignoresHover = true
            }
            if Hidden.on {
                panel.alphaValue = 0
                panel.ignoresMouseEvents = true
            }
            view.onLayout = { [weak self, weak panel, weak view] in
                guard let self, let panel, let view else { return }
                self.layout(panel: panel, view: view, screen: screen)
            }
            entries.append(Entry(panel: panel, view: view, screen: screen))
            layout(panel: panel, view: view, screen: screen)
        }
    }

    /// Platz der aufgeklappten Insel auf ihrem Bildschirm, auch wenn sie gerade zugeklappt ist.
    private func expandedFrame(of view: IslandView, on screen: NSScreen) -> NSRect {
        let size = view.expandedSize
        return NSRect(x: round(screen.frame.midX - size.width / 2), y: screen.frame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Platz, unter dem sich die Einstellungen öffnen, wenn sie nicht von einer bestimmten Insel aus
    /// aufgerufen werden: die Insel auf dem Bildschirm mit dem Tastaturfokus. Ohne Insel `nil`.
    var settingsAnchor: NSRect? {
        guard let entry = entries.first(where: { $0.screen == NSScreen.main }) ?? entries.first else { return nil }
        return expandedFrame(of: entry.view, on: entry.screen)
    }

    /// Nur für Prüfungen.
    func collapseAllForTesting() {
        for e in entries { e.view.showCollapsedForTesting() }
    }

    /// Nur für Prüfungen: ein- oder zweimal auf den Namen (oder, mit `x`, auf eine andere Stelle) der Zeile klicken.
    func clickNameForTesting(id: String, count: Int, x: CGFloat? = nil) {
        guard let view = entries.first?.view else { return }
        for n in 1...count { view.clickNameForTesting(id: id, clickCount: n, x: x) }
    }

    /// Nur für Prüfungen: ein Mausdruck in die Kopfzeile der Insel, über die Ereignisse der App wie ein echter.
    func pressHeaderForTesting() {
        guard let panel = entries.first?.panel, let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 30, y: panel.frame.height - 6), modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Nur für Prüfungen: die erste Insel.
    var viewForTesting: IslandView? { entries.first?.view }

    /// Nur für Prüfungen: Plätze aller Inseln, so wie sie gerade auf dem Bildschirm stehen.
    var framesForTesting: [NSRect] { entries.map(\.panel.frame) }

    /// Die Maus steht auf der Liste neben der Insel oder hat sie verlassen.
    func holdList(_ held: Bool) {
        for e in entries { e.view.holdList(held) }
    }

    /// Platz der Liste neben der Insel auf dem Bildschirm, solange sie zu sehen ist.
    var listFrame: NSRect? {
        didSet { for e in entries { e.view.listFrame = listFrame } }
    }

    /// Nur für Prüfungen: Die Maus wandert in der Insel mit der offenen Liste (siehe `IslandView.travelForTesting`).
    func travelForTesting(_ offsets: [(x: CGFloat, y: CGFloat)]) {
        for e in entries { e.view.travelForTesting(offsets) }
    }

    func leaveForTesting() {
        for e in entries { e.view.leaveForTesting() }
    }

    /// Nur für Prüfungen: auf dem schmalsten Bildschirm, denn dort ist neben der Insel am wenigsten Platz.
    func showSubagentsForTesting() {
        entries.min { $0.screen.frame.width < $1.screen.frame.width }?.view.showSubagentsForTesting()
    }

    func expandAllForTesting() {
        for e in entries { e.view.showExpandedForTesting() }
    }

    /// Nur für Prüfungen: die Titel des Menüs, das ein Rechtsklick auf den Statustext dieser Zeile öffnet.
    func statusMenuTitlesForTesting(id: String) -> [String] {
        entries.first?.view.statusMenu(for: id).items.map(\.title) ?? []
    }

    /// Nur für Prüfungen: je Bildschirm, ob die Insel schwarz bleibt, der Hauptbildschirm zuerst.
    var quietForTesting: [Bool] { entries.map(\.view.quiet) }

    /// Nur für Prüfungen: drückt den Augen-Knopf der ersten Insel.
    func pressQuietForTesting() { onButton?(FooterButton.quietID) }

    /// Nur für Prüfungen: das Menü des Augen-Knopfs als Text, der Haken steht als "*" davor.
    func quietMenuForTesting() -> [String] {
        entries.first?.view.quietMenu().items.filter { $0.action != nil }.map { ($0.state == .on ? "*" : "") + $0.title } ?? []
    }

    /// Nur für Prüfungen: wählt im Menü des Augen-Knopfs den Eintrag mit diesem Titel.
    func pickQuietMenuForTesting(title: String) {
        guard let menu = entries.first?.view.quietMenu(), let index = menu.items.firstIndex(where: { $0.title == title }) else { return }
        menu.performActionForItem(at: index)
    }

    /// Nur für Prüfungen: drückt den Fokus-Knopf, zeigt sein Menü als Text, wählt darin einen Eintrag.
    func pressFocusForTesting() { onButton?(FooterButton.focusID) }
    func focusMenuForTesting() -> [String] {
        entries.first?.view.focusMenu().items.filter { $0.action != nil }.map { ($0.state == .on ? "*" : "") + $0.title } ?? []
    }
    func pickFocusMenuForTesting(title: String) {
        guard let menu = entries.first?.view.focusMenu(), let index = menu.items.firstIndex(where: { $0.title == title }) else { return }
        menu.performActionForItem(at: index)
    }
    var levelForTesting: Int { entries.first?.panel.level.rawValue ?? 0 }

    /// Nur für Prüfungen: wählt im Menü des Statustexts den Eintrag mit diesem Titel.
    func pickStatusMenuForTesting(id: String, title: String) {
        guard let menu = entries.first?.view.statusMenu(for: id),
              let index = menu.items.firstIndex(where: { $0.title == title }) else { return }
        menu.performActionForItem(at: index)
    }

    /// Nur für Prüfungen.
    func showDragForTesting() {
        for e in entries { e.view.showDragForTesting() }
    }

    /// Nur für Prüfungen.
    func dragSelfTest() -> [String] {
        entries.first?.view.dragSelfTest() ?? ["FEHLER keine Insel vorhanden"]
    }

    private func layout(panel: IslandPanel, view: IslandView, screen: NSScreen) {
        let size = view.preferredSize
        guard size.width >= 1 else {
            panel.orderOut(nil)
            return
        }
        // Mittig sitzt die Insel selbst. Die Blase "ready" hängt rechts daneben und verschiebt sie nicht.
        let frame = NSRect(x: round(screen.frame.midX - view.centeredWidth / 2), y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)
        // Das Fenster nur anfassen, wenn sich seine Größe wirklich ändert.
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}
