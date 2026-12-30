import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Chat und Cowork aus der Seitenleiste", .german)
struct CoworkTests {
    typealias Mode = SidebarSnapshot.Mode
    typealias Item = SidebarSnapshot.Item

    /// Wendet die Zeilen des Lesers so an, wie die App sie aus der Ereignisdatei liest.
    func apply(_ lines: [String], to store: inout SessionStore) {
        for line in lines {
            if let event = EventParser.parse(line: Data(line.utf8)) { store.apply(event) }
        }
    }

    @Test("Zustandsangaben der Claude-App, deutsch und englisch")
    func labels() {
        #expect(CoworkInterpreter.status(label: "wartet auf deine Eingabe") == .needsDecision)
        #expect(CoworkInterpreter.status(label: "Eine Sitzung in dieser Gruppe wartet auf dich") == .needsDecision)
        #expect(CoworkInterpreter.status(label: "Waiting for your input") == .needsDecision)
        // So stehen die Angaben im Chat- und Cowork-Bereich (gemessen am 21.12.2026).
        #expect(CoworkInterpreter.status(label: "Warte auf Antwort") == .needsDecision)
        #expect(CoworkInterpreter.status(label: "Wochentags Ungelesene Antwort") == .done)
        #expect(CoworkInterpreter.status(label: "Ungelesene Antwort Enthält ein Artefakt") == .done)
        #expect(CoworkInterpreter.status(label: "Enthält ein Artefakt") == nil)
        #expect(CoworkInterpreter.status(label: "Geplante Aufgaben haben Updates") == nil)
        #expect(CoworkInterpreter.status(label: "Läuft") == .working)
        #expect(CoworkInterpreter.status(label: "Running") == .working)
        #expect(CoworkInterpreter.status(label: "Ungelesene Antwort") == .done)
        #expect(CoworkInterpreter.status(label: "Unread reply") == .done)
        #expect(CoworkInterpreter.status(label: "") == nil)
        #expect(CoworkInterpreter.status(label: "Beta") == nil)
    }

    @Test("Umschalter: Name und Hinweis")
    func splitMode() {
        #expect(CoworkInterpreter.splitMode("Claude, wartet auf deine Eingabe") == ("Claude", "wartet auf deine Eingabe"))
        #expect(CoworkInterpreter.splitMode("Code") == ("Code", ""))
        #expect(CoworkInterpreter.splitMode(" Claude ") == ("Claude", ""))
    }

    @Test("Im Modus Code: eine Sammelzeile aus dem Hinweis am Umschalter, die Code-Sitzungen bleiben außen vor")
    func aggregate() {
        // So stand es am 21.12.2026 in der Claude-App.
        let snapshot = SidebarSnapshot(
            modes: [Mode(title: "Claude, wartet auf deine Eingabe", selected: false), Mode(title: "Code", selected: true)],
            items: [Item(title: "Website überarbeiten", state: "Läuft"), Item(title: "Haushaltsbuch", state: "Ungelesene Antwort")])
        let readings = CoworkInterpreter.readings(snapshot)
        #expect(readings.count == 1)
        #expect(readings.first?.title == "Chat und Cowork")
        #expect(readings.first?.status == .needsDecision)
        #expect(readings.first?.id == "cowork-modus-" + CoworkInterpreter.hash("Claude"))

        let quiet = SidebarSnapshot(modes: [Mode(title: "Claude", selected: false), Mode(title: "Code", selected: true)], items: snapshot.items)
        #expect(CoworkInterpreter.readings(quiet).isEmpty)
        // Ohne erkennbaren Umschalter wird nichts gemeldet, statt die Code-Sitzungen doppelt zu zeigen.
        #expect(CoworkInterpreter.readings(SidebarSnapshot(modes: [], items: snapshot.items)).isEmpty)
    }

    @Test("Im anderen Modus: jede Sitzung mit Zustandsangabe bekommt ihre Zeile")
    func individual() {
        let snapshot = SidebarSnapshot(
            modes: [Mode(title: "Claude", selected: true), Mode(title: "Code, läuft", selected: false)],
            items: [Item(title: "1 Angebot", state: "Läuft"), Item(title: "Newsletter", state: "wartet auf deine Eingabe"),
                    Item(title: "Alter Chat", state: ""), Item(title: "Bericht", state: "Ungelesene Antwort"),
                    Item(title: "1 Angebot", state: "Läuft"), Item(title: "\u{1b}[31m", state: "Läuft")])
        let readings = CoworkInterpreter.readings(snapshot)
        #expect(readings.map(\.title) == ["1 Angebot", "Newsletter", "Bericht", "[31m"])
        #expect(readings.map(\.status) == [.working, .needsDecision, .done, .working])
        #expect(Set(readings.map(\.id)).count == 4)
        #expect(readings.allSatisfy { Validation.isIdentifier($0.id, maxLength: 80) })
        // Der Modus Code bekommt nie eine Sammelzeile: Dessen Sitzungen melden sich selbst.
        #expect(!readings.contains { $0.id.hasPrefix("cowork-modus-") })
    }

    @Test("Höchstens zwölf Zeilen, Kennung bleibt je Titel gleich")
    func limits() {
        let items = (1...40).map { Item(title: "Sitzung \($0)", state: "Läuft") }
        let readings = CoworkInterpreter.readings(SidebarSnapshot(modes: [Mode(title: "Claude", selected: true)], items: items))
        #expect(readings.count == CoworkInterpreter.maxRows)
        #expect(CoworkInterpreter.hash("Claude") == CoworkInterpreter.hash("Claude"))
        #expect(CoworkInterpreter.hash("Claude") != CoworkInterpreter.hash("claude"))
        #expect(CoworkInterpreter.hash("").count == 16)
    }

    @Test("Meldungen nur bei Änderungen, und sie ergeben in der App den richtigen Zustand")
    func tracker() {
        var tracker = CoworkTracker()
        var store = SessionStore()
        let key = "cli_cowork-a"
        let working = [CoworkReading(id: "cowork-a", title: "Angebot", status: .working)]

        let first = tracker.events(for: working, now: 1000)
        #expect(first.count == 1)
        apply(first, to: &store)
        #expect(store.sessions[key]?.status == .working)
        #expect(store.sessions[key]?.origin == SessionOrigin.cowork)
        #expect(store.sessions[key]?.title == "Angebot")
        #expect(SessionOrigin.tag(for: store.sessions[key]?.origin ?? "") == "Cowork")

        // Unverändert: keine Zeile.
        #expect(tracker.events(for: working, now: 1060).isEmpty)

        // Rückfrage an den Nutzer.
        apply(tracker.events(for: [CoworkReading(id: "cowork-a", title: "Angebot", status: .needsDecision)], now: 1120), to: &store)
        #expect(store.sessions[key]?.status == .needsDecision)

        // Beantwortet, es geht weiter.
        apply(tracker.events(for: working, now: 1180), to: &store)
        #expect(store.sessions[key]?.status == .working)

        // Fertig, auch direkt aus einer Rückfrage heraus.
        apply(tracker.events(for: [CoworkReading(id: "cowork-a", title: "Angebot", status: .needsDecision)], now: 1240), to: &store)
        apply(tracker.events(for: [CoworkReading(id: "cowork-a", title: "Angebot", status: .done)], now: 1300), to: &store)
        #expect(store.sessions[key]?.status == .done)

        // Keine Zustandsangabe mehr: Die Zeile verschwindet.
        apply(tracker.events(for: [], now: 1360), to: &store)
        #expect(store.sessions[key] == nil)
        #expect(tracker.events(for: [], now: 1420).isEmpty)
    }

    @Test("Lange Arbeit wird alle zehn Minuten erneut gemeldet, damit sie nicht als fertig gilt")
    func keepAlive() {
        var tracker = CoworkTracker()
        let working = [CoworkReading(id: "cowork-a", title: "Lang", status: .working)]
        _ = tracker.events(for: working, now: 0)
        #expect(tracker.events(for: working, now: 599).isEmpty)
        let again = tracker.events(for: working, now: 600)
        #expect(again.count == 1 && again[0].contains("\"e\":\"PreToolUse\""))
        #expect(tracker.events(for: working, now: 700).isEmpty)
        // Wartende und fertige Zeilen brauchen das nicht.
        var other = CoworkTracker()
        let waiting = [CoworkReading(id: "cowork-b", title: "Wartet", status: .needsDecision)]
        _ = other.events(for: waiting, now: 0)
        #expect(other.events(for: waiting, now: 5000).isEmpty)
    }

    @Test("Start und Ende des Lesers entfernen alle Cowork-Zeilen und nur die")
    func reset() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        var tracker = CoworkTracker()
        apply(tracker.events(for: [CoworkReading(id: "cowork-a", title: "A", status: .working),
                                   CoworkReading(id: "cowork-b", title: "B", status: .needsDecision)], now: 2), to: &store)
        #expect(store.sessions.count == 3)
        apply([CoworkTracker.resetLine(now: 3)], to: &store)
        #expect(store.sessions.count == 1)
        #expect(store.sessions["local_a"] != nil)

        // Dasselbe Ereignis von einer anderen Quelle bewirkt nichts.
        var foreign = try! #require(EventParser.parse(line: Data(CoworkTracker.resetLine(now: 4).utf8)))
        foreign.origin = "claude-desktop"
        apply(tracker.events(for: [CoworkReading(id: "cowork-c", title: "C", status: .working)], now: 5), to: &store)
        #expect(store.apply(foreign) == false)
        #expect(store.sessions["cli_cowork-c"] != nil)
    }

    @Test("Beim Beenden der Claude-App verschwinden nur ihre Sitzungen, VS Code, ChatGPT und T3 Code bleiben")
    func claudeAppQuits() throws {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        for (session, origin) in [("vs1", SessionOrigin.vscode), ("cx1", SessionOrigin.codex), ("t31", SessionOrigin.t3)] {
            var e = ev("UserPromptSubmit", 2, host: nil, session: session)
            e.origin = origin
            e.folder = "/Users/x/Projekt"
            store.apply(e)
        }
        var tracker = CoworkTracker()
        apply(tracker.events(for: [CoworkReading(id: "cowork-a", title: "A", status: .working)], now: 3), to: &store)
        #expect(store.sessions.count == 5)
        let removed = store.removeClaudeAppSessions()
        #expect(removed)
        #expect(Set(store.sessions.keys) == ["cli_vs1", "cli_cx1", "cli_t31"])
        let removedAgain = store.removeClaudeAppSessions()
        #expect(removedAgain == false)
        // Kennzeichnung und Titel einer T3-Code-Sitzung.
        #expect(SessionOrigin.tag(for: SessionOrigin.t3) == "T3 Code")
        #expect(SessionOrigin.folderTitle(store.sessions["cli_t31"]?.folder ?? "") == "Projekt")
        #expect(SessionOrigin.belongsToClaudeApp("claude-desktop") && SessionOrigin.belongsToClaudeApp("") && SessionOrigin.belongsToClaudeApp(SessionOrigin.cowork))
        // Eine Zeile, wie das Hook-Skript sie für T3 Code schreibt.
        let line = #"{"v":1,"ts":5,"e":"Stop","s":"abc","h":"","o":"t3-code","d":"/Users/x/Zweites-Projekt","c":1000,"m":"claude-opus-5-5","ef":"high"}"#
        let event = try #require(EventParser.parse(line: Data(line.utf8)))
        #expect(event.origin == SessionOrigin.t3 && event.folder == "/Users/x/Zweites-Projekt" && event.host == nil)
        #expect(SessionDetails.fromTranscript(model: event.model, effort: event.effort)?.label(showModel: true, showEffort: true) == "Opus 5.5 · Hoch")
    }

    @Test("Sammelzeile: wartet schlägt arbeitet schlägt fertig, gleiche Namen werden nummeriert")
    func group() {
        #expect(SessionGroup.status(of: [.done, .working, .needsDecision]) == .needsDecision)
        #expect(SessionGroup.status(of: [.done, .working]) == .working)
        #expect(SessionGroup.status(of: [.done, .done]) == .done)
        #expect(SessionGroup.status(of: []) == .done)
        #expect(SessionGroup.names(["Angebot", "Website", "Angebot", "", "Angebot"]) == ["Angebot", "Website", "Angebot 2", "Unterhaltung", "Angebot 3"])
        #expect(SessionGroup.mergedDetail(["Fable 5.2 · Hoch", "Fable 5.2 · Hoch"]) == "Fable 5.2 · Hoch")
        #expect(SessionGroup.mergedDetail(["Fable 5.2 · Hoch", "GPT 6.3 Astra · Hoch", nil]) == "gemischt · Hoch")
        #expect(SessionGroup.mergedDetail(["Fable 5.2 · Hoch", "Opus 5.5 · Mittel"]) == "gemischt · gemischt")
        #expect(SessionGroup.mergedDetail(["Fable 5.2 · Hoch", "Opus 5.5"]) == "gemischt")
        #expect(SessionGroup.mergedDetail([nil, "Opus 5.5 · Hoch"]) == "Opus 5.5 · Hoch")
        #expect(SessionGroup.mergedDetail([nil, nil]) == nil)
        #expect(SessionGroup.mergedDetail([]) == nil)
        #expect(Validation.isIdentifier(SessionGroup.t3ID, maxLength: 80))
        #expect(Validation.isIdentifier(SessionGroup.coworkID, maxLength: 80))
    }

    @Test("Sammelzeile entsteht ab einer einzelnen Sitzung, nicht für die Zeile des Lesers im Modus Code")
    func groupApplies() {
        #expect(SessionGroup.applies(ids: ["cli_cowork-1111111111111111", "cli_cowork-2222222222222222"]))
        #expect(SessionGroup.applies(ids: ["cli_cowork-1111111111111111"]))
        #expect(SessionGroup.applies(ids: ["0f6a2c1e-5555-4222-8333-444455556666"]))
        #expect(!SessionGroup.applies(ids: ["cli_cowork-modus-0bfa6794191afed7"]))
        #expect(SessionGroup.applies(ids: ["cli_cowork-modus-0bfa6794191afed7", "cli_cowork-1111111111111111"]))
        #expect(!SessionGroup.applies(ids: []))
        // Die Kennung der Sammelzeile des Lesers entsteht in CoworkInterpreter. Beide müssen zusammenpassen.
        let code = SidebarSnapshot(
            modes: [Mode(title: "Claude, wartet auf deine Eingabe", selected: false), Mode(title: "Code", selected: true)], items: [])
        let readings = CoworkInterpreter.readings(code)
        #expect(readings.count == 1)
        #expect(readings.allSatisfy { SessionGroup.isCollective($0.id) })
    }

    @Test("Zeilen des Lesers: gültiges Format, Titel mit Sonderzeichen bleibt Daten")
    func lineFormat() throws {
        var tracker = CoworkTracker()
        let title = "Titel mit \"Anführung\", Umlaut ä und \\ Schrägstrich"
        let lines = tracker.events(for: [CoworkReading(id: "cowork-x", title: title, status: .working)], now: 10)
        let event = try #require(EventParser.parse(line: Data(lines[0].utf8)))
        #expect(event.title == title)
        #expect(event.origin == CoworkOrigin.name && event.session == "cowork-x" && event.host == nil)
        #expect(lines[0].utf8.count < EventParser.maxLineBytes && !lines[0].contains("\n"))
        // Ein überlanger Titel aus der Datei wird gekürzt.
        let long = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a","ct":"\#(String(repeating: "x", count: 500))"}"#.utf8)))
        #expect(long.title.count == TitleParser.maxTitleLength)
        #expect(try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a","ct":7}"#.utf8))).title.isEmpty)
    }
}

@Suite("Cowork im Modus Code: letzter Stand bleibt stehen", .german)
struct CoworkKeptTests {
    func cw(_ name: String, _ id: String, _ t: Double, title: String = "") -> HookEvent {
        var e = HookEvent(name: name, session: "cowork-" + id, host: nil, timestamp: t)
        e.origin = CoworkOrigin.name
        e.title = title
        return e
    }
    let collective = "modus-0bfa6794191afed7"

    /// Zwei Sitzungen arbeiten, eine wartet. So stand es am 21.12.2026 im Protokoll.
    func storeInCowork() -> SessionStore {
        var store = SessionStore()
        store.apply(cw("UserPromptSubmit", "a", 1000, title: "2 Schaubilder"))
        store.apply(cw("UserPromptSubmit", "b", 1000, title: "3 Texte"))
        store.apply(cw("PermissionRequest", "c", 1000, title: "Tag 4"))
        return store
    }

    /// Der Leser im Modus Code: alle Einzelzeilen enden, im selben Lesevorgang folgt die Sammelzeile.
    func switchToCode(_ store: inout SessionStore, at t: Double, event: String = "PermissionRequest") {
        for id in ["a", "b", "c"] { store.apply(cw("SessionEnd", id, t)) }
        store.apply(cw(event, collective, t, title: "Chat und Cowork"))
    }

    @Test("Wechsel in den Modus Code: Die Einzelzeilen bleiben mit ihrem letzten Stand stehen")
    func kept() {
        var store = storeInCowork()
        switchToCode(&store, at: 1060)
        #expect(store.sessions["cli_cowork-a"]?.status == .working)
        #expect(store.sessions["cli_cowork-b"]?.status == .working)
        #expect(store.sessions["cli_cowork-c"]?.status == .needsDecision)
        #expect(store.sessions["cli_cowork-a"]?.staleSince == 1060)
        #expect(store.sessions["cli_cowork-a"]?.title == "2 Schaubilder")
        #expect(store.sessions["cli_cowork-" + collective]?.staleSince == nil)
        #expect(store.sessions.count == 4)
    }

    @Test("Der aufbewahrte Stand altert nicht: arbeitet bleibt arbeitet, nach acht Stunden verschwindet er")
    func noTimeout() {
        var store = storeInCowork()
        switchToCode(&store, at: 1060)
        store.tick(now: 1060 + 2 * 3600)
        #expect(store.sessions["cli_cowork-a"]?.status == .working)
        store.tick(now: 1060 + 9 * 3600)
        #expect(store.sessions["cli_cowork-a"] == nil)
        #expect(store.sessions["cli_cowork-b"] == nil)
    }

    @Test("Zurück in Chat und Cowork: Es gilt der frische Stand, Verschwundenes verschwindet")
    func back() {
        var store = storeInCowork()
        switchToCode(&store, at: 1060)
        store.apply(cw("SessionEnd", collective, 1120))
        store.apply(cw("UserPromptSubmit", "a", 1120, title: "2 Schaubilder"))
        #expect(store.sessions.keys.sorted() == ["cli_cowork-a"])
        #expect(store.sessions["cli_cowork-a"]?.staleSince == nil)
    }

    @Test("Am Umschalter steht nichts mehr: Der aufbewahrte Stand gilt nicht mehr")
    func hintGone() {
        var store = storeInCowork()
        switchToCode(&store, at: 1060)
        #expect(store.apply(cw("SessionEnd", collective, 1120)) == true)
        #expect(store.sessions.isEmpty)
    }

    @Test("Ende ohne Sammelzeile im selben Lesevorgang ist ein echtes Ende")
    func realEnd() {
        var store = storeInCowork()
        store.apply(cw("SessionEnd", "a", 1060))
        #expect(store.sessions["cli_cowork-a"] == nil)
        // Die Sammelzeile kommt erst einen Lesevorgang später: Die längst beendete Sitzung kehrt nicht zurück.
        store.apply(cw("SessionEnd", "b", 1120))
        store.apply(cw("SessionEnd", "c", 1120))
        store.apply(cw("PermissionRequest", collective, 1180, title: "Chat und Cowork"))
        #expect(store.sessions.keys.sorted() == ["cli_cowork-" + collective])
    }

    @Test("Nur die im selben Lesevorgang beendeten Sitzungen bleiben stehen")
    func onlySameReading() {
        var store = storeInCowork()
        store.apply(cw("SessionEnd", "a", 1060))
        store.apply(cw("SessionEnd", "b", 1120))
        store.apply(cw("SessionEnd", "c", 1120))
        store.apply(cw("PermissionRequest", collective, 1120, title: "Chat und Cowork"))
        #expect(store.sessions["cli_cowork-a"] == nil)
        #expect(store.sessions["cli_cowork-b"]?.staleSince == 1120)
        #expect(store.sessions["cli_cowork-c"]?.staleSince == 1120)
    }

    @Test("Start oder Ende des Lesers entfernt auch den aufbewahrten Stand")
    func reset() {
        var store = storeInCowork()
        switchToCode(&store, at: 1060)
        var e = HookEvent(name: CoworkOrigin.resetEvent, session: "cowork-alle", host: nil, timestamp: 1100)
        e.origin = CoworkOrigin.name
        store.apply(e)
        #expect(store.sessions.isEmpty)
    }

    @Test("Sammelzeile entfällt nur, wenn eine Einzelzeile ihren Zustand schon zeigt")
    func covered() {
        #expect(SessionGroup.collectiveIsCovered(status: .needsDecision, kept: [.working, .needsDecision]))
        #expect(!SessionGroup.collectiveIsCovered(status: .needsDecision, kept: [.working, .done]))
        #expect(!SessionGroup.collectiveIsCovered(status: .working, kept: []))
    }

    @Test("Text zum aufbewahrten Stand")
    func label() {
        let utc = TimeZone(identifier: "UTC")!
        #expect(SessionGroup.staleLabel(since: 11 * 3600 + 32 * 60, timeZone: utc) == "Stand 11:32")
        #expect(SessionGroup.staleLabel(since: 9 * 3600 + 5 * 60, timeZone: utc) == "Stand 9:05")
    }
}
