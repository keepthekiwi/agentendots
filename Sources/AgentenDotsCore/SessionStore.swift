import Foundation


/// Ein Subagent, den eine Sitzung gerade laufen lässt.
public struct Subagent: Sendable, Equatable, Identifiable {
    public let id: String
    /// Art des Subagenten, wie Claude sie meldet. Leer, wenn unbekannt.
    public var type: String
    public var status: SessionStatus
    public var started: Double
    public var lastEvent: Double
    /// Kurzbeschreibung der Aufgabe, wie Claude sie führt. Leer, wenn unbekannt.
    public var name = ""
    /// Modell und Reasoning-Stufe, wie sie im Protokoll des Subagenten stehen. Leer, wenn unbekannt.
    public var model = ""
    public var effort = ""
    /// Füllstand seines eigenen Kontextfensters in Tokens.
    public var contextTokens: Int?
}

public struct Session: Sendable, Equatable, Identifiable {
    public let id: String
    public var host: String?
    public var status: SessionStatus
    public var firstSeen: Double
    public var lastEvent: Double
    /// Zuletzt gemeldeter Füllstand des Kontextfensters in Token.
    public var contextTokens: Int?
    /// Modell und Reasoning-Stufe aus dem Protokoll der Sitzung, zuletzt gemeldeter Stand. Leer, wenn unbekannt.
    /// Gebraucht für Sitzungen, die die Claude-Desktop-App nicht führt (VS Code).
    public var model = ""
    public var effort = ""
    /// Laufende Subagenten, nach Kennung.
    var subagents: [String: Subagent] = [:]
    /// Beendete Subagenten und wann sie endeten. Die Hooks laufen nebeneinander: Die letzte Werkzeugmeldung eines
    /// Subagenten trifft oft erst nach seinem Ende ein und darf ihn nicht wieder aufleben lassen.
    var endedSubagents: [String: Double] = [:]

    /// Laufende Subagenten in der Reihenfolge ihres Starts.
    public var activeSubagents: [Subagent] {
        subagents.values.sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }

    /// Woher die Sitzung kommt ("claude-desktop", "claude-vscode").
    public var origin = ""
    /// Titel aus der Seitenleiste der Claude-App (nur bei Cowork). Leer, wenn unbekannt.
    public var title = ""
    /// Projektordner (nur bei VS Code).
    public var folder = ""
    /// Nur bei Cowork: Der Zustand ist der zuletzt gelesene Stand von diesem Zeitpunkt (Sekunden seit 1970).
    /// Die Claude-App steht im Modus "Code", dort sind die einzelnen Sitzungen nicht lesbar. `nil` heißt: aktuell.
    public var staleSince: Double?

    /// Worauf gerade gewartet wird, wenn es nicht an einem bestimmten Werkzeug hängt.
    enum Pending: Sendable, Equatable {
        case none
        /// Hinweis ohne Werkzeugnamen.
        case generic
        /// Rückfrage am Ende eines Zugs. Nur eine neue Eingabe löst sie auf.
        case question
    }

    /// Eine offene Freigabe oder Frage zu einem Werkzeug.
    struct Ask: Sendable, Equatable {
        var tool: String
        /// Der Subagent, der sie stellt. Leer: der Haupt-Agent.
        var agent: String
        var since: Double
    }

    var pending: Pending = .none
    /// Alle offenen Freigaben und Fragen. Mehrere Agenten können gleichzeitig auf den Nutzer warten.
    var asks: [Ask] = []
    var pendingAsk = false
    /// Beginn des laufenden Zugs. Ein Zugende von davor gehört zum vorigen Zug.
    var turnStarted: Double = 0
    /// Letztes Ende eines Zugs. Eine Eingabe von davor gehört zu dem beendeten Zug.
    var turnEnded: Double = 0
    /// Die Sitzung selbst hat einen Zug begonnen und noch nicht beendet. Ein zweites Claude ändert daran nichts.
    var ownTurnOpen = false
    /// Innere Kennung der Sitzung. Leer, solange unbekannt (Startabgleich, nach /clear).
    var inner = ""
    var backgroundHold = false

    /// Merkt eine Anfrage vor. Ein Agent hat höchstens eine offene Freigabe und eine offene Frage: Fragt er erneut,
    /// ist die vorige erledigt (zum Beispiel abgelehnt, das meldet Claude nicht immer).
    mutating func ask(_ tool: String, agent: String, at time: Double) {
        let question = SessionStore.isQuestionTool(tool)
        asks.removeAll { $0.agent == agent && SessionStore.isQuestionTool($0.tool) == question }
        asks.append(Ask(tool: tool, agent: agent, since: time))
        status = .needsDecision
        // Die Anfrage ersetzt einen Hinweis ohne Werkzeugnamen, aber nicht die Rückfrage am Ende eines Zugs.
        if pending == .generic { pending = .none }
    }

    /// Streicht erledigte Anfragen. Gibt zurück, ob damit die letzte erledigt ist und die Sitzung weiterarbeitet.
    mutating func resolveAsks(where done: (Ask) -> Bool) -> Bool {
        let before = asks.count
        asks.removeAll(where: done)
        guard asks.count != before, asks.isEmpty, status == .needsDecision, pending == .none else { return false }
        status = .working
        backgroundHold = false
        return true
    }

    /// Die Sitzung wartet auf nichts mehr, außer auf Anfragen, für die `keep` gilt.
    mutating func clearPending(keep: (Ask) -> Bool = { _ in false }) {
        pending = .none
        asks.removeAll { !keep($0) }
        pendingAsk = false
        backgroundHold = false
    }

    /// Ein Zug endet. Nur das Ende unter der eigenen inneren Kennung beendet den Zug der Sitzung selbst.
    mutating func endTurn(_ e: HookEvent) {
        turnEnded = max(turnEnded, e.timestamp)
        if inner.isEmpty || inner == e.session { ownTurnOpen = false }
    }

    /// Alle Subagenten sind beendet. Ihre Nachzügler dürfen sie nicht wieder aufleben lassen.
    mutating func endSubagents(at time: Double) {
        for id in subagents.keys { endSubagent(id, at: time) }
    }

    mutating func endSubagent(_ id: String, at time: Double) {
        subagents[id] = nil
        endedSubagents[id] = time
        if endedSubagents.count > SessionStore.maxSubagents, let oldest = endedSubagents.min(by: { $0.value < $1.value }) {
            endedSubagents[oldest.key] = nil
        }
    }
}

/// Der Zustand aller Sitzungen. Reine Funktion aus Ereignissen und Uhrzeit, ohne Nebenwirkungen.
public struct SessionStore: Sendable {
    public struct Limits: Sendable {
        /// "Arbeitet" ohne jedes Ereignis: nach dieser Zeit gilt die Sitzung als fertig.
        public var workingTimeout: Double = 30 * 60
        /// Wie oben, wenn der Zug schon beendet ist und nur noch Hintergrundaufgaben laufen.
        public var backgroundTimeout: Double = 10 * 60
        /// Punkte fertiger Sitzungen verschwinden nach dieser Zeit.
        public var doneLifetime: Double = 8 * 3600
        /// Punkte wartender Sitzungen verschwinden nach dieser Zeit.
        public var decisionLifetime: Double = 12 * 3600
        public var maxSessions = 24
        public init() {}
    }

    public var limits = Limits()
    public private(set) var sessions: [String: Session] = [:]
    /// Einzelne Cowork-Sitzungen, die der Leser im selben Lesevorgang beendet hat, und dessen Zeitpunkt.
    /// Folgt im selben Lesevorgang die Sammelzeile, war das kein Ende, sondern der Wechsel in den Modus "Code".
    private var endedCowork: [Session] = []
    private var endedCoworkAt: Double = 0

    public init() {}

    /// Sitzungen in der Reihenfolge, in der sie zuerst aktiv wurden.
    public var ordered: [Session] {
        sessions.values.sorted { ($0.firstSeen, $0.id) < ($1.firstSeen, $1.id) }
    }

    public static func isQuestionTool(_ tool: String) -> Bool {
        tool == "AskUserQuestion" || tool == "ExitPlanMode"
    }

    /// Das Abschluss-Werkzeug der Desktop-App: sein Feld `ask` kündigt eine Rückfrage an.
    public static func isWrapUp(_ tool: String) -> Bool {
        tool.hasSuffix("__wrap_up")
    }

    public static let maxSubagents = 20
    /// Ein Subagent ohne jedes Lebenszeichen gilt nach dieser Zeit als beendet.
    public static let subagentTimeout: Double = 30 * 60
    /// So lange nach dem Ende eines Subagenten gelten seine Meldungen noch als Nachzügler (in Sekunden).
    public static let lateSubagentGrace: Double = 5

    /// Wendet ein Ereignis an. Gibt zurück, ob sich die sichtbare Anzeige geändert hat.
    @discardableResult
    public mutating func apply(_ e: HookEvent) -> Bool {
        let key = e.host ?? "cli_" + e.session
        if isLateSubagentEvent(key, e) { return false }
        let subagentsBefore = sessions[key]?.subagents
        var changed = false
        if e.name == "SubagentStart" {
            // Ein Subagent startet: Die Sitzung arbeitet, außer sie wartet gerade auf den Nutzer.
            let statusBefore = sessions[key]?.status
            let countBefore = sessions.count
            update(key, e) { s in
                if s.status != .needsDecision {
                    s.status = .working
                    s.backgroundHold = false
                }
            }
            enforceLimit()
            changed = sessions[key]?.status != statusBefore || sessions.count != countBefore
        } else if e.name != "SubagentStop" {
            changed = applyMain(e)
        }
        if trackSubagent(key, e) { changed = true }
        return changed || sessions[key]?.subagents != subagentsBefore
    }

    /// Ob ein Ereignis von einem Subagenten stammt, der schon beendet ist (siehe `Session.endedSubagents`).
    /// Ein Start nach dem Ende gilt immer: Claude kann einen beendeten Subagenten fortsetzen.
    private func isLateSubagentEvent(_ key: String, _ e: HookEvent) -> Bool {
        guard !e.agent.isEmpty, e.name != "SubagentStop", let ended = sessions[key]?.endedSubagents[e.agent] else { return false }
        return e.timestamp <= ended + (e.name == "SubagentStart" ? 0 : Self.lateSubagentGrace)
    }

    /// Führt Buch über die laufenden Subagenten einer Sitzung. Gibt zurück, ob sich dadurch der Zustand der Sitzung ändert.
    private mutating func trackSubagent(_ key: String, _ e: HookEvent) -> Bool {
        guard !e.agent.isEmpty, var s = sessions[key] else { return false }
        var statusChanged = false
        switch e.name {
        case "SubagentStop":
            // Ein Ende von vor dem Start gehört zum vorigen Lauf: Der Subagent wurde inzwischen fortgesetzt.
            if let running = s.subagents[e.agent], e.timestamp < running.started { return false }
            s.endSubagent(e.agent, at: e.timestamp)
            // Mit dem Subagenten endet auch seine offene Rückfrage. Sonst bliebe die Sitzung orange stehen.
            statusChanged = s.resolveAsks { $0.agent == e.agent }
        case "SubagentStart", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied":
            var sub = s.subagents[e.agent]
                ?? Subagent(id: e.agent, type: "", status: .working, started: e.timestamp, lastEvent: e.timestamp)
            // Start nach dem letzten Lebenszeichen: ein neuer Lauf. Sonst kam nur die Startmeldung später an.
            if e.name == "SubagentStart" { sub.started = e.timestamp > sub.lastEvent ? e.timestamp : min(sub.started, e.timestamp) }
            if !e.agentType.isEmpty { sub.type = e.agentType }
            if !e.agentName.isEmpty { sub.name = e.agentName }
            if !e.agentModel.isEmpty { sub.model = e.agentModel }
            if !e.agentEffort.isEmpty { sub.effort = e.agentEffort }
            if let tokens = e.contextTokens, e.timestamp >= sub.lastEvent { sub.contextTokens = tokens }
            let waits = e.name == "PermissionRequest" || s.asks.contains { $0.agent == e.agent }
            sub.status = waits ? .needsDecision : .working
            sub.lastEvent = max(sub.lastEvent, e.timestamp)
            s.endedSubagents[e.agent] = nil
            guard s.subagents[e.agent] != nil || s.subagents.count < Self.maxSubagents else { return false }
            s.subagents[e.agent] = sub
        default:
            return false
        }
        sessions[key] = s
        return statusChanged
    }

    private mutating func applyMain(_ e: HookEvent) -> Bool {
        let key = e.host ?? "cli_" + e.session
        let statusBefore = sessions[key]?.status
        let countBefore = sessions.count
        let staleBefore = sessions[key]?.staleSince

        if e.origin == CoworkOrigin.name, e.name != "SessionEnd", e.name != CoworkOrigin.resetEvent {
            if SessionGroup.isCollective(key) {
                // Die Sammelzeile meldet sich: Die Claude-App steht im Modus "Code".
                keepEndedCowork(at: e.timestamp)
            } else {
                // Eine einzelne Sitzung meldet sich: Chat und Cowork sind wieder lesbar, es gilt der frische Stand.
                dropStaleCowork()
            }
        }

        switch e.name {
        case CoworkOrigin.resetEvent:
            // Der Leser der Seitenleiste beginnt oder endet: Alle Zeilen seiner Herkunft verschwinden.
            // Gilt nur für Cowork, damit keine andere Quelle damit fremde Zeilen entfernen kann.
            guard e.origin == CoworkOrigin.name else { return false }
            sessions = sessions.filter { $0.value.origin != CoworkOrigin.name }
            endedCowork = []
            return sessions.count != countBefore

        case "SessionEnd":
            // Bei /clear und Fortsetzen läuft die Sitzung in der App weiter.
            // Ein zweites Claude, das in der Sitzung gestartet wurde, trägt dieselbe Kennung der App. Endet es, läuft
            // die Sitzung selbst weiter.
            if let inner = sessions[key]?.inner, !inner.isEmpty, inner != e.session { return false }
            if e.reason != "clear" && e.reason != "resume" {
                if let s = sessions[key], s.origin == CoworkOrigin.name { coworkEnded(s, at: e.timestamp) }
                sessions[key] = nil
            } else {
                // Danach gilt eine neue innere Kennung.
                sessions[key]?.inner = ""
                sessions[key]?.ownTurnOpen = false
            }

        case "UserPromptSubmit":
            if let s = sessions[key], e.timestamp < s.turnEnded { return false }
            update(key, e) { s in
                // Ist ihr voriger Zug beendet, beginnt die Sitzung selbst den neuen, auch unter neuer innerer Kennung.
                if !s.ownTurnOpen { s.inner = "" }
                s.ownTurnOpen = true
                // Subagenten warten weiter, ebenso alles, was diese (dann verspätete) Meldung überholt hat.
                s.clearPending { !$0.agent.isEmpty || $0.since > e.timestamp }
                s.status = s.asks.isEmpty ? .working : .needsDecision
                s.turnStarted = max(s.turnStarted, e.timestamp)
            }

        case "PreToolUse":
            guard isFresh(key, e) else { return false }
            update(key, e) { s in
                // Auch wenn der Beginn des Zugs nicht gemeldet wurde (App mittendrin gestartet).
                if e.agent.isEmpty, s.inner.isEmpty || s.inner == e.session { s.ownTurnOpen = true }
                if Self.isQuestionTool(e.tool) {
                    s.ask(e.tool, agent: e.agent, at: e.timestamp)
                    return
                }
                if Self.isWrapUp(e.tool), e.agent.isEmpty { s.pendingAsk = e.hasAsk }
                if s.status != .needsDecision {
                    s.status = .working
                    s.backgroundHold = false
                }
            }

        case "PostToolUse", "PostToolUseFailure", "PermissionDenied", "ElicitationResult":
            // Diese Meldung liest erst das Protokoll und wird dabei oft überholt. Eine Anfrage löst sie auch dann auf.
            let fresh = isFresh(key, e)
            let answers: (Session.Ask) -> Bool = { $0.tool == e.tool && $0.agent == e.agent && $0.since <= e.timestamp }
            guard fresh || sessions[key]?.asks.contains(where: answers) == true else { return false }
            update(key, e) { s in
                if s.resolveAsks(where: answers) || !fresh { return }
                switch s.status {
                case .needsDecision:
                    guard s.asks.isEmpty, s.pending != .question else { return }
                    s.pending = .none
                case .working, .done:
                    break
                }
                s.status = .working
                s.backgroundHold = false
            }

        case "PermissionRequest":
            // Ein Subagent im Hintergrund fragt unabhängig von den Zügen der Sitzung.
            guard !e.agent.isEmpty || !isFromPreviousTurn(key, e) else { return false }
            update(key, e) { s in
                if e.tool.isEmpty {
                    s.status = .needsDecision
                    s.pending = .generic
                } else {
                    s.ask(e.tool, agent: e.agent, at: e.timestamp)
                }
            }

        case "Elicitation":
            update(key, e) { s in
                s.status = .needsDecision
                s.pending = .generic
            }

        case "Notification":
            switch e.notification {
            case "permission_prompt", "elicitation_dialog":
                update(key, e) { s in
                    if s.status != .needsDecision {
                        s.status = .needsDecision
                        s.pending = .generic
                    }
                }
            case "idle_prompt":
                guard sessions[key]?.status == .working else { return false }
                update(key, e) { s in
                    s.status = .done
                    s.backgroundHold = false
                }
            default:
                return false
            }

        case "Stop":
            guard e.agent.isEmpty, !isFromPreviousTurn(key, e) else { return false }
            update(key, e) { s in
                s.endTurn(e)
                let asked = s.pendingAsk
                // Ein Subagent im Hintergrund wartet auch nach dem Ende des Zugs weiter auf seine Freigabe.
                s.clearPending { e.backgroundTasks > 0 && !$0.agent.isEmpty }
                if asked {
                    s.status = .needsDecision
                    s.pending = .question
                } else if !s.asks.isEmpty {
                    s.status = .needsDecision
                } else if e.backgroundTasks > 0 {
                    s.status = .working
                    s.backgroundHold = true
                } else {
                    s.status = .done
                }
                // Claude zählt laufende Subagenten zu den Hintergrundaufgaben. Läuft keine mehr, ist auch kein
                // Subagent mehr da, selbst wenn sein Ende nie gemeldet wurde (zum Beispiel nach einem Abbruch).
                if e.backgroundTasks == 0 { s.endSubagents(at: e.timestamp) }
            }

        case "StopFailure":
            // Abbruch durch einen Fehler: der Nutzer muss eingreifen.
            guard !isFromPreviousTurn(key, e) else { return false }
            update(key, e) { s in
                s.endTurn(e)
                s.clearPending()
                s.status = .needsDecision
                s.pending = .question
            }

        case "Interrupt":
            guard !isFromPreviousTurn(key, e) else { return false }
            update(key, e) { s in
                s.endTurn(e)
                s.clearPending()
                s.status = .done
                // Läuft einer im Hintergrund weiter, meldet er sich mit seinem nächsten Werkzeug zurück.
                s.endSubagents(at: e.timestamp)
            }

        default:
            return false
        }

        enforceLimit()
        return sessions[key]?.status != statusBefore || sessions.count != countBefore || sessions[key]?.staleSince != staleBefore
    }

    // MARK: Cowork im Modus "Code"
    //
    // Steht die Claude-App im Modus "Code", sieht der Leser die einzelnen Sitzungen aus Chat und Cowork nicht mehr.
    // Er beendet sie alle und meldet im selben Lesevorgang die Sammelzeile (den Hinweis am Umschalter).
    // Daran ist der Wechsel zu erkennen: Die eben beendeten Sitzungen bleiben dann mit ihrem letzten Stand stehen.

    /// Der Leser meldet das Ende einer Cowork-Zeile.
    private mutating func coworkEnded(_ s: Session, at time: Double) {
        if SessionGroup.isCollective(s.id) {
            // Die Sammelzeile endet: Chat und Cowork sind wieder lesbar (dann folgt der frische Stand), oder am
            // Umschalter steht nichts mehr. In beiden Fällen gilt der aufbewahrte Stand nicht mehr.
            dropStaleCowork()
            endedCowork = []
            return
        }
        if abs(time - endedCoworkAt) >= 1 { endedCowork = [] }
        endedCoworkAt = time
        if s.staleSince == nil { endedCowork.append(s) }
    }

    /// Die Sammelzeile folgt im selben Lesevorgang auf beendete Einzelzeilen: Sie bleiben mit ihrem letzten Stand stehen.
    private mutating func keepEndedCowork(at time: Double) {
        defer { endedCowork = [] }
        guard abs(time - endedCoworkAt) < 1 else { return }
        for var s in endedCowork where sessions[s.id] == nil {
            s.staleSince = time
            sessions[s.id] = s
        }
    }

    private mutating func dropStaleCowork() {
        sessions = sessions.filter { $0.value.staleSince == nil || $0.value.origin != CoworkOrigin.name }
    }

    /// Räumt nach Zeitablauf auf. Gibt zurück, ob sich die Anzeige geändert hat.
    @discardableResult
    public mutating func tick(now: Double, keep: Set<String> = []) -> Bool {
        var changed = false
        // Subagenten, die sich lange nicht gemeldet haben, gelten als beendet.
        for (key, s) in sessions where !s.subagents.isEmpty {
            let alive = s.subagents.filter { now - $0.value.lastEvent <= Self.subagentTimeout }
            if alive.count != s.subagents.count {
                sessions[key]?.subagents = alive
                changed = true
            }
        }
        for (key, s) in sessions {
            // Ein aufbewahrter Stand altert nicht weiter ("arbeitet" bleibt "arbeitet"). Er verschwindet,
            // wenn er so alt ist wie ein fertiger Punkt höchstens wird.
            if let stale = s.staleSince {
                if now - stale > limits.doneLifetime {
                    sessions[key] = nil
                    changed = true
                }
                continue
            }
            let age = now - s.lastEvent
            switch s.status {
            case .working:
                if age > (s.backgroundHold ? limits.backgroundTimeout : limits.workingTimeout) {
                    sessions[key]?.status = .done
                    sessions[key]?.backgroundHold = false
                    sessions[key]?.ownTurnOpen = false
                    // Die Lebensdauer als gelber Punkt beginnt jetzt.
                    sessions[key]?.lastEvent = now
                    changed = true
                }
            case .done:
                // `keep`: fertige Sitzungen, die trotzdem bleiben sollen (markiert, Blase "ready" noch nicht angeklickt).
                if age > limits.doneLifetime, !keep.contains(key) {
                    sessions[key] = nil
                    changed = true
                }
            case .needsDecision:
                if age > limits.decisionLifetime {
                    sessions[key] = nil
                    changed = true
                }
            }
        }
        return changed
    }

    @discardableResult
    public mutating func remove(id: String) -> Bool {
        sessions.removeValue(forKey: id) != nil
    }

    /// Entfernt die Sitzungen der Claude-Desktop-App (samt Chat und Cowork), zum Beispiel wenn sie beendet wird.
    /// Sitzungen aus VS Code, ChatGPT und T3 Code bleiben stehen.
    public mutating func removeClaudeAppSessions() -> Bool {
        let before = sessions.count
        sessions = sessions.filter { !SessionOrigin.belongsToClaudeApp($0.value.origin) }
        return sessions.count != before
    }

    /// Verspätet eintreffende Aktivitätsmeldungen dürfen einen neueren Zustand nicht überschreiben.
    private func isFresh(_ key: String, _ e: HookEvent) -> Bool {
        guard let s = sessions[key] else { return true }
        return e.timestamp >= s.lastEvent
    }

    /// Ein verspätetes Zugende darf den schon begonnenen nächsten Zug nicht beenden.
    private func isFromPreviousTurn(_ key: String, _ e: HookEvent) -> Bool {
        guard let s = sessions[key] else { return false }
        return e.timestamp < s.turnStarted
    }

    private mutating func update(_ key: String, _ e: HookEvent, _ body: (inout Session) -> Void) {
        var s = sessions[key] ?? Session(id: key, host: e.host, status: .working, firstSeen: e.timestamp, lastEvent: e.timestamp)
        body(&s)
        if s.inner.isEmpty, e.session != DesktopSessionInfo.bootstrapSession { s.inner = e.session }
        // Der Füllstand eines Subagenten gehört zu ihm, nicht zur Sitzung.
        if e.agent.isEmpty, let tokens = e.contextTokens, e.timestamp >= s.lastEvent { s.contextTokens = tokens }
        // Ebenso Modell und Reasoning-Stufe. Fehlt eine Angabe, bleibt die zuletzt bekannte stehen.
        if e.agent.isEmpty, e.timestamp >= s.lastEvent {
            if !e.model.isEmpty { s.model = e.model }
            if !e.effort.isEmpty { s.effort = e.effort }
        }
        if !e.origin.isEmpty { s.origin = e.origin }
        if !e.folder.isEmpty { s.folder = e.folder }
        if !e.title.isEmpty { s.title = e.title }
        // Eine neue Meldung zu dieser Sitzung ist ein frischer Stand.
        s.staleSince = nil
        s.lastEvent = max(s.lastEvent, e.timestamp)
        if let host = e.host { s.host = host }
        sessions[key] = s
    }

    private mutating func enforceLimit() {
        while sessions.count > limits.maxSessions {
            let victim = sessions.values.min { a, b in
                let aDone = a.status == .done, bDone = b.status == .done
                if aDone != bDone { return aDone }
                return (a.lastEvent, a.id) < (b.lastEvent, b.id)
            }
            guard let victim else { return }
            sessions[victim.id] = nil
        }
    }
}

/// Zählungen und Texte für Fußzeile und Widget.
public struct StatusSummary: Sendable, Equatable {
    public var working = 0
    public var waiting = 0
    public var done = 0

    public init(_ sessions: [Session]) {
        self.init(statuses: sessions.map(\.status))
    }

    public init(statuses: [SessionStatus]) {
        for status in statuses {
            switch status {
            case .working: working += 1
            case .needsDecision: waiting += 1
            case .done: done += 1
            }
        }
    }

    public var total: Int { working + waiting + done }

    /// Die wichtigste Aussage in einer Zeile.
    public var headline: String {
        if waiting > 0 { return L(waiting == 1 ? "1 needs you" : "\(waiting) need you", waiting == 1 ? "1 wartet auf dich" : "\(waiting) warten auf dich") }
        if working > 0 { return L("\(working) working", working == 1 ? "1 arbeitet" : "\(working) arbeiten") }
        if done > 0 { return L("\(done) done", "\(done) fertig") }
        return L("No active agents", "Keine aktiven Agenten")
    }

    /// Der Rest, der nicht schon in der Hauptzeile steht.
    public var detail: String {
        var parts: [String] = []
        if waiting > 0 {
            if working > 0 { parts.append(L("\(working) working", working == 1 ? "1 arbeitet" : "\(working) arbeiten")) }
            if done > 0 { parts.append(L("\(done) done", "\(done) fertig")) }
        } else if working > 0, done > 0 {
            parts.append(L("\(done) done", "\(done) fertig"))
        }
        return parts.joined(separator: " · ")
    }

    public static func label(for status: SessionStatus) -> String {
        switch status {
        case .working: return L("working", "arbeitet")
        case .needsDecision: return L("needs you", "wartet auf dich")
        case .done: return L("done", "fertig")
        }
    }
}
