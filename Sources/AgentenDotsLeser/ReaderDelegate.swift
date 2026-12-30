import AppKit
import ApplicationServices
import AgentenDotsBasis

@MainActor
final class ReaderDelegate: NSObject, NSApplicationDelegate {
    private var tracker = CoworkTracker()
    private var timer: Timer?
    private var askedForTrust = false
    private var termination: DispatchSourceSignal?
    private let mover = WindowMover()
    /// Nur für ein eigenes Fenster gestartet: "Chat und Cowork" ist ausgeschaltet, die Seitenleiste wird nicht gelesen.
    private var windowsOnly = false

    /// Ordner mit der Ereignisdatei und Kennung der Haupt-App. Die Testfassung hat eigene Werte.
    private let stateFolder = Bundle.main.object(forInfoDictionaryKey: "APStateFolder") as? String ?? "AgentenDots"
    private let mainBundleID = Bundle.main.object(forInfoDictionaryKey: "APMainBundleID") as? String ?? "local.agentendots"

    /// So oft wird die Seitenleiste gelesen. Jeder Lesevorgang kostet die Claude-App einige Sekunden Rechenzeit.
    private static let interval: TimeInterval = 60

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        // Diagnose: einmal zu einer Zeile springen (so wie beim Klick in AgentenDots) und beenden.
        if let i = args.firstIndex(of: "--zeige"), i + 1 < args.count {
            let ok = AXIsProcessTrusted() && Validation.isIdentifier(args[i + 1], maxLength: 80) && SidebarReader.show(id: args[i + 1])
            print("gezeigt=\(ok)")
            exit(ok ? 0 : 1)
        }

        // Diagnose: eine Sitzung sofort in ein eigenes Fenster verschieben und beenden.
        if let i = args.firstIndex(of: "--fenster"), i + 1 < args.count {
            guard AXIsProcessTrusted() else { print("bedienungshilfen=false"); exit(1) }
            let outcome = WindowMover.move(id: args[i + 1])
            print("fenster=\(outcome.rawValue)")
            exit(outcome == .moved || outcome == .alreadyThere ? 0 : 1)
        }

        // Diagnose: einen der Links zum Schließen sofort ausführen und beenden. Mit "--probe" nur zeigen, was zuginge.
        if let i = args.firstIndex(of: "--fenster-link"), i + 1 < args.count {
            guard AXIsProcessTrusted() else { print("bedienungshilfen=false"); exit(1) }
            guard let link = URL(string: args[i + 1]).flatMap(WindowLink.init),
                  let result = args.contains("--probe") ? WindowMover.close(link, dryRun: true).map({ (closed: $0, left: 0) })
                      : WindowMover.closeAndConfirm(link) else { print("geschlossen=-"); exit(1) }
            for title in result.closed { print("fenster\t\(title)") }
            print("geschlossen=\(result.closed.count) übrig=\(result.left)")
            exit(result.left == 0 ? 0 : 1)
        }

        // Diagnose: einmal lesen, Ergebnis ausgeben, nichts schreiben, beenden.
        if args.contains("--einmal") {
            let trusted = AXIsProcessTrusted()
            print("bedienungshilfen=\(trusted)")
            let started = Date()
            let snapshot = trusted ? SidebarReader.read() : nil
            print("lesbar=\(snapshot != nil) dauer=\(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            if let snapshot {
                for mode in snapshot.modes { print("modus\t\(mode.selected ? "gewählt" : "-")\t\(mode.title)") }
                let states = Dictionary(grouping: snapshot.items, by: \.state).mapValues(\.count)
                print("einträge=\(snapshot.items.count) zustände=\(states.sorted { $0.key < $1.key }.map { "\($0.key.isEmpty ? "ohne" : $0.key):\($0.value)" }.joined(separator: ", "))")
                let readings = CoworkInterpreter.readings(snapshot)
                for reading in readings { print("zeile\t\(reading.status.rawValue)\t\(reading.id)\t\(reading.title)") }
                print("zeilen=\(readings.count)")
            }
            exit(snapshot == nil ? 1 : 0)
        }

        // Nie zweimal laufen.
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }

        // Auch ein Beenden von außen (Abmelden, "kill") soll die Cowork-Zeilen wegräumen.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        termination = source

        // Der Link kommt vor dieser Stelle an. Ohne "Chat und Cowork" endet der Leser, sobald das Fenster steht.
        mover.onIdle = { [weak self] in if self?.windowsOnly == true { NSApp.terminate(nil) } }
        if windowsOnly {
            if !mover.isBusy { NSApp.terminate(nil) }
            return
        }

        // Reste eines früheren Laufs entfernen, dann regelmäßig lesen.
        append([CoworkTracker.resetLine(now: Date().timeIntervalSince1970)])
        let timer = Timer(timeInterval: Self.interval, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        perform(#selector(tick), with: nil, afterDelay: 2)
    }

    /// AgentenDots spricht den Leser über diese Links an:
    ///   agentendots-leser://aus              Leser beenden
    ///   agentendots-leser://zeigen?id=…      zu dieser Zeile in der Claude-App springen
    ///   agentendots-leser://fenster?id=…     diese Sitzung in ein eigenes Fenster verschieben (mit "&nur=1":
    ///                                          danach enden, wenn der Leser nur dafür gestartet wurde)
    ///   agentendots-leser://schliessen?…     das eigene Fenster einer Sitzung schließen (siehe `WindowLink`)
    ///   agentendots-leser://aufraeumen?…     alle Fenster außer den genannten schließen, fehlende öffnen
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "agentendots-leser" { handle(url) }
    }

    private func handle(_ url: URL) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let only = timer == nil && query.contains { $0.name == "nur" && $0.value == "1" }
        switch url.host {
        case "schliessen", "aufraeumen":
            if only { windowsOnly = true }
            if let link = WindowLink(url) { mover.close(link) }
        case "fenster":
            if only { windowsOnly = true }
            mover.request(id: query.first { $0.name == "id" }?.value ?? "")
        case "aus":
            // Bei ausgeschaltetem "Chat und Cowork" kommt "aus" jede Minute. Ein nur für ein Fenster gestarteter Leser
            // erledigt das noch und beendet sich dann selbst.
            if windowsOnly, mover.isBusy { return }
            NSApp.terminate(nil)
        case "zeigen":
            let id = query.first { $0.name == "id" }?.value ?? ""
            guard Validation.isIdentifier(id, maxLength: 80), id.hasPrefix("cowork-"), AXIsProcessTrusted() else { return }
            _ = SidebarReader.show(id: id)
            // Danach gleich neu lesen: Die Anzeige soll zum neuen Stand der Seitenleiste passen.
            perform(#selector(tick), with: nil, afterDelay: 3)
        default:
            return
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Beim Ende verschwinden die Cowork-Zeilen, damit nichts Veraltetes stehen bleibt.
        guard !windowsOnly else { return }
        append([CoworkTracker.resetLine(now: Date().timeIntervalSince1970)])
    }

    @objc private func tick() {
        // Ohne AgentenDots gibt es nichts zu melden.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: mainBundleID).isEmpty else {
            NSApp.terminate(nil)
            return
        }
        // Die Erlaubnis für die Bedienungshilfen erteilt nur der Nutzer selbst. macOS fragt einmal danach.
        guard AXIsProcessTrusted() else {
            if !askedForTrust {
                askedForTrust = true
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            return
        }
        let now = Date().timeIntervalSince1970
        // Läuft die Claude-App nicht oder ist die Seitenleiste gerade nicht lesbar, bleibt der letzte Stand stehen,
        // bis die Claude-App beendet ist. Dann verschwinden die Zeilen.
        guard let snapshot = SidebarReader.read() else {
            if NSRunningApplication.runningApplications(withBundleIdentifier: SidebarReader.claudeBundleID).isEmpty {
                append(tracker.events(for: [], now: now))
            }
            return
        }
        append(tracker.events(for: CoworkInterpreter.readings(snapshot), now: now))
    }

    /// Hängt Zeilen an die Ereignisdatei von AgentenDots an. Der Ordner muss schon da sein und darf kein Verweis sein.
    private func append(_ lines: [String]) {
        let text = lines.filter { !$0.isEmpty }.map { $0 + "\n" }.joined()
        guard !text.isEmpty else { return }
        let dir = NSHomeDirectory() + "/Library/Application Support/" + stateFolder
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDirectory), isDirectory.boolValue,
              (try? FileManager.default.destinationOfSymbolicLink(atPath: dir)) == nil else { return }
        let fd = open(dir + "/events.log", O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = text.withCString { write(fd, $0, strlen($0)) }
    }
}
