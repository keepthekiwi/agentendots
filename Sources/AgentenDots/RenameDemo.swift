import AppKit
import AgentenDotsCore

/// Kleine Vorführung in den Einstellungen: Doppelklick auf den Namen, neuen Namen tippen, Enter, und kurz darauf heißt
/// die Sitzung auch in der Claude-App so. Den Ablauf spielt die Grafikschicht von macOS ab; die App zeichnet dafür nichts.
/// Ist in den Systemeinstellungen "Bewegung reduzieren" an, steht nur das Ergebnis da.
final class RenameDemoView: NSView {
    static let height: CGFloat = 104
    private static let length: Double = 8
    private static var old: String { L("Proposal", "Angebot") }
    private static var new: String { L("Proposal Miller", "Angebot Müller") }
    private let stage = CALayer()

    private var tracks: [(layer: CALayer, animation: CAAnimation, key: String)] = []

    /// Ist die Funktion ausgeschaltet, steht nur das Ergebnis da, zurückhaltend. Eingeschaltet beginnt der Ablauf von vorn.
    var active = false {
        didSet {
            guard active != oldValue else { return }
            alphaValue = active ? 1 : 0.35
            for step in tracks {
                if active { step.layer.add(step.animation, forKey: step.key) } else { step.layer.removeAnimation(forKey: step.key) }
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(stage)
        stage.frame = bounds
        alphaValue = 0.35
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Demo: double-click the name, type a new one, press Enter. A moment later the session has that name in the Claude app too.", "Vorführung: Doppelklick auf den Namen, neuen Namen tippen, Enter. Kurz darauf heißt die Sitzung auch in der Claude-App so."))
        build()
    }

    required init?(coder: NSCoder) { nil }

    /// Gehört zur freien Fläche: Auch hier lässt sich das Fenster verschieben.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: Aufbau (Ursprung unten links)

    private func build() {
        let w = bounds.width, font = Theme.font(12, .medium), small = Theme.font(11)
        let oldWidth = Draw.width(Self.old, font: font), newWidth = Draw.width(Self.new, font: font)

        // Oben die Zeile in AgentenDots, unten die Claude-App.
        let island = box(NSRect(x: 0, y: 62, width: w, height: 34), color: Theme.island, radius: 12)
        island.borderColor = Theme.border.cgColor
        island.borderWidth = 1
        _ = box(NSRect(x: 13, y: 74, width: 10, height: 10), color: Theme.working, radius: 5)
        text(L("working", "arbeitet"), small, Theme.textSecondary, at: NSPoint(x: w - 14 - Draw.width(L("working", "arbeitet"), font: small), y: 79))
        let app = box(NSRect(x: 0, y: 8, width: w, height: 38), color: Theme.raised, radius: 9)
        for (i, color) in [Theme.critical, Theme.working, Theme.done].enumerated() {
            _ = box(NSRect(x: 12 + CGFloat(i) * 11, y: 24, width: 7, height: 7), color: color.withAlphaComponent(0.8), radius: 3.5)
        }
        text(L("Claude app", "Claude-App"), small, Theme.textSecondary, at: NSPoint(x: w - 14 - Draw.width(L("Claude app", "Claude-App"), font: small), y: 27))

        let nameX: CGFloat = 32, appX: CGFloat = 54
        let edit = box(NSRect(x: nameX - 7, y: 68, width: newWidth + 20, height: 22), color: Theme.raised, radius: 6)
        edit.borderColor = Theme.accent.cgColor
        edit.borderWidth = 1.5
        let selection = box(NSRect(x: nameX - 1, y: 71, width: oldWidth + 2, height: 16), color: Theme.accent.withAlphaComponent(0.6), radius: 2)
        let oldName = text(Self.old, font, Theme.textPrimary, at: NSPoint(x: nameX, y: 79))
        let newName = text(Self.new, font, Theme.textPrimary, at: NSPoint(x: nameX, y: 79))
        let caret = box(NSRect(x: nameX, y: 72, width: 1.5, height: 14), color: Theme.accentLight, radius: 0)
        let key = box(NSRect(x: nameX + newWidth + 22, y: 69, width: 44, height: 20), color: Theme.surface, radius: 5)
        key.borderColor = Theme.textSecondary.cgColor
        key.borderWidth = 1
        let keyText = CATextLayer()
        style(keyText, "Enter", Theme.font(10, .medium), Theme.textPrimary)
        keyText.position = CGPoint(x: key.bounds.midX, y: key.bounds.midY)
        key.addSublayer(keyText)
        let appOld = text(Self.old, font, Theme.textPrimary, at: NSPoint(x: appX, y: 27))
        let appNew = text(Self.new, font, Theme.textPrimary, at: NSPoint(x: appX, y: 27))
        let ring = box(NSRect(x: nameX + 14, y: 67, width: 24, height: 24), color: .clear, radius: 12)
        ring.borderColor = Theme.accentLight.cgColor
        ring.borderWidth = 2
        let pointer = CALayer()
        let image = NSCursor.arrow.image
        pointer.contents = image
        // Die Spitze des Pfeils liegt am Bezugspunkt, damit sie genau auf den Namen zeigt.
        let tip = NSCursor.arrow.hotSpot
        pointer.anchorPoint = CGPoint(x: tip.x / max(1, image.size.width), y: 1 - tip.y / max(1, image.size.height))
        pointer.bounds = CGRect(origin: .zero, size: image.size)
        pointer.position = CGPoint(x: nameX + 26, y: 79)
        stage.addSublayer(pointer)

        // Der Ruhezustand ist das Ergebnis. Alles andere erscheint nur im Ablauf.
        for layer in [edit, selection, oldName, caret, key, appOld, ring, pointer] { layer.opacity = 0 }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        // 1. Der Zeiger kommt und klickt doppelt.
        let start = CGPoint(x: w - 70, y: 54), target = CGPoint(x: nameX + 26, y: 79)
        play(pointer, "position", [(0.4, start), (1.3, target)].map { ($0.0, NSValue(point: $0.1)) }, eased: true)
        play(pointer, "opacity", [(0, 0), (0.4, 1), (2.1, 1), (2.4, 0)])
        play(ring, "opacity", [(0, 0), (1.49, 0), (1.5, 1), (1.7, 0), (1.74, 0), (1.75, 1), (2.05, 0)])
        play(ring, "transform.scale", [(1.5, 0.4), (1.7, 1), (1.74, 1), (1.75, 0.4), (2.05, 1.3)])
        // 2. Der Name wird zum Feld, der alte ist ausgewählt.
        play(edit, "opacity", [(0, 0), (1.85, 0), (1.95, 1), (4.9, 1), (5.05, 0)])
        show(selection, 1.95, 2.7)
        show(oldName, 0, 2.7)
        // 3. Der neue Name wird getippt: Eine Maske gibt Buchstabe für Buchstabe frei, die Schreibmarke läuft mit.
        let typing = 2.7, pace = 0.11
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.anchorPoint = .zero
        mask.frame = newName.bounds
        newName.mask = mask
        var widths: [(Double, Any)] = [(0, 0)], marks: [(Double, Any)] = [(0, nameX)]
        for i in 1...Self.new.count {
            let shown = Draw.width(String(Self.new.prefix(i)), font: font), at = typing + Double(i - 1) * pace
            widths.append((at, shown))
            marks.append((at, nameX + shown + 1))
        }
        play(mask, "bounds.size.width", widths + [(4.4, newWidth + 4)], steps: true)
        play(caret, "position.x", marks, steps: true)
        show(caret, typing, 4.9)
        // 4. Enter.
        play(key, "opacity", [(0, 0), (4.35, 0), (4.5, 1), (5.1, 1), (5.3, 0)])
        play(key, "transform.scale", [(4.6, 1), (4.75, 0.86), (4.9, 1)])
        // 5. Kurz darauf übernimmt die Claude-App den Namen.
        play(appOld, "opacity", [(0, 1), (5.6, 1), (5.9, 0)])
        play(appNew, "opacity", [(0, 0), (5.6, 0), (5.9, 1)])
        app.borderColor = Theme.accent.cgColor
        play(app, "borderWidth", [(0, 0), (5.6, 0), (5.8, 1.5), (6.5, 1.5), (6.9, 0)])
        // 6. Weich zurück zum Anfang.
        play(newName, "opacity", [(0, 1), (7.5, 1), (7.8, 0)])
    }

    private func box(_ rect: NSRect, color: NSColor, radius: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.frame = rect
        layer.backgroundColor = color.cgColor
        layer.cornerRadius = radius
        stage.addSublayer(layer)
        return layer
    }

    /// Text, links bei `at.x`, in der Höhe mittig auf `at.y`.
    @discardableResult
    private func text(_ string: String, _ font: NSFont, _ color: NSColor, at point: NSPoint) -> CATextLayer {
        let layer = CATextLayer()
        style(layer, string, font, color)
        layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer.position = point
        stage.addSublayer(layer)
        return layer
    }

    private func style(_ layer: CATextLayer, _ string: String, _ font: NSFont, _ color: NSColor) {
        layer.string = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        layer.contentsScale = 2
        layer.bounds = CGRect(x: 0, y: 0, width: Draw.width(string, font: font) + 2, height: Draw.lineHeight(font))
    }

    // MARK: Ablauf

    /// Sichtbar nur zwischen `from` und `to`.
    private func show(_ layer: CALayer, _ from: Double, _ to: Double) {
        play(layer, "opacity", from == 0 ? [(0, 1), (to, 0)] : [(0, 0), (from, 1), (to, 0)], steps: true)
    }

    /// Werte zu Zeitpunkten (Sekunden) innerhalb der Schleife. `steps`: springt von Wert zu Wert, statt zu gleiten.
    private func play(_ layer: CALayer, _ path: String, _ frames: [(Double, Any)], steps: Bool = false, eased: Bool = false) {
        guard let first = frames.first, let last = frames.last else { return }
        var all = frames
        if first.0 > 0 { all.insert((0, first.1), at: 0) }
        let animation = CAKeyframeAnimation(keyPath: path)
        if steps {
            // Sprünge brauchen eine Zeitmarke mehr als Werte: das Ende der Schleife.
            animation.calculationMode = .discrete
            animation.keyTimes = (all.map(\.0) + [Self.length]).map { NSNumber(value: $0 / Self.length) }
        } else {
            if last.0 < Self.length { all.append((Self.length, last.1)) }
            animation.keyTimes = all.map { NSNumber(value: $0.0 / Self.length) }
            if eased { animation.timingFunctions = all.dropLast().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) } }
        }
        animation.values = all.map(\.1)
        animation.duration = Self.length
        animation.repeatCount = .infinity
        // Verdeckt oder kurz nicht zu sehen: Der Ablauf bleibt erhalten.
        animation.isRemovedOnCompletion = false
        tracks.append((layer, animation, path))
    }

    /// Nur für Prüfungen: hält den Ablauf bei dieser Sekunde an.
    func freezeForTesting(at second: Double) {
        guard let step = tracks.first, let start = step.layer.animation(forKey: step.key)?.beginTime else { return }
        stage.speed = 0
        stage.timeOffset = start + second
    }

    var runningForTesting: Bool { !tracks.isEmpty && tracks.allSatisfy { $0.layer.animation(forKey: $0.key) != nil } }
}
