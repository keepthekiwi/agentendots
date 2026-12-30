import CoreGraphics
import Foundation

// Eigene Fenster der Claude-App: welche Sitzungen schon eines haben und wie der Menüpunkt heißt, der eine Sitzung
// aus dem Hauptfenster in ein neues Fenster verschiebt. Weder die Datei noch das Menü sind als Schnittstelle
// dokumentiert, beides kann sich mit einem Update der Claude-App ändern. Deshalb steht es nur hier.

public enum ClaudeWindows {
    /// Ort der Datei, relativ zum Benutzerordner.
    public static let file = "Library/Application Support/Claude/session-popouts.json"
    public static let maxFileBytes = 1024 * 1024

    /// Sitzungen, die gerade in einem eigenen Fenster offen sind. `nil`, wenn der Inhalt nicht zu verstehen ist:
    /// Dann ist unbekannt, wer ein Fenster hat, und es wird nichts verschoben.
    public static func sessions(from data: Data) -> Set<String>? {
        // Ohne eigenes Fenster schreibt die Claude-App eine leere Datei.
        if data.isEmpty { return [] }
        guard data.count <= maxFileBytes,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let windows = dict["windows"] as? [Any] else { return nil }
        var result: Set<String> = []
        for case let window as [String: Any] in windows {
            guard window["kind"] as? String == "session", let key = window["key"] as? String,
                  Validation.isHostSession(key) else { continue }
            result.insert(key)
        }
        return result
    }

    /// Ein eigenes Fenster laut Fensterliste. Zeigt es mehrere Sitzungen nebeneinander, stehen alle darin.
    public struct Listed: Equatable, Sendable {
        public var sessions: Set<String>
        public var titles: Set<String>
        public var bounds: CGRect?
        /// Enthält etwas anderes als Sitzungen der Claude-App (zum Beispiel einen Chat) oder etwas Unverständliches.
        /// Ein solches Fenster wird nie geschlossen.
        public var foreign: Bool

        public init(sessions: Set<String>, titles: Set<String>, bounds: CGRect?, foreign: Bool = false) {
            (self.sessions, self.titles, self.bounds, self.foreign) = (sessions, titles, bounds, foreign)
        }
    }

    /// Alle eigenen Fenster mit Titel und Lage. `nil`, wenn der Inhalt nicht zu verstehen ist.
    public static func listed(from data: Data) -> [Listed]? {
        if data.isEmpty { return [] }
        guard data.count <= maxFileBytes,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let windows = dict["windows"] as? [Any] else { return nil }
        var result: [Listed] = []
        var splits: [String: Int] = [:]
        for case let window as [String: Any] in windows {
            // "view" ist selbst wieder JSON. Darin stehen der Titel und bei geteilten Fenstern ihre gemeinsame Kennung.
            let view = (window["view"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
            var entry = Listed(sessions: [], titles: [], bounds: nil)
            if window["kind"] as? String == "session", let key = window["key"] as? String, Validation.isHostSession(key) {
                entry.sessions = [key]
            } else {
                entry.foreign = true
            }
            if let title = (view?["title"] as? String).flatMap(TitleParser.clean) { entry.titles = [title] }
            if let b = (window["frame"] as? [String: Any])?["bounds"] as? [String: Any],
               let x = b["x"] as? Double, let y = b["y"] as? Double, let w = b["width"] as? Double, let h = b["height"] as? Double {
                entry.bounds = CGRect(x: x, y: y, width: w, height: h)
            }
            if let split = view?["splitOf"] as? String {
                if let i = splits[split] {
                    result[i].sessions.formUnion(entry.sessions)
                    result[i].titles.formUnion(entry.titles)
                    result[i].foreign = result[i].foreign || entry.foreign
                    continue
                }
                splits[split] = result.count
            }
            result.append(entry)
        }
        return result
    }

    /// Fenster, die weg können: Keine ihrer Sitzungen steht in `keep`.
    public static func surplus(_ listed: [Listed], keep: Set<String>) -> [Listed] {
        listed.filter { !$0.foreign && !$0.sessions.isEmpty && $0.sessions.isDisjoint(with: keep) }
    }

    /// Welche Fenster laut Liste zu diesem Link gehören. Teilt sich eine Sitzung ihr Fenster mit einer anderen, bleibt
    /// es beim einzelnen Schließen offen.
    public static func targets(of link: WindowLink, in listed: [Listed]) -> [Listed] {
        switch link {
        case .close(let id): listed.filter { !$0.foreign && $0.sessions == [id] }
        case .tidy(let keep, _): surplus(listed, keep: keep)
        }
    }

    /// Ein Fenster, das gerade wirklich auf dem Bildschirm ist.
    public struct Open: Equatable, Sendable {
        public var title: String
        public var bounds: CGRect
        public init(title: String, bounds: CGRect) { (self.title, self.bounds) = (title, bounds) }
    }

    /// Welche der offenen Fenster (Stellen in `open`) zu schließen sind: die, deren Eintrag `shouldClose` trifft, und
    /// mit `duplicates` auch jedes weitere Fenster derselben Sitzung.
    ///
    /// Die Fensterliste kennt die Kennung, der Bildschirm nur Titel und Lage. Zugeordnet wird deshalb nur, was eindeutig
    /// ist. Im Zweifel bleibt ein Fenster offen, und das Hauptfenster bleibt es immer.
    public static func toClose(open: [Open], listed: [Listed], duplicates: Bool, where shouldClose: (Listed) -> Bool) -> [Int] {
        let titles = open.map { isMainWindow(title: $0.title) ? nil : TitleParser.clean($0.title) }
        var owner: [Int: Int] = [:]
        var assigned: [Int: Int] = [:]
        func candidates(_ l: Int) -> [Int] {
            open.indices.filter { owner[$0] == nil && titles[$0].map(listed[l].titles.contains) == true }
        }
        func assign(_ l: Int, _ o: Int) { (owner[o], assigned[l]) = (l, o) }
        // 1. Titel und Lage stimmen überein, und zwar nur für dieses Paar.
        func matches(_ l: Int, _ o: Int) -> Bool {
            guard let a = listed[l].bounds, titles[o].map(listed[l].titles.contains) == true else { return false }
            let b = open[o].bounds
            return abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
        }
        for l in listed.indices {
            let hits = open.indices.filter { matches(l, $0) }
            if let o = hits.first, listed.indices.filter({ matches($0, o) }) == [l] { assign(l, o) }
        }
        // 2. Die Lage kann veraltet sein: Dann reicht der Titel, sofern ihn kein anderer offener Eintrag trägt.
        for l in listed.indices where assigned[l] == nil {
            let rivals = listed.indices.contains { $0 != l && assigned[$0] == nil && !listed[$0].titles.isDisjoint(with: listed[l].titles) }
            if !rivals, let o = candidates(l).first { assign(l, o) }
        }
        var result = Set(assigned.filter { shouldClose(listed[$0.key]) }.values)
        // 3. Übrige Fenster mit einem Titel, dessen Einträge alle schon ein Fenster haben, sind doppelt.
        if duplicates {
            for o in open.indices where owner[o] == nil {
                guard let title = titles[o] else { continue }
                let same = listed.indices.filter { listed[$0].titles.contains(title) }
                if !same.isEmpty, same.allSatisfy({ assigned[$0] != nil && !listed[$0].foreign }) { result.insert(o) }
            }
        }
        return result.sorted()
    }

    /// Liest die Fenster mit Titel und Lage. Fehlt die Datei, gibt es keine. Ist sie nicht lesbar: `nil`.
    public static func readListed(home: URL) -> [Listed]? {
        do {
            return listed(from: try Data(contentsOf: home.appendingPathComponent(file)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
    }

    /// Liest die Datei unter `home`. Fehlt sie, gibt es keine eigenen Fenster. Ist sie nicht lesbar: `nil`.
    public static func read(home: URL) -> Set<String>? {
        do {
            return sessions(from: try Data(contentsOf: home.appendingPathComponent(file)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
    }

    /// Das Hauptfenster heißt "<Titel der Sitzung> — Claude", eigene Fenster heißen nur wie die Sitzung.
    private static let mainWindowSuffix = " — Claude"

    public static func isMainWindow(title: String) -> Bool {
        title.hasSuffix(mainWindowSuffix) || title == "Claude"
    }

    /// Ob das Hauptfenster mit dem Titel `title` gerade die Sitzung `session` zeigt.
    public static func mainWindow(title: String, shows session: String) -> Bool {
        guard title.hasSuffix(mainWindowSuffix), let wanted = TitleParser.clean(session),
              let shown = TitleParser.clean(String(title.dropLast(mainWindowSuffix.count))) else { return false }
        return shown == wanted
    }

    /// Menüpunkt mit Untermenü, wenn es schon andere Fenster gibt ("In Fenster verschieben" → "Neues Fenster").
    public static func isMoveMenu(_ title: String) -> Bool {
        ["In Fenster verschieben", "Move to Window"].contains(title)
    }

    public static func isNewWindowItem(_ title: String) -> Bool {
        ["Neues Fenster", "New Window"].contains(title)
    }

    /// Einzelner Menüpunkt, solange es noch kein anderes Fenster gibt.
    public static func isMoveToNewWindow(_ title: String) -> Bool {
        let t = title.lowercased()
        return t == "move to new window" || (t.hasPrefix("in ") && t.contains("neue") && t.hasSuffix("fenster verschieben"))
    }
}

/// Die Links, mit denen AgentenDots den Leser um das Schließen von Fenstern bittet. Beide Seiten nutzen dieselbe Stelle.
public enum WindowLink: Equatable, Sendable {
    /// Das eigene Fenster dieser Sitzung schließen.
    case close(String)
    /// Alle Fenster schließen, deren Sitzung nicht in `keep` steht, und danach denen in `open` eines geben.
    case tidy(keep: Set<String>, open: [String])

    public static let scheme = "agentendots-leser"
    public static let maxSessions = 200

    /// `only`: Der Leser wird nur dafür gestartet und soll danach enden.
    public func url(only: Bool) -> URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .close(let id):
            components.host = "schliessen"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case .tidy(let keep, let open):
            components.host = "aufraeumen"
            components.queryItems = [URLQueryItem(name: "behalten", value: keep.sorted().joined(separator: ",")),
                                     URLQueryItem(name: "oeffnen", value: open.joined(separator: ","))]
        }
        if only { components.queryItems?.append(URLQueryItem(name: "nur", value: "1")) }
        return components.url
    }

    /// `nil` bei jeder Unstimmigkeit: Eine unlesbare Kennung in "behalten" darf nicht dazu führen, dass ihr Fenster zugeht.
    public init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        func list(_ name: String) -> [String]? {
            guard let raw = value(name) else { return nil }
            let ids = raw.split(separator: ",").map(String.init)
            return ids.count <= Self.maxSessions && ids.allSatisfy(Validation.isHostSession) ? ids : nil
        }
        switch url.host {
        case "schliessen":
            guard let id = value("id"), Validation.isHostSession(id) else { return nil }
            self = .close(id)
        case "aufraeumen":
            guard let keep = list("behalten"), let open = list("oeffnen") else { return nil }
            self = .tidy(keep: Set(keep), open: open)
        default:
            return nil
        }
    }
}
