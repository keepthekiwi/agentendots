import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Subagenten", .german)
struct SubagentTests {
    func sub(_ name: String, _ t: Double, agent: String, type: String = "", tool: String = "") -> HookEvent {
        var e = HookEvent(name: name, session: "s1", host: "local_a", tool: tool, agent: agent, timestamp: t)
        e.agentType = type
        return e
    }

    @Test("Start und Ende: Anzahl und Reihenfolge stimmen, die Anzeige meldet eine Änderung")
    func startStop() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        #expect(store.apply(sub("SubagentStart", 2, agent: "x1", type: "general-purpose")) == true)
        #expect(store.apply(sub("SubagentStart", 3, agent: "x2", type: "Explore")) == true)
        #expect(store.sessions["local_a"]?.activeSubagents.map(\.type) == ["general-purpose", "Explore"])
        #expect(store.apply(sub("SubagentStop", 4, agent: "x1")) == true)
        #expect(store.sessions["local_a"]?.activeSubagents.map(\.id) == ["x2"])
        #expect(store.apply(sub("SubagentStop", 5, agent: "gibtesnicht")) == false)
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Werkzeuge eines Subagenten halten ihn am Leben, eine Freigabe-Anfrage macht ihn orange")
    func toolsAndPermission() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        // Ohne gemeldeten Start: Der Subagent wird beim ersten Werkzeug bekannt.
        store.apply(sub("PreToolUse", 2, agent: "x1", type: "general-purpose", tool: "Bash"))
        #expect(store.sessions["local_a"]?.activeSubagents.count == 1)
        store.apply(sub("PermissionRequest", 3, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.activeSubagents.first?.status == .needsDecision)
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(sub("PostToolUse", 4, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.activeSubagents.first?.status == .working)
        #expect(store.sessions["local_a"]?.activeSubagents.first?.type == "general-purpose")
    }

    @Test("Ein startender Subagent macht eine fertige Sitzung wieder gelb, eine wartende bleibt orange")
    func sessionStatus() {
        var store = SessionStore()
        store.apply(ev("Stop", 1))
        store.apply(sub("SubagentStart", 2, agent: "x1"))
        #expect(store.sessions["local_a"]?.status == .working)
        store.apply(ev("PermissionRequest", 3, tool: "Bash"))
        store.apply(sub("SubagentStart", 4, agent: "x2"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
    }

    @Test("Subagenten ohne Lebenszeichen verschwinden nach 30 Minuten, die Menge ist begrenzt")
    func timeoutAndCap() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 0))
        store.apply(sub("SubagentStart", 0, agent: "alt"))
        store.apply(sub("SubagentStart", 1500, agent: "neu"))
        #expect(store.tick(now: 1900) == true)
        #expect(store.sessions["local_a"]?.activeSubagents.map(\.id) == ["neu"])
        for i in 0..<50 { store.apply(sub("SubagentStart", 1600, agent: "viele\(i)")) }
        #expect(store.sessions["local_a"]?.activeSubagents.count == SessionStore.maxSubagents)
    }

    @Test("Namen: gemeldete Art, gleiche Arten durchnummeriert, Unbekannte heißen Subagent")
    func names() {
        func a(_ id: String, _ type: String, _ t: Double) -> Subagent {
            Subagent(id: id, type: type, status: .working, started: t, lastEvent: t)
        }
        #expect(SubagentNames.names(for: [a("1", "general-purpose", 1), a("2", "Explore", 2), a("3", "general-purpose", 3), a("4", "", 4)])
            == ["general-purpose", "Explore", "general-purpose 2", "Subagent"])
        #expect(SubagentNames.names(for: []) == [])
    }

    @Test("Beschreibung, Modell, Reasoning und Kontext gehören zum Subagenten, nicht zur Sitzung")
    func details() throws {
        var store = SessionStore()
        store.apply(HookEvent(name: "PostToolUse", session: "s1", host: "local_a", tool: "Bash", contextTokens: 300_000, timestamp: 1))
        let line = #"{"v":1,"ts":2,"e":"PostToolUse","s":"s1","h":"local_a","t":"Read","a":"x1","at":"Explore","ad":"Fakten sammeln","am":"claude-opus-5-5","ae":"medium","c":201500}"#
        let e = try #require(EventParser.parse(line: Data(line.utf8)))
        #expect(store.apply(e) == true)
        let agent = try #require(store.sessions["local_a"]?.activeSubagents.first)
        #expect(agent.name == "Fakten sammeln" && agent.model == "claude-opus-5-5" && agent.effort == "medium" && agent.contextTokens == 201_500)
        // Die Sitzung behält ihren eigenen Füllstand.
        #expect(store.sessions["local_a"]?.contextTokens == 300_000)
        #expect(SubagentNames.names(for: [agent]) == ["Fakten sammeln"])
        #expect(SubagentNames.detail(for: agent) == "Explore · Opus 5.5 · Mittel")
        // Ein späteres Ereignis ohne Angaben löscht nichts.
        store.apply(sub("PreToolUse", 3, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.activeSubagents.first?.model == "claude-opus-5-5")
        // Umlaute bleiben erhalten, Steuerzeichen und Zeilenumbrüche nicht, zu lange Texte werden gekürzt.
        let odd = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":4,"e":"PreToolUse","s":"s1","a":"x2","ad":"Übungs\u0007formate\nprüfen \#(String(repeating: "x", count: 90))"}"#.utf8)))
        #expect(odd.agentName.hasPrefix("Übungs formate prüfen x") && odd.agentName.count == 60)
        // Ohne Beschreibung ist die Art der Name und steht nicht noch einmal daneben.
        let plain = Subagent(id: "y", type: "Explore", status: .working, started: 1, lastEvent: 1)
        #expect(SubagentNames.detail(for: plain) == nil)
    }

    @Test("Die Art des Subagenten kommt aus der Zeile und wird bereinigt")
    func parsing() throws {
        let e = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"SubagentStart","s":"a","a":"x1","at":"Explore\u0007"}"#.utf8)))
        #expect(e.agent == "x1" && e.agentType == "Explore")
        let odd = try #require(EventParser.parse(line: Data(#"{"v":1,"ts":1,"e":"SubagentStart","s":"a","at":5}"#.utf8)))
        #expect(odd.agentType == "")
    }

    @Test("Nachzügler: Die letzte Werkzeugmeldung nach dem Ende lässt den Subagenten nicht wieder aufleben")
    func lateEvents() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("PreToolUse", 2, agent: "x1", tool: "Bash"))
        store.apply(sub("SubagentStop", 10, agent: "x1"))
        // So kommt es wirklich an: PreToolUse knapp vor, PostToolUse 50 Millisekunden nach dem Ende.
        #expect(store.apply(sub("PreToolUse", 9.99, agent: "x1", tool: "Bash")) == false)
        #expect(store.apply(sub("PostToolUse", 10.05, agent: "x1", tool: "Bash")) == false)
        #expect(store.sessions["local_a"]?.activeSubagents.isEmpty == true)
        // Setzt Claude den Subagenten später fort, erscheint er wieder.
        store.apply(sub("SubagentStart", 11, agent: "x1"))
        #expect(store.sessions["local_a"]?.activeSubagents.map(\.id) == ["x1"])
        store.apply(sub("SubagentStop", 12, agent: "x1"))
        store.apply(sub("PreToolUse", 60, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.activeSubagents.map(\.id) == ["x1"])
    }

    @Test("Endet der Zug ohne Hintergrundaufgaben, läuft auch kein Subagent mehr")
    func stopClears() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("SubagentStart", 2, agent: "x1"))
        var stop = ev("Stop", 3)
        stop.backgroundTasks = 1
        store.apply(stop)
        #expect(store.sessions["local_a"]?.activeSubagents.count == 1)
        #expect(store.apply(ev("Stop", 4)) == true)
        #expect(store.sessions["local_a"]?.activeSubagents.isEmpty == true)
    }

    @Test("Freigabe eines Subagenten: Dasselbe Werkzeug eines anderen löst sie nicht auf, sein Ende schon")
    func permissionBelongsToAgent() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("PermissionRequest", 2, agent: "x1", tool: "Bash"))
        store.apply(sub("PostToolUse", 3, agent: "x2", tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        #expect(store.apply(sub("SubagentStop", 4, agent: "x1")) == true)
        #expect(store.sessions["local_a"]?.status == .working)
        store.apply(sub("PermissionRequest", 5, agent: "x2", tool: "Bash"))
        store.apply(sub("PostToolUse", 6, agent: "x2", tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Mehrere Freigaben: orange, bis die letzte erledigt ist, jede nur durch ihren eigenen Agenten")
    func severalAsks() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("PermissionRequest", 2, agent: "x1", tool: "Bash"))
        store.apply(sub("PermissionRequest", 3, agent: "x2", tool: "Read"))
        store.apply(ev("PreToolUse", 4, tool: "AskUserQuestion"))
        store.apply(ev("PermissionRequest", 5, tool: "Bash"))
        store.apply(sub("PostToolUse", 6, agent: "x2", tool: "Read"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        // Dasselbe Werkzeug eines Subagenten erledigt die Freigabe des Haupt-Agenten nicht.
        store.apply(sub("PostToolUse", 7, agent: "x1", tool: "Bash"))
        store.apply(ev("PostToolUse", 8, tool: "AskUserQuestion"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        #expect(store.apply(ev("PostToolUse", 9, tool: "Bash")) == true)
        #expect(store.sessions["local_a"]?.status == .working)
        // Neue Anfrage desselben Agenten: Die vorige wurde abgelehnt, ohne dass Claude das meldet.
        store.apply(ev("PermissionRequest", 10, tool: "Bash"))
        store.apply(ev("PermissionRequest", 11, tool: "Edit"))
        #expect(store.apply(ev("PostToolUse", 12, tool: "Edit")) == true)
        #expect(store.sessions["local_a"]?.status == .working)
    }

    @Test("Nach Zugende oder Abbruch legt eine ältere Meldung keinen Subagenten neu an")
    func clearedStayCleared() {
        for end in ["Stop", "Interrupt"] {
            var store = SessionStore()
            store.apply(ev("UserPromptSubmit", 1))
            store.apply(sub("PreToolUse", 2, agent: "x1", tool: "Bash"))
            store.apply(ev(end, 5))
            #expect(store.sessions["local_a"]?.activeSubagents.isEmpty == true)
            #expect(store.apply(sub("PreToolUse", 4.9, agent: "x1", tool: "Read")) == false)
            #expect(store.sessions["local_a"]?.activeSubagents.isEmpty == true)
            #expect(store.sessions["local_a"]?.status == .done)
        }
    }

    @Test("Fortgesetzter Subagent: Das verspätete Ende des vorigen Laufs beendet den neuen nicht")
    func lateStopAfterRestart() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("SubagentStart", 2, agent: "x1"))
        store.apply(sub("SubagentStart", 11, agent: "x1"))
        #expect(store.apply(sub("SubagentStop", 10, agent: "x1")) == false)
        #expect(store.sessions["local_a"]?.activeSubagents.first?.started == 11)
        #expect(store.apply(sub("SubagentStop", 12, agent: "x1")) == true)
    }

    @Test("Ein Subagent im Hintergrund wartet nach Zugende und neuer Eingabe weiter, die Rückfrage des Zugs bleibt")
    func backgroundAsk() {
        var store = SessionStore()
        store.apply(ev("UserPromptSubmit", 1))
        store.apply(sub("PermissionRequest", 2, agent: "x1", tool: "Bash"))
        store.apply(ev("Stop", 3, bg: 1))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("UserPromptSubmit", 4))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(sub("PostToolUse", 5, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .working)
        // Rückfrage am Zugende, danach eine Freigabe des Subagenten: Die Rückfrage ist damit nicht beantwortet.
        store.apply(ev("PreToolUse", 6, tool: "mcp__x__wrap_up", ask: true))
        store.apply(ev("Stop", 7, bg: 1))
        store.apply(sub("PermissionRequest", 8, agent: "x1", tool: "Bash"))
        store.apply(sub("PostToolUse", 9, agent: "x1", tool: "Bash"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        store.apply(ev("UserPromptSubmit", 10))
        #expect(store.sessions["local_a"]?.status == .working)
        // Die Anfrage eines Subagenten zählt auch, wenn sie erst nach der neuen Eingabe eintrifft.
        store.apply(sub("PermissionRequest", 9.9, agent: "x1", tool: "Read"))
        #expect(store.sessions["local_a"]?.status == .needsDecision)
        // Läuft nichts mehr im Hintergrund, wartet auch niemand mehr.
        store.apply(sub("PermissionRequest", 11, agent: "x1", tool: "Bash"))
        store.apply(ev("Stop", 12))
        #expect(store.sessions["local_a"]?.status == .done)
    }
}
