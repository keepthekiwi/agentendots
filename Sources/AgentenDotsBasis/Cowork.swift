import Foundation

/// Cowork- und Chat-Sitzungen der Claude-App laufen nicht auf diesem Mac und melden sich nicht über Hooks.
/// Ihr Zustand steht nur in der Seitenleiste der Claude-App. Der getrennte Leser ("AgentenDots Leser") liest
/// sie über die Bedienungshilfen und schreibt daraus dieselben kurzen Zeilen wie das Hook-Skript.
/// Hier steht die reine Logik dazu: Angaben deuten und in Ereignisse umsetzen.
public enum CoworkOrigin {
    public static let name = "claude-cowork"
    /// Ereignis, das alle Zeilen dieser Herkunft entfernt (beim Start und beim Ende des Lesers).
    public static let resetEvent = "OriginReset"
}

/// Eine Zeile, die in AgentenDots stehen soll.
public struct CoworkReading: Sendable, Equatable {
    public var id: String
    public var title: String
    public var status: SessionStatus

    public init(id: String, title: String, status: SessionStatus) {
        self.id = id
        self.title = title
        self.status = status
    }
}

/// Was der Leser aus der Seitenleiste herausgelesen hat. Nur Titel und Zustandsangaben, nie der Inhalt von Unterhaltungen.
public struct SidebarSnapshot: Sendable, Equatable {
    public struct Mode: Sendable, Equatable {
        public var title: String
        public var selected: Bool
        public init(title: String, selected: Bool) {
            self.title = title
            self.selected = selected
        }
    }

    public struct Item: Sendable, Equatable {
        public var title: String
        /// Zustandsangabe der Claude-App neben dem Titel, zum Beispiel "Läuft". Leer, wenn keine dasteht.
        public var state: String
        public init(title: String, state: String) {
            self.title = title
            self.state = state
        }
    }

    public var modes: [Mode]
    public var items: [Item]

    public init(modes: [Mode], items: [Item]) {
        self.modes = modes
        self.items = items
    }
}

public enum CoworkInterpreter {
    public static let maxRows = 12

    /// Deutet eine Zustandsangabe der Claude-App (deutsch oder englisch). `nil` heißt: ruhig, keine Zeile.
    public static func status(label: String) -> SessionStatus? {
        let l = label.lowercased()
        if l.isEmpty { return nil }
        // "Warte auf Antwort" steht im Chat- und Cowork-Bereich, "wartet auf deine Eingabe" am Umschalter.
        if ["warte", "eingabe", "waiting", "needs", "input", "antworte"].contains(where: l.contains) { return .needsDecision }
        if ["läuft", "arbeitet", "running", "working"].contains(where: l.contains) { return .working }
        if ["ungelesen", "unread", "fertig", "abgeschlossen", "finished", "done"].contains(where: l.contains) { return .done }
        return nil
    }

    /// "Claude, wartet auf deine Eingabe" → ("Claude", "wartet auf deine Eingabe").
    public static func splitMode(_ title: String) -> (name: String, state: String) {
        guard let comma = title.range(of: ", ") else { return (title.trimmingCharacters(in: .whitespaces), "") }
        return (String(title[..<comma.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(title[comma.upperBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// Welche Zeilen aus dem Abbild der Seitenleiste folgen.
    ///
    /// Steht die Claude-App im Modus "Code", zeigt ihre Seitenleiste die Code-Sitzungen. Die kennt AgentenDots
    /// schon über die Hooks. Vom anderen Modus (Chat und Cowork) ist dann nur der Hinweis am Umschalter zu sehen,
    /// zum Beispiel "wartet auf deine Eingabe": Daraus wird eine Sammelzeile.
    /// Steht die Claude-App im anderen Modus, zeigt die Seitenleiste dessen Sitzungen einzeln. Dann bekommt jede
    /// Sitzung mit einer Zustandsangabe ihre eigene Zeile.
    public static func readings(_ snapshot: SidebarSnapshot) -> [CoworkReading] {
        let selected = snapshot.modes.first(where: \.selected).map { splitMode($0.title).name } ?? ""
        let inCode = selected.lowercased() == "code" || snapshot.modes.isEmpty
        var result: [CoworkReading] = []
        if inCode {
            for mode in snapshot.modes where !mode.selected {
                let parts = splitMode(mode.title)
                guard parts.name.lowercased() != "code", let status = status(label: parts.state),
                      let name = TitleParser.clean(parts.name) else { continue }
                let title = name == "Claude" ? "Chat und Cowork" : name
                result.append(CoworkReading(id: "cowork-modus-" + hash(name), title: title, status: status))
            }
        } else {
            var seen = Set<String>()
            for item in snapshot.items {
                guard let status = status(label: item.state), let title = TitleParser.clean(item.title) else { continue }
                let id = "cowork-" + hash(title)
                guard seen.insert(id).inserted else { continue }
                result.append(CoworkReading(id: id, title: title, status: status))
            }
        }
        return Array(result.prefix(maxRows))
    }

    /// Kurze, gleichbleibende Kennung aus einem Titel (FNV-1a, 64 Bit, als 16 Hex-Zeichen).
    public static func hash(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// Merkt sich, was zuletzt gemeldet wurde, und liefert nur bei Änderungen neue Zeilen für die Ereignisdatei.
public struct CoworkTracker: Sendable {
    private var last: [String: (status: SessionStatus, title: String, emitted: Double)] = [:]
    /// Arbeitet eine Sitzung lange, wird sie nach dieser Zeit erneut gemeldet, damit AgentenDots sie nicht für fertig hält.
    public static let keepAlive: Double = 10 * 60

    public init() {}

    /// Die Zeile, die beim Start und beim Ende des Lesers alle Cowork-Zeilen entfernt.
    public static func resetLine(now: Double) -> String {
        line(event: CoworkOrigin.resetEvent, id: "cowork-alle", title: "", now: now)
    }

    public mutating func reset() {
        last.removeAll()
    }

    /// Zeilen für die Ereignisdatei, die den Stand in AgentenDots auf `readings` bringen.
    public mutating func events(for readings: [CoworkReading], now: Double) -> [String] {
        var lines: [String] = []
        let present = Set(readings.map(\.id))
        for id in last.keys.sorted() where !present.contains(id) {
            lines.append(Self.line(event: "SessionEnd", id: id, title: "", now: now))
            last[id] = nil
        }
        for reading in readings {
            if let known = last[reading.id], known.status == reading.status, known.title == reading.title {
                if reading.status == .working, now - known.emitted >= Self.keepAlive {
                    lines.append(Self.line(event: "PreToolUse", id: reading.id, title: reading.title, now: now))
                    last[reading.id]?.emitted = now
                }
                continue
            }
            switch reading.status {
            case .working:
                lines.append(Self.line(event: "UserPromptSubmit", id: reading.id, title: reading.title, now: now))
            case .needsDecision:
                lines.append(Self.line(event: "PermissionRequest", id: reading.id, title: reading.title, now: now))
            case .done:
                // Erst "arbeitet" (löst eine offene Rückfrage auf), dann "fertig".
                lines.append(Self.line(event: "UserPromptSubmit", id: reading.id, title: reading.title, now: now))
                lines.append(Self.line(event: "Stop", id: reading.id, title: reading.title, now: now))
            }
            last[reading.id] = (reading.status, reading.title, now)
        }
        return lines
    }

    /// Eine Zeile in genau der Form, die das Hook-Skript schreibt, mit der Herkunft "claude-cowork" und dem Titel.
    static func line(event: String, id: String, title: String, now: Double) -> String {
        let object: [String: Any] = [
            "v": 1, "ts": now, "e": event, "s": id, "h": "", "t": "", "n": "", "a": "", "at": "", "r": "other",
            "q": false, "b": 0, "o": CoworkOrigin.name, "d": "", "ct": title,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }
}
