/// Fokus-Knopf: Ein Bildschirm bleibt schwarz, damit er nicht ablenkt. Wählt der Nutzer in AgentenDots eine Sitzung,
/// wird er hell. Tut sich dort eine Weile nichts mehr, wird er wieder schwarz.
///
/// Reine Logik: Zeiten sind Sekunden einer gleichmäßig laufenden Uhr, gemessen wird in der App.
public struct FocusMode: Sendable, Equatable {
    /// Wählbare Pause in Sekunden, nach der ein heller Bildschirm wieder schwarz wird.
    public static let choices = [5, 10, 30, 60, 300]
    public static let defaultPause = 10

    public static func validPause(_ seconds: Int?) -> Int {
        seconds.flatMap { choices.contains($0) ? $0 : nil } ?? defaultPause
    }

    public static func title(pause seconds: Int) -> String {
        if seconds < 60 { return L("\(seconds) seconds", "\(seconds) Sekunden") }
        let minutes = seconds / 60
        return L(minutes == 1 ? "1 minute" : "\(minutes) minutes", minutes == 1 ? "1 Minute" : "\(minutes) Minuten")
    }

    /// Welcher Bildschirm schwarz wird, in der Reihenfolge des Menüs. Zweitbildschirm ist jeder, der nicht der Hauptbildschirm ist.
    public enum Screen: String, CaseIterable, Sendable {
        case main, second

        public var title: String {
            switch self {
            case .main: L("Main display", "Hauptbildschirm")
            case .second: L("Second display", "Zweitbildschirm")
            }
        }

        public func covers(isMainScreen: Bool) -> Bool { (self == .main) == isMainScreen }
    }

    /// Erklärung zum Knopf in der Fußzeile.
    public static func help(on: Bool, screen: Screen) -> String {
        if on { return L("Stop keeping the display black", "\(screen.title) nicht mehr schwarz halten") }
        return L("Turn the \(screen.title.lowercased()) black (right-click: options)", "\(screen.title) schwarz machen (Rechtsklick: Auswahl)")
    }

    public private(set) var isOn = false
    /// Der Bildschirm ist gerade hell, obwohl der Fokus läuft.
    public private(set) var isLifted = false
    /// Letzte Benutzung des hellen Bildschirms oder, solange er schwarz ist, der Moment, in dem er es wurde.
    private var since: Double = 0

    public init() {}

    public var isDark: Bool { isOn && !isLifted }

    /// Klick auf den Knopf: schaltet den Fokus ein oder ganz aus.
    public mutating func toggle(now: Double) { (isOn, isLifted, since) = (!isOn, false, now) }

    public mutating func stop() { self = FocusMode() }

    /// Der Nutzer will dort etwas sehen: Der Bildschirm wird hell.
    public mutating func lift(now: Double) {
        guard isOn else { return }
        (isLifted, since) = (true, now)
    }

    /// Prüft, ob der Bildschirm hell oder schwarz sein soll. Beide Angaben gelten nur für diesen Bildschirm: vor wie vielen
    /// Sekunden dort zuletzt die Maus benutzt und zuletzt in ein Fenster getippt wurde. `nil` heißt: gar nicht.
    ///
    /// Tippt jemand in ein verdecktes Fenster, wird es hell. Sonst schriebe er blind. Die Maus allein genügt nicht:
    /// Sie landet leicht aus Versehen dort.
    public mutating func update(now: Double, mouse: Double?, keys: Double?, pause: Int) {
        guard isOn else { return }
        if isLifted {
            for age in [mouse, keys].compactMap({ $0 }) where age >= 0 { since = max(since, now - age) }
            if now - since >= Double(pause) { (isLifted, since) = (false, now) }
        } else if let keys, keys >= 0, now - keys > since {
            lift(now: now)
        }
    }
}
