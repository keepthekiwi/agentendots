import Foundation

/// Augen-Knopf: Die zugeklappte Insel bleibt schwarz und zeigt keine Punkte, für eine gewählte Zeit oder ohne Ende.
public enum QuietMode {
    /// Wählbare Dauer in Minuten. Null heißt unendlich.
    public static let choices = [10, 15, 30, 45, 60, 0]

    /// Eine gespeicherte Dauer, die es nicht (mehr) zur Auswahl gibt, gilt als unendlich.
    public static func validMinutes(_ minutes: Int?) -> Int {
        minutes.flatMap { choices.contains($0) ? $0 : nil } ?? 0
    }

    public static func title(minutes: Int) -> String {
        minutes == 0 ? L("Until I turn it off", "Unendlich") : L("\(minutes) minutes", "\(minutes) Minuten")
    }

    /// Ob die Insel gerade schwarz bleibt. `since` und `now` sind Sekunden seit 1970, `since == nil` heißt ausgeschaltet.
    /// Liegt der Beginn in der Zukunft (Uhr verstellt), endet eine befristete Ruhe sofort, statt länger zu dauern als gewählt.
    public static func isActive(since: Double?, minutes: Int, now: Double) -> Bool {
        guard let since, since.isFinite, since > 0 else { return false }
        guard minutes > 0 else { return true }
        return since <= now && now < since + Double(minutes) * 60
    }

    /// Verbleibende Sekunden, `nil` bei ausgeschalteter oder unbefristeter Ruhe.
    public static func remaining(since: Double?, minutes: Int, now: Double) -> Double? {
        guard minutes > 0, let since, isActive(since: since, minutes: minutes, now: now) else { return nil }
        return since + Double(minutes) * 60 - now
    }

    /// Auf welchen Bildschirmen die Insel schwarz bleibt, in der Reihenfolge des Menüs.
    public enum Screens: String, CaseIterable, Sendable {
        case main, second, all

        public var title: String {
            switch self {
            case .main: L("Main display only", "Nur Hauptbildschirm")
            case .second: L("Second display only", "Nur Zweitbildschirm")
            case .all: L("All displays", "Alle Bildschirme")
            }
        }

        /// Ob die Ruhe für diesen Bildschirm gilt. Zweitbildschirm ist jeder, der nicht der Hauptbildschirm ist.
        public func covers(isMainScreen: Bool) -> Bool {
            switch self {
            case .main: isMainScreen
            case .second: !isMainScreen
            case .all: true
            }
        }

        /// Die gespeicherte Wahl. Fehlt sie, gilt die ältere Einstellung, die nur "alle" oder "Hauptbildschirm" kannte.
        public static func stored(_ name: String?, oldAllScreens: Bool?) -> Screens {
            name.flatMap(Screens.init) ?? (oldAllScreens == true ? .all : .main)
        }
    }

    /// Erklärung zum Knopf in der Fußzeile.
    public static func help(active: Bool, remaining: Double?) -> String {
        guard active else { return L("Hide the dots (right-click: duration)", "Punkte ausblenden (Rechtsklick: Dauer)") }
        guard let remaining else { return L("Show the dots again", "Punkte wieder zeigen") }
        let minutes = max(1, Int((remaining / 60).rounded(.up)))
        return L("Show the dots again (\(minutes) min left)", "Punkte wieder zeigen (noch \(minutes) Min.)")
    }
}
