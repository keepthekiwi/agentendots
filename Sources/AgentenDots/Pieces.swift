import AppKit
import AgentenDotsCore

extension NSView {
    /// Blendet die nächste Änderung des Inhalts weich über, statt hart umzuspringen.
    /// Das übernimmt die Grafikschicht von macOS; die App zeichnet dafür nur einmal.
    func fadeNextChange(duration: CFTimeInterval = 0.8) {
        guard let layer else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = duration
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(transition, forKey: "weicherWechsel")
    }
}

/// Kleine Teilansicht mit eigenem Bildspeicher.
///
/// Hintergrund: macOS hebt bei jedem Neuzeichnen das vorige Bild noch einige Sekunden auf.
/// Zeichnet man bei jeder Änderung die ganze Liste neu, sammeln sich so viele große Bilder an.
/// Deshalb besteht die Liste aus kleinen Teilen. Ändert sich eine Zeile, wird nur sie neu gezeichnet;
/// beim Verschieben einer Zeile wird gar nicht gezeichnet, sondern nur ihr Bild bewegt.
class PieceView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { true }

    /// Ändert sich die Größe, wird das Teil vollständig neu gezeichnet. Sonst bliebe der alte Inhalt
    /// an seiner alten Stelle stehen und nur der neu hinzugekommene Streifen würde gezeichnet.
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    /// Mausereignisse gehen an die umgebende Ansicht.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Ein Teil der Liste, das sich ziehen lässt: Zeile oder Trennlinie.
class ListPiece: PieceView {
    /// Wird gerade gezogen: angehoben dargestellt und über den anderen.
    var lifted = false {
        didSet {
            guard lifted != oldValue else { return }
            layer?.zPosition = lifted ? 1 : 0
            needsDisplay = true
        }
    }

    func drawLifted() {
        guard lifted else { return }
        Draw.roundedFill(bounds, radius: 10, color: Theme.raised)
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        outline.lineWidth = 1
        Theme.border.setStroke()
        outline.stroke()
    }
}

/// Eine Sitzungszeile.
final class RowView: ListPiece {
    var row: Row? {
        didSet {
            guard row != oldValue else { return }
            // Wechselt dieselbe Sitzung ihren Zustand, geht die Farbe weich über.
            if let old = oldValue, let new = row, old.id == new.id, old.status != new.status { fadeNextChange() }
            needsDisplay = true
        }
    }
    var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    /// Gemeinsame Spaltenbreiten der Liste, in der die Zeile steht.
    var columns: RowColumns? {
        didSet { if columns != oldValue { needsDisplay = true } }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        drawLifted()
        Draw.sessionRow(row, in: bounds, hovered: hovered && !lifted, columns: columns)
    }
}

/// Eine Textzeile mit linkem und rechtem Teil, zum Beispiel "Agenten" und "5 aktiv".
final class TextStripView: PieceView {
    struct Part: Equatable {
        var text: String
        var size: CGFloat = 12
        var weight: NSFont.Weight = .regular
        var color: NSColor
    }

    var left: Part? {
        didSet { if left != oldValue { needsDisplay = true } }
    }
    var right: Part? {
        didSet { if right != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        var leftWidth = bounds.width
        if let right, !right.text.isEmpty {
            let font = Theme.font(right.size, right.weight)
            Draw.text(right.text, in: bounds, font: font, color: right.color, alignment: .right)
            leftWidth = bounds.width - Draw.width(right.text, font: font) - 10
        }
        if let left, !left.text.isEmpty {
            Draw.text(left.text, in: NSRect(x: 0, y: 0, width: leftWidth, height: bounds.height),
                      font: Theme.font(left.size, left.weight), color: left.color)
        }
    }
}

extension NSView {
    /// Zeichnet diese Ansicht und alles darin neu.
    func redrawEverything() {
        needsDisplay = true
        for view in subviews { view.redrawEverything() }
    }
}
