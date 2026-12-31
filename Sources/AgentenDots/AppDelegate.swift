import AppKit
import AgentenDotsCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let island = IslandController()
    let widget = WidgetController()
    let settings = SettingsController()
    private var watcher: EventWatcher?
    private var timer: Timer?
    private let probe = SystemProbe()
    private let subagentPopup = SubagentPopup()
    let nameEditor = NameEditor()
    let focus = FocusController()
    /// Nur für Prüfungen: die zuletzt in der Liste angeklickte Sitzung.
    private var clickedChildForTesting: String?
    private var readoutTimer: Timer?
    /// Einmaliger Wecker für das Ende einer befristeten Ruhe (Augen-Knopf).
    private var quietTimer: Timer?
    private var windowPlanner = OwnWindowPlanner()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        Language.chosen = Prefs.shared.language

        // Diagnose: einmal zu einer Sitzung springen und beenden.
        if let i = args.firstIndex(of: "--springe"), i + 1 < args.count {
            let ok = Jumper.open(host: args[i + 1])
            print(ok ? "Link an die Claude-App übergeben" : "Ungültige Sitzungs-ID, nur die Claude-App geöffnet")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { exit(0) }
            return
        }

        // Diagnose: Anmeldeobjekt ein- oder austragen bzw. nur den Stand ausgeben, dann beenden.
        if let i = args.firstIndex(of: "--anmeldestart"), i + 1 < args.count {
            if args[i + 1] != "stand" { LoginItem.set(args[i + 1] == "an") }
            print("anmeldestart=\(LoginItem.isOn ? "an" : "aus")")
            exit(0)
        }

        // Diagnose: eine Sitzung der Claude-App umbenennen und beenden.
        if let i = args.firstIndex(of: "--benenne"), i + 2 < args.count {
            guard let title = SessionNaming.newTitle(args[i + 2], current: "") else { print("name=ungültig"); exit(1) }
            model.titles.cliSession(host: args[i + 1]) { session, _ in
                guard let session else { print("name=\(SessionNaming.Outcome.notFound)"); exit(1) }
                NameSender.send(session: session, title: title) { print("name=\($0)"); exit($0 == .written ? 0 : 1) }
            }
            return
        }

        // Nie zweimal laufen.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }

        let jump: (Row) -> Void = { [weak self] row in
            self?.focus.lift()
            if row.origin == SessionOrigin.codex {
                Jumper.openChatGPT(sessionKey: row.id)
            } else if row.origin == SessionOrigin.vscode {
                Jumper.openVSCode(folder: row.folder)
            } else if row.origin == SessionOrigin.t3 {
                Jumper.openT3()
            } else if row.origin == SessionOrigin.cowork {
                Jumper.openCowork(sessionKey: row.id)
            } else {
                Jumper.open(host: row.host)
            }
            self?.model.acknowledge(id: row.id)
        }
        // Markierung sofort sichtbar schalten, ohne die übliche Viertelsekunde Bündelung.
        let mark: (String) -> Void = { [weak self] id in
            self?.model.cycleMark(id: id)
            self?.refreshNow()
        }
        island.onMark = mark
        widget.onMark = mark
        island.onSubagents = { [weak self] info in
            if let info {
                self?.subagentPopup.show(row: info.row, rowFrame: info.rowFrame, islandFrame: info.islandFrame)
            } else {
                self?.subagentPopup.hide()
            }
            // Die Insel kennt den Platz der Liste, damit sie erkennt, ob die Maus auf dem Weg dorthin ist.
            self?.island.listFrame = self?.subagentPopup.frame
        }
        // Liste der Sitzungen einer Sammelzeile: Solange die Maus darauf steht, bleibt die Insel offen.
        // Ein Klick springt zu dieser Sitzung (Cowork) oder holt die App nach vorn (T3 Code).
        subagentPopup.onHover = { [weak self] in self?.island.holdList($0) }
        subagentPopup.onClick = { [weak self] group, target in
            guard let self else { return }
            self.clickedChildForTesting = target
            self.focus.lift()
            if !CommandLine.arguments.contains("--selbsttest-liste") {
                if group.origin == SessionOrigin.cowork {
                    Jumper.openCowork(sessionKey: target)
                } else if group.origin == SessionOrigin.t3 {
                    Jumper.openT3()
                }
            }
            self.model.acknowledge(id: group.id)
        }
        let dismiss: (String) -> Void = { [weak self] in self?.dismiss(id: $0) }
        let hide: (String) -> Void = { [weak self] in
            self?.model.hide(id: $0)
            self?.settings.reloadIfOpen()
        }
        let quit: () -> Void = { NSApp.terminate(nil) }
        let openSettings: (NSRect) -> Void = { [weak self] in self?.settings.toggle(below: $0) }

        // Nach dem Umsortieren sofort neu zeichnen, damit die Zeile nicht kurz zurückspringt.
        let move: (String, Int) -> Void = { [weak self] id, index in
            self?.model.move(id: id, to: index)
            self?.refreshNow()
        }
        island.onMove = move
        widget.onMove = move
        island.onButton = { [weak self] id in
            // Alle übrigen Knöpfe öffnen etwas, womöglich auf dem schwarzen Bildschirm.
            if ![FooterButton.tidyID, FooterButton.quietID, FooterButton.focusID].contains(id) { self?.focus.lift() }
            switch id {
            case FooterButton.newChat.id: Jumper.open(link: DeepLink.newChatURL)
            case FooterButton.newCode.id: Jumper.open(link: DeepLink.newCodeURL())
            case FooterButton.tidyID: self?.tidyWindows()
            case FooterButton.quietID: self?.toggleQuiet()
            case FooterButton.focusID: self?.focus.toggle()
            default: break
            }
        }
        island.onQuietMinutes = { [weak self] minutes in
            Prefs.shared.quietMinutes = minutes
            // Läuft die Ruhe schon, zählt die neue Dauer ab jetzt.
            if Prefs.shared.quietSince != nil { Prefs.shared.quietSince = Date().timeIntervalSince1970 }
            self?.updateQuiet()
        }
        island.onQuietScreens = { [weak self] screens in
            Prefs.shared.quietScreens = screens
            self?.updateQuiet()
        }
        island.onFocusScreen = { [weak self] in self?.focus.rebuild() }
        focus.onChange = { [weak self] in self?.updateFooterButtons() }
        island.onJump = jump
        island.onDismiss = dismiss
        island.onHide = hide
        island.onQuit = quit
        island.onSettings = openSettings
        widget.onJump = jump
        widget.onDismiss = dismiss
        widget.onHide = hide
        widget.onQuit = quit
        widget.onSettings = openSettings
        island.onRename = { [weak self] row, view in
            self?.editName(row, level: .screenSaver, place: { [weak view] in view?.nameFrame(of: row.id) }, hold: { [weak view] in view?.holdForEditing($0) })
        }
        widget.onRename = { [weak self] row, view in
            self?.editName(row, level: view.window?.level ?? .normal, place: { [weak view] in view?.nameFrame(of: row.id) }, hold: { _ in })
        }
        nameEditor.onCommit = { [weak self] id, name in
            if ListLines.isLine(id) { self?.model.renameLine(id: id, to: name) } else { self?.model.rename(id: id, to: name) }
            self?.refreshNow()
        }
        island.onAddLine = { [weak self] id, view in self?.addLine(above: id) { view.onRenameLine?($0) } }
        widget.onAddLine = { [weak self] id, view in self?.addLine(above: id) { view.onRenameLine?($0) } }
        island.onRenameLine = { [weak self] line, view in
            self?.editName(line, level: .screenSaver, place: { [weak view] in view?.lineNameFrame(of: line.id) }, hold: { [weak view] in view?.holdForEditing($0) })
        }
        widget.onRenameLine = { [weak self] line, view in
            self?.editName(line, level: view.window?.level ?? .normal, place: { [weak view] in view?.lineNameFrame(of: line.id) }, hold: { _ in })
        }
        let removeLine: (String) -> Void = { [weak self] id in
            self?.model.removeLine(id: id)
            self?.refreshNow()
        }
        island.onRemoveLine = removeLine
        widget.onRemoveLine = removeLine
        // Ließ sich der Name nicht ändern, steht wieder der alte da. Der Ton sagt, dass das kein Versehen der Anzeige ist.
        model.onRenameFailed = { _ in NSSound.beep() }
        settings.onQuit = quit
        settings.hiddenEntries = { [weak self] in self?.model.hidden.entries ?? [] }
        settings.onUnhide = { [weak self] in self?.model.unhide(id: $0) }
        settings.onLanguage = { [weak self] in
            guard let self else { return }
            self.model.titles.forgetLabels()
            self.settings.onChange?()
            // Auch was sich inhaltlich nicht geändert hat, trägt jetzt andere Wörter.
            for window in NSApp.windows { window.contentView?.redrawEverything() }
        }
        settings.onChange = { [weak self] in
            self?.model.applyLifetime()
            self?.applyPrefs()
            self?.updateReadouts()
            self?.refreshNow()
        }
        // Systemwerte werden nur gemessen, solange eine Liste offen ist.
        island.onExpandedChange = { [weak self] expanded in self?.setReadoutsRunning(expanded) }

        model.onChange = { [weak self] in self?.scheduleRefresh() }

        let watcher = EventWatcher(dir: Paths.stateDir)
        watcher.onEvents = { [weak self] in self?.model.apply($0) }
        self.watcher = watcher
        watcher.start()

        // Nach dem Einlesen der Vorgeschichte: Altes aufräumen. Läuft Claude nicht, gibt es keine Sitzungen.
        model.tick()
        if !claudeIsRunning { model.clearClaudeAppSessions() }
        // Sitzungen aufnehmen, die schon offen sind, sich aber noch nie gemeldet haben.
        // Die Testfassung arbeitet mit erfundenen Sitzungen und lässt das aus, außer es wird ausdrücklich verlangt.
        let isTestBuild = Paths.stateFolder != "AgentenDots"
        if claudeIsRunning, !isTestBuild || args.contains("--mit-startabgleich") {
            model.awaitingBootstrap = true
            model.titles.scanRecentSessions { [weak self] infos in self?.model.bootstrap(infos) }
        } else {
            model.bootstrap([])
        }

        applyPrefs()
        island.rebuild()
        refresh()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Zeigt der Anmeldestart noch auf einen alten Ort der App (umbenannt, verschoben), wird er erneuert.
        LoginItem.renewIfMoved()

        // Ein seltener Takt nur zum Aufräumen nach Zeitablauf.
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // Diagnose für Bildschirmfotos: Insel aufklappen bzw. Einstellungen öffnen.
        if args.contains("--zeige-aufgeklappt") { island.expandAllForTesting() }
        if args.contains("--zeige-ziehen") { island.showDragForTesting() }
        if args.contains("--zeige-subagenten") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated { self.island.showSubagentsForTesting() }
            }
        }
        // Diagnose für Bildschirmfotos: eine fertige Sitzung einfach, eine arbeitende doppelt markieren.
        if args.contains("--zeige-markierung") {
            let rows = model.currentRows()
            if let done = rows.first(where: { $0.status == .done }), done.mark == 0 { model.cycleMark(id: done.id) }
            if let working = rows.first(where: { $0.status == .working }) {
                for _ in 0..<max(0, 2 - working.mark) { model.cycleMark(id: working.id) }
            }
            refreshNow()
        }
        if args.contains("--zeige-einstellungen") { settings.open(below: defaultSettingsAnchor, makeKey: false) }

        // Diagnose: Platz und Verschieben der Einstellungen durchspielen, Ergebnis ausgeben, beenden.
        if args.contains("--selbsttest-einstellungen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let report = self.settingsSelfTest()
                    for line in report { print(line) }
                    exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
                }
            }
        }

        // Diagnose: Ziehen und Klick mit künstlichen Mausereignissen durchspielen, Ergebnis ausgeben, beenden.
        if args.contains("--selbsttest-ziehen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let report = self.island.dragSelfTest()
                    for line in report { print(line) }
                    print("reihenfolge=" + self.model.currentRows().map(\.id).joined(separator: ","))
                    exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
                }
            }
        }

        // Diagnose: Ausblenden über das Menü am Statustext, Ausblendliste in den Einstellungen, beenden.
        if args.contains("--selbsttest-ausblenden") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let report = self.hideSelfTest()
                    for line in report { print(line) }
                    exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
                }
            }
        }

        // Diagnose: Augen-Knopf, sein Menü und das Ende der Ruhe durchspielen, beenden.
        if args.contains("--selbsttest-auge") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let report = self.quietSelfTest()
                    for line in report { print(line) }
                    exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
                }
            }
        }

        // Diagnose: Fokus-Knopf, sein Menü, hell und wieder schwarz durchspielen, beenden.
        if args.contains("--selbsttest-fokus") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                let report = await self.focusSelfTest()
                for line in report { print(line) }
                exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
            }
        }

        // Diagnose: Schließen samt Fenster und den Knopf "Fenster aufräumen" durchspielen, beenden.
        if args.contains("--selbsttest-fenster") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let report = self.windowSelfTest()
                    for line in report { print(line) }
                    exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
                }
            }
        }

        // Diagnose: Namen per Doppelklick ändern, bis in die Dateien von Claude Code (im Testordner), beenden.
        if args.contains("--selbsttest-namen") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                let report = await self.renameSelfTest()
                for line in report { print(line) }
                exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
            }
        }

        // Diagnose: Trennlinien setzen, benennen, ziehen, entfernen, beenden.
        if args.contains("--selbsttest-linien") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                let report = await self.lineSelfTest()
                for line in report { print(line) }
                exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
            }
        }

        if args.contains("--selbsttest-t3") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                let report = await self.t3SelfTest()
                for line in report { print(line) }
                exit(report.contains { $0.hasPrefix("FEHLER") } ? 1 : 0)
            }
        }

        // Diagnose: die offene Liste als Bild (PNG in Base64), mit Trennlinien über den genannten Zeilen, beenden.
        // Beispiel: "--bild-liste 1=Kunden,3=".
        if let i = args.firstIndex(of: "--bild-liste"), i + 1 < args.count {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                let rows = self.model.currentRows(), prefs = Prefs.shared, saved = (prefs.rowOrder, prefs.rowLines)
                for part in args[i + 1].split(separator: ",") {
                    let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                    guard let n = Int(pair[0]), rows.indices.contains(n - 1), let line = self.model.addLine(above: rows[n - 1].id) else { continue }
                    self.model.renameLine(id: line.id, to: pair.count > 1 ? pair[1] : "")
                }
                self.refreshNow()
                self.island.expandAllForTesting()
                try? await Task.sleep(for: .seconds(0.7))
                print(self.island.viewForTesting.flatMap(TestPicture.png) ?? "")
                (prefs.rowOrder, prefs.rowLines) = saved
                UserDefaults.standard.synchronize()
                exit(0)
            }
        }

        // Diagnose: Einstellungen als Bild (PNG in Base64), die Vorführung angehalten bei dieser Sekunde, beenden.
        if let i = args.firstIndex(of: "--bild-einstellungen"), i + 1 < args.count, let second = Double(args[i + 1]) {
            Task { @MainActor in
                self.settings.open(below: self.defaultSettingsAnchor, makeKey: false)
                try? await Task.sleep(for: .seconds(0.7))
                self.settings.freezeDemoForTesting(at: second)
                try? await Task.sleep(for: .seconds(0.5))
                print(self.settings.pictureForTesting() ?? "")
                exit(0)
            }
        }

        // Diagnose: Liste der Sitzungen einer Sammelzeile durchspielen (Maus hinüber, Klick, Maus weg), beenden.
        if args.contains("--selbsttest-liste") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated { self.listSelfTest() }
            }
        }

        // Diagnose: Liste und Einstellungen mehrmals öffnen und schließen, danach den bleibenden Speicher ausgeben, beenden.
        if args.contains("--selbsttest-speicher") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated { self.memorySelfTest() }
            }
        }

        // Diagnose: Zustand ausgeben und beenden.
        if args.contains("--bericht") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    let rows = self.model.currentRows()
                    // Mehrmals lesen: die Sensoren müssen auch beim wiederholten Zugriff stabil bleiben.
                    for _ in 0..<20 { _ = self.probe.temperature(); _ = self.probe.memoryPercent() }
                    print("ram=\(self.probe.memoryPercent().map(String.init) ?? "-") temp=\(self.probe.temperature().map(String.init) ?? "-") platte=\(self.probe.diskFreeBytes().map { String(Int($0 / 1_000_000_000)) } ?? "-") stufe=\(self.probe.thermalFallback ?? "-")")
                    for row in rows { print("\(row.status.rawValue)\t\(row.id)\t\(row.title)") }
                    print("kontext=" + rows.map { $0.context.map { String(Int(($0 * 100).rounded())) } ?? "-" }.joined(separator: ","))
                    // Knöpfe der Fußzeile; ein Ausrufezeichen heißt gelb hervorgehoben.
                    print("knoepfe=" + self.island.extraButtons.map { $0.id + ($0.warn ? "!" : "") }.joined(separator: ","))
                    // Sammelzeilen mit der Zahl ihrer Unterhaltungen und deren Namen.
                    print("gruppen=" + rows.filter { $0.childHeading != nil }
                        .map { "\($0.id):\($0.subagents.count):\($0.subagents.map(\.name).joined(separator: "|"))" }.joined(separator: ","))
                    // Modell und Reasoning-Stufe je Zeile und je Sitzung einer Sammelzeile.
                    print("modelle=" + rows.flatMap { row in
                        [(row.title, row.detail)] + (row.childHeading == nil ? [] : row.subagents.map { ($0.name, $0.detail) })
                    }.compactMap { name, detail in detail.map { "\(name)=\($0)" } }.joined(separator: ","))
                    // Sitzungen mit grauem Punkt: fertig und so lange ruhig, dass das Schließen vorgeschlagen wird.
                    print("grau=" + rows.filter(\.suggestClose).map(\.id).joined(separator: ","))
                    // Eigene Fenster der Claude-App: Anzahl laut Fensterliste, "-" heißt nicht lesbar.
                    print("fenster=\(ClaudeWindows.read(home: Paths.home).map { String($0.count) } ?? "-")")
                    print("sitzungen=\(rows.count)")
                    exit(0)
                }
            }
        }
    }

    /// Erneuter Start der App im Finder öffnet die Einstellungen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !settings.isOpen { settings.open(below: defaultSettingsAnchor) }
        return false
    }

    /// Platz der Anzeige, unter dem die Einstellungen erscheinen, wenn sie nicht aus Insel oder Widget
    /// heraus geöffnet werden: die Insel, sonst das Widget, sonst die Mitte des oberen Bildschirmrands.
    var defaultSettingsAnchor: NSRect {
        if let frame = island.settingsAnchor ?? widget.settingsAnchor { return frame }
        let v = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSRect(x: v.midX, y: v.maxY - 1, width: 1, height: 1)
    }

    /// Nur für Prüfungen: Eine fertige Cowork-Zeile über das Menü am Statustext ausblenden, die Ausblendliste
    /// aus- und wieder einschalten, die Zeile in den Einstellungen wieder einblenden. Dazu der Schalter für
    /// ungelesene Cowork-Antworten. Am Ende ist alles wie vorher.
    private func hideSelfTest() -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        let prefs = Prefs.shared
        let saved = (prefs.useHideList, prefs.showUnreadCowork, prefs.hiddenSessions)
        defer {
            prefs.useHideList = saved.0
            prefs.showUnreadCowork = saved.1
            prefs.hiddenSessions = saved.2
            settings.close()
        }
        prefs.useHideList = true
        prefs.showUnreadCowork = true
        func ids() -> [String] { model.currentRows().map(\.id) }
        guard let target = model.currentRows().first(where: { $0.origin == SessionOrigin.cowork && $0.status == .done }) else {
            return ["FEHLER keine fertige Cowork-Zeile für den Selbsttest"]
        }
        check(island.statusMenuTitlesForTesting(id: target.id) == ["Schließen", "Ausblenden"],
              "Menü am Statustext: „Ausblenden“ steht unter „Schließen“")
        island.pickStatusMenuForTesting(id: target.id, title: "Ausblenden")
        check(!ids().contains(target.id) && model.hidden.contains(target.id), "„Ausblenden“ nimmt die Zeile weg und in die Liste auf")
        check(HiddenSessions(stored: prefs.hiddenSessions).contains(target.id), "Ausblendliste ist gespeichert")
        settings.open(below: defaultSettingsAnchor, makeKey: false)
        check(settings.unhideButtonsForTesting() == model.hidden.entries.map(\.id), "Einstellungen zeigen die Ausblendliste mit „Einblenden“")
        if let frame = settings.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            check(screen.visibleFrame.insetBy(dx: 7, dy: 7).contains(frame), "Einstellungen passen ganz auf den Bildschirm")
        }
        prefs.useHideList = false
        check(ids().contains(target.id), "Ausblendliste aus: die Zeile ist wieder da")
        check(island.statusMenuTitlesForTesting(id: target.id) == ["Schließen"], "Ausblendliste aus: kein „Ausblenden“ im Menü")
        prefs.useHideList = true
        check(!ids().contains(target.id), "Ausblendliste wieder an: die Zeile ist wieder weg")
        settings.pressUnhideForTesting(id: target.id)
        check(ids().contains(target.id) && !model.hidden.contains(target.id), "„Einblenden“ in den Einstellungen holt die Zeile zurück")
        check(!settings.unhideButtonsForTesting().contains(target.id), "Die Liste in den Einstellungen ist danach aktuell")
        let waiting = model.currentRows().filter { $0.origin == SessionOrigin.cowork && $0.status != .done }.map(\.id)
        prefs.showUnreadCowork = false
        let without = ids()
        check(!without.contains(target.id) && waiting.allSatisfy(without.contains),
              "Ungelesene Cowork-Antworten aus: nur „fertig“ fehlt, „arbeitet“ und „wartet“ bleiben")
        prefs.showUnreadCowork = true
        check(ids().contains(target.id), "Ungelesene Cowork-Antworten an: die Zeile ist wieder da")
        return report
    }

    /// Nur für Prüfungen: Schließen über das Menü am Statustext und über das ×, danach der Knopf "Fenster aufräumen".
    /// Die Fensterliste ist vorgegeben, verschickt wird nichts. Braucht die fünf Sitzungen aus "simulate.sh demo".
    private func windowSelfTest() -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        let prefs = Prefs.shared
        let saved = (prefs.closeWindows, prefs.showTidyButton, prefs.ownWindows, prefs.dismissed)
        defer {
            (prefs.closeWindows, prefs.showTidyButton, prefs.ownWindows, prefs.dismissed) = saved
            settings.close()
        }
        (prefs.closeWindows, prefs.showTidyButton, prefs.ownWindows) = (true, true, true)
        func window(_ ids: String...) -> ClaudeWindows.Listed { .init(sessions: Set(ids), titles: Set(ids), bounds: nil) }
        func host(_ n: Int) -> String { "local_demo-\(n)" }
        func sent() -> [WindowLink] { defer { sentLinksForTesting = [] }; return sentLinksForTesting }
        func press() -> [WindowLink] { island.onButton?(FooterButton.tidyID); return sent() }
        listedForTesting = [window(host(1)), window(host(2)), window(host(5)), window("local_alt"), window(host(3), "local_alt2"),
                            .init(sessions: [], titles: ["Chat"], bounds: nil, foreign: true)]
        guard model.currentRows().count == 5, let done = model.currentRows().first(where: { $0.status == .done }) else {
            return ["FEHLER fünf Demo-Sitzungen erwartet"]
        }

        check(press() == [.tidy(keep: Set((1...5).map(host)), open: [host(4)])],
              "Knopf: Alle angezeigten Sitzungen behalten ihr Fenster, die eine ohne Fenster bekommt eines")
        let tidy = listedWindows().flatMap(model.windowTidy)
        check(WindowTidy.help(tidy, opensMissing: true) == "Fenster aufräumen: 1 schließen, 1 öffnen", "Erklärung zum Knopf nennt die Zahlen")
        prefs.ownWindows = false
        check(press() == [.tidy(keep: Set((1...5).map(host)), open: [])], "Ohne „Aktive Sitzungen in eigenem Fenster“ öffnet der Knopf keine")
        prefs.ownWindows = true

        check(island.statusMenuTitlesForTesting(id: done.id).first == "Schließen", "Menü am Statustext beginnt mit „Schließen“")
        island.pickStatusMenuForTesting(id: done.id, title: "Schließen")
        check(!model.currentRows().contains { $0.id == done.id } && sent() == [.close(host(5))], "Rechtsklick → „Schließen“ schließt Punkt und Fenster")
        check(press() == [.tidy(keep: Set((1...4).map(host)), open: [host(4)])], "Danach zählt die geschlossene Sitzung beim Aufräumen nicht mehr")

        // Das × und das Menü melden über dieselbe Stelle.
        let rows = model.currentRows()
        island.onDismiss?(rows.first { model.claudeSessions(behind: $0.id).first?.host == host(1) }?.id ?? "")
        check(sent() == [.close(host(1))], "Das × schließt Punkt und Fenster, auch bei einer arbeitenden Sitzung")
        let now = Date().timeIntervalSince1970
        let again = windowPlanner.needsCheck(active: [host(1)], now: now)
        check(!again, "Meldet sich die arbeitende Sitzung wieder, geht ihr Fenster nicht gleich wieder auf")

        prefs.closeWindows = false
        island.onDismiss?(rows.first { model.claudeSessions(behind: $0.id).first?.host == host(2) }?.id ?? "")
        check(sent().isEmpty && model.currentRows().count == 2, "Schalter aus: Der Punkt geht zu, das Fenster bleibt")

        settings.open(below: defaultSettingsAnchor, makeKey: false)
        if let frame = settings.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            check(screen.visibleFrame.insetBy(dx: 7, dy: 7).contains(frame), "Einstellungen passen ganz auf den Bildschirm")
        }
        settings.pressSwitchForTesting(.closeWindows)
        check(prefs.closeWindows, "Schalter „Fenster mit dem Punkt schließen“ wirkt")
        settings.pressSwitchForTesting(.tidyButton)
        check(!island.extraButtons.contains { $0.id == FooterButton.tidyID }, "Schalter „Fenster aufräumen“ aus: Knopf weg")
        return report
    }

    /// Nur für Prüfungen: Klick und Doppelklick auf den Namen, Bearbeiten mit Enter und Esc, der Helfer samt Dateien im
    /// Testordner, der Schalter und die Vorführung in den Einstellungen. Braucht "simulate.sh namen" und "--testsitzungen".
    private func renameSelfTest() async -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let prefs = Prefs.shared
        let saved = prefs.renameByDoubleClick
        prefs.renameByDoubleClick = true
        defer {
            prefs.renameByDoubleClick = saved
            settings.close()
        }
        refreshNow()
        let a = "local_demo-1", b = "local_demo-2"
        func title(_ id: String) -> String? { model.currentRows().first { $0.id == id }?.title }
        guard title(a) == "Angebot", title(b) == "Website" else { return ["FEHLER Sitzungen aus „simulate.sh namen“ erwartet"] }
        let realJump = island.onJump
        var jumped: [String] = []
        island.onJump = { jumped.append($0.id) }
        defer { island.onJump = realJump }
        var failures: [SessionNaming.Outcome] = []
        model.onRenameFailed = { failures.append($0) }
        island.expandAllForTesting()

        island.clickNameForTesting(id: a, count: 1, x: 18)
        check(jumped == [a], "Klick auf den Punkt springt sofort zur Sitzung")
        jumped = []
        island.clickNameForTesting(id: a, count: 1)
        let early = jumped
        await pause(0.5)
        check(early.isEmpty && jumped == [a] && nameEditor.id == nil, "Klick auf den Namen springt nach kurzem Warten")
        jumped = []
        island.clickNameForTesting(id: a, count: 2)
        await pause(0.5)
        check(jumped.isEmpty && nameEditor.id == a && nameEditor.textForTesting == "Angebot", "Doppelklick öffnet das Feld mit dem Namen, ohne zu springen")
        check(nameEditor.frameForTesting.map { f in island.framesForTesting.contains { $0.contains(f) } } == true, "Das Feld liegt in der Insel")
        island.leaveForTesting()
        await pause(0.6)
        check(island.anyExpanded && nameEditor.id == a, "Die Insel bleibt beim Bearbeiten offen, auch wenn die Maus sie verlässt")

        let before = nameEditor.frameForTesting
        model.move(id: a, to: 2)
        refreshNow()
        check(nameEditor.id == a && nameEditor.frameForTesting?.minY != before?.minY, "Rückt die Zeile, rückt das Feld mit")
        model.move(id: a, to: 0)
        refreshNow()
        nameEditor.typeForTesting("Verworfen", enter: false)
        check(nameEditor.id == nil && title(a) == "Angebot", "Esc verwirft die Eingabe")

        island.expandAllForTesting()
        island.clickNameForTesting(id: a, count: 2)
        nameEditor.typeForTesting("  Angebot Müller 1/2 ", enter: true)
        check(nameEditor.id == nil && island.rows.first { $0.id == a }?.title == "Angebot Müller 1/2", "Enter übernimmt den neuen Namen sofort in die Liste")
        // Der Helfer im App-Paket schreibt in den Ordner der Testfassung.
        let session = "0f6a2c1e-1111-4222-8333-444455556666"
        let folder = Paths.stateDir.appendingPathComponent("projekte/-Users-test-Angebot")
        func text(_ path: String) -> String { (try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)) ?? "" }
        for _ in 0..<50 where text("\(session)/custom-title.json").isEmpty { await pause(0.2) }
        check(text("\(session)/custom-title.json").contains(#"{"customTitle":"Angebot Müller 1/2","at":"#), "Der Helfer hat die Namensdatei geschrieben")
        let lines = text("\(session).jsonl").split(separator: "\n")
        check(lines.count == 2 && lines.last?.hasPrefix(#"{"type":"custom-title","customTitle":"Angebot Müller 1/2""#) == true, "Das Protokoll hat genau eine Zeile mehr")
        check(title(a) == "Angebot Müller 1/2" && failures.isEmpty, "Bis zur Übernahme zeigt die Liste den neuen Namen")
        check((try? Data("x".utf8).write(to: folder.appendingPathComponent("darf-nicht"))) == nil, "AgentenDots selbst darf dort nicht schreiben")

        island.expandAllForTesting()
        island.clickNameForTesting(id: b, count: 2)
        nameEditor.typeForTesting("Geht nicht", enter: true)
        for _ in 0..<50 where failures.isEmpty { await pause(0.2) }
        check(failures == [.notFound] && title(b) == "Website", "Ohne Protokoll der Sitzung kommt der alte Name zurück")

        island.expandAllForTesting()
        island.clickNameForTesting(id: a, count: 2)
        nameEditor.typeForTesting("Daneben geklickt")
        island.pressHeaderForTesting()
        await pause(0.4)
        check(nameEditor.id == nil && title(a) == "Daneben geklickt", "Ein Klick daneben in die Insel speichert ebenfalls")

        if widget.enabled, prefs.widgetWide {
            widget.renameForTesting(id: a)
            check(nameEditor.id == a, "Doppelklick geht auch im breiten Widget")
            nameEditor.finish(save: false)
        }

        settings.open(below: defaultSettingsAnchor, makeKey: false)
        if let frame = settings.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            check(screen.visibleFrame.insetBy(dx: 7, dy: 7).contains(frame), "Einstellungen passen ganz auf den Bildschirm")
        }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        check(settings.demoForTesting.map { $0.running == !still && $0.alpha == 1 } == true, "Die Vorführung in den Einstellungen läuft")
        settings.pressSwitchForTesting(.rename)
        check(!prefs.renameByDoubleClick && settings.demoForTesting.map { !$0.running && $0.alpha < 1 } == true, "Schalter aus: Die Vorführung steht still")
        jumped = []
        island.expandAllForTesting()
        island.clickNameForTesting(id: a, count: 1)
        check(jumped == [a] && nameEditor.id == nil, "Schalter aus: Ein Klick auf den Namen springt wieder sofort")
        island.clickNameForTesting(id: a, count: 2)
        check(nameEditor.id == nil, "Schalter aus: Ein Doppelklick öffnet kein Feld")
        return report
    }

    /// Nur für Prüfungen: Fokus-Knopf mit vorgegebener Benutzung. Die Flächen bleiben durchsichtig ("--unsichtbar").
    private func focusSelfTest() async -> [String] {
        guard Hidden.on else { return ["FEHLER nur zusammen mit --unsichtbar"] }
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        let prefs = Prefs.shared, saved = (prefs.showFocusButton, prefs.focusScreen, prefs.focusPause)
        defer { (prefs.showFocusButton, prefs.focusScreen, prefs.focusPause) = saved }
        (prefs.showFocusButton, prefs.focusScreen, prefs.focusPause) = (true, .second, 5)
        applyPrefs()
        func symbol() -> String? { island.extraButtons.first { $0.id == FooterButton.focusID }?.symbol }
        func frames() -> [NSRect] { focus.curtainsForTesting.filter(\.isVisible).map(\.frame) }
        guard FocusController.isPossible else {
            island.pressFocusForTesting()
            check(symbol() == nil && frames().isEmpty, "Nur ein Bildschirm: kein Fokus-Knopf, nichts wird schwarz (Rest nur mit zwei Bildschirmen prüfbar)")
            return report
        }
        var usage: (mouse: Double?, keys: Double?) = (nil, nil)
        focus.usageForTesting = { usage }
        let main = NSScreen.screens[0].frame, others = NSScreen.screens.dropFirst().map(\.frame)
        check(symbol() == "tv" && frames().isEmpty, "Fokus aus: alles hell")

        island.pressFocusForTesting()
        check(symbol() == "tv.slash" && frames() == others, "Klick: Der Zweitbildschirm ist ganz bedeckt, der Hauptbildschirm frei")
        let level = focus.curtainsForTesting.first?.level.rawValue ?? 0
        check(level > NSWindow.Level.statusBar.rawValue && level < NSWindow.Level.popUpMenu.rawValue && level < island.levelForTesting,
              "Die Fläche liegt über Menüleiste und Dock, aber unter Menüs und Punkten")
        usage.mouse = 0
        focus.tickForTesting()
        check(frames() == others, "Die Maus allein macht nicht hell")

        usage = (nil, nil)
        focus.lift()
        check(frames().isEmpty && symbol() == "tv.slash", "Sitzung gewählt: hell, der Fokus läuft weiter")
        usage.mouse = 0
        try? await Task.sleep(for: .seconds(6))
        check(frames().isEmpty, "Solange dort die Maus benutzt wird, bleibt es hell")
        usage.mouse = nil
        try? await Task.sleep(for: .seconds(3))
        check(frames().isEmpty, "Eine kurze Pause genügt nicht")
        try? await Task.sleep(for: .seconds(4))
        check(frames() == others, "Nach fünf Sekunden ohne Benutzung wieder schwarz")

        usage.keys = 0
        focus.tickForTesting()
        check(frames().isEmpty, "Tippen in ein verdecktes Fenster macht hell")
        usage.keys = nil
        focus.toggle()
        focus.toggle()

        island.pickFocusMenuForTesting(title: "Hauptbildschirm")
        check(frames() == [main], "Menü „Hauptbildschirm“: Die Fläche wechselt sofort")
        screensChanged()
        check(frames() == [main] && symbol() == "tv.slash", "Bildschirmwechsel: Der Fokus bleibt bestehen")
        island.pickFocusMenuForTesting(title: "30 Sekunden")
        check(island.focusMenuForTesting() == ["*Hauptbildschirm", "Zweitbildschirm", "5 Sekunden", "10 Sekunden", "*30 Sekunden", "1 Minute", "5 Minuten"], "Menü zeigt die getroffene Wahl")
        island.pressFocusForTesting()
        check(symbol() == "tv" && frames().isEmpty, "Zweiter Klick beendet den Fokus")

        island.pressFocusForTesting()
        settings.open(below: defaultSettingsAnchor, makeKey: false)
        if let frame = settings.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            check(screen.visibleFrame.insetBy(dx: 7, dy: 7).contains(frame), "Einstellungen passen mit dem neuen Schalter auf den Bildschirm")
        }
        settings.pressSwitchForTesting(.focusButton)
        check(symbol() == nil && !focus.mode.isOn && frames().isEmpty, "Schalter aus: Knopf weg, alles hell")
        settings.pressSwitchForTesting(.focusButton)
        check(symbol() == "tv" && !focus.mode.isOn, "Schalter an: Knopf wieder da")
        settings.close()
        return report
    }

    /// Nur für Prüfungen: Augen-Knopf ein und aus, Bildschirmwahl, Ablauf der Zeit, Schalter in den Einstellungen.
    /// Am Ende ist alles wie vorher.
    private func quietSelfTest() -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        let prefs = Prefs.shared
        let saved = (prefs.showQuietButton, prefs.quietSince, prefs.quietMinutes, prefs.quietScreens)
        defer {
            (prefs.showQuietButton, prefs.quietSince, prefs.quietMinutes, prefs.quietScreens) = saved
        }
        (prefs.showQuietButton, prefs.quietSince, prefs.quietMinutes, prefs.quietScreens) = (true, nil, 0, .main)
        applyPrefs()
        let screens = island.quietForTesting.count
        let onlyMain = (0..<screens).map { $0 == 0 }
        func symbol() -> String? { island.extraButtons.first { $0.id == FooterButton.quietID }?.symbol }
        func widths() -> [CGFloat] { island.framesForTesting.map(\.width) }
        let normalWidths = widths()
        check(screens > 0 && symbol() == "eye" && !island.quietForTesting.contains(true), "Auge offen: Die Punkte sind zu sehen (\(screens) Bildschirme)")

        island.pressQuietForTesting()
        check(symbol() == "eye.slash" && island.quietForTesting == onlyMain, "Klick: Auge durchgestrichen, nur der Hauptbildschirm bleibt schwarz")
        check(Array(widths().dropFirst()) == Array(normalWidths.dropFirst()), "Die anderen Bildschirme bleiben unverändert")
        let allRows = island.rows
        let quietWidth = widths().first
        island.rows = Array(allRows.prefix(1))
        check(widths().first == quietWidth, "Schwarze Insel bleibt gleich breit, wenn Sitzungen kommen und gehen")
        island.rows = allRows
        screensChanged()
        check(island.quietForTesting == onlyMain, "Bildschirmwechsel: Die Ruhe bleibt bestehen")

        island.pickQuietMenuForTesting(title: "Nur Zweitbildschirm")
        check(island.quietForTesting == onlyMain.map { !$0 } && symbol() == "eye.slash" && widths().first == normalWidths.first,
              "Menü „Nur Zweitbildschirm“: Der Hauptbildschirm zeigt die Punkte, die anderen sind schwarz")
        check(island.quietMenuForTesting().suffix(3) == ["Nur Hauptbildschirm", "*Nur Zweitbildschirm", "Alle Bildschirme"], "Der Haken steht bei „Nur Zweitbildschirm“")
        screensChanged()
        check(island.quietForTesting == onlyMain.map { !$0 }, "Bildschirmwechsel: Auch „Nur Zweitbildschirm“ bleibt bestehen")

        island.pickQuietMenuForTesting(title: "Alle Bildschirme")
        check(!island.quietForTesting.contains(false), "Menü „Alle Bildschirme“: überall schwarz")
        island.pickQuietMenuForTesting(title: "30 Minuten")
        check(island.quietMenuForTesting() == ["10 Minuten", "15 Minuten", "*30 Minuten", "45 Minuten", "60 Minuten", "Unendlich", "Nur Hauptbildschirm", "Nur Zweitbildschirm", "*Alle Bildschirme"],
              "Menü zeigt alle Zeiten und die getroffene Wahl")
        let left = quietTimer?.fireDate.timeIntervalSinceNow ?? 0
        check(left > 1795 && left <= 1801, "Der Wecker steht auf 30 Minuten")

        // Eine Sekunde vor Ablauf ist es noch schwarz, danach erscheinen die Punkte wieder.
        prefs.quietSince = Date().timeIntervalSince1970 - 30 * 60 + 1
        updateQuiet()
        let before = !island.quietForTesting.contains(false)
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        check(before && !island.quietForTesting.contains(true) && symbol() == "eye" && prefs.quietSince == nil && quietTimer == nil,
              "Zeit abgelaufen: Die Punkte erscheinen von selbst wieder")
        check(widths() == normalWidths, "Danach hat jede Insel wieder ihre normale Breite")

        island.pressQuietForTesting()
        island.pressQuietForTesting()
        check(symbol() == "eye" && !island.quietForTesting.contains(true), "Zweiter Klick zeigt die Punkte sofort wieder")

        island.pressQuietForTesting()
        settings.open(below: defaultSettingsAnchor, makeKey: false)
        if let frame = settings.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            check(screen.visibleFrame.insetBy(dx: 7, dy: 7).contains(frame), "Einstellungen passen ganz auf den Bildschirm")
        }
        settings.pressSwitchForTesting(.quietButton)
        check(symbol() == nil && !island.quietForTesting.contains(true), "Schalter aus: Knopf weg, Punkte wieder da")
        settings.pressSwitchForTesting(.quietButton)
        check(symbol() == "eye" && !island.quietForTesting.contains(true), "Schalter an: Knopf wieder da, Punkte sichtbar")
        settings.close()
        return report
    }

    /// Nur für Prüfungen: Die Einstellungen stehen unter der Anzeige, bleiben stehen, wenn die Anzeige ihre
    /// Größe ändert, lassen sich ziehen und merken sich die gezogene Stelle nicht.
    private func settingsSelfTest() -> [String] {
        var report: [String] = []
        func check(_ ok: Bool, _ text: String) { report.append((ok ? "ok    " : "FEHLER ") + text) }
        guard let tool = island.settingsAnchor else { return ["FEHLER keine Insel für den Selbsttest"] }
        island.expandAllForTesting()

        // 1. Unter der aufgeklappten Insel, ohne sie zu berühren, ganz auf dem Bildschirm.
        settings.open(below: tool, makeKey: false)
        guard let first = settings.frame else { return ["FEHLER Einstellungen öffnen sich nicht"] }
        let screen = NSScreen.screens.first { $0.frame.intersects(tool) }?.visibleFrame ?? .zero
        check(first.maxY <= tool.minY && island.framesForTesting.allSatisfy { !$0.intersects(first) },
              "Einstellungen stehen unter der Insel und verdecken sie nicht (Abstand \(Int(tool.minY - first.maxY)) Punkte)")
        check(screen.contains(first), "Einstellungen stehen ganz auf dem Bildschirm")
        check(abs(first.midX - tool.midX) <= 1, "Einstellungen stehen mittig unter der Insel")

        // 2. Die Insel ändert ihre Größe: zuklappen, weniger Zeilen, aufklappen. Das Fenster bleibt stehen.
        let allRows = island.rows
        var stayed = true
        island.collapseAllForTesting()
        stayed = stayed && settings.frame == first
        island.rows = Array(allRows.prefix(1))
        island.expandAllForTesting()
        stayed = stayed && settings.frame == first
        island.rows = allRows
        stayed = stayed && settings.frame == first
        check(stayed, "Einstellungen bleiben stehen, wenn die Insel ihre Größe ändert")

        // 3. Ziehen verschiebt das Fenster genau um den Weg der Maus, die Größe bleibt.
        settings.dragForTesting(by: NSPoint(x: -140, y: -60))
        let dragged = settings.frame ?? .zero
        check(dragged.origin == NSPoint(x: first.minX - 140, y: first.minY - 60) && dragged.size == first.size,
              "Ziehen verschiebt die Einstellungen um den Weg der Maus")
        let targets = settings.hitTargetsForTesting()
        check(targets.labelsMoveWindow, "Ziehen geht auch an den Beschriftungen")
        let press = settings.pressOnLabelForTesting()
        check(press.pressStartsDrag && press.releaseEndsDrag && settings.frame == dragged,
              "Mausklick im Fenster beginnt das Verschieben, Loslassen beendet es")
        check(targets.controlsKeepClicks, "Schalter, Auswahllisten und Knöpfe behalten ihre Klicks")

        // 4. Nach dem Schließen und erneuten Öffnen steht das Fenster wieder unter der Insel.
        settings.close()
        settings.open(below: tool, makeKey: false)
        check(settings.frame == first, "Die gezogene Stelle wird nicht gemerkt")

        // 5. Anzeige am unteren Bildschirmrand (Widget): Das Fenster weicht nach oben aus.
        settings.close()
        let low = NSRect(x: screen.midX - 100, y: screen.minY + 20, width: 200, height: 120)
        settings.open(below: low, makeKey: false)
        let above = settings.frame ?? .zero
        check(above.minY >= low.maxY && !above.intersects(low) && screen.contains(above),
              "Steht die Anzeige unten am Bildschirm, öffnen sich die Einstellungen darüber")
        settings.close()

        // 6. Liste der Subagenten: Statt "arbeitet" steht die Laufzeit, und nur solange die Liste zu sehen ist,
        //    läuft der Sekundentakt.
        island.expandAllForTesting()
        island.showSubagentsForTesting()
        let times = subagentPopup.statusTextsForTesting
        let looksLikeTime = !times.isEmpty && times.allSatisfy { $0.wholeMatch(of: /\d+:\d\d(:\d\d)?/) != nil }
        check(looksLikeTime == Prefs.shared.showSubagentTime && subagentPopup.clockRunningForTesting == Prefs.shared.showSubagentTime,
              "Liste der Subagenten zeigt die Laufzeit (\(times.joined(separator: ", "))) und der Sekundentakt läuft")
        let listFrame = subagentPopup.frameForTesting ?? .zero
        check(island.framesForTesting.contains { listFrame.minX >= $0.maxX && listFrame.minX <= $0.maxX + 9 },
              "Liste der Subagenten steht rechts neben der Insel")
        island.collapseAllForTesting()
        check(!subagentPopup.clockRunningForTesting, "Sekundentakt steht, sobald die Liste der Subagenten zu ist")

        // 7. Ein Monitor wird an- oder abgesteckt, während alles offen ist: Nichts bleibt verwaist zurück.
        island.expandAllForTesting()
        island.showSubagentsForTesting()
        let openBefore = subagentPopup.frameForTesting != nil && readoutTimer != nil
        screensChanged()
        check(openBefore && subagentPopup.frameForTesting == nil && !subagentPopup.clockRunningForTesting && readoutTimer == nil,
              "Bildschirmwechsel bei offener Liste: Liste, Sekundentakt und Systemwerte enden mit der alten Insel")
        return report
    }

    /// Nur für Prüfungen: Was bleibt im Speicher, nachdem Liste und Einstellungen je dreimal offen waren?
    /// Dazwischen läuft die App normal weiter, damit macOS die Fenster wirklich zeichnet und wieder freigibt.
    private func memorySelfTest() {
        var steps: [(wait: Double, run: @MainActor () -> Void)] = []
        func note(_ name: String) { steps.append((0, { print("\(name)=\(self.probe.ownFootprintMB().map { String(format: "%.1f", $0) } ?? "-")") })) }
        note("start")
        for _ in 0..<3 {
            steps.append((1, { self.island.expandAllForTesting() }))
            steps.append((1, { self.island.collapseAllForTesting() }))
        }
        steps.append((6, {}))
        note("nach_liste")
        for _ in 0..<3 {
            steps.append((1, { self.settings.open(below: self.defaultSettingsAnchor, makeKey: false) }))
            steps.append((1, { self.settings.close() }))
        }
        steps.append((6, {}))
        note("nach_einstellungen")
        func next(_ i: Int) {
            guard i < steps.count else { exit(0) }
            steps[i].run()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[i].wait) { MainActor.assumeIsolated { next(i + 1) } }
        }
        next(0)
    }

    /// Nur für Prüfungen: Die Liste einer Sammelzeile bleibt offen, während die Maus von der Insel hinüberwandert
    /// und darauf steht. Ein Klick meldet die Sitzung. Verlässt die Maus die Liste, schließt sich alles.
    private func listSelfTest() {
        var failed = false
        func check(_ ok: Bool, _ text: String) {
            print((ok ? "ok    " : "FEHLER ") + text)
            if !ok { failed = true }
        }
        func later(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(body) }
        }
        island.expandAllForTesting()
        island.showSubagentsForTesting()
        let list = subagentPopup.view
        check(subagentPopup.frameForTesting != nil && list.clickable && list.items.allSatisfy { $0.target != nil },
              "Liste der Sammelzeile ist offen und anklickbar (\(list.items.map(\.name).joined(separator: ", ")))")
        // Der echte Weg der Maus: aus der Zeile nach rechts über den Rand der Insel (dort liegt keine Zeile).
        island.travelForTesting([(0, 0), (12, 0), (24, 0), (34, 1), (44, 2)])
        check(subagentPopup.frameForTesting != nil, "Liste bleibt offen, wenn die Maus über den Rand der Insel zur Liste wandert")
        // Schräg nach unten rechts, aus der Zeile heraus: Auch das ist ein Weg zur Liste.
        island.travelForTesting([(0, 0), (8, 6), (16, 12), (24, 18), (32, 24)])
        check(subagentPopup.frameForTesting != nil, "Liste bleibt offen, wenn die Maus schräg zur Liste wandert")
        // Die Maus verlässt die Insel in Richtung Liste und kommt kurz darauf dort an.
        island.leaveForTesting()
        later(0.15) {
            list.enterForTesting()
            later(0.8) {
                check(self.subagentPopup.frameForTesting != nil && self.island.anyExpanded,
                      "Liste und Insel bleiben offen, solange die Maus auf der Liste steht")
                let shown = list.items
                list.clickForTesting(0, meanwhile: { list.items = Array(shown.reversed()) })
                check(shown.count > 1 && self.clickedChildForTesting == nil, "Rückt beim Drücken eine andere Sitzung nach, ist das kein Klick")
                list.items = shown
                list.clickForTesting(0)
                check(self.clickedChildForTesting != nil && self.clickedChildForTesting == list.items.first?.target,
                      "Klick in der Liste meldet die Sitzung (\(self.clickedChildForTesting ?? "nichts"))")
                list.leaveForTesting()
                later(0.8) {
                    check(self.subagentPopup.frameForTesting == nil && !self.island.anyExpanded,
                          "Verlässt die Maus die Liste, schließen sich Liste und Insel")
                    // Ohne Ankunft auf der Liste schließt sich alles von selbst.
                    self.island.expandAllForTesting()
                    self.island.showSubagentsForTesting()
                    self.island.leaveForTesting()
                    // Steht die echte Maus zufällig dort, wo die Liste aufgeht, darf das die Prüfung nicht stören.
                    if list.ignoresHover { list.mouseEntered(with: NSEvent()) }
                    later(0.8) {
                        check(self.subagentPopup.frameForTesting == nil && !self.island.anyExpanded,
                              "Geht die Maus woandershin, schließen sich Liste und Insel")
                        // Senkrecht aus der Zeile heraus ist kein Weg zur Liste: Sie schließt sich sofort.
                        self.island.expandAllForTesting()
                        self.island.showSubagentsForTesting()
                        self.island.travelForTesting([(0, 0), (0, 10), (0, 20), (0, 30)])
                        check(self.subagentPopup.frameForTesting == nil && self.island.anyExpanded,
                              "Wandert die Maus senkrecht aus der Zeile, schließt sich die Liste sofort, die Insel bleibt offen")
                        // Bleibt die Maus auf dem Weg zur Liste stehen, schließt sich die Liste nach kurzer Zeit.
                        self.island.showSubagentsForTesting()
                        self.island.travelForTesting([(0, 0), (8, 6), (16, 12), (24, 18), (32, 24)])
                        let openOnTheWay = self.subagentPopup.frameForTesting != nil
                        later(0.8) {
                            check(openOnTheWay && self.subagentPopup.frameForTesting == nil && self.island.anyExpanded,
                                  "Bleibt die Maus auf dem Weg zur Liste stehen, schließt sich die Liste nach kurzer Zeit")
                            exit(failed ? 1 : 0)
                        }
                    }
                }
            }
        }
    }

    private var claudeIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Paths.claudeBundleID).isEmpty
    }

    private func applyPrefs() {
        // Die beiden Schalter "--ohne-…" dienen nur der Fehlersuche.
        let args = CommandLine.arguments
        // Ohne Knopf ließe sich der Fokus nicht mehr beenden.
        if !Prefs.shared.showFocusButton || !Prefs.shared.showIsland { focus.stop() }
        updateQuiet()
        syncReader(claudeRunning: claudeIsRunning)
        island.enabled = Prefs.shared.showIsland && !args.contains("--ohne-insel")
        widget.enabled = Prefs.shared.showWidget && !args.contains("--ohne-widget")
    }

    /// Der Leser für Chat und Cowork läuft nur, solange auch die Claude-App läuft: Ohne sie hat er nichts zu lesen und
    /// belegt nur Speicher. Nach einem Neustart der Claude-App beginnt er damit immer mit frischem Stand.
    /// Wird jede Minute geprüft, denn beim Austausch der App kann sich der Leser selbst beendet haben.
    /// Er läuft nur neben der eingerichteten App, nicht neben der Testfassung.
    private func syncReader(claudeRunning: Bool) {
        guard Paths.stateFolder == "AgentenDots" else { return }
        Jumper.syncCoworkReader(enabled: Prefs.shared.showCowork && claudeRunning)
    }

    /// Knöpfe der Fußzeile, so wie sie in den Einstellungen gewählt sind.
    private func footerButtons() -> [FooterButton] {
        var buttons: [FooterButton] = []
        if Prefs.shared.showChatButton { buttons.append(.newChat) }
        if Prefs.shared.showCodeButton { buttons.append(.newCode) }
        if Prefs.shared.showTidyButton {
            buttons.append(.tidy(help: WindowTidy.help(currentTidy(), opensMissing: Prefs.shared.ownWindows)))
        }
        if Prefs.shared.showQuietButton { buttons.append(.quiet(active: quietActive, remaining: quietRemaining)) }
        if Prefs.shared.showFocusButton, FocusController.isPossible {
            buttons.append(.focus(on: focus.mode.isOn, screen: Prefs.shared.focusScreen))
        }
        return buttons
    }

    // MARK: Namen ändern

    private func editName(_ row: Row, level: NSWindow.Level, place: @escaping () -> NSRect?, hold: @escaping (Bool) -> Void) {
        // Ein noch offenes Feld zuerst abschließen: Es gibt danach seine Insel frei, womöglich dieselbe.
        nameEditor.finish(save: true)
        hold(true)
        nameEditor.open(id: row.id, name: row.title, level: level, makeKey: !Hidden.on, place: place, ended: { hold(false) })
    }

    // MARK: Trennlinien

    /// Der Vorschlag zwischen zwei Sitzungen wurde angeklickt: Die Linie bleibt, und ihr Name lässt sich gleich eintippen.
    private func addLine(above id: String, edit: (Row.Line) -> Void) {
        guard let line = model.addLine(above: id) else { return NSSound.beep() }
        refreshNow()
        edit(line)
    }

    private func editName(_ line: Row.Line, level: NSWindow.Level, place: @escaping () -> NSRect?, hold: @escaping (Bool) -> Void) {
        nameEditor.finish(save: true)
        hold(true)
        nameEditor.open(id: line.id, name: line.name, hint: L("Name, if you like", "Name, wenn du magst"), size: 11, level: level, makeKey: !Hidden.on, place: place, ended: { hold(false) })
    }

    // MARK: Fenster der Claude-App schließen

    /// Zuletzt verschickte Bitten an den Leser. Die Testfassung verschickt keine, sie merkt sie sich nur.
    private var sentLinksForTesting: [WindowLink] = []
    /// Nur für den Selbsttest: vorgegebene Fensterliste statt der echten.
    private var listedForTesting: [ClaudeWindows.Listed]?

    private func listedWindows() -> [ClaudeWindows.Listed]? {
        listedForTesting ?? (claudeIsRunning ? ClaudeWindows.readListed(home: Paths.home) : nil)
    }

    private func send(_ link: WindowLink) {
        guard Paths.stateFolder == "AgentenDots" else {
            sentLinksForTesting.append(link)
            return
        }
        if !Jumper.send(link) { NSSound.beep() }
    }

    /// Der Nutzer schließt einen Punkt (× oder Rechtsklick → "Schließen"): Auch das eigene Fenster der Sitzung geht zu.
    private func dismiss(id: String) {
        let sessions = model.claudeSessions(behind: id)
        model.dismiss(id: id)
        guard Prefs.shared.closeWindows, !sessions.isEmpty, let listed = listedWindows() else { return }
        let windows = listed.reduce(into: Set<String>()) { $0.formUnion($1.sessions) }
        for (host, active) in sessions {
            if active { windowPlanner.closedByUser(host) }
            // Ohne eigenes Fenster gibt es nichts zu tun, außer eine frühere Bitte darum ist beim Leser noch offen.
            if windows.contains(host) || active { send(.close(host)) }
        }
    }

    private func currentTidy() -> WindowTidy? {
        // Zugeklappt sieht niemand die Erklärung zum Knopf. Dann bleibt die Fensterliste ungelesen.
        guard readoutTimer != nil else { return nil }
        return listedWindows().flatMap(model.windowTidy)
    }

    /// Knopf "Fenster aufräumen". Der Leser bekommt den Auftrag auch dann, wenn die Zahlen schon stimmen: Doppelte
    /// Fenster derselben Sitzung stehen nicht in der Fensterliste, die findet nur er.
    private func tidyWindows() {
        guard let tidy = listedWindows().flatMap(model.windowTidy) else {
            NSSound.beep()
            return
        }
        send(.tidy(keep: tidy.keep, open: Prefs.shared.ownWindows ? tidy.missing : []))
    }

    // MARK: Augen-Knopf

    private var quietActive: Bool {
        let prefs = Prefs.shared
        return prefs.showQuietButton
            && QuietMode.isActive(since: prefs.quietSince, minutes: prefs.quietMinutes, now: Date().timeIntervalSince1970)
    }

    private var quietRemaining: Double? {
        QuietMode.remaining(since: Prefs.shared.quietSince, minutes: Prefs.shared.quietMinutes, now: Date().timeIntervalSince1970)
    }

    private func toggleQuiet() {
        Prefs.shared.quietSince = quietActive ? nil : Date().timeIntervalSince1970
        updateQuiet()
    }

    /// Bringt Inseln, Knopf und Wecker auf den Stand der Einstellungen. Läuft auch im Minutentakt des Aufräumens:
    /// Schläft der Mac, steht der Wecker still, und die Ruhe endete sonst zu spät.
    @objc private func updateQuiet() {
        let prefs = Prefs.shared
        let active = quietActive
        // Abgelaufen: vergessen, damit eine später gewählte Dauer sie nicht wieder aufleben lässt.
        if !active, prefs.quietSince != nil { prefs.quietSince = nil }
        island.quiet = (active, prefs.quietScreens)
        let buttons = footerButtons()
        if buttons != island.extraButtons { island.extraButtons = buttons }
        quietTimer?.invalidate()
        quietTimer = nil
        guard active, let remaining = quietRemaining else { return }
        let timer = Timer(timeInterval: remaining + 0.1, target: self, selector: #selector(updateQuiet), userInfo: nil, repeats: false)
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        quietTimer = timer
    }


    /// Bringt die Knöpfe der Fußzeile auf den Stand. Läuft beim Aufklappen der Liste und danach im Takt der Systemwerte.
    private func updateFooterButtons() {
        let buttons = footerButtons()
        if buttons != island.extraButtons { island.extraButtons = buttons }
    }

    private var refreshPending = false

    /// Bündelt Änderungen: Die Anzeige wird höchstens viermal pro Sekunde neu aufgebaut,
    /// auch wenn viele Ereignisse auf einmal eintreffen.
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        perform(#selector(refreshNow), with: nil, afterDelay: 0.25, inModes: [.common])
    }

    @objc func refreshNow() {
        refreshPending = false
        refresh()
    }

    private func refresh() {
        let rows = model.currentRows()
        island.rows = rows
        widget.rows = rows
        nameEditor.follow()
        requestOwnWindows()
    }

    /// Bittet für aktive Sitzungen ohne eigenes Fenster um eines. Die Fensterliste der Claude-App wird nur gelesen,
    /// wenn eine Sitzung neu zu arbeiten beginnt oder eine frühere Bitte offen ist. Nur in der eingerichteten App:
    /// Die Testfassung arbeitet mit erfundenen Sitzungen.
    private func requestOwnWindows() {
        guard Paths.stateFolder == "AgentenDots", !CommandLine.arguments.contains("--bericht") else { return }
        guard Prefs.shared.ownWindows, claudeIsRunning else {
            windowPlanner.reset()
            return
        }
        guard !model.awaitingBootstrap else { return }
        let active = model.activeClaudeSessions, now = Date().timeIntervalSince1970
        guard windowPlanner.needsCheck(active: active, now: now), let windows = ClaudeWindows.read(home: Paths.home) else { return }
        for host in windowPlanner.requests(active: active, windows: windows, now: now) { Jumper.requestOwnWindow(host: host) }
    }

    @objc private func tick() {
        model.tick()
        if quietTimer != nil { updateQuiet() }
        syncReader(claudeRunning: claudeIsRunning)
        // Auch ohne neues Ereignis kann sich etwas ändern, zum Beispiel erscheint nach 15 Minuten der Vorschlag "close".
        scheduleRefresh()
    }

    // MARK: Systemwerte in der Fußzeile

    private func setReadoutsRunning(_ running: Bool) {
        readoutTimer?.invalidate()
        readoutTimer = nil
        guard running else { return }
        updateReadouts()
        // Bei offener Liste alle fünf Sekunden, mit Spielraum, damit macOS die Abfrage mit anderen Weckern bündeln kann.
        let timer = Timer(timeInterval: 5, target: self, selector: #selector(readoutTick), userInfo: nil, repeats: true)
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        readoutTimer = timer
        // Erst jetzt: Die Zahlen am Knopf "Fenster aufräumen" gibt es nur, solange die Liste offen ist.
        updateFooterButtons()
    }

    @objc private func readoutTick() {
        updateFooterButtons()
        updateReadouts()
    }

    private func updateReadouts() {
        let prefs = Prefs.shared
        guard prefs.showMemory || prefs.showMemoryGB || prefs.showTemperature || prefs.showDisk else {
            island.readouts = ""
            return
        }
        // Nicht messen, wenn niemand hinsieht.
        guard island.anyExpanded else { return }
        let temperature = prefs.showTemperature ? probe.temperature() : nil
        let memory = prefs.showMemory || prefs.showMemoryGB ? probe.memory() : nil
        island.readouts = SystemReadout.text(
            memoryPercent: prefs.showMemory ? memory?.percent : nil,
            memoryBytes: prefs.showMemoryGB ? memory?.bytes : nil,
            temperature: temperature,
            thermalFallback: prefs.showTemperature && temperature == nil ? probe.thermalFallback : nil,
            diskFreeBytes: prefs.showDisk ? probe.diskFreeBytes() : nil)
    }

    @objc private func screensChanged() {
        nameEditor.finish(save: false)
        focus.rebuild()
        island.rebuild()
        widget.screensChanged()
    }

    @objc private func appTerminated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app?.bundleIdentifier == Paths.claudeBundleID else { return }
        model.clearClaudeAppSessions()
        syncReader(claudeRunning: false)
    }
}
