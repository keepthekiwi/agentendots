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
        let prefs = Prefs.shared, saved = (prefs.showLines, prefs.rowOrder, prefs.rowLines, prefs.t3AtEnd)
        prefs.showLines = true
        defer { (prefs.showLines, prefs.rowOrder, prefs.rowLines, prefs.t3AtEnd) = saved }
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
        /// Ohne den Namen über T3 Code: Der bleibt auch gemerkt, wenn dort gerade nichts läuft.
        func ownNames() -> [String: String] { prefs.rowLines.filter { $0.key != ListLines.t3 } }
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
        check(view.rows[2].line?.name == "Kunden" && ownNames() == [line: "Kunden"], "Doppelklick auf die Linie: Name lässt sich ändern und wird gespeichert")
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

        /// Eine Sitzung, die die App noch nie gesehen hat, meldet sich oder endet.
        func send(_ id: String, _ name: String) {
            model.apply([HookEvent(name: name, session: id, host: "local_" + id, reason: "other", timestamp: Date().timeIntervalSince1970)])
            refreshNow()
            island.expandAllForTesting()
        }
        let known = list.ids, fresh = ListLines.fresh
        send("sim-neu-1", "UserPromptSubmit")
        send("sim-neu-2", "UserPromptSubmit")
        check(list.ids == known + [fresh, "local_sim-neu-1", "local_sim-neu-2"] && view.rows.suffix(2).first?.line?.name == L("New", "Neu"),
              "Neue Sitzungen stehen am Ende unter der Linie „Neu“")
        model.renameLine(id: fresh, to: "Angebote")
        refreshNow()
        let named = lines().last ?? ""
        check(named != fresh && prefs.rowLines[named] == "Angebote" && list.ids == known + [named, "local_sim-neu-1", "local_sim-neu-2"],
              "Umbenannt wird aus „Neu“ eine eigene Kategorie")
        send("sim-neu-3", "UserPromptSubmit")
        check(Array(list.ids.suffix(2)) == [fresh, "local_sim-neu-3"], "Die nächste neue Sitzung bekommt wieder ein „Neu“")
        for n in 1...3 { send("sim-neu-\(n)", "SessionEnd") }
        model.removeLine(id: named)
        model.removeLine(id: fresh)
        refreshNow()
        check(list.ids == known, "Sind sie zu, ist „Neu“ wieder weg")

        island.expandAllForTesting()
        let close = LineView.closeRect(in: lineRect(line))
        list.moved(to: middle(close))
        check(list.lineViews.first?.hovered == true, "Maus auf der Linie: Rechts erscheint das (×)")
        TestMouse.click(middle(close), in: view)
        refreshNow()
check(lines().isEmpty && ownNames().isEmpty, "Klick auf das (×) entfernt die Linie")
        // Solange die Insel offen ist, wird sie nie niedriger. Erst beim nächsten Aufklappen.
        island.collapseAllForTesting()
        island.expandAllForTesting()
        check(view.preferredSize.height == height, "Beim nächsten Aufklappen hat die Insel wieder ihre alte Höhe")
        return report
    }

    /// Nur für Prüfungen: T3 Code steht von selbst am Ende, unter der Linie "T3". Braucht Sitzungen aus T3 Code und andere.
    func t3SelfTest() async -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        let prefs = Prefs.shared, saved = (prefs.showLines, prefs.rowOrder, prefs.rowLines, prefs.t3AtEnd, prefs.groupT3)
        defer { (prefs.showLines, prefs.rowOrder, prefs.rowLines, prefs.t3AtEnd, prefs.groupT3) = saved }
        (prefs.showLines, prefs.t3AtEnd, prefs.groupT3) = (true, false, true)
        refreshNow()
        island.expandAllForTesting()
        let t3 = SessionGroup.t3ID, line = ListLines.t3
        guard let view = island.viewForTesting, view.rows.count >= 3, view.rows.contains(where: { $0.id == t3 }) else {
            return ["FEHLER Für den Selbsttest fehlen Sitzungen aus T3 Code oder andere"]
        }
        let list = view.listForTesting
        for id in list.ids where ListLines.isLine(id) { model.removeLine(id: id) }
        func press() async {
            settings.pressSwitchForTesting(.t3AtEnd)
            try? await Task.sleep(for: .seconds(0.4))
            refreshNow()
            island.expandAllForTesting()
        }
        func middle(_ id: String) -> NSPoint {
            list.ids.firstIndex(of: id).map { let r = list.rects()[$0]; return NSPoint(x: r.midX, y: r.midY) } ?? .zero
        }

        // Ausgangslage: T3 Code ganz oben, ohne Linie.
        model.move(id: t3, to: 0)
        refreshNow()
        check(list.ids.first == t3, "Schalter aus: T3 Code steht, wo der Nutzer es hinzieht")
        let others = view.rows.map(\.id).filter { $0 != t3 }
        settings.open(below: defaultSettingsAnchor, makeKey: false)
        await press()
        check(list.ids == others + [line, t3] && view.rows.last?.line?.name == "T3", "Schalter an: T3 Code steht am Ende, unter der Linie „T3“")

        // Eine eigene Linie, unter der nur T3 Code steht, geht in der festen auf.
        await press()
        check(list.ids == others + [t3], "Schalter wieder aus: Die Linie ist weg, T3 Code bleibt, wo es ist")
        let own = model.addLine(above: t3)
        if let own { model.renameLine(id: own.id, to: "Angebote") }
        await press()
        check(own != nil && list.ids == others + [line, t3] && view.rows.last?.line?.name == "Angebote" && prefs.rowLines == [line: "Angebote"],
              "Eine eigene Linie über T3 Code wird übernommen, samt Namen")

        // Eine zweite Linie gleichen Namens über anderen Sitzungen wäre doppelt.
        let twin = model.addLine(above: others[1])
        refreshNow()
        check(twin != nil && list.ids.contains(twin?.id ?? "-"), "Andere Linien bleiben neben der festen stehen")
        if let twin { model.renameLine(id: twin.id, to: "angebote") }
        refreshNow()
        check(list.ids == others + [line, t3] && prefs.rowLines == [line: "Angebote"], "Eine zweite Linie mit demselben Namen verschwindet")
        island.expandAllForTesting()

        TestMouse.drag(from: middle(t3), to: middle(others[0]), in: view)
        refreshNow()
        check(list.ids == others + [line, t3], "T3 Code nach oben gezogen: Es kehrt ans Ende zurück")
        island.expandAllForTesting()
        TestMouse.drag(from: middle(line), to: middle(others[0]), in: view)
        refreshNow()
        check(list.ids == others + [line, t3], "Auch die Linie bleibt darüber")
        island.expandAllForTesting()
        TestMouse.drag(from: middle(others[0]), to: NSPoint(x: 100, y: view.bounds.maxY + 200), in: view)
        refreshNow()
        check(list.ids == Array(others.dropFirst()) + [others[0], line, t3], "Eine andere Sitzung ganz nach unten gezogen: Sie steht über der Linie")

        // Eine neue Sitzung steht unter "Neu", und zwar auch unter T3 Code. Dafür braucht es eine eigene Linie.
        let category = model.addLine(above: others[1]), fresh = ListLines.fresh, new = "local_sim-neu-t3"
        if let category { model.renameLine(id: category.id, to: "Kunden") }
        func send(_ name: String) {
            model.apply([HookEvent(name: name, session: "sim-neu-t3", host: new, reason: "other", timestamp: Date().timeIntervalSince1970)])
            refreshNow()
            island.expandAllForTesting()
        }
        send("UserPromptSubmit")
        check(Array(list.ids.suffix(4)) == [line, t3, fresh, new], "Neue Sitzung: „Neu“ steht ganz unten, auch unter T3 Code")
        TestMouse.drag(from: middle(t3), to: NSPoint(x: 100, y: view.bounds.maxY + 200), in: view)
        refreshNow()
        check(Array(list.ids.suffix(4)) == [line, t3, fresh, new], "T3 Code unter „Neu“ gezogen: „Neu“ bleibt ganz unten")
        send("SessionEnd")
        model.removeLine(id: fresh)
        if let category { model.removeLine(id: category.id) }
        refreshNow()
        island.expandAllForTesting()

        model.renameLine(id: line, to: "")
        prefs.groupT3 = false
        refreshNow()
        island.expandAllForTesting()
        let single = view.rows.filter { $0.origin == SessionOrigin.t3 }.map(\.id)
        check(single.count > 1 && Array(list.ids.suffix(single.count + 1)) == [line] + single && view.rows.filter { $0.line != nil }.count == 1,
              "Ohne Bündeln stehen alle Unterhaltungen zusammen unter der Linie")
        prefs.groupT3 = true
        refreshNow()
        island.expandAllForTesting()

        guard let rect = list.ids.firstIndex(of: line).map({ list.rects()[$0] }) else { return report + ["FEHLER Linie fehlt"] }
        let close = LineView.closeRect(in: rect)
        TestMouse.click(NSPoint(x: close.midX, y: close.midY), in: view)
        refreshNow()
        check(!prefs.t3AtEnd && !list.ids.contains(line) && list.ids.contains(t3), "Klick auf das (×): Die Linie ist weg, der Schalter aus, T3 Code bleibt")
        settings.close()
        return report
    }
}
