/// Entscheidet, welche aktiven Sitzungen der Claude-App ein eigenes Fenster bekommen sollen.
///
/// Jede Sitzung wird je Arbeitsphase nur so lange betrachtet, bis sie einmal ein Fenster hatte. Schließt der Nutzer
/// es während der Arbeit, bleibt es zu. Mit der nächsten Arbeitsphase beginnt die Betrachtung von vorn.
public struct OwnWindowPlanner: Sendable {
    /// So oft wird je Arbeitsphase höchstens um ein Fenster gebeten. Klappt es nicht (zum Beispiel nach einem Update
    /// der Claude-App), soll das Hauptfenster nicht immer wieder umspringen.
    public static let maxAttempts = 3
    /// Abstand zweier Bitten in Sekunden. Der Leser wartet selbst, bis der Nutzer gerade nicht tippt.
    public static let retryInterval: Double = 600

    private struct Entry {
        var settled = false
        var attempts = 0
        var nextTry: Double = 0
        /// Bleibt gemerkt, bis die Sitzung wieder auftaucht.
        var held = false
    }
    private var entries: [String: Entry] = [:]

    public init() {}

    /// Ob ein Blick in die Fensterliste nötig ist. Vergisst dabei Sitzungen, die nicht mehr arbeiten.
    public mutating func needsCheck(active: [String], now: Double) -> Bool {
        let keep = Set(active)
        entries = entries.filter { keep.contains($0.key) || $0.value.held }
        for id in active { entries[id]?.held = false }
        return active.contains { isDue(entries[$0] ?? Entry(), now: now) }
    }

    /// Die Sitzungen, für die jetzt um ein eigenes Fenster gebeten wird.
    public mutating func requests(active: [String], windows: Set<String>, now: Double) -> [String] {
        var result: [String] = []
        for id in active {
            var entry = entries[id] ?? Entry()
            if windows.contains(id) {
                entry.settled = true
            } else if isDue(entry, now: now) {
                entry.attempts += 1
                entry.nextTry = now + Self.retryInterval
                result.append(id)
            }
            entries[id] = entry
        }
        return result
    }

    /// Der Nutzer hat den Punkt einer noch aktiven Sitzung geschlossen und damit auch ihr Fenster. Der Punkt kommt mit
    /// dem nächsten Ereignis zurück, das Fenster bleibt für diese Arbeitsphase zu.
    public mutating func closedByUser(_ id: String) { entries[id] = Entry(settled: true, held: true) }

    /// Alles vergessen, zum Beispiel wenn der Schalter aus- und wieder eingeschaltet wird.
    public mutating func reset() { entries = [:] }

    private func isDue(_ entry: Entry, now: Double) -> Bool {
        !entry.settled && entry.attempts < Self.maxAttempts && now >= entry.nextTry
    }
}

/// Was der Knopf "Fenster aufräumen" zu tun hat.
public struct WindowTidy: Equatable, Sendable {
    /// Sitzungen, deren Fenster offen bleiben.
    public let keep: Set<String>
    /// Zahl der Fenster, zu denen es keine angezeigte Sitzung gibt.
    public let surplus: Int
    /// Angezeigte Sitzungen ohne eigenes Fenster.
    public let missing: [String]

    /// `shown`: die angezeigten Sitzungen der Claude-App. `active`: Sitzungen, die gerade arbeiten oder warten, auch
    /// ausgeblendete. Ihr Fenster bleibt offen, es bekommt aber keines, wer keines hat.
    public init(shown: [String], active: Set<String>, listed: [ClaudeWindows.Listed]) {
        keep = active.union(shown)
        surplus = ClaudeWindows.surplus(listed, keep: keep).count
        let present = listed.reduce(into: Set<String>()) { $0.formUnion($1.sessions) }
        var seen: Set<String> = []
        missing = shown.filter { !present.contains($0) && seen.insert($0).inserted }
    }

    /// Erklärung zum Knopf. `nil` heißt: Die Fensterliste ist nicht lesbar.
    public static func help(_ tidy: WindowTidy?, opensMissing: Bool) -> String {
        guard let tidy else { return L("Tidy up windows", "Fenster aufräumen") }
        var parts: [String] = []
        if tidy.surplus > 0 { parts.append(L("close \(tidy.surplus)", "\(tidy.surplus) schließen")) }
        if opensMissing, !tidy.missing.isEmpty { parts.append(L("open \(tidy.missing.count)", "\(tidy.missing.count) öffnen")) }
        return L("Tidy up windows: ", "Fenster aufräumen: ") + (parts.isEmpty ? L("all good", "alles passt") : parts.joined(separator: ", "))
    }
}
