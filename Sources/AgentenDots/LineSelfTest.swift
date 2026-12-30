import AppKit
import AgentenDotsCore

/// Nur für Prüfungen: ein Fensterinhalt als PNG in Base64, so wie ihn die Grafikschicht gerade zeigt. Aufgenommen wird
/// nur das eigene Fenster, nie der Bildschirm.
@MainActor
enum TestPicture {
    static func png(_ view: NSView) -> String? {
        guard let layer = view.layer?.presentation(),
              let image = CGContext(data: nil, width: Int(view.bounds.width) * 2, height: Int(view.bounds.height) * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        image.scaleBy(x: 2, y: 2)
        if view.isFlipped {
            image.translateBy(x: 0, y: view.bounds.height)
            image.scaleBy(x: 1, y: -1)
        }
        layer.render(in: image)
        return image.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }?.base64EncodedString()
    }
}

/// Nur für Prüfungen: künstliche Maus für Insel und Widget.
@MainActor
enum TestMouse {
    static func send(_ type: NSEvent.EventType, _ p: NSPoint, to view: NSView, clicks: Int = 1) {
        guard let window = view.window,
              let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: view.mouseMoved(with: event)
        }
    }

    static func click(_ p: NSPoint, in view: NSView, clicks: Int = 1) {
        for n in 1...clicks {
            send(.leftMouseDown, p, to: view, clicks: n)
            send(.leftMouseUp, p, to: view, clicks: n)
        }
    }

    static func drag(from: NSPoint, to: NSPoint, in view: NSView) {
        send(.leftMouseDown, from, to: view)
        for step in 1...4 {
            let t = CGFloat(step) / 4
            send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), to: view)
        }
        send(.leftMouseUp, to, to: view)
    }
}

extension AppDelegate {
    /// Nur für Prüfungen: Trennlinien von der wartenden Maus bis zum (×), in der Insel und im breiten Widget. Am Ende ist
    /// alles wie vorher.
    func lineSelfTest() async -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let prefs = Prefs.shared, saved = (prefs.showLines, prefs.rowOrder, prefs.rowLines)
        prefs.showLines = true
        defer { (prefs.showLines, prefs.rowOrder, prefs.rowLines) = saved }
        refreshNow()
        island.expandAllForTesting()
        guard let view = island.viewForTesting, view.rows.count >= 4 else { return ["FEHLER zu wenige Zeilen für den Selbsttest"] }
        let list = view.listForTesting
        for id in list.ids where ListLines.isLine(id) { model.removeLine(id: id) }
        refreshNow()
        let realJump = island.onJump
        var jumped = 0
        island.onJump = { _ in jumped += 1 }
        defer { island.onJump = realJump }
        /// Mitte zwischen Zeile `i - 1` und Zeile `i`.
        func between(_ i: Int) -> NSPoint { let r = list.rowRects()[i]; return NSPoint(x: r.midX, y: r.minY - 1) }
        func lineRect(_ id: String) -> NSRect { list.ids.firstIndex(of: id).map { list.rects()[$0] } ?? .zero }
        func middle(_ r: NSRect) -> NSPoint { NSPoint(x: r.midX, y: r.midY) }
        func lines() -> [String] { list.ids.filter(ListLines.isLine) }
        let height = view.preferredSize.height, rows = view.rows.map(\.id)

        list.moved(to: between(2))
        check(list.hintRow == nil, "Maus zwischen zwei Sitzungen: zuerst passiert nichts")
        await pause(LineList.hintDelay + 0.2)
        check(list.hintRow == rows[2], "Nach kurzem Warten erscheint der Vorschlag")
        list.moved(to: middle(list.rowRects()[2]))
        check(list.hintRow == nil, "Maus weiter auf die Sitzung: Der Vorschlag ist weg")
        TestMouse.click(between(2), in: view)
        await pause(0.4)
        check(lines().isEmpty, "Ein Klick ohne Vorschlag setzt keine Linie")

        list.moved(to: between(2))
        await pause(LineList.hintDelay + 0.2)
        let before = jumped
        TestMouse.click(between(2), in: view)
        guard let line = lines().first else { return report + ["FEHLER Klick auf den Vorschlag setzt keine Linie"] }
        check(list.ids == [rows[0], rows[1], line] + rows[2...] && jumped == before, "Klick auf den Vorschlag: Die Linie steht dort, ohne Sprung")
        check(nameEditor.id == line && nameEditor.textForTesting.isEmpty, "In der neuen Linie lässt sich sofort der Name eintippen")
        check(view.preferredSize.height == height + 22, "Die Insel wächst um die Linie")
        check(nameEditor.frameForTesting.map { f in island.framesForTesting.contains { $0.contains(f) } } == true, "Das Feld liegt in der Insel")
        nameEditor.typeForTesting("", enter: true)
        check(lines() == [line] && view.rows[2].line?.name == "", "Enter ohne Text: schlichte Linie")
        island.expandAllForTesting()
        TestMouse.click(middle(lineRect(line)), in: view, clicks: 2)
        nameEditor.typeForTesting("  Kunden ", enter: true)
        check(view.rows[2].line?.name == "Kunden" && prefs.rowLines == [line: "Kunden"], "Doppelklick auf die Linie: Name lässt sich ändern und wird gespeichert")
        island.expandAllForTesting()
        TestMouse.click(middle(lineRect(line)), in: view, clicks: 2)
        nameEditor.typeForTesting("Verworfen", enter: false)
        check(view.rows[2].line?.name == "Kunden", "Esc behält den alten Namen")

        island.expandAllForTesting()
        TestMouse.drag(from: middle(lineRect(line)), to: middle(list.rowRects()[0]), in: view)
        refreshNow()
        check(list.ids == [line] + rows, "Linie nach ganz oben gezogen")
        island.expandAllForTesting()
        TestMouse.drag(from: middle(lineRect(line)), to: NSPoint(x: 100, y: view.bounds.maxY + 200), in: view)
        refreshNow()
        check(list.ids == Array(rows.dropLast()) + [line, rows[rows.count - 1]], "Weiter als über die letzte Sitzung geht es nicht: Eine Linie steht nie unter allem")
        island.expandAllForTesting()
        TestMouse.drag(from: middle(list.rowRects()[0]), to: NSPoint(x: 100, y: view.bounds.maxY + 200), in: view)
        refreshNow()
        check(list.ids == Array(rows[1...].dropLast()) + [line, rows[rows.count - 1], rows[0]], "Sitzung unter die Linie gezogen: Sie gehört jetzt zur Kategorie")

        let under = Set([rows[rows.count - 1], rows[0]])
        let order = SessionOrder(ids: prefs.rowOrder)
        check(order.lines(above: rows.filter { !under.contains($0) }).isEmpty && !order.lines(above: rows).isEmpty,
              "Sind alle Sitzungen darunter geschlossen, verschwindet die Linie von selbst")

        if widget.enabled, prefs.widgetWide, let small = widget.viewForTesting {
            let wideList = small.listForTesting
            check(wideList.ids == list.ids, "Das breite Widget zeigt dieselbe Linie")
            let r = wideList.rowRects()[1], p = NSPoint(x: r.midX, y: r.minY - 1)
            wideList.moved(to: p)
            await pause(LineList.hintDelay + 0.2)
            TestMouse.click(p, in: small)
            check(lines().count == 2 && nameEditor.id == lines().first, "Auch dort setzt ein Klick auf den Vorschlag eine Linie")
            nameEditor.typeForTesting("Zweite", enter: true)
            if let second = lines().first(where: { $0 != line }) {
                model.removeLine(id: second)
                refreshNow()
            }
        }

        settings.open(below: defaultSettingsAnchor, makeKey: false)
        settings.pressSwitchForTesting(.lines)
        await pause(0.4)
        refreshNow()
        check(!prefs.showLines && lines().isEmpty && prefs.rowLines[line] == "Kunden", "Schalter aus: Linien weg, aber gemerkt")
        island.expandAllForTesting()
        list.moved(to: between(1))
        await pause(LineList.hintDelay + 0.2)
        check(list.hintRow == nil, "Schalter aus: kein Vorschlag mehr")
        settings.pressSwitchForTesting(.lines)
        await pause(0.4)
        refreshNow()
        check(lines() == [line], "Schalter an: Die Linie ist wieder da")
        settings.close()

        island.expandAllForTesting()
        let close = LineView.closeRect(in: lineRect(line))
        list.moved(to: middle(close))
        check(list.lineViews.first?.hovered == true, "Maus auf der Linie: Rechts erscheint das (×)")
        TestMouse.click(middle(close), in: view)
        refreshNow()
check(lines().isEmpty && prefs.rowLines.isEmpty, "Klick auf das (×) entfernt die Linie")
        // Solange die Insel offen ist, wird sie nie niedriger. Erst beim nächsten Aufklappen.
        island.collapseAllForTesting()
        island.expandAllForTesting()
        check(view.preferredSize.height == height, "Beim nächsten Aufklappen hat die Insel wieder ihre alte Höhe")
        return report
    }
}
