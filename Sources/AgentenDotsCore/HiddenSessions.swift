import Foundation

/// Vom Nutzer ausgeblendete Zeilen ("Ausblendliste"). Anders als ein geschlossener Punkt bleibt eine ausgeblendete
/// Zeile dauerhaft weg, auch wenn sich die Sitzung mit etwas Neuem meldet, bis der Nutzer sie in den Einstellungen
/// wieder einblendet. Gemerkt werden Kennung, Titel und Herkunft, damit die Einstellungen zeigen können, was weg ist.
public struct HiddenSessions: Sendable, Equatable {
    public static let maxEntries = 200
    public static let maxTitleLength = 120

    public struct Entry: Sendable, Equatable {
        public var id: String
        public var title: String
        /// Kurze Kennzeichnung der Herkunft, zum Beispiel "Cowork". Leer, wenn keine.
        public var tag: String
        public var hiddenAt: Double

        public init(id: String, title: String, tag: String, hiddenAt: Double) {
            self.id = id
            self.title = title
            self.tag = tag
            self.hiddenAt = hiddenAt
        }
    }

    /// Neueste zuerst.
    public private(set) var entries: [Entry] = []

    public init() {}

    /// Aus den gespeicherten Einstellungen. Ungültige Einträge werden still verworfen.
    public init(stored: [[String: Any]]) {
        var seen = Set<String>()
        for item in stored {
            guard let id = item["id"] as? String, Validation.isIdentifier(id, maxLength: 90), seen.insert(id).inserted,
                  let ts = item["ts"] as? Double, ts.isFinite, ts > 0 else { continue }
            entries.append(Entry(id: id, title: Self.clip(item["title"] as? String ?? ""),
                                 tag: Self.clip(item["tag"] as? String ?? "", 20), hiddenAt: ts))
        }
        entries.sort { $0.hiddenAt > $1.hiddenAt }
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
    }

    public var stored: [[String: Any]] {
        entries.map { ["id": $0.id, "title": $0.title, "tag": $0.tag, "ts": $0.hiddenAt] }
    }

    public var ids: Set<String> { Set(entries.map(\.id)) }

    public func contains(_ id: String) -> Bool {
        entries.contains { $0.id == id }
    }

    /// Blendet eine Zeile aus. Ist die Liste voll, fällt der älteste Eintrag heraus.
    @discardableResult
    public mutating func hide(_ id: String, title: String, tag: String, now: Double) -> Bool {
        guard Validation.isIdentifier(id, maxLength: 90), !contains(id) else { return false }
        entries.insert(Entry(id: id, title: Self.clip(title), tag: Self.clip(tag, 20), hiddenAt: now), at: 0)
        if entries.count > Self.maxEntries { entries.removeLast() }
        return true
    }

    /// Blendet eine Zeile wieder ein.
    @discardableResult
    public mutating func unhide(_ id: String) -> Bool {
        let before = entries.count
        entries.removeAll { $0.id == id }
        return entries.count != before
    }

    private static func clip(_ text: String, _ length: Int = maxTitleLength) -> String {
        let cleaned = text.filter { !$0.isNewline && $0 != "\t" }.trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(length))
    }
}

/// Ob eine Zeile aus Chat und Cowork eine ungelesene Antwort ist. Die Claude-App kennzeichnet sie in ihrer
/// Seitenleiste mit "Ungelesene Antwort", und der Leser meldet sie als "fertig". Ein anderes "fertig" gibt es
/// dort nicht: Ohne Kennzeichen meldet der Leser gar keine Zeile.
public enum UnreadCowork {
    public static func applies(origin: String, status: SessionStatus) -> Bool {
        origin == CoworkOrigin.name && status == .done
    }
}
