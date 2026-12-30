import Foundation

/// Der Link, der in der Claude-App eine Sitzung öffnet.
/// Die Form ist nicht offiziell dokumentiert und kann sich mit einem App-Update ändern.
/// Deshalb steht sie nur an dieser einen Stelle.
public enum DeepLink {
    public static let scheme = "claude"
    private static let prefix = "claude://claude.ai/epitaxy/"

    public static func sessionURL(host: String) -> URL? {
        guard Validation.isHostSession(host) else { return nil }
        guard let url = URL(string: prefix + host), url.scheme == scheme else { return nil }
        return url
    }

    /// Öffnet einen leeren neuen Chat. Dieser Link ist von Anthropic dokumentiert.
    public static var newChatURL: URL? {
        URL(string: "claude://claude.ai/new?surface=chat")
    }

    /// Öffnet den Code-Tab mit leerem oder vorbefülltem Eingabefeld. Dieser Link ist von Anthropic dokumentiert.
    /// Der Text wird nur eingetragen, nie automatisch abgeschickt.
    public static func newCodeURL(prompt: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "code"
        components.path = "/new"
        if let prompt, !prompt.isEmpty {
            components.queryItems = [URLQueryItem(name: "q", value: String(prompt.prefix(4000)))]
        }
        guard let url = components.url, url.scheme == scheme else { return nil }
        return url
    }

    /// Öffnet den Projektordner in VS Code. Ist er dort schon offen, kommt dieses Fenster nach vorn.
    /// Der Link gehört zu den offiziellen VS-Code-Links.
    public static func vscodeFolderURL(folder: String) -> URL? {
        guard let path = Validation.folderPath(folder) else { return nil }
        var components = URLComponents()
        components.scheme = "vscode"
        components.host = "file"
        components.path = path
        guard let url = components.url, url.scheme == "vscode" else { return nil }
        return url
    }


    /// Öffnet eine Unterhaltung in der ChatGPT-App. Der Link ist von OpenAI dokumentiert.
    /// Nicht dokumentiert ist, ob die Kennung aus dem Hook immer die Kennung der Unterhaltung ist.
    public static func codexThreadURL(thread: String) -> URL? {
        guard Validation.isIdentifier(thread, maxLength: 80) else { return nil }
        guard let url = URL(string: "codex://threads/" + thread), url.scheme == "codex" else { return nil }
        return url
    }

}


/// Herkunft einer Sitzung.
public enum SessionOrigin {
    public static let vscode = "claude-vscode"
    /// Die neue ChatGPT-App mit ihrem Agenten Codex.
    public static let codex = "codex"
    /// Claude in T3 Code (eigene App, startet Claude Code mit dieser Kennung).
    public static let t3 = "t3-code"
    /// Chat- und Cowork-Sitzungen, gelesen aus der Seitenleiste der Claude-App.
    public static let cowork = CoworkOrigin.name

    /// Kurze Kennzeichnung für die Zeile: aus welcher App die Sitzung kommt.
    /// Alles ohne eigene Kennung stammt aus dem Modus "Code" der Claude-Desktop-App und heißt deshalb "Code".
    /// (Der andere Modus der Claude-App, Chat und Cowork, trägt "Cowork".)
    public static func tag(for origin: String) -> String {
        switch origin {
        case vscode: return "VS Code"
        case codex: return "ChatGPT"
        case cowork: return "Cowork"
        case t3: return "T3 Code"
        default: return "Code"
        }
    }

    /// Ob eine Sitzung dieser Herkunft zur Claude-Desktop-App gehört. Nur solche Sitzungen verschwinden,
    /// wenn die Claude-App beendet wird. VS Code, ChatGPT und T3 Code laufen unabhängig davon weiter.
    public static func belongsToClaudeApp(_ origin: String) -> Bool {
        origin != vscode && origin != codex && origin != t3
    }

    /// Die Kennung der Unterhaltung für Sitzungen ohne Desktop-ID (der Schlüssel ohne Vorsatz).
    public static func threadID(sessionKey: String) -> String? {
        let prefix = "cli_"
        guard sessionKey.hasPrefix(prefix) else { return nil }
        let id = String(sessionKey.dropFirst(prefix.count))
        return Validation.isIdentifier(id, maxLength: 80) ? id : nil
    }

    /// Titel für Sitzungen ohne Titel in der Claude-App: der Name des Projektordners.
    public static func folderTitle(_ folder: String) -> String? {
        guard let last = folder.split(separator: "/").last else { return nil }
        return TitleParser.clean(String(last))
    }
}

/// Was die Claude-App je Sitzung in ihrer Datei führt. Gelesen werden nur Titel und Zustand.
public struct DesktopSessionInfo: Sendable, Equatable {
    public var id: String
    public var title: String?
    public var archived: Bool
    /// Ein Zug ist offen: Der Agent arbeitet oder wartet mitten im Zug auf den Nutzer.
    public var turnOpen: Bool
    /// Letzte Aktivität in Sekunden seit 1970.
    public var lastActivity: Double

    /// Steht im Ersatz-Ereignis anstelle der inneren Kennung, die in der Datei nicht steht.
    static let bootstrapSession = "start"

    public static func parse(_ data: Data) -> DesktopSessionInfo? {
        guard data.count <= TitleParser.maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data),
              let d = object as? [String: Any],
              let id = d["sessionId"] as? String, Validation.isHostSession(id),
              let last = (d["lastActivityAt"] as? NSNumber)?.doubleValue, last.isFinite, last > 0 else { return nil }
        let open = (d["turnOpenAt"] as? NSNumber) != nil && !(d["turnOpenAt"] is Bool)
        return DesktopSessionInfo(
            id: id, title: (d["title"] as? String).flatMap(TitleParser.clean),
            archived: (d["isArchived"] as? Bool) ?? false, turnOpen: open,
            // Die App schreibt Millisekunden.
            lastActivity: last > 1e11 ? last / 1000 : last)
    }

    /// Ein Ersatz-Ereignis für eine Sitzung, die sich über die Hooks noch nie gemeldet hat.
    /// Ob ein offener Zug "arbeitet" oder "wartet auf dich" bedeutet, steht nicht in der Datei.
    /// Deshalb gilt: seit drei Minuten nichts passiert → wartet vermutlich auf den Nutzer.
    public func bootstrapEvent(now: Double, limits: SessionStore.Limits = .init()) -> HookEvent? {
        guard !archived else { return nil }
        let age = now - lastActivity
        guard age >= -60 else { return nil }
        let ts = min(lastActivity, now)
        if turnOpen {
            guard age <= limits.decisionLifetime else { return nil }
            return age > 180
                ? HookEvent(name: "Notification", session: Self.bootstrapSession, host: id, notification: "permission_prompt", timestamp: ts)
                : HookEvent(name: "UserPromptSubmit", session: Self.bootstrapSession, host: id, timestamp: ts)
        }
        guard age <= limits.doneLifetime else { return nil }
        return HookEvent(name: "Stop", session: Self.bootstrapSession, host: id, timestamp: ts)
    }
}

/// Füllstand des Kontextfensters als Anteil.
public enum ContextWindow {
    /// Die Größe des Fensters steht lokal nirgends. Die Sitzungen dieses Nutzers laufen mit dem großen Fenster
    /// (eine Million Token), deshalb gilt das als 100 %. Bei Bedarf nur hier ändern.
    public static let assumedSize = 1_000_000

    public static func fraction(tokens: Int?) -> Double? {
        guard let tokens, tokens >= 0 else { return nil }
        return min(1, Double(tokens) / Double(assumedSize))
    }

    public enum Level: Sendable, Equatable {
        /// Unter 80 %: blau.
        case normal
        /// Ab 80 %: orange.
        case high
        /// Ab 90 %: rot.
        case critical
    }

    public static func level(fraction: Double) -> Level {
        if fraction >= 0.9 { return .critical }
        if fraction >= 0.8 { return .high }
        return .normal
    }
}

/// Vorschlag "close": Eine Sitzung ist fertig und seit einer Viertelstunde ist nichts mehr passiert.
public enum CloseSuggestion {
    public static let idleSeconds: Double = 15 * 60

    /// `idle` ist die in den Einstellungen gewählte Wartezeit in Sekunden. Null oder weniger heißt: nie vorschlagen.
    public static func applies(status: SessionStatus, lastEvent: Double, now: Double, ready: Bool,
                               idle: Double = idleSeconds) -> Bool {
        idle > 0 && status == .done && !ready && now - lastEvent >= idle
    }
}

/// Namen für die Liste der Subagenten: die Kurzbeschreibung der Aufgabe, sonst die gemeldete Art.
/// Gleiche Namen werden durchnummeriert.
public enum SubagentNames {
    public static func names(for agents: [Subagent]) -> [String] {
        var seen: [String: Int] = [:]
        return agents.map { agent in
            let base = TitleParser.clean(agent.name) ?? TitleParser.clean(agent.type) ?? "Subagent"
            seen[base, default: 0] += 1
            return seen[base]! > 1 ? "\(base) \(seen[base]!)" : base
        }
    }

    /// Die graue Angabe neben dem Namen: Art (wenn der Name die Beschreibung ist), Modell und Reasoning-Stufe.
    public static func detail(for agent: Subagent) -> String? {
        var parts: [String] = []
        if TitleParser.clean(agent.name) != nil, let type = TitleParser.clean(agent.type) { parts.append(type) }
        if let model = SessionDetails.modelLabel(agent.model) { parts.append(model) }
        if let effort = SessionDetails.effortLabel(agent.effort) { parts.append(effort) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Modell und Reasoning-Stufe einer Sitzung, wie die Claude-App sie in der Sitzungsdatei führt.
public struct SessionDetails: Sendable, Equatable {
    public var title: String?
    public var model: String?
    public var effort: String?

    public init(title: String? = nil, model: String? = nil, effort: String? = nil) {
        self.title = title
        self.model = model
        self.effort = effort
    }

    public static func parse(_ data: Data) -> SessionDetails? {
        guard data.count <= TitleParser.maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data),
              let d = object as? [String: Any] else { return nil }
        return SessionDetails(
            title: (d["title"] as? String).flatMap(TitleParser.clean),
            model: (d["model"] as? String).flatMap(modelLabel),
            effort: (d["effort"] as? String).flatMap(effortLabel))
    }

    /// Aus den rohen Angaben des Protokolls ("claude-opus-5-5", "medium"). `nil`, wenn beides fehlt.
    public static func fromTranscript(model: String, effort: String) -> SessionDetails? {
        let details = SessionDetails(model: modelLabel(model), effort: effortLabel(effort))
        return details.model == nil && details.effort == nil ? nil : details
    }

    /// "claude-fable-5-2" → "Fable 5.2", "gpt-6.3-astra" → "GPT 6.3 Astra",
    /// "deepseek/deepseek-v4.1-flash-1214" → "DeepSeek V4.1 Flash". Unbekannte Formen werden gekürzt übernommen.
    public static func modelLabel(_ id: String) -> String? {
        let clean = Validation.printable(id, maxLength: 60)
        guard !clean.isEmpty else { return nil }
        // Der Anbieter vor dem Schrägstrich fällt weg, ebenso "claude" am Anfang.
        let name = clean.split(separator: "/").last.map(String.init) ?? clean
        var parts = name.split(separator: "-").map(String.init)
        if parts.first?.lowercased() == "claude" { parts.removeFirst() }
        guard let family = parts.first, family.first?.isLetter == true,
              family.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." }) else {
            return String(clean.prefix(18))
        }
        // Ein Datumsstempel am Ende ("-20261001", "-1214") gehört nicht zum Namen.
        while parts.count > 1, let last = parts.last, last.count >= 4, last.allSatisfy(\.isNumber) { parts.removeLast() }
        var words: [String] = []
        var lastWasNumber = false
        for part in parts.prefix(4) where !part.isEmpty {
            let isNumber = part.count <= 2 && part.allSatisfy(\.isNumber)
            if isNumber, lastWasNumber, let previous = words.popLast() {
                // "5-5" ist die Version 5.5.
                words.append(previous + "." + part)
            } else {
                words.append(isNumber ? part : word(part))
            }
            lastWasNumber = isNumber
        }
        return String(words.joined(separator: " ").prefix(24))
    }

    /// Ein Namensteil mit großem Anfangsbuchstaben. Zwei Namen haben eine eigene Schreibweise.
    private static func word(_ part: String) -> String {
        switch part.lowercased() {
        case "gpt": return "GPT"
        case "deepseek": return "DeepSeek"
        default: return part.prefix(1).uppercased() + part.dropFirst().lowercased()
        }
    }

    /// Die Reasoning-Stufe in den Worten der Claude-App.
    public static func effortLabel(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "minimal": return "Minimal"
        case "low": return L("Low", "Niedrig")
        case "medium": return L("Medium", "Mittel")
        case "high": return L("High", "Hoch")
        case "xhigh": return L("Very high", "Sehr hoch")
        case "max": return "Max"
        default: return nil
        }
    }

    /// Text für die Zeile, je nachdem, was in den Einstellungen eingeschaltet ist.
    public func label(showModel: Bool, showEffort: Bool) -> String? {
        var parts: [String] = []
        if showModel, let model { parts.append(model) }
        if showEffort, let effort { parts.append(effort) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Verteilung der Punkte links und rechts der Kamera-Aussparung.
public enum IslandLayout {
    public static func split(count: Int) -> (left: Int, right: Int) {
        let n = max(0, count)
        let left = (n + 1) / 2
        return (left, n - left)
    }
}
