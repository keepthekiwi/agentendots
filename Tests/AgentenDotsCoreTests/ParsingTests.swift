import Foundation
import Testing
@testable import AgentenDotsCore

private let goodLine = #"{"v":1,"ts":1766230000.25,"e":"PreToolUse","s":"0f6a2c1e-4444-4222-8333-444455556666","h":"local_0f6a2c1e-3333-4222-8333-444455556666","t":"Bash","n":"","a":"","r":"","q":false,"b":0}"#

/// Kleiner Zufallsgenerator mit festem Startwert, damit jeder Lauf dieselben Fälle prüft.
struct SeededRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
}

@Suite("Zeilen lesen", .german)
struct ParsingTests {
    @Test("Eine gültige Zeile")
    func valid() throws {
        let e = try #require(EventParser.parse(line: Data(goodLine.utf8)))
        #expect(e.name == "PreToolUse")
        #expect(e.session == "0f6a2c1e-4444-4222-8333-444455556666")
        #expect(e.host == "local_0f6a2c1e-3333-4222-8333-444455556666")
        #expect(e.tool == "Bash")
        #expect(e.hasAsk == false)
        #expect(e.timestamp == 1766230000.25)
    }

    @Test("Kaputte und feindliche Zeilen werden verworfen", arguments: [
        "",
        "kein json",
        "[1,2,3]",
        "null",
        #"{"v":2,"ts":1,"e":"Stop","s":"a"}"#,
        #"{"v":1,"ts":1,"e":"Stop"}"#,
        #"{"v":1,"ts":1,"e":"Stop","s":"../../etc/passwd"}"#,
        #"{"v":1,"ts":1,"e":"Stop","s":"a b"}"#,
        #"{"v":1,"ts":1,"e":"Stop; rm -rf ~","s":"a"}"#,
        #"{"v":1,"ts":"jetzt","e":"Stop","s":"a"}"#,
        #"{"v":1,"ts":-5,"e":"Stop","s":"a"}"#,
        #"{"v":1,"ts":1e300,"e":"Stop","s":"a"}"#,
        #"{"v":1,"ts":1,"e":"","s":"a"}"#,
        #"{"v":1,"ts":1,"e":"Stop","s":""}"#,
        #"{"v":"1","ts":1,"e":"Stop","s":"a"}"#,
        #"{"v":1,"ts":1,"e":["Stop"],"s":"a"}"#,
        String(repeating: "[", count: 3000),
    ])
    func rejected(line: String) {
        #expect(EventParser.parse(line: Data(line.utf8)) == nil)
    }

    @Test("Überlange Zeile wird verworfen")
    func tooLong() {
        let long = #"{"v":1,"ts":1,"e":"Stop","s":"a","t":""# + String(repeating: "x", count: 5000) + #""}"#
        #expect(EventParser.parse(line: Data(long.utf8)) == nil)
    }

    @Test("Ungültige Desktop-ID wird ignoriert, das Ereignis bleibt nutzbar")
    func invalidHost() throws {
        for bad in ["local_../x", "remote_abc", "local_", "local_a_b", "local_" + String(repeating: "a", count: 65), "local_a?x=1"] {
            let line = #"{"v":1,"ts":1,"e":"Stop","s":"a","h":"\#(bad)"}"#
            let e = try #require(EventParser.parse(line: Data(line.utf8)))
            #expect(e.host == nil)
        }
    }

    @Test("Falsche Feldtypen werden auf harmlose Werte gesetzt")
    func wrongTypes() throws {
        let line = #"{"v":1,"ts":1,"e":"Stop","s":"a","t":5,"q":"ja","b":"viele","n":null,"a":{}}"#
        let e = try #require(EventParser.parse(line: Data(line.utf8)))
        #expect(e.tool == "" && e.hasAsk == false && e.backgroundTasks == 0 && e.notification == "" && e.agent == "")
    }

    @Test("Steuerzeichen und Umlaute im Werkzeugnamen werden entfernt, Länge begrenzt")
    func sanitizedTool() throws {
        let line = #"{"v":1,"ts":1,"e":"PreToolUse","s":"a","t":"Ba\u0007sh\u001b[31mä\#(String(repeating: "y", count: 200))"}"#
        let e = try #require(EventParser.parse(line: Data(line.utf8)))
        #expect(e.tool.hasPrefix("Bash[31m"))
        #expect(e.tool.utf8.count == 80)
    }

    @Test("Modell und Reasoning-Stufe der Sitzung aus der Ereigniszeile")
    func sessionModelAndEffort() throws {
        let e = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a","c":5,"m":"claude-opus-5-5","ef":"medium"}"#.utf8)))
        #expect(e.model == "claude-opus-5-5")
        #expect(e.effort == "medium")
        #expect(e.contextTokens == 5)
        let without = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a"}"#.utf8)))
        #expect(without.model.isEmpty && without.effort.isEmpty)
        let wrong = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a","m":42,"ef":["high"]}"#.utf8)))
        #expect(wrong.model.isEmpty && wrong.effort.isEmpty)
        // Aus den rohen Angaben wird der Text der Zeile, wie bei den Sitzungen der Claude-App.
        #expect(SessionDetails.fromTranscript(model: "claude-opus-5-5", effort: "medium")?.label(showModel: true, showEffort: true) == "Opus 5.5 · Mittel")
        #expect(SessionDetails.fromTranscript(model: "claude-opus-5-5", effort: "")?.label(showModel: true, showEffort: true) == "Opus 5.5")
        #expect(SessionDetails.fromTranscript(model: "claude-opus-5-5", effort: "medium")?.label(showModel: false, showEffort: true) == "Mittel")
        #expect(SessionDetails.fromTranscript(model: "", effort: "") == nil)
        #expect(SessionDetails.fromTranscript(model: "", effort: "seltsam") == nil)
    }

    @Test("Füllstand des Kontextfensters: nur plausible Zahlen werden übernommen")
    func contextTokens() throws {
        func parse(_ c: String) throws -> HookEvent {
            try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a","c":\#(c)}"#.utf8)))
        }
        #expect(try parse("748688").contextTokens == 748_688)
        #expect(try parse("\"viel\"").contextTokens == nil)
        #expect(try parse("-5").contextTokens == nil)
        #expect(try parse("1e30").contextTokens == nil)
        #expect(try parse("true").contextTokens == nil)
        #expect(try parse("null").contextTokens == nil)
        let without = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"Stop","s":"a"}"#.utf8)))
        #expect(without.contextTokens == nil)
    }

    @Test("Füllstand als Anteil: 100 % entsprechen einer Million Token, nie mehr als 100 %")
    func contextFraction() {
        #expect(ContextWindow.fraction(tokens: nil) == nil)
        #expect(ContextWindow.fraction(tokens: -1) == nil)
        #expect(ContextWindow.fraction(tokens: 0) == 0)
        #expect(ContextWindow.fraction(tokens: 250_000) == 0.25)
        #expect(ContextWindow.fraction(tokens: 1_000_000) == 1)
        #expect(ContextWindow.fraction(tokens: 5_000_000) == 1)
    }

    @Test("Farbe des Balkens: blau, ab 80 % orange, ab 90 % rot")
    func contextLevels() {
        #expect(ContextWindow.level(fraction: 0) == .normal)
        #expect(ContextWindow.level(fraction: 0.79) == .normal)
        #expect(ContextWindow.level(fraction: 0.8) == .high)
        #expect(ContextWindow.level(fraction: 0.89) == .high)
        #expect(ContextWindow.level(fraction: 0.9) == .critical)
        #expect(ContextWindow.level(fraction: 1) == .critical)
    }

    @Test("Vorschlag close: nur für fertige Sitzungen nach 15 Minuten Ruhe, nicht bei offener ready-Blase")
    func closeSuggestion() {
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 14 * 60, ready: false) == false)
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 15 * 60, ready: false) == true)
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 3600, ready: true) == false)
        #expect(CloseSuggestion.applies(status: .working, lastEvent: 0, now: 3600, ready: false) == false)
        #expect(CloseSuggestion.applies(status: .needsDecision, lastEvent: 0, now: 3600, ready: false) == false)
        // Die Wartezeit ist einstellbar, null heißt nie.
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 6 * 60, ready: false, idle: 5 * 60) == true)
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 30 * 60, ready: false, idle: 3600) == false)
        #expect(CloseSuggestion.applies(status: .done, lastEvent: 0, now: 99_999, ready: false, idle: 0) == false)
    }

    @Test("Zerstörte Eingaben: kein Absturz, nur gültige Ergebnisse")
    func fuzz() {
        let base = Array(goodLine.utf8)
        var store = SessionStore()
        var rng = SeededRandom(state: 20261220)
        var accepted = 0

        func check(_ bytes: [UInt8]) {
            guard let e = EventParser.parse(line: Data(bytes)) else { return }
            accepted += 1
            #expect(Validation.isIdentifier(e.name, maxLength: 40))
            #expect(Validation.isIdentifier(e.session, maxLength: 80))
            if let h = e.host { #expect(Validation.isHostSession(h)) }
            #expect(e.tool.utf8.count <= 80)
            #expect(e.timestamp.isFinite && e.timestamp > 0)
            store.apply(e)
            #expect(store.sessions.count <= store.limits.maxSessions)
        }

        // An jeder Stelle abschneiden.
        for cut in 0...base.count { check(Array(base[0..<cut])) }
        // Zufällig Bytes kippen, einfügen und löschen.
        for _ in 0..<4000 {
            var bytes = base
            let edits = 1 + Int(rng.next() % 4)
            for _ in 0..<edits {
                let pos = Int(rng.next() % UInt64(max(bytes.count, 1)))
                switch rng.next() % 3 {
                case 0: if !bytes.isEmpty { bytes[pos] = UInt8(truncatingIfNeeded: rng.next()) }
                case 1: bytes.insert(UInt8(truncatingIfNeeded: rng.next()), at: min(pos, bytes.count))
                default: if !bytes.isEmpty { bytes.remove(at: pos) }
                }
            }
            check(bytes)
        }
        // Die unveränderte Zeile muss weiterhin akzeptiert werden.
        check(base)
        #expect(accepted >= 1)
    }
}

@Suite("Zeilenpuffer", .german)
struct LineBufferTests {
    @Test("Zeilen über Blockgrenzen hinweg")
    func acrossChunks() {
        var b = LineBuffer()
        #expect(b.append(Data("abc".utf8)).isEmpty)
        #expect(b.append(Data("def\nghi\n\njk".utf8)) == [Data("abcdef".utf8), Data("ghi".utf8)])
        #expect(b.append(Data("l\n".utf8)) == [Data("jkl".utf8)])
    }

    @Test("Überlange Zeile wird verworfen, die nächste gelesen")
    func overlong() {
        var b = LineBuffer(maxLine: 8)
        #expect(b.append(Data("0123456789".utf8)).isEmpty)
        #expect(b.append(Data("abcdefghij".utf8)).isEmpty)
        #expect(b.append(Data("\nok\n".utf8)) == [Data("ok".utf8)])
        #expect(b.append(Data("123456789\nfein\n".utf8)) == [Data("fein".utf8)])
    }

    @Test("Viele Daten ohne Zeilenende belegen keinen Speicher")
    func unbounded() {
        var b = LineBuffer(maxLine: 16)
        for _ in 0..<1000 { #expect(b.append(Data(repeating: 0x41, count: 4096)).isEmpty) }
        #expect(b.append(Data("\nx\n".utf8)) == [Data("x".utf8)])
    }
}

@Suite("Link und Titel", .german)
struct HelperTests {
    @Test("Link nur für gültige Sitzungs-IDs")
    func deepLink() {
        #expect(DeepLink.sessionURL(host: "local_0f6a2c1e-3333-4222-8333-444455556666")?.absoluteString
            == "claude://claude.ai/epitaxy/local_0f6a2c1e-3333-4222-8333-444455556666")
        for bad in ["", "local_", "abc", "local_a/../b", "local_a?b", "local_a#b", "local_a b", "https://example.com", "local_a%2F"] {
            #expect(DeepLink.sessionURL(host: bad) == nil)
        }
    }

    @Test("Links für neuen Chat und neue Code-Sitzung")
    func newLinks() throws {
        #expect(DeepLink.newChatURL?.absoluteString == "claude://claude.ai/new?surface=chat")
        #expect(DeepLink.newCodeURL()?.absoluteString == "claude://code/new")
        // Der Auftrag kommt unverändert an, auch mit Umlauten, Zeilenumbrüchen und Sonderzeichen.
        let prompt = "Prüfe ~/.cache & Co.\nGröße je Posten? 100 % = alles; a+b #1"
        let url = try #require(DeepLink.newCodeURL(prompt: prompt))
        #expect(url.scheme == "claude" && url.host == "code" && url.path == "/new")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.count == 1 && items[0].name == "q" && items[0].value == prompt)
        #expect(!url.absoluteString.contains(" ") && !url.absoluteString.contains("\n"))
        // Überlange Aufträge werden gekürzt.
        let long = try #require(DeepLink.newCodeURL(prompt: String(repeating: "x", count: 50_000)))
        #expect(URLComponents(url: long, resolvingAgainstBaseURL: false)?.queryItems?.first?.value?.count == 4000)
    }

    @Test("Titel aus der Sitzungsdatei")
    func title() {
        #expect(TitleParser.title(fromSessionFile: Data(#"{"title":"Website-Relaunch","x":{"title":"innen"}}"#.utf8)) == "Website-Relaunch")
        #expect(TitleParser.title(fromSessionFile: Data(#"{"x":{"title":"innen"}}"#.utf8)) == nil)
        #expect(TitleParser.title(fromSessionFile: Data(#"["title"]"#.utf8)) == nil)
        #expect(TitleParser.title(fromSessionFile: Data(#"{"title":42}"#.utf8)) == nil)
        #expect(TitleParser.title(fromSessionFile: Data(#"{"title":"  "}"#.utf8)) == nil)
        #expect(TitleParser.title(fromSessionFile: Data("kaputt".utf8)) == nil)
    }

    @Test("Modell und Reasoning-Stufe aus der Sitzungsdatei")
    func sessionDetails() throws {
        let d = try #require(SessionDetails.parse(Data(#"{"title":"Quiz","model":"claude-fable-5-2","effort":"high"}"#.utf8)))
        #expect(d == SessionDetails(title: "Quiz", model: "Fable 5.2", effort: "Hoch"))
        #expect(d.label(showModel: true, showEffort: true) == "Fable 5.2 · Hoch")
        #expect(d.label(showModel: true, showEffort: false) == "Fable 5.2")
        #expect(d.label(showModel: false, showEffort: true) == "Hoch")
        #expect(d.label(showModel: false, showEffort: false) == nil)
        #expect(SessionDetails.modelLabel("claude-opus-5-5") == "Opus 5.5")
        #expect(SessionDetails.modelLabel("claude-haiku-5-5-20261001") == "Haiku 5.5")
        #expect(SessionDetails.modelLabel("opus") == "Opus")
        #expect(SessionDetails.modelLabel("") == nil)
        #expect(SessionDetails.modelLabel("42-seltsam\u{1b}[31m-modell-mit-sehr-langem-namen")?.count == 18)
        // Modelle anderer Anbieter, wie sie in T3 Code und in der ChatGPT-App heißen.
        #expect(SessionDetails.modelLabel("gpt-6.3-astra") == "GPT 6.3 Astra")
        #expect(SessionDetails.modelLabel("deepseek/deepseek-v4.1-flash-1214") == "DeepSeek V4.1 Flash")
        #expect(SessionDetails.modelLabel("google/gemini-helium") == "Gemini Helium")
        #expect(SessionDetails.modelLabel("mistralai/mistral-5-flash") == "Mistral 5 Flash")
        #expect(SessionDetails.modelLabel("meta/muse-ember-1.1") == "Muse Ember 1.1")
        #expect(SessionDetails.modelLabel("qwen/qwen4-max") == "Qwen4 Max")
        #expect(SessionDetails.modelLabel("moonshotai/kimi-k3.1-pro") == "Kimi K3.1 Pro")
        #expect(SessionDetails.modelLabel("claude-fable-5-2") == "Fable 5.2")
        #expect(SessionDetails.modelLabel("/") == "/")
        #expect((SessionDetails.modelLabel("ein-sehr-langer-name-mit-vielen-teilen-und-noch-mehr")?.count ?? 99) <= 24)
        #expect(SessionDetails.effortLabel("minimal") == "Minimal")
        #expect(SessionDetails.effortLabel("xhigh") == "Sehr hoch")
        #expect(SessionDetails.effortLabel("MEDIUM") == "Mittel")
        #expect(SessionDetails.effortLabel("; rm -rf") == nil)
        let odd = try #require(SessionDetails.parse(Data(#"{"model":7,"effort":["high"]}"#.utf8)))
        #expect(odd == SessionDetails())
        #expect(SessionDetails.parse(Data("kaputt".utf8)) == nil)
    }

    @Test("Titel werden bereinigt und gekürzt")
    func cleanTitle() {
        #expect(TitleParser.clean("Zeile 1\nZeile 2\t\u{1b}[31mrot") == "Zeile 1 Zeile 2 [31mrot")
        #expect(TitleParser.clean("a\u{202E}b") == "a b")
        #expect(TitleParser.clean(String(repeating: "ä", count: 300))?.count == 80)
        #expect(TitleParser.clean("\n\n") == nil)
    }
}
