import Foundation
import Testing
@testable import AgentenDotsCore

func ev(
    _ name: String, _ t: Double, host: String? = "local_a", session: String = "s1", tool: String = "",
    note: String = "", agent: String = "", reason: String = "", ask: Bool = false, bg: Int = 0
) -> HookEvent {
    HookEvent(name: name, session: session, host: host, tool: tool, notification: note, agent: agent,
              reason: reason, hasAsk: ask, backgroundTasks: bg, timestamp: t)
}

@Suite("Zustand je Sitzung", .german)
struct StateMachineTests {
    @Test("Ein Punkt erscheint erst bei echter Aktivität, nicht beim Öffnen")
    func appearsOnActivity() {
        var store = SessionStore()
        #expect(store.apply(ev("SessionStart", 1)) == false)
        #expect(store.sessions.isEmpty)
        #expect(store.apply(ev("UserPromptSubmit", 2)) == true)
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Freigabe: orange bis genau dieses Werkzeug weiterläuft")
    func permissionFlow() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("PreToolUse", 2, tool: "Bash"))
        #expect(store.apply(ev("PermissionRequest", 3, tool: "Bash")) == true)
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        // Ein paralleles anderes Werkzeug löst die Wartestellung nicht auf.
        #expect(store.apply(ev("PostToolUse", 4, tool: "Read")) == false)
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        // Ein weiterer Werkzeugstart ebenfalls nicht.
        store.apply(ev("PreToolUse", 5, tool: "Grep"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        #expect(store.apply(ev("PostToolUse", 6, tool: "Bash")) == true)
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Abgelehnte Freigabe führt zurück zu grün")
    func permissionDenied() {
        var store = SessionStore()
        store.apply(ev("PermissionRequest", 1, tool: "Bash"))
        store.apply(ev("PermissionDenied", 2, tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Rückfrage mit Auswahl: orange, danach grün")
    func questionTool() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("PreToolUse", 2, tool: "AskUserQuestion"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("PostToolUse", 3, tool: "AskUserQuestion"))
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Zugende ohne Frage: gelb")
    func stopIsDone() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("PostToolUse", 2, tool: "Bash"))
        #expect(store.apply(ev("Stop", 3)) == true)
        #expect(store.sessions["local_a"]?.status == .done)
    }

    @Test("Zugende mit Rückfrage: orange, bis eine neue Eingabe kommt")
    func stopWithAsk() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("PreToolUse", 2, tool: "mcp__ccd_turn__wrap_up", ask: true))
        store.apply(ev("PostToolUse", 3, tool: "mcp__ccd_turn__wrap_up"))
        store.apply(ev("Stop", 4))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        // Ein Hintergrund-Agent, der noch nachläuft, hebt die Frage nicht auf.
        store.apply(ev("PostToolUse", 5, tool: "Bash", agent: "sub1"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("UserPromptSubmit", 6))
        #expect(store.sessions["local_a"]?.status == .working)
        // Der nächste Zug ohne Frage endet wieder gelb.
        store.apply(ev("PreToolUse", 7, tool: "mcp__ccd_turn__wrap_up", ask: false))
        store.apply(ev("Stop", 8))
        #expect(store.sessions["local_a"]?.status == .done)
    }

    @Test("Zugende mit laufenden Hintergrundaufgaben bleibt grün und verfällt nach 10 Minuten")
    func stopWithBackgroundTasks() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 0))
        store.apply(ev("Stop", 10, bg: 2))
        #expect(store.sessions["local_a"]?.status == .working)
        #expect(store.tick(now: 10 + 9 * 60) == false)
        #expect(store.tick(now: 10 + 11 * 60) == true)
        #expect(store.sessions["local_a"]?.status == .done)
    }

    @Test("Arbeitet ohne Lebenszeichen gilt nach 30 Minuten als fertig, fertige Punkte verschwinden nach 8 Stunden")
    func timeouts() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 0))
        #expect(store.tick(now: 29 * 60) == false)
        #expect(store.tick(now: 31 * 60) == true)
        #expect(store.sessions["local_a"]?.status == .done)
        #expect(store.tick(now: 31 * 60 + 7 * 3600) == false)
        #expect(store.tick(now: 31 * 60 + 8 * 3600 + 1) == true)
        #expect(store.sessions.isEmpty)
    }

    @Test("Die Frist für fertige Punkte ist einstellbar, markierte Sitzungen mit offener Blase bleiben")
    func doneLifetimeConfigurable() {
        var store = SessionStore()
        store.limits.doneLifetime = 15 * 60
        store.apply(ev("Stop", 0, host: "local_a"))
        store.apply(ev("Stop", 0, host: "local_b"))
        store.apply(ev("PermissionRequest", 0, host: "local_c", tool: "Bash"))
        #expect(store.tick(now: 14 * 60) == false)
        #expect(store.tick(now: 16 * 60, keep: ["local_b"]) == true)
        #expect(store.sessions["local_a"] == nil)
        // Markiert und noch nicht angeklickt: bleibt. Wartet auf den Nutzer: bleibt ebenfalls.
        #expect(store.sessions["local_b"]?.status == .done)
        #expect(store.sessions["local_c"]?.status == .needsDecision)
        #expect(store.tick(now: 17 * 60) == true)
        #expect(store.sessions["local_b"] == nil)
    }

    @Test("Abbruch per Esc: gelb. Abbruch durch Fehler: orange")
    func interruptAndFailure() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("Interrupt", 2))
        #expect(store.sessions["local_a"]?.status == .done)
        store.apply(ev("UserPromptSubmit", 3))
        store.apply(ev("StopFailure", 4))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
    }

    @Test("Sitzungsende entfernt den Punkt, /clear nicht")
    func sessionEnd() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        #expect(store.apply(ev("SessionEnd", 2, reason: "clear")) == false)
        #expect(store.sessions.count == 1)
        #expect(store.apply(ev("SessionEnd", 3, reason: "other")) == true)
        #expect(store.sessions.isEmpty)
    }

    @Test("Eine Desktop-Sitzung bleibt ein Punkt, auch wenn die innere Sitzungs-ID wechselt")
    func keyedByHost() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1, session: "s1"))
        store.apply(ev("UserPromptSubmit", 2, session: "s2"))
        #expect(store.sessions.count == 1)
        store.apply(ev("UserPromptSubmit", 3, host: nil, session: "s3"))
        #expect(store.sessions["cli_s3"] != nil)
        #expect(store.sessions.count == 2)
    }

    @Test("Verspätete Aktivitätsmeldung überschreibt ein Zugende nicht")
    func outOfOrder() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("Stop", 10.002))
        #expect(store.apply(ev("PostToolUse", 10.001, tool: "Bash")) == false)
        #expect(store.sessions["local_a"]?.status == .done)
    }

    @Test("Überholte Abschlussmeldung löst ihre Freigabe trotzdem auf, eine ältere nicht")
    func overtakenResult() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(ev("PermissionRequest", 5, tool: "Bash"))
        store.apply(ev("PreToolUse", 9.4, tool: "Read"))
        #expect(store.apply(ev("PostToolUse", 4, tool: "Bash")) == false)
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        #expect(store.apply(ev("PostToolUse", 9, tool: "Bash")) == true)
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Verspätetes Zugende beendet den schon begonnenen nächsten Zug nicht")
    func lateStop() {
        for end in ["Stop", "StopFailure", "Interrupt"] {
            var store = SessionStore()
            store.apply(ev("UserPromptSubmit", 1))
            store.apply(ev("UserPromptSubmit", 10.1))
            #expect(store.apply(ev(end, 10)) == false)
            #expect(store.sessions["local_a"]?.status == .working)
        }
    }

    @Test("Endet ein zweites Claude mit derselben Kennung der App, bleibt der Punkt der Sitzung stehen")
    func foreignEnd() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1, session: "s1"))
        store.apply(ev("PermissionRequest", 1.5, session: "s1", tool: "Bash"))
        // Auch mehrere nacheinander, mit eigenen Zügen und während die Sitzung auf eine Freigabe wartet.
        for (i, child) in ["s2", "s3"].enumerated() {
            let t = 2 + Double(i) / 2
            store.apply(ev("UserPromptSubmit", t, session: child))
            store.apply(ev("Stop", t + 0.1, session: child))
            #expect(store.apply(ev("SessionEnd", t + 0.2, session: child, reason: "other")) == false)
            #expect(store.sessions["local_a"] != nil)
        }
        #expect(store.apply(ev("SessionEnd", 4, session: "s1", reason: "other")) == true)
        #expect(store.sessions.isEmpty)
        // Aus dem Startabgleich, nach /clear und nach einem neuen Zug unter anderer Kennung zählt das Ende.
        store.apply(ev("Stop", 5, session: DesktopSessionInfo.bootstrapSession))
        #expect(store.apply(ev("SessionEnd", 6, session: "s3", reason: "other")) == true)
        store.apply(ev("Stop", 7, session: "s1"))
        store.apply(ev("SessionEnd", 8, session: "s1", reason: "clear"))
        #expect(store.apply(ev("SessionEnd", 9, session: "s2", reason: "other")) == true)
        store.apply(ev("Stop", 10, session: "s1"))
        store.apply(ev("UserPromptSubmit", 11, session: "s2"))
        #expect(store.apply(ev("SessionEnd", 12, session: "s2", reason: "other")) == true)
    }

    @Test("Verspätete Eingabe löscht die jüngere Freigabe ihres eigenen Zugs nicht")
    func latePrompt() {
        var store = SessionStore()
        store.apply(ev("Stop", 1))
        store.apply(ev("PermissionRequest", 11, tool: "Bash"))
        store.apply(ev("UserPromptSubmit", 10))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("UserPromptSubmit", 12))
        #expect(store.sessions["local_a"]?.status == .working)
        // Ebenso wenig überdeckt sie das schon gemeldete Ende dieses Zugs.
        store.apply(ev("StopFailure", 21))
        store.apply(ev("UserPromptSubmit", 20))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
    }

    @Test("Hinweise: Leerlauf erzeugt keinen Punkt, Freigabe-Hinweis schon")
    func notifications() {
        var store = SessionStore()
        #expect(store.apply(ev("Notification", 1, note: "idle_prompt")) == false)
        #expect(store.sessions.isEmpty)
        store.apply(ev("Notification", 2, note: "permission_prompt"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("PostToolUse", 3, tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .working)
        store.apply(ev("Notification", 4, note: "idle_prompt"))
        #expect(store.sessions["local_a"]?.status == .done)
        #expect(store.apply(ev("Notification", 5, note: "auth_success")) == false)
    }

    @Test("Höchstens 24 Punkte, fertige fallen zuerst weg")
    func cap() {
        var store = SessionStore()
        for i in 0..<30 {
            store.apply(ev("UserPromptSubmit", Double(i), host: "local_h\(i)"))
            if i < 5 { store.apply(ev("Stop", Double(i) + 0.5, host: "local_h\(i)")) }
        }
        #expect(store.sessions.count == 24)
        #expect(store.sessions.values.filter { $0.status == .done }.isEmpty)
        #expect(store.sessions["local_h29"] != nil)
    }

    @Test("Reihenfolge nach erstem Auftreten")
    func ordering() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 5, host: "local_b"))
        store.apply(ev("UserPromptSubmit", 3, host: "local_a"))
        store.apply(ev("UserPromptSubmit", 9, host: "local_c"))
        #expect(store.ordered.map(\.id) == ["local_a", "local_b", "local_c"])
    }

    @Test("Füllstand des Kontextfensters: der jüngste Wert gilt, fehlende und verspätete Werte ändern nichts")
    func contextTokens() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        #expect(store.sessions["local_a"]?.contextTokens == nil)
        var e = ev("PostToolUse", 2, tool: "Bash")
        e.contextTokens = 100_000
        store.apply(e)
        #expect(store.sessions["local_a"]?.contextTokens == 100_000)
        store.apply(ev("PreToolUse", 3, tool: "Read"))
        #expect(store.sessions["local_a"]?.contextTokens == 100_000)
        var stop = ev("Stop", 5)
        stop.contextTokens = 180_000
        store.apply(stop)
        #expect(store.sessions["local_a"]?.contextTokens == 180_000)
        // Ein verspätet eintreffender älterer Wert überschreibt den neueren nicht.
        var late = ev("PostToolUse", 4, tool: "Bash")
        late.contextTokens = 120_000
        store.apply(late)
        #expect(store.sessions["local_a"]?.contextTokens == 180_000)
    }

    @Test("Modell und Reasoning-Stufe der Sitzung: der jüngste Stand gilt, Fehlendes und Subagenten ändern nichts")
    func modelAndEffort() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        #expect(store.sessions["local_a"]?.model == "")
        var e = ev("PostToolUse", 2, tool: "Bash")
        e.model = "claude-opus-5-5"
        e.effort = "medium"
        store.apply(e)
        #expect(store.sessions["local_a"]?.model == "claude-opus-5-5")
        #expect(store.sessions["local_a"]?.effort == "medium")
        // Ein Ereignis ohne Angaben lässt die bekannten stehen.
        store.apply(ev("PreToolUse", 3, tool: "Read"))
        #expect(store.sessions["local_a"]?.model == "claude-opus-5-5")
        // Das Modell eines Subagenten gehört nicht zur Sitzung.
        var sub = ev("PostToolUse", 4, tool: "Read", agent: "sub1")
        sub.model = "claude-haiku-5-5"
        sub.effort = "low"
        store.apply(sub)
        #expect(store.sessions["local_a"]?.model == "claude-opus-5-5")
        #expect(store.sessions["local_a"]?.effort == "medium")
        // Wechsel mitten in der Sitzung.
        var stop = ev("Stop", 6)
        stop.model = "claude-fable-5-2"
        stop.effort = "high"
        store.apply(stop)
        #expect(store.sessions["local_a"]?.model == "claude-fable-5-2")
        #expect(store.sessions["local_a"]?.effort == "high")
        // Ein verspätet eintreffender älterer Stand überschreibt den neueren nicht.
        var late = ev("PostToolUse", 5, tool: "Bash")
        late.model = "claude-opus-5-5"
        store.apply(late)
        #expect(store.sessions["local_a"]?.model == "claude-fable-5-2")
    }

    @Test("Unbekannte Ereignisse ändern nichts")
    func unknownEvents() {
        var store = SessionStore()
        #expect(store.apply(ev("PreCompact", 1)) == false)
        #expect(store.apply(ev("Whatever", 2)) == false)
        #expect(store.apply(ev("Stop", 3, agent: "sub")) == false)
        #expect(store.sessions.isEmpty)
    }

    @Test("Zusammenfassung und Texte")
    func summary() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1, host: "local_a"))
        store.apply(ev("UserPromptSubmit", 2, host: "local_b"))
        store.apply(ev("UserPromptSubmit", 3, host: "local_c"))
        store.apply(ev("PermissionRequest", 4, host: "local_d", tool: "Bash"))
        store.apply(ev("Stop", 5, host: "local_e"))
        let s = StatusSummary(store.ordered)
        #expect(s.working == 3 && s.waiting == 1 && s.done == 1 && s.total == 5)
        #expect(s.headline == "1 wartet auf dich")
        #expect(s.detail == "3 arbeiten · 1 fertig")
        #expect(StatusSummary([]).headline == "Keine aktiven Agenten")
        #expect(StatusSummary.label(for: .needsDecision) == "wartet auf dich")
    }

    @Test("Punkte links und rechts der Kamera")
    func islandSplit() {
        #expect(IslandLayout.split(count: 5) == (3, 2))
        #expect(IslandLayout.split(count: 1) == (1, 0))
        #expect(IslandLayout.split(count: 0) == (0, 0))
        #expect(IslandLayout.split(count: -3) == (0, 0))
    }
}
