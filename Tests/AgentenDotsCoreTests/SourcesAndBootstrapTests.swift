import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Herkunft der Sitzung und VS Code", .german)
struct OriginTests {
    @Test("Herkunft und Projektordner kommen aus der Zeile, Ungültiges wird verworfen")
    func parsing() throws {
        let line = #"{"v":1,"ts":1,"e":"Stop","s":"abc","o":"claude-vscode","d":"/Users/x/Projekte/Mein Projekt ü"}"#
        let e = try #require(EventParser.parse(line: Data(line.utf8)))
        #expect(e.origin == "claude-vscode")
        #expect(e.folder == "/Users/x/Projekte/Mein Projekt ü")
        #expect(e.host == nil)

        for bad in ["relativ/pfad", "/a/../b", "/mit\\nzeile", "", "/", "/" + String(repeating: "x", count: 600)] {
            let l = #"{"v":1,"ts":1,"e":"Stop","s":"abc","o":"claude-vscode","d":"\#(bad)"}"#
            let parsed = try #require(EventParser.parse(line: Data(l.utf8)))
            #expect(parsed.folder == "")
        }
        let wrong = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"abc","o":42,"d":["x"]}"#.utf8)))
        #expect(wrong.origin == "" && wrong.folder == "")
    }

    @Test("Die Sitzung merkt sich Herkunft und Ordner, auch wenn spätere Zeilen sie nicht wiederholen")
    func storeKeepsOrigin() {
        var store = SessionStore()
        var first = ev("UserPromptSubmit", 1, host: nil, session: "vs1")
        first.origin = "claude-vscode"
        first.folder = "/Users/x/Projekt"
        store.apply(first)
        store.apply(ev("Stop", 2, host: nil, session: "vs1"))
        let s = store.sessions["cli_vs1"]
        #expect(s?.origin == "claude-vscode" && s?.folder == "/Users/x/Projekt" && s?.status == .done)
    }

    @Test("Kennzeichnung und Titel")
    func tagAndTitle() {
        #expect(SessionOrigin.tag(for: "claude-vscode") == "VS Code")
        // Auch Sitzungen der Claude-App tragen eine Kennzeichnung. Ohne Angabe der Herkunft gilt dasselbe.
        #expect(SessionOrigin.tag(for: "claude-desktop") == "Code")
        #expect(SessionOrigin.tag(for: "") == "Code")
        #expect(SessionOrigin.folderTitle("/Users/x/Projekte/Mein Projekt") == "Mein Projekt")
        #expect(SessionOrigin.folderTitle("") == nil)
    }

    @Test("ChatGPT: Kennzeichnung, Kennung der Unterhaltung und Link")
    func chatgpt() {
        #expect(SessionOrigin.tag(for: "codex") == "ChatGPT")
        #expect(SessionOrigin.threadID(sessionKey: "cli_019b2f3e-aaaa-7bbb") == "019b2f3e-aaaa-7bbb")
        #expect(SessionOrigin.threadID(sessionKey: "local_abc") == nil)
        #expect(SessionOrigin.threadID(sessionKey: "cli_") == nil)
        #expect(DeepLink.codexThreadURL(thread: "thr_123")?.absoluteString == "codex://threads/thr_123")
        for bad in ["", "a/b", "a?b", "../x", "a b"] {
            #expect(DeepLink.codexThreadURL(thread: bad) == nil)
        }
    }

    @Test("ChatGPT: Freigabe-Anfrage wird orange, das fertige Werkzeug löst sie auf, das Zugende macht fertig")
    func chatgptFlow() {
        var store = SessionStore()
        func e(_ name: String, _ t: Double, tool: String = "") -> HookEvent {
            var event = HookEvent(name: name, session: "thr1", tool: tool, timestamp: t)
            event.origin = "codex"
            event.folder = "/Users/x/Projekt"
            return event
        }
        store.apply(e("UserPromptSubmit", 1))
        store.apply(e("PreToolUse", 2, tool: "shell"))
        store.apply(e("PermissionRequest", 3, tool: "shell"))
        #expect(store.sessions["cli_thr1"]?.status == .needsDecision)
        store.apply(e("PostToolUse", 4, tool: "shell"))
        #expect(store.sessions["cli_thr1"]?.status == .working)
        store.apply(e("Stop", 5))
        #expect(store.sessions["cli_thr1"]?.status == .done)
        #expect(store.sessions["cli_thr1"]?.origin == "codex")
    }

    @Test("Link für VS Code: nur gültige Ordner, Leerzeichen und Umlaute werden kodiert")
    func vscodeLink() throws {
        let url = try #require(DeepLink.vscodeFolderURL(folder: "/Users/x/Mein Projekt ü"))
        #expect(url.scheme == "vscode" && url.host == "file")
        #expect(url.path == "/Users/x/Mein Projekt ü")
        #expect(!url.absoluteString.contains(" "))
        for bad in ["", "relativ", "/a/../b", "/x\ny"] {
            #expect(DeepLink.vscodeFolderURL(folder: bad) == nil)
        }
    }
}

@Suite("Schon offene Sitzungen beim Start aufnehmen", .german)
struct BootstrapTests {
    func file(_ fields: String) -> Data {
        Data((#"{"sessionId":"local_abc-1","title":"Weihnachtsquiz","cwd":"/geheim","#  + fields + "}").utf8)
    }

    @Test("Aus der Datei der Claude-App werden nur Titel und Zustand gelesen")
    func parse() throws {
        let open = try #require(DesktopSessionInfo.parse(file(#""isArchived":false,"turnOpenAt":1797748459598,"lastActivityAt":1797748502323"#)))
        #expect(open.id == "local_abc-1" && open.title == "Weihnachtsquiz" && open.turnOpen && !open.archived)
        #expect(abs(open.lastActivity - 1797748502.323) < 0.001)
        let closed = try #require(DesktopSessionInfo.parse(file(#""turnOpenAt":null,"lastActivityAt":1797753707723"#)))
        #expect(!closed.turnOpen)
        #expect(DesktopSessionInfo.parse(Data("kaputt".utf8)) == nil)
        #expect(DesktopSessionInfo.parse(Data(#"{"sessionId":"../x","lastActivityAt":1}"#.utf8)) == nil)
        #expect(DesktopSessionInfo.parse(Data(#"{"sessionId":"local_a","lastActivityAt":"gestern"}"#.utf8)) == nil)
        #expect(DesktopSessionInfo.parse(Data(#"{"sessionId":"local_a"}"#.utf8)) == nil)
    }

    func info(open: Bool, age: Double, archived: Bool = false) -> DesktopSessionInfo {
        DesktopSessionInfo(id: "local_abc-1", title: nil, archived: archived, turnOpen: open, lastActivity: 1_000_000 - age)
    }

    @Test("Offener Zug mit frischer Aktivität: arbeitet. Seit über drei Minuten still: wartet auf dich")
    func openTurn() {
        var store = SessionStore()
        store.apply(info(open: true, age: 30).bootstrapEvent(now: 1_000_000)!)
        #expect(store.sessions["local_abc-1"]?.status == .working)
        store = SessionStore()
        store.apply(info(open: true, age: 95 * 60).bootstrapEvent(now: 1_000_000)!)
        #expect(store.sessions["local_abc-1"]?.status == .needsDecision)
    }

    @Test("Abgeschlossener Zug: fertig, aber nur wenn die Sitzung innerhalb der Frist für fertige Punkte aktiv war")
    func closedTurn() {
        var store = SessionStore()
        store.apply(info(open: false, age: 600).bootstrapEvent(now: 1_000_000)!)
        #expect(store.sessions["local_abc-1"]?.status == .done)
        #expect(info(open: false, age: 5 * 3600).bootstrapEvent(now: 1_000_000) != nil)
        #expect(info(open: false, age: 9 * 3600).bootstrapEvent(now: 1_000_000) == nil)
        var short = SessionStore.Limits()
        short.doneLifetime = 15 * 60
        #expect(info(open: false, age: 20 * 60).bootstrapEvent(now: 1_000_000, limits: short) == nil)
    }

    @Test("Archivierte, uralte und aus der Zukunft datierte Sitzungen werden nicht aufgenommen")
    func skipped() {
        #expect(info(open: true, age: 60, archived: true).bootstrapEvent(now: 1_000_000) == nil)
        #expect(info(open: true, age: 13 * 3600).bootstrapEvent(now: 1_000_000) == nil)
        #expect(info(open: true, age: -3600).bootstrapEvent(now: 1_000_000) == nil)
    }

    @Test("Meldet sich die Sitzung danach über die Hooks, gilt wieder der genaue Zustand")
    func hooksTakeOver() {
        var store = SessionStore()
        store.apply(info(open: true, age: 95 * 60).bootstrapEvent(now: 1_000_000)!)
        #expect(store.sessions["local_abc-1"]?.status == .needsDecision)
        // Der Nutzer beantwortet die Frage, das Werkzeug läuft weiter.
        store.apply(HookEvent(name: "PostToolUse", session: "echt", host: "local_abc-1", tool: "AskUserQuestion", timestamp: 1_000_010))
        #expect(store.sessions["local_abc-1"]?.status == .working)
        store.apply(HookEvent(name: "Stop", session: "echt", host: "local_abc-1", timestamp: 1_000_020))
        #expect(store.sessions["local_abc-1"]?.status == .done)
        #expect(store.sessions.count == 1)
    }
}
