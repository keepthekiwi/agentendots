import AppKit
import AgentenDotsCore

/// Fenster der Einstellungen. Darf als einziges den Tastaturfokus annehmen, damit Esc es schließt.
final class SettingsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

/// Hintergrund der Einstellungen: dunkle, abgerundete Fläche mit Trennlinien.
final class SettingsBackground: NSView {
    /// Trennlinien als Rechtecke: waagerecht innerhalb einer Spalte, senkrecht zwischen den Spalten.
    var dividers: [NSRect] = []
    override var isFlipped: Bool { true }

    // MARK: Verschieben

    /// Beginn eines Ziehens: Stelle der Maus und des Fensters, beides in Bildschirmkoordinaten.
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    var isDragging: Bool { dragStart != nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Beschriftungen sind keine Bedienelemente: Auch an ihnen lässt sich das Fenster ziehen.
    /// Schalter, Auswahllisten und Knöpfe behalten ihre Klicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // Nur Beschriftungen direkt auf der Fläche: In der Ausblendliste (eigene Rollfläche) soll das Rollen gehen.
        if let field = hit as? NSTextField, field.superview === self, !field.isEditable, !field.isSelectable { return self }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        beginDrag(mouse: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        continueDrag(mouse: NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        endDrag()
    }

    /// Die Stelle der Maus kommt vom System (`NSEvent.mouseLocation`) statt aus dem Ereignis: Dessen Angabe
    /// bezieht sich auf das Fenster, das sich gerade bewegt, und würde das Fenster zittern lassen.
    func beginDrag(mouse: NSPoint) {
        guard let window else { return }
        dragStart = (mouse, window.frame.origin)
    }

    /// Das Fenster folgt der Maus. Es wird dabei nur verschoben, nicht neu gezeichnet.
    func continueDrag(mouse: NSPoint) {
        guard let window, let start = dragStart else { return }
        let origin = NSPoint(x: round(start.origin.x + mouse.x - start.mouse.x), y: round(start.origin.y + mouse.y - start.mouse.y))
        if origin != window.frame.origin { window.setFrameOrigin(origin) }
    }

    func endDrag() {
        dragStart = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: b, xRadius: 16, yRadius: 16)
        Theme.surface.setFill()
        shape.fill()
        Theme.border.setStroke()
        shape.lineWidth = 1
        shape.stroke()
        Theme.border.setFill()
        for rect in dividers { rect.fill() }
    }
}

/// Die einzelnen Schalter der Einstellungen.
enum SettingsOption: Int, CaseIterable {
    case island = 1
    case widget
    case memory
    case memoryGB
    case temperature
    case disk
    case chatButton
    case codeButton
    case quietButton
    case focusButton
    case context
    case origin
    case model
    case effort
    case subagents
    case subagentTime
    case lines
    case t3AtEnd
    case vscode
    case chatgpt
    case t3
    case cowork
    case groupT3
    case groupCowork
    case unreadCowork
    case hideList
    case ownWindows
    case closeWindows
    case tidyButton
    case login
    case rename
}

@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    private var panel: SettingsPanel?
    private var switches: [SettingsOption: NSSwitch] = [:]
    private weak var renameDemo: RenameDemoView?
    /// Wird nach jeder Änderung aufgerufen, die die Anzeige betrifft.
    var onChange: (() -> Void)?
    var onLanguage: (() -> Void)?
    var onQuit: (() -> Void)?
    /// Die Ausblendliste, neueste zuerst. Wird bei jedem Öffnen neu gelesen.
    var hiddenEntries: (() -> [HiddenSessions.Entry])?
    /// "Einblenden" neben einem Eintrag der Ausblendliste.
    var onUnhide: ((String) -> Void)?

    /// Drei Spalten nebeneinander, damit das Fenster auch auf dem MacBook-Bildschirm ganz zu sehen ist.
    private static let columnWidth: CGFloat = 310
    private static let width: CGFloat = columnWidth * 3
    /// Höhe eines Eintrags der Ausblendliste.
    private static let hiddenRowHeight: CGFloat = 26

    var isOpen: Bool { panel?.isVisible ?? false }

    /// Platz des Fensters auf dem Bildschirm, solange es offen ist.
    var frame: NSRect? { isOpen ? panel?.frame : nil }

    /// Öffnet die Einstellungen unter `tool` (Platz der Anzeige in Bildschirmkoordinaten)
    /// oder schließt sie, wenn sie offen sind.
    func toggle(below tool: NSRect) {
        if isOpen { close() } else { open(below: tool) }
    }

    /// Die Stelle wird nur hier berechnet, einmal beim Öffnen. Danach bleibt das Fenster stehen, auch wenn
    /// die Anzeige darüber größer oder kleiner wird, und der Nutzer kann es frei verschieben. Gemerkt wird
    /// die Stelle nicht: Beim nächsten Öffnen steht das Fenster wieder unter der Anzeige.
    /// `makeKey: false` ist nur für Prüfungen da: Das Fenster nimmt dann niemandem die Tastatur weg
    /// und bleibt offen, auch wenn der Nutzer währenddessen in einer anderen App arbeitet.
    func open(below tool: NSRect, makeKey: Bool = true) {
        let panel = self.panel ?? build()
        self.panel = panel
        closesOnResignKey = makeKey
        // Neu aufbauen: Die Ausblendliste kann sich seit dem letzten Öffnen geändert haben.
        fill(panel)
        sync()
        (panel.contentView as? SettingsBackground)?.endDrag()
        let screen = NSScreen.screens.first { $0.frame.intersects(tool) } ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        panel.setFrame(SettingsPlacement.frame(tool: tool, size: panel.frame.size, area: area), display: true)
        if Hidden.on { panel.alphaValue = 0 }
        if makeKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
    }

    func close() {
        panel?.close()
    }

    /// Baut den Inhalt neu auf, wenn das Fenster offen ist (die Ausblendliste hat sich geändert).
    /// Die Oberkante bleibt, wo sie ist.
    func reloadIfOpen() {
        guard isOpen, let panel else { return }
        let top = panel.frame.maxY
        fill(panel)
        sync()
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))
    }

    private func build() -> SettingsPanel {
        let panel = SettingsPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        return panel
    }

    /// Setzt den Inhalt des Fensters und passt seine Höhe an.
    private func fill(_ panel: SettingsPanel) {
        switches = [:]
        let bg = SettingsBackground(frame: .zero)
        var y: CGFloat = 14
        /// Linker Rand der Spalte, in die gerade gebaut wird.
        var x: CGFloat = 0
        var columnBottom: CGFloat = 0

        @discardableResult
        func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, at y: CGFloat) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = Theme.font(size, weight)
            field.textColor = color
            field.sizeToFit()
            field.setFrameOrigin(NSPoint(x: x + 16, y: y))
            bg.addSubview(field)
            return field
        }
        func group(_ title: String) {
            label(title, size: 11, weight: .medium, color: Theme.textSecondary, at: y)
            y += 20
        }
        func row(_ title: String, sub: String? = nil, _ option: SettingsOption) {
            label(title, size: 13, weight: .medium, color: Theme.textPrimary, at: y)
            if let sub { label(sub, size: 11, weight: .regular, color: Theme.textSecondary, at: y + 18) }
            let sw = NSSwitch()
            sw.tag = option.rawValue
            sw.target = self
            sw.action = #selector(switched(_:))
            sw.sizeToFit()
            let centerY = y + (sub == nil ? 9 : 17)
            sw.setFrameOrigin(NSPoint(x: x + Self.columnWidth - 16 - sw.frame.width, y: round(centerY - sw.frame.height / 2)))
            bg.addSubview(sw)
            switches[option] = sw
            y += sub == nil ? 32 : 44
        }
        func divider() {
            bg.dividers.append(NSRect(x: x + 16, y: y + 2, width: Self.columnWidth - 32, height: 1))
            y += 16
        }
        /// Beginnt die nächste Spalte rechts daneben.
        func nextColumn() {
            columnBottom = max(columnBottom, y)
            x += Self.columnWidth
            y = 44
        }
        /// Eine Zeile mit Auswahlliste rechts. Die Werte sind Minuten.
        func choice(_ title: String, items: [(String, Int)], selected: Int, fallback: Int, action: Selector) {
            label(title, size: 13, weight: .medium, color: Theme.textPrimary, at: y)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.controlSize = .small
            popup.font = Theme.font(11)
            for (name, value) in items {
                popup.addItem(withTitle: name)
                popup.lastItem?.tag = value
            }
            if !popup.selectItem(withTag: selected) { popup.selectItem(withTag: fallback) }
            popup.target = self
            popup.action = action
            popup.sizeToFit()
            popup.setFrameOrigin(NSPoint(x: x + Self.columnWidth - 14 - popup.frame.width, y: round(y + 9 - popup.frame.height / 2)))
            bg.addSubview(popup)
            y += 32
        }

        label(L("Settings", "Einstellungen"), size: 14, weight: .semibold, color: Theme.textPrimary, at: y)
        y = 44
        group(L("Display", "Anzeige"))
        row(L("Notch island", "Notch-Insel"), sub: L("Dots next to the camera", "Punkte an der Kamera-Aussparung"), .island)
        row(L("Desktop widget", "Desktop-Widget"), sub: L("A tile on your desktop", "Kachel auf dem Schreibtisch"), .widget)
        divider()
        group(L("At the bottom of the island", "In der Fußzeile der Insel"))
        row(L("Memory in percent", "Arbeitsspeicher in Prozent"), .memory)
        row(L("Memory in GB", "Arbeitsspeicher in GB"), .memoryGB)
        row(L("Temperature of the Mac", "Temperatur des Mac"), .temperature)
        row(L("Free disk space", "Freier Festplattenspeicher"), .disk)
        divider()
        group(L("Sources", "Quellen"))
        row(L("Sessions from VS Code", "Sitzungen aus VS Code"), sub: L("Claude in VS Code", "Claude in VS Code"), .vscode)
        row(L("Sessions from ChatGPT", "Sitzungen aus ChatGPT"), sub: L("The agent in the new ChatGPT app", "Agent der neuen ChatGPT-App"), .chatgpt)
        row(L("Sessions from T3 Code", "Sitzungen aus T3 Code"), sub: L("Claude in T3 Code", "Claude in T3 Code"), .t3)
        row(L("Group T3 Code", "T3 Code bündeln"), sub: L("All conversations in one row", "Alle Unterhaltungen in einer Zeile"), .groupT3)
        row(L("Chat and Cowork (beta)", "Chat und Cowork (Beta)"), sub: L("Via Accessibility, about once a minute", "Über Bedienungshilfen, etwa jede Minute"), .cowork)
        row(L("Group Chat and Cowork", "Chat und Cowork bündeln"), sub: L("All sessions in one row", "Alle Sitzungen in einer Zeile"), .groupCowork)
        divider()
        group(L("General", "Allgemein"))
        choice(L("Suggest “×” after", "„×“ vorschlagen nach"),
               items: [(L("5 minutes", "5 Minuten"), 5), (L("15 minutes", "15 Minuten"), 15), (L("30 minutes", "30 Minuten"), 30), (L("1 hour", "1 Stunde"), 60), (L("never", "nie"), 0)],
               selected: Prefs.shared.closeMinutes, fallback: 15, action: #selector(closeIdleChosen(_:)))
        choice(L("Keep finished dots", "Fertige Punkte bleiben"),
               items: [(L("15 minutes", "15 Minuten"), 15), (L("1 hour", "1 Stunde"), 60), (L("4 hours", "4 Stunden"), 240), (L("8 hours", "8 Stunden"), 480), (L("24 hours", "24 Stunden"), 1440)],
               selected: Prefs.shared.doneMinutes, fallback: 480, action: #selector(lifetimeChosen(_:)))
        row(L("Start at login", "Beim Anmelden starten"), .login)

        nextColumn()
        group(L("In each row", "In jeder Zeile"))
        row(L("Context window usage", "Füllstand des Kontextfensters"), sub: L("Bar on the right, 100% = 1M tokens", "Balken rechts, 100 % = 1 Mio. Token"), .context)
        row(L("Origin", "Herkunft"), sub: L("Which app: Code, VS Code, Cowork …", "Aus welcher App: Code, VS Code, Cowork …"), .origin)
        row(L("Model", "Modell"), sub: L("In the open island, e.g. Opus 5.5", "In der offenen Insel, zum Beispiel Opus 5.5"), .model)
        row(L("Reasoning effort", "Reasoning-Stufe"), sub: L("In the open island, e.g. High", "In der offenen Insel, zum Beispiel Hoch"), .effort)
        row(L("Subagents", "Subagenten"), sub: L("Count next to the title, list on hover", "Anzahl am Titel, Liste beim Verweilen"), .subagents)
        row(L("Running time of subagents", "Laufzeit der Subagenten"), sub: L("In the list instead of “working”", "In der Liste statt „arbeitet“"), .subagentTime)
        divider()
        group(L("Buttons at the bottom", "Knöpfe in der Fußzeile"))
        row(L("New Claude chat", "Neuer Claude-Chat"), .chatButton)
        row(L("New Claude Code session", "Neue Claude-Code-Sitzung"), .codeButton)
        row(L("Tidy up windows", "Fenster aufräumen"), sub: L("Close extra ones, open missing ones", "Überflüssige schließen, fehlende öffnen"), .tidyButton)
        row(L("Eye: hide the dots", "Auge: Punkte ausblenden"), sub: L("Right-click: duration and display", "Rechtsklick: Dauer und Bildschirm"), .quietButton)
        row(L("Focus: turn a display black", "Fokus: Bildschirm schwarz"), sub: L("With two displays. Right-click: which", "Bei zwei Monitoren. Rechtsklick: welcher"), .focusButton)

        nextColumn()
        group(L("Windows of the Claude app", "Fenster der Claude-App"))
        row(L("Own window for active sessions", "Aktive Sitzungen in eigenem Fenster"), sub: L("Opens by itself while you aren’t typing", "Öffnet sich von selbst, sobald du nicht tippst"), .ownWindows)
        row(L("Close the window with the dot", "Fenster mit dem Punkt schließen"), sub: L("With × or right-click → Close", "Mit × oder Rechtsklick → Schließen"), .closeWindows)
        divider()
        group(L("Session names", "Namen der Sitzungen"))
        row(L("Double-click to rename", "Mit Doppelklick ändern"), sub: L("In the Claude app too. Esc cancels", "Auch in der Claude-App. Esc bricht ab"), .rename)
        let demo = RenameDemoView(frame: NSRect(x: x + 16, y: y, width: Self.columnWidth - 32, height: RenameDemoView.height))
        bg.addSubview(demo)
        renameDemo = demo
        y += RenameDemoView.height + 4
        divider()
        group(L("Dividers", "Trennlinien"))
        row(L("Lines between sessions", "Linien zwischen Sitzungen"), sub: L("Rest the mouse in between, then click", "Maus kurz dazwischen lassen, dann klicken"), .lines)
        row(L("T3 Code at the end", "T3 Code ans Ende"), sub: L("Always last, under its own line “T3”", "Immer zuletzt, unter eigener Linie „T3“"), .t3AtEnd)
        divider()
        group("Language / Sprache")
        choice(L("Interface", "Oberfläche"), items: Language.allCases.enumerated().map { ($1.name, $0) },
               selected: Language.allCases.firstIndex(of: Prefs.shared.language) ?? 0, fallback: 0, action: #selector(languageChosen(_:)))
        divider()
        group(L("Hiding", "Ausblenden"))
        row(L("Unread Cowork replies", "Ungelesene Cowork-Antworten"), sub: L("Show Cowork rows that are done", "Cowork-Zeilen mit „fertig“ zeigen"), .unreadCowork)
        row(L("Use the hidden list", "Ausblendliste verwenden"), sub: L("Right-click the status → Hide", "Rechtsklick auf den Status → Ausblenden"), .hideList)
        divider()
        let entries = hiddenEntries?() ?? []
        group(entries.isEmpty ? L("Hidden", "Ausgeblendet") : L("Hidden (\(entries.count))", "Ausgeblendet (\(entries.count))"))
        if entries.isEmpty {
            label(L("Nothing hidden yet.", "Noch nichts ausgeblendet."), size: 12, weight: .regular, color: Theme.textSecondary, at: y)
            y += 22
        } else {
            // Die Liste füllt die Spalte bis unten und rollt, wenn sie länger ist.
            let available = max(columnBottom - y, Self.hiddenRowHeight * 4)
            let height = min(CGFloat(entries.count) * Self.hiddenRowHeight, available)
            let list = hiddenList(entries)
            let scroll = NSScrollView(frame: NSRect(x: x + 8, y: y, width: Self.columnWidth - 16, height: height))
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = CGFloat(entries.count) * Self.hiddenRowHeight > height
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = list
            bg.addSubview(scroll)
            y += height + 6
        }

        // Fußzeile über alle Spalten, darüber eine durchgehende Linie und zwischen den Spalten senkrechte.
        y = max(columnBottom, y) + 4
        for column in 1..<3 {
            bg.dividers.append(NSRect(x: Self.columnWidth * CGFloat(column), y: 44, width: 1, height: y - 44 - 6))
        }
        x = 0
        bg.dividers.append(NSRect(x: 16, y: y + 2, width: Self.width - 32, height: 1))
        y += 16

        label(L("Runs locally, no network", "Läuft lokal, ohne Netzwerk"), size: 11, weight: .regular, color: Theme.textSecondary, at: y + 2)
        let quit = NSButton(title: L("Quit", "Beenden"), target: self, action: #selector(quitClicked))
        quit.isBordered = false
        quit.attributedTitle = NSAttributedString(string: L("Quit", "Beenden"), attributes: [
            .font: Theme.font(12, .medium), .foregroundColor: Theme.accentLight,
        ])
        quit.sizeToFit()
        quit.setFrameOrigin(NSPoint(x: Self.width - 16 - quit.frame.width, y: y - 1))
        bg.addSubview(quit)
        y += 32

        bg.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        panel.setContentSize(NSSize(width: Self.width, height: y))
        panel.contentView = bg
    }

    /// Die Einträge der Ausblendliste: Titel, Herkunft und rechts "Einblenden".
    private func hiddenList(_ entries: [HiddenSessions.Entry]) -> NSView {
        final class FlippedView: NSView { override var isFlipped: Bool { true } }
        let width = Self.columnWidth - 16
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(entries.count) * Self.hiddenRowHeight))
        for (i, entry) in entries.enumerated() {
            let top = CGFloat(i) * Self.hiddenRowHeight
            let button = NSButton(title: L("Show", "Einblenden"), target: self, action: #selector(unhideClicked(_:)))
            button.isBordered = false
            button.attributedTitle = NSAttributedString(string: L("Show", "Einblenden"), attributes: [
                .font: Theme.font(12, .medium), .foregroundColor: Theme.accentLight,
            ])
            button.identifier = NSUserInterfaceItemIdentifier(entry.id)
            button.toolTip = L("Show “\(entry.title)” again", "„\(entry.title)“ wieder anzeigen")
            button.sizeToFit()
            button.setFrameOrigin(NSPoint(x: width - 8 - button.frame.width, y: top + round((Self.hiddenRowHeight - button.frame.height) / 2)))
            view.addSubview(button)

            // Titel links, Herkunft rechts davor, beides mittig in der Zeile.
            var titleEnd = button.frame.minX - 10
            if !entry.tag.isEmpty {
                let tag = NSTextField(labelWithString: entry.tag)
                tag.font = Theme.font(11)
                tag.textColor = Theme.textSecondary
                tag.sizeToFit()
                tag.setFrameOrigin(NSPoint(x: titleEnd - tag.frame.width, y: top + round((Self.hiddenRowHeight - tag.frame.height) / 2)))
                view.addSubview(tag)
                titleEnd = tag.frame.minX - 8
            }
            let title = titleLabel(entry.title, maxWidth: titleEnd - 8)
            title.setFrameOrigin(NSPoint(x: 8, y: top + round((Self.hiddenRowHeight - title.frame.height) / 2)))
            view.addSubview(title)
        }
        return view
    }

    private func titleLabel(_ text: String, maxWidth: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithString: text.isEmpty ? L("Untitled", "Ohne Titel") : text)
        field.font = Theme.font(13, .medium)
        field.textColor = Theme.textPrimary
        field.maximumNumberOfLines = 1
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        field.toolTip = text
        field.sizeToFit()
        field.setFrameSize(NSSize(width: min(field.frame.width, max(maxWidth, 40)), height: field.frame.height))
        return field
    }

    @objc private func unhideClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onUnhide?(id)
        reloadIfOpen()
    }

    private func sync() {
        let prefs = Prefs.shared
        switches[.island]?.state = prefs.showIsland ? .on : .off
        switches[.widget]?.state = prefs.showWidget ? .on : .off
        switches[.memory]?.state = prefs.showMemory ? .on : .off
        switches[.memoryGB]?.state = prefs.showMemoryGB ? .on : .off
        switches[.temperature]?.state = prefs.showTemperature ? .on : .off
        switches[.disk]?.state = prefs.showDisk ? .on : .off
        switches[.context]?.state = prefs.showContext ? .on : .off
        switches[.model]?.state = prefs.showModel ? .on : .off
        switches[.origin]?.state = prefs.showOrigin ? .on : .off
        switches[.groupT3]?.state = prefs.groupT3 ? .on : .off
        switches[.groupCowork]?.state = prefs.groupCowork ? .on : .off
        switches[.unreadCowork]?.state = prefs.showUnreadCowork ? .on : .off
        switches[.hideList]?.state = prefs.useHideList ? .on : .off
        switches[.ownWindows]?.state = prefs.ownWindows ? .on : .off
        switches[.closeWindows]?.state = prefs.closeWindows ? .on : .off
        switches[.tidyButton]?.state = prefs.showTidyButton ? .on : .off
        switches[.effort]?.state = prefs.showEffort ? .on : .off
        switches[.subagents]?.state = prefs.showSubagents ? .on : .off
        switches[.subagentTime]?.state = prefs.showSubagentTime ? .on : .off
        switches[.vscode]?.state = prefs.showVSCode ? .on : .off
        switches[.chatgpt]?.state = prefs.showChatGPT ? .on : .off
        switches[.cowork]?.state = prefs.showCowork ? .on : .off
        switches[.t3]?.state = prefs.showT3 ? .on : .off
        switches[.chatButton]?.state = prefs.showChatButton ? .on : .off
        switches[.codeButton]?.state = prefs.showCodeButton ? .on : .off
        switches[.quietButton]?.state = prefs.showQuietButton ? .on : .off
        switches[.focusButton]?.state = prefs.showFocusButton ? .on : .off
        switches[.rename]?.state = prefs.renameByDoubleClick ? .on : .off
        switches[.lines]?.state = prefs.showLines ? .on : .off
        switches[.t3AtEnd]?.state = prefs.t3AtEnd ? .on : .off
        renameDemo?.active = prefs.renameByDoubleClick
        switches[.login]?.state = LoginItem.isOn ? .on : .off
    }

    @objc private func switched(_ sender: NSSwitch) {
        guard let option = SettingsOption(rawValue: sender.tag) else { return }
        let on = sender.state == .on
        let prefs = Prefs.shared
        switch option {
        case .island:
            prefs.showIsland = on
            // Mindestens eine Anzeige bleibt immer an.
            if !on, !prefs.showWidget { prefs.showWidget = true }
        case .widget:
            prefs.showWidget = on
            if !on, !prefs.showIsland { prefs.showIsland = true }
        case .memory:
            prefs.showMemory = on
        case .memoryGB:
            prefs.showMemoryGB = on
        case .temperature:
            prefs.showTemperature = on
        case .disk:
            prefs.showDisk = on
        case .context:
            prefs.showContext = on
        case .model:
            prefs.showModel = on
        case .origin:
            prefs.showOrigin = on
        case .groupT3:
            prefs.groupT3 = on
        case .groupCowork:
            prefs.groupCowork = on
        case .unreadCowork:
            prefs.showUnreadCowork = on
        case .hideList:
            prefs.useHideList = on
        case .ownWindows:
            prefs.ownWindows = on
        case .closeWindows:
            prefs.closeWindows = on
        case .tidyButton:
            prefs.showTidyButton = on
        case .effort:
            prefs.showEffort = on
        case .subagents:
            prefs.showSubagents = on
        case .subagentTime:
            prefs.showSubagentTime = on
        case .vscode:
            prefs.showVSCode = on
        case .chatgpt:
            prefs.showChatGPT = on
        case .cowork:
            prefs.showCowork = on
        case .t3:
            prefs.showT3 = on
        case .chatButton:
            prefs.showChatButton = on
        case .codeButton:
            prefs.showCodeButton = on
        case .quietButton:
            prefs.showQuietButton = on
            // Ohne Knopf ließe sich die Ruhe nicht mehr beenden.
            if !on { prefs.quietSince = nil }
        case .focusButton:
            prefs.showFocusButton = on
        case .rename:
            prefs.renameByDoubleClick = on
        case .lines:
            prefs.showLines = on
        case .t3AtEnd:
            prefs.t3AtEnd = on
        case .login:
            LoginItem.set(on)
        }
        sync()
        if option != .login { onChange?() }
    }

    @objc private func languageChosen(_ sender: NSPopUpButton) {
        guard let i = sender.selectedItem?.tag, Language.allCases.indices.contains(i) else { return }
        choose(language: Language.allCases[i])
    }

    func choose(language: Language) {
        Prefs.shared.language = language
        Language.chosen = language
        onLanguage?()
        reloadIfOpen()
    }

    @objc private func closeIdleChosen(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.tag, minutes >= 0 else { return }
        Prefs.shared.closeMinutes = minutes
        onChange?()
    }

    @objc private func lifetimeChosen(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.tag, minutes > 0 else { return }
        Prefs.shared.doneMinutes = minutes
        onChange?()
    }

    @objc private func quitClicked() {
        onQuit?()
    }

    /// Im Alltag schließt sich das Fenster, sobald der Nutzer woanders hinklickt.
    private var closesOnResignKey = true

    /// Geschlossen wird das Fenster ganz abgebaut. Behalten kostet es rund 30 MB, neu aufgebaut wird es ohnehin
    /// bei jedem Öffnen. Erst im nächsten Durchlauf, denn das Schließen kann aus einem seiner Knöpfe kommen.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? SettingsPanel else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.panel === closing, !closing.isVisible else { return }
                self.switches = [:]
                closing.delegate = nil
                closing.contentView = nil
                self.panel = nil
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if closesOnResignKey { panel?.close() }
    }

    // MARK: Prüfhilfen

    /// Nur für Prüfungen: Kennungen hinter den Knöpfen "Einblenden" der Ausblendliste, von oben nach unten.
    func unhideButtonsForTesting() -> [String] {
        guard let bg = panel?.contentView else { return [] }
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.flatMap { sub -> [NSButton] in
                if let b = sub as? NSButton, b.action == #selector(unhideClicked(_:)) { return [b] }
                return buttons(sub)
            }
        }
        return buttons(bg).sorted { $0.frame.minY < $1.frame.minY }.compactMap { $0.identifier?.rawValue }
    }

    /// Nur für Prüfungen: klickt "Einblenden" neben dem Eintrag mit dieser Kennung.
    func pressUnhideForTesting(id: String) {
        guard let bg = panel?.contentView else { return }
        func find(_ view: NSView) -> NSButton? {
            for sub in view.subviews {
                if let b = sub as? NSButton, b.identifier?.rawValue == id { return b }
                if let b = find(sub) { return b }
            }
            return nil
        }
        find(bg)?.performClick(nil)
    }

    /// Nur für Prüfungen: Läuft die Vorführung zum Umbenennen, und wie deutlich ist sie zu sehen?
    var demoForTesting: (running: Bool, alpha: CGFloat)? { renameDemo.map { ($0.runningForTesting, $0.alphaValue) } }

    /// Nur für Prüfungen: der Inhalt des Fensters als PNG in Base64, so wie ihn die Grafikschicht gerade zeigt.
    func pictureForTesting() -> String? { panel?.contentView.flatMap(TestPicture.png) }

    func freezeDemoForTesting(at second: Double) { renameDemo?.freezeForTesting(at: second) }

    /// Nur für Prüfungen: legt einen Schalter um.
    func pressSwitchForTesting(_ option: SettingsOption) {
        switches[option]?.performClick(nil)
    }

    /// Nur für Prüfungen: zieht das Fenster um `delta`, so wie es die Maus in zwei Schritten täte.
    func dragForTesting(by delta: NSPoint) {
        guard let panel, let bg = panel.contentView as? SettingsBackground else { return }
        let start = NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 20)
        bg.beginDrag(mouse: start)
        bg.continueDrag(mouse: NSPoint(x: start.x + delta.x / 2, y: start.y + delta.y / 2))
        bg.continueDrag(mouse: NSPoint(x: start.x + delta.x, y: start.y + delta.y))
        bg.endDrag()
    }

    /// Nur für Prüfungen: schickt einen echten Mausklick auf die erste Beschriftung durch das Fenster,
    /// so wie macOS ihn zustellt, und meldet, ob er das Verschieben beginnt und das Loslassen es beendet.
    func pressOnLabelForTesting() -> (pressStartsDrag: Bool, releaseEndsDrag: Bool) {
        guard let panel, let bg = panel.contentView as? SettingsBackground,
              let label = bg.subviews.first(where: { $0 is NSTextField }) else { return (false, false) }
        let p = bg.convert(NSPoint(x: label.frame.midX, y: label.frame.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return (false, false) }
        panel.sendEvent(down)
        let started = bg.isDragging
        panel.sendEvent(up)
        return (started, !bg.isDragging)
    }

    /// Nur für Prüfungen: Wer bekommt einen Klick? Beschriftungen und freie Fläche gehören zum Verschieben,
    /// Schalter und Auswahllisten behalten ihre Klicks.
    func hitTargetsForTesting() -> (labelsMoveWindow: Bool, controlsKeepClicks: Bool) {
        guard let bg = panel?.contentView as? SettingsBackground else { return (false, false) }
        func hit(_ view: NSView) -> NSView? {
            bg.hitTest(bg.convert(NSPoint(x: view.frame.midX, y: view.frame.midY), to: bg.superview))
        }
        let labels = bg.subviews.compactMap { $0 as? NSTextField }
        let controls = bg.subviews.filter { $0 is NSSwitch || $0 is NSPopUpButton || $0 is NSButton }
        return (!labels.isEmpty && labels.allSatisfy { hit($0) === bg },
                !controls.isEmpty && controls.allSatisfy { c in hit(c).map { $0 === c || $0.isDescendant(of: c) } ?? false })
    }
}
