import Foundation

/// Mehrere Sitzungen, die unter einer Zeile zusammengefasst werden (zum Beispiel alle Unterhaltungen in T3 Code).
public enum SessionGroup {
    /// Kennung der Sammelzeile für T3 Code. Sie ist keine echte Sitzung.
    public static let t3ID = "gruppe_t3"
    /// Kennung der Sammelzeile für Chat und Cowork der Claude-App.
    public static let coworkID = "gruppe_cowork"

    /// Die eine Zeile "Chat und Cowork", die der Leser schreibt, solange die Claude-App im Modus "Code" steht.
    /// Sie fasst schon alles zusammen und wird nicht noch einmal gebündelt.
    public static func isCollective(_ id: String) -> Bool {
        id.contains("cowork-modus-")
    }

    /// Ob die Sammelzeile entfallen kann, solange aufbewahrte Einzelzeilen stehen: wenn eine von ihnen den Zustand
    /// der Sammelzeile schon zeigt. Meldet der Umschalter etwas, das keine Einzelzeile zeigt (zum Beispiel
    /// "wartet auf dich", aber keine wartet), bleibt die Sammelzeile sichtbar.
    public static func collectiveIsCovered(status: SessionStatus, kept: [SessionStatus]) -> Bool {
        kept.contains(status)
    }

    /// Text zu einem aufbewahrten Stand, zum Beispiel "Stand 11:32".
    public static func staleLabel(since: Double, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: since))
        let minute = parts.minute ?? 0
        let clock = "\(parts.hour ?? 0):\(minute < 10 ? "0" : "")\(minute)"
        return L("as of \(clock)", "Stand \(clock)")
    }

    /// Ob aus diesen Sitzungen eine Sammelzeile wird: sobald es mindestens eine einzelne Sitzung gibt.
    public static func applies(ids: [String]) -> Bool {
        ids.contains { !isCollective($0) }
    }

    /// Zustand der Sammelzeile: Wartet eine Unterhaltung auf den Nutzer, zeigt die Zeile das. Sonst "arbeitet",
    /// solange noch eine arbeitet. Erst wenn alle fertig sind, ist auch die Sammelzeile fertig.
    public static func status(of children: [SessionStatus]) -> SessionStatus {
        if children.contains(.needsDecision) { return .needsDecision }
        if children.contains(.working) { return .working }
        return .done
    }

    /// Namen für die Liste: gleiche Namen werden durchnummeriert ("Projekt", "Projekt 2").
    public static func names(_ raw: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return raw.map { name in
            let base = TitleParser.clean(name) ?? L("Conversation", "Unterhaltung")
            seen[base, default: 0] += 1
            return seen[base]! > 1 ? "\(base) \(seen[base]!)" : base
        }
    }

    /// Modell und Reasoning-Stufe der Sammelzeile aus den Angaben ihrer Sitzungen ("Fable 5.2 · Hoch").
    /// Haben alle dasselbe, steht es da. Unterscheidet sich ein Teil, steht dort "gemischt" ("gemischt · Hoch").
    /// Sitzungen, die noch nichts gemeldet haben, zählen nicht mit.
    public static func mergedDetail(_ details: [String?], separator: String = " · ") -> String? {
        let known = details.compactMap { $0 }.filter { !$0.isEmpty }.map { $0.components(separatedBy: separator) }
        guard let first = known.first else { return nil }
        guard known.allSatisfy({ $0.count == first.count }) else { return L("mixed", "gemischt") }
        return first.indices.map { i in
            known.allSatisfy { $0[i] == first[i] } ? first[i] : L("mixed", "gemischt")
        }.joined(separator: separator)
    }
}
