import Foundation

// Umbenennen einer Sitzung der Claude-App (Doppelklick auf den Namen).
//
// Die Claude-App bietet dafür keinen Link an. Sie übernimmt aber Namen, die der Nutzer in Claude Code selbst vergeben
// hat (dort mit "/rename"). Claude Code legt sie an zwei Stellen ab, und die Claude-App liest sie alle paar Sekunden
// nach, sofern beide denselben Namen nennen (gemessen am 29.12.2026: 11 bis 30 Sekunden):
//   ~/.claude/projects/<Projekt>/<Sitzung>.jsonl                    eine Zeile "custom-title" am Ende
//   ~/.claude/projects/<Projekt>/<Sitzung>/custom-title.json        Name, "by": "user" und Zeitpunkt
// Beides ist nicht als Schnittstelle dokumentiert und kann sich mit einem Update ändern. Deshalb steht es nur hier.

public enum SessionNaming {
    /// Ordner mit den Sitzungen von Claude Code, relativ zum Benutzerordner.
    public static let projects = ".claude/projects"

    public enum Outcome: Int, Sendable {
        case written = 0
        /// Kennung oder Name sind ungültig.
        case invalid
        /// Zu dieser Sitzung gibt es kein Protokoll oder mehrere. Geraten wird nicht.
        case notFound
        case failed
    }

    /// Kennung, unter der Claude Code die Sitzung führt. Sie steht in der Sitzungsdatei der Claude-App.
    public static func cliSession(fromSessionFile data: Data) -> String? {
        guard data.count <= TitleParser.maxFileBytes,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = dict["cliSessionId"] as? String, isSession(id) else { return nil }
        return id
    }

    /// Claude Code vergibt UUIDs. Nichts anderes wird zu einem Dateinamen.
    public static func isSession(_ id: String) -> Bool {
        id.utf8.count == 36 && UUID(uuidString: id) != nil
    }

    /// Der eingetippte Name, bereinigt und gekürzt. `nil`, wenn er leer ist oder sich nichts geändert hat.
    public static func newTitle(_ input: String, current: String) -> String? {
        guard let title = TitleParser.clean(input)?.trimmingCharacters(in: .whitespaces), !title.isEmpty, title != current else { return nil }
        return title
    }

    /// Schreibt den Namen an beide Stellen. Bestehendes wird nie verändert: Das Protokoll bekommt eine Zeile am Ende,
    /// die kleine Namensdatei wird als Ganzes ersetzt.
    public static func write(title: String, session: String, projects: URL, now: Date) -> Outcome {
        guard isSession(session), newTitle(title, current: "") == title else { return .invalid }
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [])
            .filter { isKind(S_IFREG, $0.appendingPathComponent(session + ".jsonl")) && isKind(S_IFDIR, $0) }
        guard folders.count == 1, let folder = folders.first else { return .notFound }
        guard let line = json(["customTitle": title, "sessionId": session], first: ("type", "custom-title")),
              let file = json(["by": "user", "at": stamp(now)], first: ("customTitle", title)),
              append(line, to: folder.appendingPathComponent(session + ".jsonl")),
              replace(folder.appendingPathComponent(session, isDirectory: true), with: file) else { return .failed }
        return .written
    }

    /// Ohne Verweisen zu folgen: Ein Verweis könnte aus dem Ordner hinausführen.
    private static func isKind(_ kind: mode_t, _ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == kind
    }

    private static func append(_ line: Data, to url: URL) -> Bool {
        let fd = open(url.path, O_RDWR | O_APPEND | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Endet das Protokoll mitten in einer Zeile, beginnt die neue trotzdem am Zeilenanfang.
        var last: UInt8 = 0x0A
        let size = lseek(fd, 0, SEEK_END)
        if size > 0, pread(fd, &last, 1, size - 1) != 1 { return false }
        var data = line
        if last != 0x0A { data.insert(0x0A, at: 0) }
        data.append(0x0A)
        // In einem Zug: Claude Code schreibt womöglich gerade in dieselbe Datei.
        return data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == data.count
    }

    private static func replace(_ folder: URL, with data: Data) -> Bool {
        if !isKind(S_IFDIR, folder), mkdir(folder.path, 0o700) != 0 { return false }
        let target = folder.appendingPathComponent("custom-title.json").path
        let temporary = folder.appendingPathComponent(".custom-title.\(UUID().uuidString)").path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let complete = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == data.count
        close(fd)
        if complete, rename(temporary, target) == 0 { return true }
        unlink(temporary)
        return false
    }

    /// Ein JSON-Objekt in einer Zeile mit einem festen ersten Feld: So schreibt es auch Claude Code.
    private static func json(_ rest: [String: String], first: (key: String, value: String)) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let head = try? encoder.encode([first.key: first.value]), let tail = try? encoder.encode(rest) else { return nil }
        return head.dropLast() + Data(",".utf8) + tail.dropFirst()
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Der Auftrag an den kleinen Helfer im App-Paket. Nur er darf schreiben, AgentenDots selbst nicht.
@objc public protocol NameHelper {
    /// Antwortet mit `SessionNaming.Outcome.rawValue`.
    func rename(session: String, title: String, reply: @escaping @Sendable (Int) -> Void)
}

/// Neue Namen, die die Claude-App noch nicht übernommen hat. Bis dahin zeigt AgentenDots sie schon selbst an.
public struct PendingNames: Sendable {
    struct Entry: Sendable, Equatable {
        var title: String
        /// Namen, die bis zur Übernahme noch in der Sitzungsdatei stehen dürfen. Jeder andere kam von woanders.
        var older: Set<String>
        var since: Double
        var lastWrite: Double
        var writes = 1
    }
    private(set) var entries: [String: Entry] = [:]

    /// Danach gilt wieder, was die Claude-App führt: Lieber der alte Name als einer, den es dort nicht gibt.
    public static let lifetime: Double = 600
    /// Schreibt eine laufende Sitzung ihren alten Namen gleichzeitig ins Protokoll, geht der neue unter.
    /// Deshalb wird er nach einer Minute noch einmal geschrieben, höchstens dreimal insgesamt.
    public static let retryAfter: Double = 60
    static let maxWrites = 3

    public init() {}
    public var hosts: [String] { Array(entries.keys) }

    public mutating func set(_ title: String, for host: String, stored: String?, now: Double) {
        var older = entries[host].map { $0.older.union([$0.title]) } ?? []
        if let stored { older.insert(stored) }
        older.remove(title)
        entries[host] = Entry(title: title, older: older, since: now, lastWrite: now)
    }

    public mutating func drop(_ host: String) { entries[host] = nil }

    public func title(for host: String?) -> String? { host.flatMap { entries[$0]?.title } }

    /// Gleicht mit dem Namen ab, der jetzt in der Sitzungsdatei steht. Liefert `true`, wenn sich die Anzeige ändern kann.
    public mutating func settle(now: Double, stored: (String) -> String?) -> Bool {
        let before = entries.count
        entries = entries.filter { host, entry in
            guard now - entry.since < Self.lifetime, now >= entry.since - 60 else { return false }
            guard let current = stored(host) else { return true }
            return current != entry.title && entry.older.contains(current)
        }
        return entries.count != before
    }

    /// Ob ein erneutes Schreiben noch richtig ist. Steht in der Sitzungsdatei inzwischen ein anderer Name, hat die
    /// Claude-App den neuen übernommen oder der Nutzer dort selbst umbenannt: Das wird nie überschrieben.
    public func mayRewrite(_ title: String, for host: String, stored: String?) -> Bool {
        guard let entry = entries[host], entry.title == title else { return false }
        return stored.map(entry.older.contains) ?? true
    }

    /// Namen, die noch einmal geschrieben werden sollen.
    public mutating func retries(now: Double) -> [(host: String, title: String)] {
        var due: [(host: String, title: String)] = []
        for (host, entry) in entries where entry.writes < Self.maxWrites && now - entry.lastWrite >= Self.retryAfter {
            entries[host]?.writes += 1
            entries[host]?.lastWrite = now
            due.append((host, entry.title))
        }
        return due
    }
}
