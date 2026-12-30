import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Eigene Fenster", .german)
struct OwnWindowsTests {
    @Test("Fensterliste: nur Sitzungen mit gültiger Kennung zählen")
    func parse() {
        let json = #"{"version":2,"windows":[{"kind":"session","key":"local_a1"},{"kind":"chat","key":"local_b2"},{"kind":"session","key":"../x"},{"kind":"session"},7]}"#
        #expect(ClaudeWindows.sessions(from: Data(json.utf8)) == ["local_a1"])
    }

    @Test("Leere Liste heißt keine Fenster, Unverständliches heißt unbekannt")
    func parseUnknown() {
        #expect(ClaudeWindows.sessions(from: Data()) == [])
        #expect(ClaudeWindows.sessions(from: Data(#"{"windows":[]}"#.utf8)) == [])
        for bad in ["kaputt", "[]", "{}", #"{"windows":"x"}"#] { #expect(ClaudeWindows.sessions(from: Data(bad.utf8)) == nil) }
        #expect(ClaudeWindows.sessions(from: Data(count: ClaudeWindows.maxFileBytes + 1)) == nil)
    }

    @Test("Fehlende Datei heißt keine Fenster, ein nicht lesbarer Ort heißt unbekannt")
    func readFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fenster-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(ClaudeWindows.file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(ClaudeWindows.read(home: home) == [])
        try Data(#"{"windows":[{"kind":"session","key":"local_a"}]}"#.utf8).write(to: file)
        #expect(ClaudeWindows.read(home: home) == ["local_a"])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(ClaudeWindows.read(home: home) == nil)
    }

    @Test("Hauptfenster wird am Titel erkannt, eigene Fenster und andere Sitzungen nicht")
    func mainWindow() {
        #expect(ClaudeWindows.mainWindow(title: "Angebot — Claude", shows: "Angebot"))
        #expect(!ClaudeWindows.mainWindow(title: "Angebot", shows: "Angebot"))
        #expect(!ClaudeWindows.mainWindow(title: "Angebot 2 — Claude", shows: "Angebot"))
        #expect(!ClaudeWindows.mainWindow(title: "Claude", shows: "Angebot"))
        #expect(!ClaudeWindows.mainWindow(title: " — Claude", shows: ""))
        let long = String(repeating: "Lang ", count: 40)
        #expect(ClaudeWindows.mainWindow(title: long + " — Claude", shows: long))
    }

    @Test("Menüpunkte auf Deutsch und Englisch, Verwandtes zählt nicht")
    func menu() {
        #expect(ClaudeWindows.isMoveMenu("In Fenster verschieben") && ClaudeWindows.isMoveMenu("Move to Window"))
        #expect(ClaudeWindows.isNewWindowItem("Neues Fenster") && ClaudeWindows.isNewWindowItem("New Window"))
        #expect(ClaudeWindows.isMoveToNewWindow("In neues Fenster verschieben") && ClaudeWindows.isMoveToNewWindow("Move to New Window"))
        for other in ["In Fenster verschieben", "Neues Fenster", "Hauptfenster anzeigen", ""] { #expect(!ClaudeWindows.isMoveToNewWindow(other)) }
    }

    private func check(_ p: inout OwnWindowPlanner, active: [String], now: Double) -> Bool { p.needsCheck(active: active, now: now) }
    private func ask(_ p: inout OwnWindowPlanner, active: [String], windows: Set<String>, now: Double) -> [String] {
        p.requests(active: active, windows: windows, now: now)
    }

    @Test("Nur aktive Sitzungen ohne Fenster werden gemeldet, und nur einmal")
    func requestsOnce() {
        var p = OwnWindowPlanner()
        let r1 = check(&p, active: ["a", "b"], now: 0)
        #expect(r1 == true)
        let r2 = ask(&p, active: ["a", "b"], windows: ["a"], now: 0)
        #expect(r2 == ["b"])
        let r3 = check(&p, active: ["a", "b"], now: 1)
        #expect(r3 == false)
        let r4 = ask(&p, active: ["a", "b"], windows: ["a"], now: 1)
        #expect(r4 == [])
        let r5 = check(&p, active: [], now: 1)
        #expect(r5 == false)
    }

    @Test("Ein während der Arbeit geschlossenes Fenster bleibt zu, bei neuer Arbeit geht es wieder auf")
    func closedByUser() {
        var p = OwnWindowPlanner()
        let r6 = ask(&p, active: ["a"], windows: ["a"], now: 0)
        #expect(r6 == [])
        let r7 = check(&p, active: ["a"], now: 5000)
        #expect(r7 == false)
        let r8 = ask(&p, active: ["a"], windows: [], now: 5000)
        #expect(r8 == [])
        let r9 = check(&p, active: [], now: 5001)
        #expect(r9 == false)
        let r10 = check(&p, active: ["a"], now: 5002)
        #expect(r10 == true)
        let r11 = ask(&p, active: ["a"], windows: [], now: 5002)
        #expect(r11 == ["a"])
    }

    @Test("Klappt es nicht, wird höchstens dreimal im Abstand von zehn Minuten gebeten")
    func retries() {
        var p = OwnWindowPlanner()
        var asked: [Double] = []
        for now in stride(from: 0.0, through: 7200, by: 60) where p.needsCheck(active: ["a"], now: now) {
            if !p.requests(active: ["a"], windows: [], now: now).isEmpty { asked.append(now) }
        }
        #expect(asked == [0, 600, 1200])
        p.reset()
        let r12 = check(&p, active: ["a"], now: 7201)
        #expect(r12 == true)
    }

    @Test("Schließt der Nutzer eine aktive Sitzung, bleibt ihr Fenster für diese Arbeitsphase zu")
    func dismissedWhileActive() {
        var p = OwnWindowPlanner()
        p.closedByUser("a")
        let gone = check(&p, active: [], now: 0)
        let back = check(&p, active: ["a"], now: 1)
        #expect(!gone && !back)
        let finished = check(&p, active: [], now: 2)
        let nextTask = check(&p, active: ["a"], now: 3)
        #expect(!finished && nextTask)
    }
}

@Suite("Fenster schließen und aufräumen", .german)
struct WindowTidyTests {
    typealias Listed = ClaudeWindows.Listed
    typealias Open = ClaudeWindows.Open
    private let here = CGRect(x: 10, y: 20, width: 900, height: 700)
    private let there = CGRect(x: 60, y: 80, width: 900, height: 700)
    private func one(_ id: String, _ title: String, _ bounds: CGRect? = nil) -> Listed { Listed(sessions: [id], titles: [title], bounds: bounds) }

    @Test("Fensterliste mit Titel, Lage, geteiltem Fenster und Chat")
    func parse() throws {
        let json = #"""
        {"version":2,"windows":[
         {"kind":"session","key":"local_a","view":"{\"title\":\"Angebot\"}","frame":{"bounds":{"x":-10,"y":20,"width":900,"height":700}}},
         {"kind":"session","key":"local_b","view":"{\"splitOf\":\"s1\",\"title\":\"Links\"}"},
         {"kind":"chat","key":"x"},
         {"kind":"session","key":"local_c","view":"{\"splitOf\":\"s1\",\"title\":\"Rechts\"}"},
         {"kind":"session","key":"../x"}]}
        """#
        let list = try #require(ClaudeWindows.listed(from: Data(json.utf8)))
        #expect(list == [one("local_a", "Angebot", CGRect(x: -10, y: 20, width: 900, height: 700)),
                         Listed(sessions: ["local_b", "local_c"], titles: ["Links", "Rechts"], bounds: nil),
                         Listed(sessions: [], titles: [], bounds: nil, foreign: true),
                         Listed(sessions: [], titles: [], bounds: nil, foreign: true)])
        #expect(ClaudeWindows.listed(from: Data()) == [])
        #expect(ClaudeWindows.listed(from: Data("{}".utf8)) == nil)
        #expect(ClaudeWindows.surplus(list, keep: ["local_c"]) == [list[0]])
        #expect(ClaudeWindows.surplus(list, keep: []) == [list[0], list[1]])
        #expect(ClaudeWindows.targets(of: .close("local_a"), in: list) == [list[0]])
        #expect(ClaudeWindows.targets(of: .close("local_b"), in: list) == [], "geteiltes Fenster bleibt offen")
        #expect(ClaudeWindows.targets(of: .tidy(keep: ["local_a"], open: []), in: list) == [list[1]])
    }

    @Test("Nur das passende Fenster geht zu, das Hauptfenster nie")
    func closeOne() {
        let open = [Open(title: "Angebot — Claude", bounds: here), Open(title: "Brief", bounds: here), Open(title: "Angebot", bounds: there)]
        let listed = [one("a", "Angebot"), one("b", "Brief")]
        #expect(ClaudeWindows.toClose(open: open, listed: listed, duplicates: false) { $0.sessions == ["a"] } == [2])
        #expect(ClaudeWindows.toClose(open: [open[0]], listed: listed, duplicates: true) { _ in true } == [])
    }

    @Test("Gleicher Titel: Die Lage entscheidet, ohne klare Lage bleibt alles offen")
    func sameTitle() {
        let open = [Open(title: "Test", bounds: here), Open(title: "Test", bounds: there)]
        let close = { (l: Listed) in l.sessions == ["b"] }
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here), one("b", "Test", there)], duplicates: true, where: close) == [1])
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test"), one("b", "Test")], duplicates: true, where: close) == [])
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here), one("b", "Test", here)], duplicates: true, where: close) == [])
        // Ist eine der beiden Lagen klar, bleibt für die andere nur das zweite Fenster.
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here), one("b", "Test")], duplicates: true, where: close) == [1])
    }

    @Test("Doppelte Fenster gehen zu, eines bleibt. Unbekannte Fenster bleiben")
    func duplicates() {
        let open = [Open(title: "Test", bounds: there), Open(title: "Test", bounds: here), Open(title: "Fremd", bounds: here)]
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here)], duplicates: true) { _ in false } == [0])
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here)], duplicates: false) { _ in false } == [])
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here)], duplicates: true) { _ in true } == [0, 1])
        // Ein Chat mit demselben Titel: Dann ist nicht klar, wem das zweite Fenster gehört.
        let chat = Listed(sessions: [], titles: ["Test"], bounds: there, foreign: true)
        #expect(ClaudeWindows.toClose(open: open, listed: [one("a", "Test", here), chat], duplicates: true) { !$0.foreign } == [1])
    }

    @Test("Links: hin und zurück gleich, Unstimmiges wird ganz verworfen")
    func links() throws {
        for link in [WindowLink.close("local_a-1"), .tidy(keep: ["local_a", "local_b"], open: ["local_c"]), .tidy(keep: [], open: [])] {
            for only in [true, false] {
                let url = try #require(link.url(only: only))
                #expect(WindowLink(url) == link)
                #expect(url.absoluteString.contains("nur=1") == only)
            }
        }
        for bad in ["agentendots-leser://schliessen", "agentendots-leser://schliessen?id=../x", "agentendots-leser://aufraeumen",
                    "agentendots-leser://aufraeumen?behalten=local_a", "agentendots-leser://aufraeumen?behalten=local_a,kaputt!&oeffnen=",
                    "agentendots-leser://aus", "https://aufraeumen?behalten=&oeffnen="] {
            #expect(WindowLink(URL(string: bad)!) == nil, "\(bad)")
        }
    }

    @Test("Aufräumen: Angezeigte und aktive behalten ihr Fenster, nur angezeigte bekommen eines")
    func plan() {
        let listed = [one("a", "A"), one("alt", "Alt"), one("versteckt", "V"), Listed(sessions: ["b", "alt2"], titles: [], bounds: nil)]
        let tidy = WindowTidy(shown: ["a", "b", "neu", "neu"], active: ["versteckt", "versteckt2"], listed: listed)
        #expect(tidy.keep == ["a", "b", "neu", "versteckt", "versteckt2"])
        #expect(tidy.surplus == 1)
        #expect(tidy.missing == ["neu"])
        #expect(WindowTidy.help(tidy, opensMissing: true) == "Fenster aufräumen: 1 schließen, 1 öffnen")
        #expect(WindowTidy.help(tidy, opensMissing: false) == "Fenster aufräumen: 1 schließen")
        #expect(WindowTidy.help(WindowTidy(shown: ["a"], active: [], listed: [one("a", "A")]), opensMissing: true) == "Fenster aufräumen: alles passt")
        #expect(WindowTidy.help(nil, opensMissing: true) == "Fenster aufräumen")
    }
}
