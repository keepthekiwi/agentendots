import AppKit
import AgentenDotsCore

/// Eine Trennlinie in der Liste, auf Wunsch mit Namen. Unter der Maus erscheint rechts das (×) zum Entfernen.
final class LineView: ListPiece {
    var line: Row.Line? {
        didSet { if line != oldValue { needsDisplay = true } }
    }
    var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)

    /// Der Knopf zum Entfernen, in der Spalte des "×" der Zeilen.
    static func closeRect(in rect: NSRect) -> NSRect {
        let slot = Draw.closeBubbleRect(in: rect)
        return NSRect(x: slot.midX - 7.5, y: rect.midY - 7.5, width: 15, height: 15)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let line else { return }
        drawLifted()
        let close = Self.closeRect(in: bounds), showsClose = hovered && !lifted
        let end = showsClose ? close.minX - 8 : bounds.maxX - 12
        let start = bounds.minX + 12
        if line.name.isEmpty {
            stroke(from: start, to: end)
        } else {
            // Der Name steht bündig unter den Namen der Sitzungen, davor ein kurzes Stück Linie.
            let x = bounds.minX + Draw.titleInset
            let width = min(Draw.width(line.name, font: Self.font), end - x - 20)
            stroke(from: start, to: x - 7)
            Draw.text(line.name, in: NSRect(x: x, y: bounds.minY, width: width + 1, height: bounds.height), font: Self.font, color: Theme.textSecondary)
            stroke(from: x + width + 8, to: end)
        }
        if showsClose {
            Draw.roundedFill(close, radius: close.height / 2, color: NSColor(white: 1, alpha: 0.16))
            Draw.text("×", in: close, font: NSFont.systemFont(ofSize: 11, weight: .medium), color: Theme.textPrimary, alignment: .center)
        }
    }

    private func stroke(from: CGFloat, to: CGFloat) {
        guard to > from else { return }
        NSColor(white: 1, alpha: hovered || lifted ? 0.34 : 0.20).setFill()
        NSRect(x: from, y: round(bounds.midY), width: to - from, height: 1).fill()
    }
}

/// Der Vorschlag für eine neue Linie: erscheint, wenn die Maus kurz zwischen zwei Sitzungen stehen bleibt.
final class LineHintView: PieceView {
    static let height: CGFloat = 14

    override func draw(_ dirtyRect: NSRect) {
        let y = round(bounds.midY), plus = NSRect(x: bounds.minX + 18 - 7, y: bounds.midY - 7, width: 14, height: 14)
        Theme.accentLight.withAlphaComponent(0.75).setFill()
        NSRect(x: plus.maxX + 4, y: y, width: bounds.maxX - 12 - plus.maxX - 4, height: 1).fill()
        Draw.roundedFill(plus, radius: 7, color: Theme.accent)
        Draw.text("+", in: plus, font: NSFont.systemFont(ofSize: 11, weight: .semibold), color: .white, alignment: .center)
    }
}

/// Zeilen und Trennlinien einer offenen Liste, für Insel und breites Widget gemeinsam: wo sie stehen, welche unter der
/// Maus liegt, der Vorschlag für eine neue Linie und das Ziehen.
@MainActor
final class LineList: NSObject {
    private unowned let host: NSView
    private let rowHeight: CGFloat
    private let lineHeight: CGFloat
    private let gap: CGFloat

    var rows: [Row] = [] {
        didSet {
            guard rows != oldValue else { return }
            items = rows.flatMap { row in
                (row.line.map { [ListLayout.Item(id: $0.id, height: Double(lineHeight))] } ?? []) + [.init(id: row.id, height: Double(rowHeight))]
            }
            // Kommt oder geht etwas, gilt der Vorschlag nicht mehr: Unter der Maus liegt jetzt womöglich eine andere Zeile.
            if rows.map(\.id) != oldValue.map(\.id) || rows.map(\.line?.id) != oldValue.map(\.line?.id) { left() }
        }
    }
    /// Links oben beginnt die Liste, so breit ist sie.
    var place: () -> (origin: NSPoint, width: CGFloat) = { (.zero, 0) }

    private var items: [ListLayout.Item] = []
    private(set) var rowViews: [RowView] = []
    private(set) var lineViews: [LineView] = []
    private let hint = LineHintView(frame: .zero)

    init(host: NSView, rowHeight: CGFloat, lineHeight: CGFloat, gap: CGFloat) {
        (self.host, self.rowHeight, self.lineHeight, self.gap) = (host, rowHeight, lineHeight, gap)
        super.init()
        hint.isHidden = true
        host.addSubview(hint)
    }

    private var layout: ListLayout { ListLayout(items: items, gap: Double(gap)) }
    var height: CGFloat { CGFloat(layout.height) }
    var ids: [String] { items.map(\.id) }

    /// Rahmen aller Teile, Linien mitgezählt.
    func rects(order: [Int]? = nil) -> [NSRect] {
        let (origin, width) = place()
        return zip(items, layout.tops(order)).map { NSRect(x: origin.x, y: origin.y + CGFloat($1), width: width, height: CGFloat($0.height)) }
    }

    func rowRects() -> [NSRect] { zip(items, rects()).filter { !$0.0.isLine }.map(\.1) }

    func item(at p: NSPoint) -> Int? { rects().firstIndex { $0.contains(p) } }

    /// Die Linie an dieser Stelle und ob die Maus auf ihrem (×) steht.
    func line(at p: NSPoint) -> (line: Row.Line, frame: NSRect, close: Bool)? {
        guard let i = item(at: p), items[i].isLine, let line = rows.lazy.compactMap(\.line).first(where: { $0.id == self.items[i].id }) else { return nil }
        let frame = rects()[i]
        return (line, frame, LineView.closeRect(in: frame).insetBy(dx: -5, dy: -5).contains(p))
    }

    /// Platz für den Namen der Linie, zum Bearbeiten.
    func nameFrame(of id: String) -> NSRect? {
        guard let i = items.firstIndex(where: { $0.id == id && $0.isLine }) else { return nil }
        let frame = rects()[i], x = frame.minX + Draw.titleInset - NameEditor.inset
        return NSRect(x: x, y: frame.minY - 1, width: min(220, LineView.closeRect(in: frame).minX - 8 - x), height: frame.height + 2)
    }

    // MARK: Anzeige

    /// Bringt Zeilen und Linien auf den aktuellen Stand. Gezeichnet wird nur, was sich geändert hat.
    func sync(columns: RowColumns, hovered: Int?, drag: RowDrag?) {
        let lines = rows.compactMap(\.line)
        while rowViews.count < rows.count { rowViews.append(added(RowView(frame: .zero))) }
        while rowViews.count > rows.count { rowViews.removeLast().removeFromSuperview() }
        while lineViews.count < lines.count { lineViews.append(added(LineView(frame: .zero))) }
        while lineViews.count > lines.count { lineViews.removeLast().removeFromSuperview() }
        for (i, v) in rowViews.enumerated() {
            v.isHidden = false
            v.columns = columns
            v.row = rows[i]
            v.hovered = hovered == i
        }
        for (v, line) in zip(lineViews, lines) {
            v.isHidden = false
            v.line = line
        }
        syncHover()
        arrange(drag)
    }

    private func added<V: NSView>(_ view: V) -> V {
        host.addSubview(view, positioned: .below, relativeTo: hint)
        return view
    }

    func hide() {
        for v in rowViews { v.isHidden = true }
        for v in lineViews { v.isHidden = true }
        left()
    }

    /// Während des Ziehens rücken die übrigen Teile zur Seite, das gezogene folgt der Maus. Verschoben werden nur die Bilder.
    func arrange(_ drag: RowDrag?) {
        var rowViews = self.rowViews[...], lineViews = self.lineViews[...]
        let views: [ListPiece?] = items.map { $0.isLine ? lineViews.popFirst() : rowViews.popFirst() }
        let moving = drag.flatMap { $0.active && items.indices.contains($0.index) ? $0 : nil }
        let order = moving.map { layout.order(moving: $0.index, to: layout.target(moving: $0.index, offset: Double($0.offset))) }
        let start = rects()
        for (i, (view, rect)) in zip(views, rects(order: order)).enumerated() {
            view?.lifted = i == moving?.index
            guard i == moving?.index, let offset = moving?.offset, let first = start.first, let last = start.last else {
                view?.frame = rect
                continue
            }
            var floating = start[i]
            floating.origin.y = min(max(floating.minY + offset, first.minY), last.maxY - floating.height)
            view?.frame = floating
        }
    }

    /// Losgelassen: welches Teil wohin rückt. `nil`, wenn es an seinem Platz bleibt.
    func drop(_ drag: RowDrag) -> (id: String, target: Int)? {
        guard items.indices.contains(drag.index) else { return nil }
        let target = layout.target(moving: drag.index, offset: Double(drag.offset))
        return target == drag.index ? nil : (items[drag.index].id, target)
    }

    // MARK: Maus

    /// So lange muss die Maus zwischen zwei Sitzungen stehen, bis der Vorschlag erscheint.
    static let hintDelay = 0.6
    /// So weit reicht der Bereich "zwischen zwei Sitzungen" nach oben und unten.
    private static let reach: CGFloat = 4.5

    private var hoveredLine: String? { didSet { if hoveredLine != oldValue { syncHover() } } }
    /// Zeile, über der die Maus gerade wartet, und Zeile, über der der Vorschlag schon steht.
    private var candidate: String?
    private(set) var hintRow: String? { didSet { if hintRow != oldValue { syncHover() } } }

    /// Zeile, über deren oberer Kante die Maus steht, sofern dort noch keine Linie ist.
    private func gapRow(at p: NSPoint) -> String? {
        guard Prefs.shared.showLines else { return nil }
        return zip(rows, rowRects()).first { row, r in
            row.line == nil && p.x >= r.minX && p.x <= r.maxX && abs(p.y - (r.minY - gap / 2)) <= Self.reach
        }?.0.id
    }

    func moved(to p: NSPoint) {
        hoveredLine = line(at: p)?.line.id
        let new = gapRow(at: p)
        guard new != candidate else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        candidate = new
        hintRow = nil
        if new != nil { perform(#selector(showHint), with: nil, afterDelay: Self.hintDelay) }
    }

    /// Die Maus ist weg, zieht etwas oder drückt woanders: kein Vorschlag, kein (×).
    func left() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        (candidate, hintRow, hoveredLine) = (nil, nil, nil)
    }

    @objc func showHint() { hintRow = candidate }

    /// Die Zeile, über die ein Klick an dieser Stelle eine Linie setzt: nur, solange der Vorschlag dort zu sehen ist.
    func hintTarget(at p: NSPoint) -> String? {
        guard let hintRow, gapRow(at: p) == hintRow else { return nil }
        return hintRow
    }

    private func syncHover() {
        for v in lineViews { v.hovered = v.line?.id == hoveredLine }
        guard let i = rows.firstIndex(where: { $0.id == hintRow }) else {
            hint.isHidden = true
            return
        }
        let r = rowRects()[i]
        hint.frame = NSRect(x: r.minX, y: round(r.minY - gap / 2 - LineHintView.height / 2), width: r.width, height: LineHintView.height)
        hint.isHidden = false
    }
}
