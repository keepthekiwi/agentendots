import AppKit
import AgentenDotsCore

/// Feste Orte. Die App darf in der Sandbox nur diese beiden Ordner und die Fensterliste der Claude-App lesen
/// (`ClaudeWindows.file`).
enum Paths {
    /// Der echte Benutzerordner. In der Sandbox zeigt `NSHomeDirectory()` auf den Container.
    static let home: URL = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }()

    /// Ordnername für die Ereignisdatei. Die Testfassung der App nutzt einen eigenen.
    static let stateFolder: String = {
        if let name = Bundle.main.object(forInfoDictionaryKey: "APStateFolder") as? String,
           Validation.isIdentifier(name, maxLength: 40) {
            return name
        }
        return "AgentenDots"
    }()

    static let stateDir = home.appendingPathComponent("Library/Application Support/\(stateFolder)", isDirectory: true)
    static let claudeSessions = usesTestSessions ? stateDir.appendingPathComponent("sitzungen", isDirectory: true)
        : home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    /// Nur in der Testfassung ("--testsitzungen"): Sitzungsdateien aus dem Testordner (siehe "simulate.sh namen").
    static let usesTestSessions = stateFolder != "AgentenDots" && CommandLine.arguments.contains("--testsitzungen")
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static let vscodeBundleID = "com.microsoft.VSCode"
    static let chatgptBundleID = "com.openai.codex"
    static let t3BundleID = "com.t3tools.t3code"
    /// Der getrennte Leser für Chat- und Cowork-Sitzungen (eigenes kleines Programm aus diesem Projekt).
    static let leserBundleID = "local.agentendots.leser"
}

/// Gemerkte Einstellungen.
@MainActor
final class Prefs {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    var showIsland: Bool {
        get { d.object(forKey: "showIsland") as? Bool ?? true }
        set { d.set(newValue, forKey: "showIsland") }
    }
    var showWidget: Bool {
        get { d.object(forKey: "showWidget") as? Bool ?? true }
        set { d.set(newValue, forKey: "showWidget") }
    }
    var widgetWide: Bool {
        get { d.object(forKey: "widgetWide") as? Bool ?? true }
        set { d.set(newValue, forKey: "widgetWide") }
    }
    /// Arbeitsspeicher-Auslastung in der Fußzeile der Insel zeigen.
    var showMemory: Bool {
        get { d.object(forKey: "showMemory") as? Bool ?? true }
        set { d.set(newValue, forKey: "showMemory") }
    }
    /// Belegten Arbeitsspeicher zusätzlich in GB zeigen.
    var showMemoryGB: Bool {
        get { d.object(forKey: "showMemoryGB") as? Bool ?? true }
        set { d.set(newValue, forKey: "showMemoryGB") }
    }
    /// Temperatur des Mac in der Fußzeile der Insel zeigen.
    var showTemperature: Bool {
        get { d.object(forKey: "showTemperature") as? Bool ?? true }
        set { d.set(newValue, forKey: "showTemperature") }
    }
    /// Freien Festplattenspeicher in der Fußzeile der Insel zeigen.
    var showDisk: Bool {
        get { d.object(forKey: "showDisk") as? Bool ?? true }
        set { d.set(newValue, forKey: "showDisk") }
    }
    /// Knöpfe in der Fußzeile der Insel.
    var showChatButton: Bool {
        get { d.object(forKey: "showChatButton") as? Bool ?? true }
        set { d.set(newValue, forKey: "showChatButton") }
    }
    var showCodeButton: Bool {
        get { d.object(forKey: "showCodeButton") as? Bool ?? true }
        set { d.set(newValue, forKey: "showCodeButton") }
    }
    /// Augen-Knopf in der Fußzeile: hält die zugeklappte Insel schwarz (siehe `QuietMode`).
    var showQuietButton: Bool {
        get { flag("showQuietButton") ?? true }
        set { d.set(newValue, forKey: "showQuietButton") }
    }
    /// Beginn der laufenden Ruhe (Sekunden seit 1970), `nil` heißt: Die Punkte sind zu sehen.
    var quietSince: Double? {
        get { d.object(forKey: "quietSince") as? Double }
        set { if let newValue { d.set(newValue, forKey: "quietSince") } else { d.removeObject(forKey: "quietSince") } }
    }
    /// Gewählte Dauer in Minuten, null heißt unendlich.
    var quietMinutes: Int {
        get { QuietMode.validMinutes(d.object(forKey: "quietMinutes") as? Int) }
        set { d.set(newValue, forKey: "quietMinutes") }
    }
    /// Für welche Bildschirme die Ruhe gilt. "quietAllScreens" ist die ältere Einstellung und wird nur noch gelesen.
    var quietScreens: QuietMode.Screens {
        get { .stored(d.string(forKey: "quietScreens"), oldAllScreens: flag("quietAllScreens")) }
        set { d.set(newValue.rawValue, forKey: "quietScreens") }
    }
    /// Fokus-Knopf in der Fußzeile: macht einen Bildschirm schwarz (siehe `FocusMode`).
    var showFocusButton: Bool {
        get { flag("showFocusButton") ?? true }
        set { d.set(newValue, forKey: "showFocusButton") }
    }
    var focusScreen: FocusMode.Screen {
        get { d.string(forKey: "focusScreen").flatMap(FocusMode.Screen.init) ?? .second }
        set { d.set(newValue.rawValue, forKey: "focusScreen") }
    }
    /// Nach so vielen Sekunden ohne Benutzung wird ein heller Bildschirm wieder schwarz.
    var focusPause: Int {
        get { FocusMode.validPause(d.object(forKey: "focusPause") as? Int) }
        set { d.set(newValue, forKey: "focusPause") }
    }
    /// Ort der App beim letzten Eintragen als Anmeldeobjekt (siehe `LoginStart`).
    var loginPath: String? {
        get { d.string(forKey: "loginPath") }
        set { d.set(newValue, forKey: "loginPath") }
    }
    /// Das Erneuern des Anmeldeobjekts ist nicht zu Ende gekommen.
    var loginPending: Bool {
        get { flag("loginPending") ?? false }
        set { d.set(newValue, forKey: "loginPending") }
    }
    /// Chat- und Cowork-Sitzungen mit anzeigen. Dafür liest der getrennte "AgentenDots Leser" etwa einmal pro Minute
    /// die Seitenleiste der Claude-App über die Bedienungshilfen. Beta und ab Werk aus: Das Auslesen ist unzuverlässig.
    var showCowork: Bool {
        get { flag("showCowork") ?? false }
        set { d.set(newValue, forKey: "showCowork") }
    }
    /// Cowork-Zeilen mit ungelesener Antwort ("fertig") zeigen. Aus heißt: Aus Chat und Cowork erscheinen nur
    /// Sitzungen, die arbeiten oder auf dich warten.
    var showUnreadCowork: Bool {
        get { flag("showUnreadCowork") ?? true }
        set { d.set(newValue, forKey: "showUnreadCowork") }
    }
    /// Die Ausblendliste wirkt. Aus heißt: Ausgeblendete Zeilen erscheinen wieder, die Liste bleibt gespeichert.
    var useHideList: Bool {
        get { flag("useHideList") ?? true }
        set { d.set(newValue, forKey: "useHideList") }
    }
    /// Aktive Sitzungen der Claude-App ohne eigenes Fenster automatisch in eines verschieben. Das erledigt der
    /// "AgentenDots Leser" über das Menü der Claude-App. Ab Werk aus, denn der Leser braucht die Bedienungshilfen.
    var ownWindows: Bool {
        get { flag("ownWindows") ?? false }
        set { d.set(newValue, forKey: "ownWindows") }
    }
    /// Schließt der Nutzer einen Punkt, schließt der Leser auch das eigene Fenster der Sitzung in der Claude-App.
    /// Ab Werk aus, siehe `ownWindows`.
    var closeWindows: Bool {
        get { flag("closeWindows") ?? false }
        set { d.set(newValue, forKey: "closeWindows") }
    }
    /// Doppelklick auf den Namen einer Sitzung der Claude-App ändert ihn, hier und dort.
    var renameByDoubleClick: Bool {
        get { flag("renameByDoubleClick") ?? true }
        set { d.set(newValue, forKey: "renameByDoubleClick") }
    }
    /// Knopf "Fenster aufräumen" in der Fußzeile.
    var showTidyButton: Bool {
        get { flag("showTidyButton") ?? false }
        set { d.set(newValue, forKey: "showTidyButton") }
    }
    /// Vom Nutzer ausgeblendete Zeilen (Kennung, Titel, Herkunft, Zeitpunkt).
    var hiddenSessions: [[String: Any]] {
        get { (d.array(forKey: "hiddenSessions") as? [[String: Any]]) ?? [] }
        set { d.set(newValue, forKey: "hiddenSessions") }
    }
    /// Hinter dem Titel anzeigen, aus welcher App die Sitzung kommt (Claude, VS Code, T3 Code, ChatGPT, Cowork).
    var showOrigin: Bool {
        get { d.object(forKey: "showOrigin") as? Bool ?? true }
        set { d.set(newValue, forKey: "showOrigin") }
    }
    /// Unterhaltungen aus T3 Code unter einer einzigen Zeile zeigen. Ohne eigene Wahl gilt der frühere
    /// gemeinsame Schalter "Bündeln" (`groupSessions`).
    var groupT3: Bool {
        get { flag("groupT3") ?? flag("groupSessions") ?? true }
        set { d.set(newValue, forKey: "groupT3") }
    }
    /// Sitzungen aus Chat und Cowork unter einer einzigen Zeile zeigen. Aus heißt: jede Sitzung in ihrer eigenen Zeile.
    var groupCowork: Bool {
        get { flag("groupCowork") ?? false }
        set { d.set(newValue, forKey: "groupCowork") }
    }
    /// Ein Schalter, der sich auch beim Start vorgeben lässt ("-groupCowork YES", nur für Prüfungen).
    /// `nil`, solange nichts gewählt ist.
    private func flag(_ key: String) -> Bool? {
        d.object(forKey: key) == nil ? nil : d.bool(forKey: key)
    }
    /// Sitzungen aus Claude in T3 Code mit anzeigen.
    var showT3: Bool {
        get { d.object(forKey: "showT3") as? Bool ?? true }
        set { d.set(newValue, forKey: "showT3") }
    }
    /// Sitzungen aus Claude in VS Code mit anzeigen.
    var showVSCode: Bool {
        get { d.object(forKey: "showVSCode") as? Bool ?? true }
        set { d.set(newValue, forKey: "showVSCode") }
    }
    /// Nach wie vielen Minuten ohne Neues ein fertiger Punkt verschwindet.
    var doneMinutes: Int {
        get { (d.object(forKey: "doneMinutes") as? Int).flatMap { $0 >= 1 && $0 <= 7 * 24 * 60 ? $0 : nil } ?? 480 }
        set { d.set(newValue, forKey: "doneMinutes") }
    }
    /// Vom Nutzer geschlossene Punkte (Sitzung → Zeitpunkt).
    var dismissed: [String: Double] {
        get { (d.dictionary(forKey: "dismissed") as? [String: Double]) ?? [:] }
        set { d.set(newValue, forKey: "dismissed") }
    }
    /// Nach wie vielen Minuten Ruhe bei einer fertigen Sitzung "close" vorgeschlagen wird. Null heißt nie.
    var closeMinutes: Int {
        get { (d.object(forKey: "closeMinutes") as? Int).flatMap { $0 >= 0 && $0 <= 24 * 60 ? $0 : nil } ?? 15 }
        set { d.set(newValue, forKey: "closeMinutes") }
    }
    /// Sitzungen aus der ChatGPT-App (Codex) mit anzeigen.
    var showChatGPT: Bool {
        get { d.object(forKey: "showChatGPT") as? Bool ?? true }
        set { d.set(newValue, forKey: "showChatGPT") }
    }
    /// Anzahl laufender Subagenten hinter dem Titel und Liste beim Verweilen.
    var showSubagents: Bool {
        get { d.object(forKey: "showSubagents") as? Bool ?? true }
        set { d.set(newValue, forKey: "showSubagents") }
    }
    /// Laufzeit eines Subagenten statt "arbeitet" in der Liste der Subagenten.
    var showSubagentTime: Bool {
        get { d.object(forKey: "showSubagentTime") as? Bool ?? true }
        set { d.set(newValue, forKey: "showSubagentTime") }
    }
    /// Modell und Reasoning-Stufe rechts in der Zeile der offenen Insel.
    var showModel: Bool {
        get { d.object(forKey: "showModel") as? Bool ?? true }
        set { d.set(newValue, forKey: "showModel") }
    }
    var showEffort: Bool {
        get { d.object(forKey: "showEffort") as? Bool ?? true }
        set { d.set(newValue, forKey: "showEffort") }
    }
    /// Balken für den Füllstand des Kontextfensters in jeder Zeile.
    var showContext: Bool {
        get { d.object(forKey: "showContext") as? Bool ?? true }
        set { d.set(newValue, forKey: "showContext") }
    }
    /// Lila Markierungen je Sitzung (1 dauerhaft, 2 einmalig).
    var rowMarks: [String: Int] {
        get { (d.dictionary(forKey: "rowMarks") as? [String: Int]) ?? [:] }
        set { d.set(newValue, forKey: "rowMarks") }
    }
    /// Vom Nutzer per Ziehen festgelegte Reihenfolge der Sitzungen.
    var rowOrder: [String] {
        get { d.stringArray(forKey: "rowOrder") ?? [] }
        set { d.set(newValue, forKey: "rowOrder") }
    }
    /// Trennlinien zwischen den Sitzungen zeigen und anbieten. Aus heißt: Sie sind weg, bleiben aber gespeichert.
    var showLines: Bool {
        get { flag("showLines") ?? true }
        set { d.set(newValue, forKey: "showLines") }
    }
    /// T3 Code steht immer am Ende der Liste, unter einer eigenen Trennlinie.
    var t3AtEnd: Bool {
        get { flag("t3AtEnd") ?? true }
        set { d.set(newValue, forKey: "t3AtEnd") }
    }
    /// Sprache der Oberfläche. Ohne eigene Wahl Englisch.
    var language: Language {
        get { d.string(forKey: "language").flatMap(Language.init) ?? .english }
        set { d.set(newValue.rawValue, forKey: "language") }
    }
    /// Namen der Trennlinien (Kennung → Name). Wo sie stehen, steht in `rowOrder`.
    var rowLines: [String: String] {
        get { (d.dictionary(forKey: "rowLines") as? [String: String]) ?? [:] }
        set { d.set(newValue, forKey: "rowLines") }
    }
    /// Linke obere Ecke des Widgets in Bildschirmkoordinaten.
    var widgetTopLeft: NSPoint? {
        get {
            guard let x = d.object(forKey: "widgetX") as? Double, let y = d.object(forKey: "widgetY") as? Double else { return nil }
            return NSPoint(x: x, y: y)
        }
        set {
            if let p = newValue {
                d.set(Double(p.x), forKey: "widgetX")
                d.set(Double(p.y), forKey: "widgetY")
            } else {
                d.removeObject(forKey: "widgetX")
                d.removeObject(forKey: "widgetY")
            }
        }
    }
}

/// Sitzungstitel aus den Dateien der Claude-App. Gelesen wird im Hintergrund und nur bei Bedarf.
@MainActor
final class TitleStore {
    private var titles: [String: String] = [:]
    /// Modell und Reasoning-Stufe je Sitzung, aus derselben Datei wie der Titel.
    private var details: [String: SessionDetails] = [:]

    func details(for host: String?) -> SessionDetails? {
        guard let host else { return nil }
        return details[host]
    }
    private var files: [String: URL] = [:]
    private var lastLookup: [String: Date] = [:]
    /// Änderungszeit und Größe der Datei beim letzten Einlesen. Die Dateien sind bis zu 700 KB groß; unverändert
    /// werden sie nicht noch einmal gelesen.
    private var stamps: [String: FileStamp] = [:]
    private var running: Set<String> = []
    /// Sitzungen, deren Nachschlagen wegen der Wartezeit entfiel oder noch keinen Titel ergab. Wird beim Aufräumen nachgeholt.
    private var postponed: Set<String> = []
    /// So oft wurde seit dem letzten Ereignis schon vergeblich nachgeholt. Danach wartet die Sitzung auf ein neues Ereignis.
    private var attempts: [String: Int] = [:]
    private static let maxAttempts = 10
    /// Eine Datei nach der anderen: So liegt nie mehr als eine ganz im Speicher.
    private static let queue = DispatchQueue(label: "agentendots.titel", qos: .utility)
    /// Kürzester Abstand zweier Blicke auf dieselbe Datei in Sekunden: ohne Titel häufiger, danach selten.
    private static let intervalWithoutTitle: Double = 5
    private static let intervalWithTitle: Double = 15

    struct FileStamp: Equatable, Sendable {
        var modified: Date
        var size: Int
    }
    var onChange: (() -> Void)?

    func title(for host: String?) -> String? {
        guard let host else { return nil }
        return titles[host]
    }

    /// Die Reasoning-Stufe wird beim Einlesen übersetzt. Nach einem Sprachwechsel wird deshalb alles neu gelesen.
    func forgetLabels() {
        (stamps, lastLookup) = ([:], [:])
        for host in Array(details.keys) { refresh(host: host) }
    }

    func refresh(host: String?) {
        guard let host else { return }
        attempts[host] = nil
        guard Validation.isHostSession(host), !running.contains(host) else { return }
        let interval = details[host]?.title == nil ? Self.intervalWithoutTitle : Self.intervalWithTitle
        if let last = lastLookup[host], abs(last.timeIntervalSinceNow) < interval {
            postponed.insert(host)
            return
        }
        lastLookup[host] = Date()
        postponed.remove(host)
        running.insert(host)
        let known = files[host], stamp = stamps[host]
        let base = Paths.claudeSessions
        Self.queue.async { [weak self] in
            let result = TitleStore.lookup(host: host, base: base, known: known, stamp: stamp)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.finish(host: host, result: result)
                }
            }
        }
    }

    /// Kennung, unter der Claude Code die Sitzung führt, und ihr Name, frisch aus der Sitzungsdatei: Beides kann wechseln.
    func cliSession(host: String, completion: @escaping @MainActor (_ session: String?, _ title: String?) -> Void) {
        guard Validation.isHostSession(host) else { return completion(nil, nil) }
        let known = files[host], base = Paths.claudeSessions
        Self.queue.async {
            let found = TitleStore.lookup(host: host, base: base, known: known, stamp: nil)
            let id = found.flatMap { found in autoreleasepool { (try? Data(contentsOf: found.url)).flatMap(SessionNaming.cliSession) } }
            let title = found?.details?.title
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(id, title) } }
        }
    }

    /// Holt entfallene Blicke nach, zum Beispiel wenn der Titel erst nach dem letzten Ereignis entstanden ist.
    func refreshPostponed() {
        for host in postponed {
            let count = attempts[host, default: 0]
            guard count < Self.maxAttempts else {
                postponed.remove(host)
                continue
            }
            refresh(host: host)
            attempts[host] = count + 1
        }
    }

    /// Sieht beim Start einmal nach, welche Sitzungen die Claude-App zuletzt geführt hat. So erscheinen auch
    /// Sitzungen, die schon offen waren und sich über die Hooks noch nicht gemeldet haben. Gelesen werden im
    /// Hintergrund nur Dateien, die in den letzten zwölf Stunden geändert wurden, höchstens 40 Stück.
    func scanRecentSessions(completion: @escaping @MainActor ([DesktopSessionInfo]) -> Void) {
        let base = Paths.claudeSessions
        Self.queue.async { [weak self] in
            let found = TitleStore.recentSessions(base: base)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    for item in found {
                        self.files[item.info.id] = item.url
                        if let title = item.info.title { self.titles[item.info.id] = title }
                    }
                    completion(found.map(\.info))
                }
            }
        }
    }

    nonisolated private static func recentSessions(base: URL) -> [(url: URL, info: DesktopSessionInfo)] {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-12 * 3600)
        var candidates: [(url: URL, modified: Date)] = []
        guard let level1 = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return [] }
        for a in level1 {
            guard let level2 = try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil) else { continue }
            for b in level2 {
                guard let files = try? fm.contentsOfDirectory(at: b, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else { continue }
                for f in files where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
                    guard let values = try? f.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                          values.isRegularFile == true, let modified = values.contentModificationDate, modified > cutoff else { continue }
                    candidates.append((f, modified))
                }
            }
        }
        var result: [(url: URL, info: DesktopSessionInfo)] = []
        for candidate in candidates.sorted(by: { $0.modified > $1.modified }).prefix(40) {
            let info: DesktopSessionInfo? = autoreleasepool {
                guard let attrs = try? fm.attributesOfItem(atPath: candidate.url.path),
                      let size = attrs[.size] as? NSNumber, size.intValue <= TitleParser.maxFileBytes,
                      let data = try? Data(contentsOf: candidate.url) else { return nil }
                return DesktopSessionInfo.parse(data)
            }
            // Der Dateiname muss zur Sitzung in der Datei passen.
            if let info, candidate.url.lastPathComponent == info.id + ".json" { result.append((candidate.url, info)) }
        }
        return result
    }

    func forget(hostsNotIn keep: Set<String>) {
        titles = titles.filter { keep.contains($0.key) }
        details = details.filter { keep.contains($0.key) }
        files = files.filter { keep.contains($0.key) }
        lastLookup = lastLookup.filter { keep.contains($0.key) }
        stamps = stamps.filter { keep.contains($0.key) }
        postponed.formIntersection(keep)
        attempts = attempts.filter { keep.contains($0.key) }
    }

    private func finish(host: String, result: (url: URL, stamp: FileStamp, details: SessionDetails?)?) {
        running.remove(host)
        // Inzwischen vergessen (Sitzung geschlossen): nichts mehr merken.
        guard lastLookup[host] != nil else { return }
        guard let result else {
            files[host] = nil
            postponed.insert(host)
            return
        }
        files[host] = result.url
        guard let found = result.details else {
            // Unverändert oder nicht lesbar. Ohne Titel wird es noch einmal versucht.
            if titles[host] == nil { postponed.insert(host) }
            return
        }
        // Erst nach geglücktem Lesen gilt die Datei als gelesen.
        stamps[host] = result.stamp
        if found.title == nil { postponed.insert(host) }
        var changed = false
        if let title = found.title, titles[host] != title {
            titles[host] = title
            changed = true
        }
        if details[host] != found {
            details[host] = found
            changed = true
        }
        if changed { onChange?() }
    }

    /// Sucht `<Basis>/<Ordner>/<Ordner>/<host>.json` und liest daraus nur Titel, Modell und Reasoning-Stufe.
    nonisolated private static func lookup(host: String, base: URL, known: URL?, stamp: FileStamp?)
        -> (url: URL, stamp: FileStamp, details: SessionDetails?)? {
        let fm = FileManager.default
        let name = host + ".json"
        // Die bekannte Stelle zuerst. Ist die Datei dort weg, wird wieder gesucht.
        if let known, let result = read(known, stamp: stamp) { return result }
        var candidates: [URL] = []
        if let level1 = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            for a in level1 {
                guard let level2 = try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil) else { continue }
                for b in level2 { candidates.append(b.appendingPathComponent(name)) }
            }
        }
        for url in candidates {
            if let result = read(url, stamp: nil) { return result }
        }
        return nil
    }

    /// Liest eine Sitzungsdatei. Ist sie seit `stamp` unverändert, bleibt `details` leer und die Datei ungelesen.
    nonisolated private static func read(_ url: URL, stamp: FileStamp?) -> (url: URL, stamp: FileStamp, details: SessionDetails?)? {
        autoreleasepool {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular, let modified = attrs[.modificationDate] as? Date,
                  let size = (attrs[.size] as? NSNumber)?.intValue, size <= TitleParser.maxFileBytes else { return nil }
            let current = FileStamp(modified: modified, size: size)
            if current == stamp { return (url, current, nil) }
            return (url, current, (try? Data(contentsOf: url)).flatMap(SessionDetails.parse))
        }
    }
}

/// Der Zustand der App: Sitzungen plus Titel.
@MainActor
final class AppModel {
    private(set) var store = SessionStore()
    private var order = SessionOrder(ids: Prefs.shared.rowOrder)
    private var lines = ListLines(stored: Prefs.shared.rowLines)
    private var marks = SessionMarks(stored: Prefs.shared.rowMarks)
    private var closed = DismissedSessions(stored: Prefs.shared.dismissed)
    private(set) var hidden = HiddenSessions(stored: Prefs.shared.hiddenSessions)
    let titles = TitleStore()
    var onChange: (() -> Void)?

    init() {
        titles.onChange = { [weak self] in
            self?.settleNames()
            self?.onChange?()
        }
        applyLifetime()
    }

    /// Übernimmt die in den Einstellungen gewählte Frist für fertige Punkte.
    func applyLifetime() {
        store.limits.doneLifetime = Double(Prefs.shared.doneMinutes) * 60
        tick()
    }

    /// Entfernt Sitzungen wieder, die der Nutzer geschlossen hat und die seitdem nichts Neues gemeldet haben.
    /// Nötig, weil beim Start die Vorgeschichte aus der Ereignisdatei neu eingelesen wird.
    private func dropClosed() -> Bool {
        var changed = false
        for (id, s) in store.sessions where closed.hides(id, lastEvent: s.lastEvent) {
            if store.remove(id: id) { changed = true }
        }
        if closed.prune(now: Date().timeIntervalSince1970, lastEvents: store.sessions.mapValues(\.lastEvent)) {
            Prefs.shared.dismissed = closed.stored
        }
        return changed
    }

    /// Sitzungen in Anzeige-Reihenfolge. Merkt sich neue Sitzungen am Ende der Reihenfolge, unter der Linie "Neu".
    /// T3 Code hat seinen festen Platz.
    private func arrangedIDs() -> [String] {
        let before = order
        let t3AtEnd = Prefs.shared.t3AtEnd
        var ids = order.arrange(store.ordered.map(\.id)) { !t3AtEnd || store.sessions[$0]?.origin != SessionOrigin.t3 }
        if t3AtEnd {
            let t3 = Set(store.sessions.values.filter { $0.origin == SessionOrigin.t3 }.map(\.id))
            if !t3.isDisjoint(with: ids) {
                let replaced = order.pinToEnd(t3, under: ListLines.t3, present: Set(ids))
                var renamed = lines.nameT3(adopting: replaced)
                let twins = lines.t3Twins
                for twin in twins { order.remove(line: twin) }
                if !twins.isEmpty, lines.keep(Set(order.ids)) { renamed = true }
                if renamed { Prefs.shared.rowLines = lines.names }
                let present = Set(ids)
                ids = order.ids.filter(present.contains)
            }
        } else {
            order.remove(line: ListLines.t3)
        }
        if order != before { Prefs.shared.rowOrder = order.ids }
        return ids
    }

    func currentRows() -> [Row] {
        let sessions = store.sessions
        let before = marks
        // Eine Sammelzeile zählt für die lila Markierung wie eine Sitzung mit dem Zustand der Gruppe.
        var statuses = sessions.mapValues(\.status)
        // Gebündelt wird je Herkunft, so wie in den Einstellungen gewählt.
        let kinds = Self.groupKinds.filter {
            $0.origin == SessionOrigin.cowork ? Prefs.shared.groupCowork : Prefs.shared.groupT3
        }
        for kind in kinds {
            let members = sessions.values.filter { $0.origin == kind.origin }
            if SessionGroup.applies(ids: members.map(\.id)) { statuses[kind.id] = SessionGroup.status(of: members.map(\.status)) }
        }
        // Erst wenn auch die Sitzungen aus dem Startabgleich da sind. Sonst verlören sie beim Start ihre Markierung.
        // Zeilen aus Chat und Cowork kennt die App erst, wenn der Leser zum ersten Mal gelesen hat.
        if !awaitingBootstrap {
            marks.sync(statuses: statuses) { !coworkSeen && ($0.hasPrefix("cli_cowork-") || $0 == SessionGroup.coworkID) }
        }
        if marks.stored != before.stored { Prefs.shared.rowMarks = marks.stored }
        let showContext = Prefs.shared.showContext
        let showVSCode = Prefs.shared.showVSCode
        let showCowork = Prefs.shared.showCowork
        let showOrigin = Prefs.shared.showOrigin
        let showT3 = Prefs.shared.showT3
        let showChatGPT = Prefs.shared.showChatGPT
        let now = Date().timeIntervalSince1970
        let showModel = Prefs.shared.showModel, showEffort = Prefs.shared.showEffort
        let closeIdle = Double(Prefs.shared.closeMinutes) * 60
        let showSubagents = Prefs.shared.showSubagents
        let showUnreadCowork = Prefs.shared.showUnreadCowork
        let rename = Prefs.shared.renameByDoubleClick
        let hiddenIDs = Prefs.shared.useHideList ? hidden.ids : []
        // Cowork-Zeilen mit aufbewahrtem Stand (die Claude-App steht im Modus "Code").
        let keptCowork = sessions.values.filter { $0.origin == SessionOrigin.cowork && $0.staleSince != nil }.map(\.status)
        var rows = arrangedIDs().compactMap { id -> Row? in
            guard let s = sessions[id] else { return nil }
            // Die Sammelzeile entfällt, wenn eine der aufbewahrten Einzelzeilen ihren Zustand schon zeigt.
            if s.origin == SessionOrigin.cowork, SessionGroup.isCollective(s.id),
               SessionGroup.collectiveIsCovered(status: s.status, kept: keptCowork) { return nil }
            let isVSCode = s.origin == SessionOrigin.vscode
            if isVSCode, !showVSCode { return nil }
            if s.origin == SessionOrigin.codex, !showChatGPT { return nil }
            if s.origin == SessionOrigin.cowork, !showCowork { return nil }
            if s.origin == SessionOrigin.t3, !showT3 { return nil }
            if !showUnreadCowork, UnreadCowork.applies(origin: s.origin, status: s.status) { return nil }
            if hiddenIDs.contains(s.id) { return nil }
            // Die Sammelzeile benennt der Leser, und der kennt die gewählte Sprache nicht.
            let title = SessionGroup.isCollective(s.id) ? L("Chat and Cowork", "Chat und Cowork") : names.title(for: s.host) ?? titles.title(for: s.host) ?? TitleParser.clean(s.title) ?? SessionOrigin.folderTitle(s.folder)
                ?? (s.origin == SessionOrigin.codex ? L("ChatGPT session", "ChatGPT-Sitzung") : L("Untitled session", "Sitzung ohne Titel"))
            return Row(id: s.id, host: s.host, status: s.status, title: title,
                       mark: marks.level(s.id).rawValue, ready: marks.isReady(s.id, status: s.status),
                       context: showContext ? ContextWindow.fraction(tokens: s.contextTokens).map { ($0 * 50).rounded() / 50 } : nil,
                       contextSlot: showContext, tag: showOrigin ? SessionOrigin.tag(for: s.origin) : nil, folder: isVSCode ? s.folder : "",
                       origin: s.origin,
                       subagents: showSubagents
                           ? zip(SubagentNames.names(for: s.activeSubagents), s.activeSubagents).map {
                               SubRow(name: $0, status: $1.status, detail: SubagentNames.detail(for: $1),
                                      context: ContextWindow.fraction(tokens: $1.contextTokens).map { ($0 * 50).rounded() / 50 },
                                      started: $1.started)
                           }
                           : [],
                       // Die Claude-App führt Modell und Reasoning-Stufe ihrer eigenen Sitzungen. Für alle anderen
                       // (VS Code) stammen sie aus dem Protokoll der Sitzung, geliefert vom Hook-Skript.
                       // Bei einem aufbewahrten Stand steht an dieser Stelle, von wann er ist ("Stand 11:32").
                       detail: s.staleSince.map { SessionGroup.staleLabel(since: $0) }
                           ?? (titles.details(for: s.host) ?? SessionDetails.fromTranscript(model: s.model, effort: s.effort))?
                           .label(showModel: showModel, showEffort: showEffort),
                       suggestClose: CloseSuggestion.applies(status: s.status, lastEvent: s.lastEvent, now: now,
                                                             ready: marks.isReady(s.id, status: s.status), idle: closeIdle),
                       renamable: rename && claudeHost(s) != nil)
        }
        for kind in kinds { rows = grouped(rows, kind) }
        // Auch eine Sammelzeile ("T3 Code", "Chat und Cowork") lässt sich ausblenden.
        rows.removeAll { hiddenIDs.contains($0.id) }
        // Steht irgendwo "close", bekommen alle Zeilen die rechte Spalte, damit die Statustexte bündig bleiben.
        if rows.contains(where: \.suggestClose) {
            for i in rows.indices { rows[i].contextSlot = true }
        }
        if Prefs.shared.showLines {
            let above = order.lines(above: rows.map(anchor))
            for i in rows.indices {
                rows[i].line = above[anchor(rows[i])].map { Row.Line(id: $0, name: lines.name(of: $0)) }
            }
        }
        return rows
    }

    /// Sitzungen der Claude-App (Modus "Code"), die arbeiten oder auf den Nutzer warten. Ohne ausgeblendete Zeilen
    /// und ohne solche, deren Titel noch fehlt: Am Titel erkennt der Leser, ob er die richtige Sitzung vor sich hat.
    var activeClaudeSessions: [String] {
        let hiddenIDs = Prefs.shared.useHideList ? hidden.ids : []
        return store.ordered.compactMap { s in
            guard s.status != .done, SessionOrigin.belongsToClaudeApp(s.origin), s.origin != SessionOrigin.cowork,
                  let host = s.host, Validation.isHostSession(host), titles.title(for: host) != nil,
                  !hiddenIDs.contains(s.id) else { return nil }
            return host
        }
    }

    /// Eine Sitzung der Claude-App (Modus "Code") mit eigener Kennung. Nur sie kann ein eigenes Fenster haben.
    private func claudeHost(_ s: Session) -> String? {
        guard SessionOrigin.belongsToClaudeApp(s.origin), s.origin != SessionOrigin.cowork,
              let host = s.host, Validation.isHostSession(host) else { return nil }
        return host
    }

    /// Die Claude-Sitzungen hinter einer Zeile und ob sie noch arbeiten oder warten.
    func claudeSessions(behind id: String) -> [(host: String, active: Bool)] {
        sessionIDs(behind: id).compactMap { store.sessions[$0] }.compactMap { s in claudeHost(s).map { ($0, s.status != .done) } }
    }

    /// Gleicht die angezeigten Sitzungen mit den offenen Fenstern ab. `nil`, solange noch Sitzungen fehlen können.
    func windowTidy(listed: [ClaudeWindows.Listed]) -> WindowTidy? {
        guard !awaitingBootstrap else { return nil }
        return WindowTidy(shown: currentRows().flatMap { claudeSessions(behind: $0.id).map(\.host) },
                          active: Set(store.sessions.values.filter { $0.status != .done }.compactMap(claudeHost)), listed: listed)
    }

    /// Der Startabgleich läuft noch: Es können Sitzungen fehlen, die es gibt.
    var awaitingBootstrap = false
    /// Seit dem letzten Reset des Lesers hat sich eine Zeile aus Chat oder Cowork gemeldet.
    private var coworkSeen = false
    /// Sitzungen, deren Ende im Protokoll steht, und wann. Der Startabgleich holt sie nicht zurück.
    private var ended: [String: Double]? = [:]

    /// Nimmt Sitzungen auf, die die Claude-App führt, die sich über die Hooks aber noch nie gemeldet haben.
    func bootstrap(_ infos: [DesktopSessionInfo]) {
        awaitingBootstrap = false
        let now = Date().timeIntervalSince1970
        var changed = false
        let ended = self.ended ?? [:]
        self.ended = nil
        for info in infos where store.sessions[info.id] == nil && !closed.hides(info.id, lastEvent: info.lastActivity) {
            if let end = ended[info.id], info.lastActivity <= end { continue }
            if let event = info.bootstrapEvent(now: now, limits: store.limits), store.apply(event) { changed = true }
        }
        if changed { didChange() }
        // Titel stehen damit fest, Modell und Reasoning-Stufe noch nicht.
        for info in infos where store.sessions[info.id] != nil { titles.refresh(host: info.id) }
    }

    /// Was unter einer Sammelzeile steht: alle Sitzungen einer Herkunft.
    private struct GroupKind {
        let id: String
        let origin: String
        let title: String
        /// Überschrift der Liste bei einer und bei mehreren Sitzungen.
        let one: String
        let many: String
    }

    private static var groupKinds: [GroupKind] { [
        GroupKind(id: SessionGroup.t3ID, origin: SessionOrigin.t3, title: "T3 Code",
                  one: L("conversation in T3 Code", "Unterhaltung in T3 Code"), many: L("conversations in T3 Code", "Unterhaltungen in T3 Code")),
        GroupKind(id: SessionGroup.coworkID, origin: SessionOrigin.cowork, title: L("Chat and Cowork", "Chat und Cowork"),
                  one: L("session in Chat and Cowork", "Sitzung in Chat und Cowork"), many: L("sessions in Chat and Cowork", "Sitzungen in Chat und Cowork")),
    ] }

    /// Alle Sitzungen einer Herkunft stehen unter einer einzigen Zeile (zum Beispiel "T3 Code"). Ihre Zahl steht
    /// hinter dem Titel, beim Verweilen erscheint die Liste mit Name, Zustand, Modell und Füllstand jeder Sitzung.
    /// Die Sammelzeile steht an der Stelle der ersten Sitzung.
    private func grouped(_ rows: [Row], _ kind: GroupKind) -> [Row] {
        let children = rows.filter { $0.origin == kind.origin }
        guard SessionGroup.applies(ids: children.map(\.id)), let first = children.first,
              let position = rows.firstIndex(of: first) else { return rows }
        let status = SessionGroup.status(of: children.map(\.status))
        let names = SessionGroup.names(children.map(\.title))
        var group = Row(id: kind.id, host: nil, status: status, title: kind.title)
        group.mark = marks.level(kind.id).rawValue
        group.ready = marks.isReady(kind.id, status: status)
        group.context = children.compactMap(\.context).max()
        group.contextSlot = first.contextSlot
        group.origin = kind.origin
        group.detail = SessionGroup.mergedDetail(children.map(\.detail))
        group.suggestClose = children.allSatisfy(\.suggestClose)
        group.childHeading = children.count == 1 ? kind.one : kind.many
        group.subagents = zip(names, children).map { name, child in
            SubRow(name: name, status: child.status, detail: child.detail, context: child.context, target: child.id)
        }
        var result = rows.filter { $0.origin != kind.origin }
        result.insert(group, at: min(position, result.count))
        return result
    }

    // MARK: Umbenennen

    /// Neue Namen, die die Claude-App noch nicht übernommen hat.
    private var names = PendingNames()
    /// Der Helfer konnte einen Namen nicht schreiben. In der Liste steht dann wieder der alte.
    var onRenameFailed: ((SessionNaming.Outcome) -> Void)?

    /// Der Nutzer hat einen neuen Namen eingetippt. Er steht sofort in der Liste, die Claude-App folgt kurz darauf.
    func rename(id: String, to input: String) {
        guard let s = store.sessions[id], let host = claudeHost(s),
              let row = currentRows().first(where: { $0.id == id }), let title = SessionNaming.newTitle(input, current: row.title) else { return }
        names.set(title, for: host, stored: titles.title(for: host), now: Date().timeIntervalSince1970)
        onChange?()
        write(title, host: host)
    }

    private func write(_ title: String, host: String, again: Bool = false) {
        titles.cliSession(host: host) { [weak self] session, stored in
            if again, self?.names.mayRewrite(title, for: host, stored: stored) != true { return }
            guard let session else { self?.renameFailed(title, host: host, .notFound); return }
            NameSender.send(session: session, title: title) { outcome in
                if outcome != .written { self?.renameFailed(title, host: host, outcome) }
            }
        }
    }

    private func renameFailed(_ title: String, host: String, _ outcome: SessionNaming.Outcome) {
        // Inzwischen noch einmal umbenannt: Dann zählt der neuere Versuch.
        guard names.title(for: host) == title else { return }
        names.drop(host)
        onChange?()
        onRenameFailed?(outcome)
    }

    /// Hat die Claude-App einen neuen Namen übernommen, gilt wieder allein ihre Sitzungsdatei.
    private func settleNames() {
        if names.settle(now: Date().timeIntervalSince1970, stored: { titles.title(for: $0) }) { onChange?() }
    }

    /// Kennungen der Sitzungen hinter einer Zeile: bei einer Sammelzeile alle Sitzungen ihrer Herkunft.
    private func sessionIDs(behind id: String) -> [String] {
        guard let kind = Self.groupKinds.first(where: { $0.id == id }) else { return [id] }
        return arrangedIDs().filter { store.sessions[$0]?.origin == kind.origin }
    }

    /// Rechtsklick: Markierung eine Stufe weiterschalten.
    func cycleMark(id: String) {
        guard !sessionIDs(behind: id).filter({ store.sessions[$0] != nil }).isEmpty else { return }
        marks.cycle(id)
        Prefs.shared.rowMarks = marks.stored
        onChange?()
    }

    /// Der Nutzer ist zu dieser Sitzung gesprungen: ihre Blase "ready" ist damit erledigt.
    func acknowledge(id: String) {
        let before = marks
        marks.acknowledge(id)
        guard marks != before else { return }
        Prefs.shared.rowMarks = marks.stored
        onChange?()
    }

    /// Die Sitzung, die in der Reihenfolge für diese Zeile steht. Eine Sammelzeile steht an der Stelle ihrer ersten Sitzung
    /// und zieht alle mit. Es zählt die erste sichtbare: Ausgeblendete stehen womöglich an ganz anderer Stelle.
    private func anchor(_ row: Row) -> String { row.childHeading == nil ? row.id : row.subagents.first?.target ?? row.id }

    /// Verschiebt eine Sitzung oder Trennlinie an die Stelle `index` der angezeigten Liste (Linien mitgezählt) und merkt
    /// sich das dauerhaft.
    func move(id: String, to index: Int) {
        let rows = currentRows()
        let displayed = rows.flatMap { ($0.line.map { [$0.id] } ?? []) + [anchor($0)] }
        let row = rows.first { $0.id == id }
        guard let moved = row.map(anchor) ?? displayed.first(where: { $0 == id }) else { return }
        // Vorher bestimmen: `sessionIDs` greift selbst auf die Reihenfolge zu. Innerhalb von `reorder` stürzt das ab.
        let followers = row == nil ? [] : sessionIDs(behind: id)
        reorder {
            if Prefs.shared.showLines { $0.dropEmptyLines(rows: rows.map(anchor)) }
            $0.move(moved, toDisplayIndex: index, among: displayed, followers: followers)
        }
    }

    private func reorder(_ change: (inout SessionOrder) -> Void) {
        let before = order
        change(&order)
        guard order != before else { return }
        Prefs.shared.rowOrder = order.ids
        if lines.keep(Set(order.ids)) { Prefs.shared.rowLines = lines.names }
        onChange?()
    }

    // MARK: Trennlinien

    /// Setzt eine neue Linie über diese Zeile. Liefert ihre Kennung, damit gleich ihr Name eingetippt werden kann.
    func addLine(above id: String) -> Row.Line? {
        let rows = currentRows()
        guard let row = rows.first(where: { $0.id == id }), row.line == nil else { return nil }
        // Erst Verschwundenes vergessen, dann zählt es nicht mehr zur Höchstzahl.
        reorder { $0.dropEmptyLines(rows: rows.map(anchor)) }
        guard let line = lines.create() else { return nil }
        reorder { $0.insert(line: line, above: anchor(row), rows: rows.map(anchor)) }
        Prefs.shared.rowLines = lines.names
        return Row.Line(id: line, name: "")
    }

    func renameLine(id: String, to name: String) {
        if id == ListLines.fresh {
            // Mit eigenem Namen wird aus "Neu" eine gewöhnliche Kategorie. Die nächste neue Sitzung bekommt wieder ein "Neu".
            guard ListLines.clean(name) != ListLines.freshName, let own = lines.create() else { return }
            lines.rename(own, to: name)
            reorder { $0.replace(line: id, with: own) }
            Prefs.shared.rowLines = lines.names
            return
        }
        guard lines.rename(id, to: name) else { return }
        Prefs.shared.rowLines = lines.names
        onChange?()
    }

    /// Das (×) an der Linie über T3 Code schaltet sie ab. Sonst wäre sie sofort wieder da.
    func removeLine(id: String) {
        if id == ListLines.t3 { Prefs.shared.t3AtEnd = false }
        reorder { $0.remove(line: id) }
    }

    func apply(_ events: [HookEvent]) {
        var changed = false
        var touched: Set<String> = []
        for e in events {
            if store.apply(e) { changed = true }
            // Mit einem Reset beginnt das Warten auf den ersten Stand von vorn, auch beim Einlesen alter Zeilen.
            if e.origin == CoworkOrigin.name { coworkSeen = e.name != CoworkOrigin.resetEvent }
            if let host = e.host {
                touched.insert(host)
                if e.name == "SessionEnd", store.sessions[host] == nil { ended?[host] = e.timestamp }
            }
        }
        // Titel nur für Sitzungen nachschlagen, die es noch gibt.
        let alive = Set(store.sessions.values.compactMap(\.host))
        for host in touched where alive.contains(host) { titles.refresh(host: host) }
        if dropClosed() { changed = true }
        if changed { didChange() }
    }

    func tick() {
        // Markierte, fertige Sitzungen bleiben, bis ihre Blase "ready" angeklickt wurde.
        let ready = Set(store.sessions.values.filter { marks.isReady($0.id, status: $0.status) }.map(\.id))
        if store.tick(now: Date().timeIntervalSince1970, keep: ready) { didChange() }
        titles.refreshPostponed()
        guard !names.hosts.isEmpty else { return }
        settleNames()
        for host in names.hosts { titles.refresh(host: host) }
        for name in names.retries(now: Date().timeIntervalSince1970) { write(name.title, host: name.host, again: true) }
    }

    /// Der Nutzer schließt einen Punkt. Er bleibt weg, bis die Sitzung sich mit etwas Neuem meldet.
    func dismiss(id: String) {
        var changed = false
        for session in sessionIDs(behind: id) {
            closed.dismiss(session, now: Date().timeIntervalSince1970)
            if store.remove(id: session) { changed = true }
        }
        Prefs.shared.dismissed = closed.stored
        if changed { didChange() }
    }

    /// Der Nutzer blendet eine Zeile dauerhaft aus. Sie steht danach in der Ausblendliste der Einstellungen.
    func hide(id: String) {
        let row = currentRows().first { $0.id == id }
        let title = row?.title ?? store.sessions[id]?.title ?? id
        let tag = row?.tag ?? store.sessions[id].map { SessionOrigin.tag(for: $0.origin) } ?? ""
        guard hidden.hide(id, title: title, tag: tag, now: Date().timeIntervalSince1970) else { return }
        Prefs.shared.hiddenSessions = hidden.stored
        onChange?()
    }

    /// Der Nutzer blendet eine Zeile in den Einstellungen wieder ein.
    func unhide(id: String) {
        guard hidden.unhide(id) else { return }
        Prefs.shared.hiddenSessions = hidden.stored
        onChange?()
    }

    /// Die Claude-App läuft nicht (mehr): Ihre Sitzungen verschwinden, die aus VS Code, ChatGPT und T3 Code bleiben.
    func clearClaudeAppSessions() {
        if store.removeClaudeAppSessions() { didChange() }
    }

    private func didChange() {
        titles.forget(hostsNotIn: Set(store.sessions.values.compactMap(\.host)))
        onChange?()
    }
}

/// Springt zur Sitzung in der Claude-App. Geöffnet wird ausschließlich ein `claude://`-Link,
/// und zwar gezielt mit der Claude-App.
@MainActor
enum Jumper {
    @discardableResult
    static func open(host: String?) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.claudeBundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let host, let url = DeepLink.sessionURL(host: host) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
            return true
        }
        // Ohne gültige Sitzungs-ID wird nur die App nach vorn geholt.
        NSWorkspace.shared.openApplication(at: app, configuration: config)
        return false
    }

    /// Springt zu einer Sitzung in VS Code: öffnet ihren Projektordner mit VS Code. Ist er dort schon offen,
    /// kommt dieses Fenster nach vorn. Ohne gültigen Ordner wird nur VS Code nach vorn geholt.
    @discardableResult
    static func openVSCode(folder: String) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.vscodeBundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let url = DeepLink.vscodeFolderURL(folder: folder) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
            return true
        }
        NSWorkspace.shared.openApplication(at: app, configuration: config)
        return false
    }


    /// Springt zu einer Unterhaltung in der ChatGPT-App. Ohne gültige Kennung wird nur die App nach vorn geholt.
    @discardableResult
    static func openChatGPT(sessionKey: String) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.chatgptBundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let thread = SessionOrigin.threadID(sessionKey: sessionKey), let url = DeepLink.codexThreadURL(thread: thread) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
            return true
        }
        NSWorkspace.shared.openApplication(at: app, configuration: config)
        return false
    }

    /// Startet oder beendet den getrennten Leser für Chat- und Cowork-Sitzungen, passend zum Schalter in den
    /// Einstellungen. AgentenDots selbst nutzt keine Bedienungshilfen: Das geht aus der Sandbox heraus nicht.
    /// Ist der Leser nicht eingerichtet, passiert nichts.
    static func syncCoworkReader(enabled: Bool) {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: Paths.leserBundleID).isEmpty
        guard enabled != running,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.leserBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        if enabled {
            NSWorkspace.shared.openApplication(at: app, configuration: config)
        } else if let stop = URL(string: "agentendots-leser://aus") {
            NSWorkspace.shared.open([stop], withApplicationAt: app, configuration: config)
        }
    }

    /// Bittet den Leser, eine Sitzung in ein eigenes Fenster zu verschieben. Er wartet damit, bis der Nutzer gerade
    /// nicht tippt. Läuft er nicht (Chat und Cowork aus), startet er nur dafür und beendet sich danach wieder.
    static func requestOwnWindow(host: String) {
        guard Validation.isHostSession(host),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.leserBundleID) else { return }
        var components = URLComponents()
        components.scheme = "agentendots-leser"
        components.host = "fenster"
        components.queryItems = [URLQueryItem(name: "id", value: host)]
            + (Prefs.shared.showCowork ? [] : [URLQueryItem(name: "nur", value: "1")])
        guard let url = components.url else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }

    /// Bittet den Leser, Fenster der Claude-App zu schließen. `false`, wenn er nicht eingerichtet ist.
    @discardableResult
    static func send(_ link: WindowLink) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.leserBundleID),
              let url = link.url(only: !Prefs.shared.showCowork) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
        return true
    }

    /// Klick auf eine Zeile aus T3 Code: Die App kommt nach vorn. Einen Link zu einer bestimmten Unterhaltung
    /// bietet T3 Code nicht an.
    @discardableResult
    static func openT3() -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.t3BundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app, configuration: config)
        return true
    }

    /// Klick auf eine Zeile aus Chat und Cowork: Die Claude-App kommt nach vorn, und der Leser schaltet dort auf den
    /// Chat- und Cowork-Bereich bzw. auf die Sitzung um. AgentenDots übergibt dem Leser nur die Kennung der Zeile.
    static func openCowork(sessionKey: String) {
        open(host: nil)
        guard let id = SessionOrigin.threadID(sessionKey: sessionKey), id.hasPrefix("cowork-"),
              !NSRunningApplication.runningApplications(withBundleIdentifier: Paths.leserBundleID).isEmpty,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.leserBundleID) else { return }
        var components = URLComponents()
        components.scheme = "agentendots-leser"
        components.host = "zeigen"
        components.queryItems = [URLQueryItem(name: "id", value: id)]
        guard let url = components.url else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }


    /// Öffnet einen der festen Claude-Links (neuer Chat, neue Code-Sitzung). Andere Adressen werden abgelehnt.
    @discardableResult
    static func open(link: URL?) -> Bool {
        guard let link, link.scheme == DeepLink.scheme,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.claudeBundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: config)
        return true
    }
}
