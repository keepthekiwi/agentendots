import Foundation

/// Ein Ereignis, wie es das Hook-Skript als eine Zeile schreibt.
/// Es enthält bewusst keine Prompt-Texte und keine Werkzeug-Eingaben.
public struct HookEvent: Sendable, Equatable {
    public var name: String
    public var session: String
    /// Sitzungs-ID der Claude-Desktop-App (`local_…`), falls gültig.
    public var host: String?
    public var tool: String
    public var notification: String
    public var agent: String
    public var reason: String
    /// Der Zug endet mit einer Rückfrage an den Nutzer.
    public var hasAsk: Bool
    public var backgroundTasks: Int
    /// Füllstand des Kontextfensters in Token, falls das Hook-Skript ihn mitgeliefert hat.
    public var contextTokens: Int?
    /// Art des Subagenten, zum Beispiel "general-purpose" (nur bei Ereignissen aus einem Subagenten).
    public var agentType: String = ""
    /// Kurzbeschreibung der Aufgabe eines Subagenten, sein Modell und seine Reasoning-Stufe.
    public var agentName: String = ""
    public var agentModel: String = ""
    public var agentEffort: String = ""
    /// Modell und Reasoning-Stufe der Sitzung selbst, wie sie im Protokoll stehen ("claude-opus-5-5", "medium").
    /// Leer, wenn das Hook-Skript sie nicht mitgeliefert hat.
    public var model: String = ""
    public var effort: String = ""
    /// Titel der Sitzung, wie ihn der Leser der Seitenleiste mitliefert (nur bei Cowork). Leer, wenn unbekannt.
    public var title: String = ""
    /// Woher die Sitzung kommt, zum Beispiel "claude-desktop" oder "claude-vscode".
    public var origin: String = ""
    /// Projektordner der Sitzung (nur bei VS Code), als geprüfter absoluter Pfad.
    public var folder: String = ""
    public var timestamp: Double

    public init(
        name: String, session: String, host: String? = nil, tool: String = "", notification: String = "",
        agent: String = "", reason: String = "", hasAsk: Bool = false, backgroundTasks: Int = 0,
        contextTokens: Int? = nil, timestamp: Double
    ) {
        self.name = name
        self.session = session
        self.host = host
        self.tool = tool
        self.notification = notification
        self.agent = agent
        self.reason = reason
        self.hasAsk = hasAsk
        self.backgroundTasks = backgroundTasks
        self.contextTokens = contextTokens
        self.timestamp = timestamp
    }
}


public enum EventParser {
    /// Längere Zeilen werden verworfen. Das Hook-Skript schreibt weit kürzere.
    public static let maxLineBytes = 4096

    /// Liest eine Zeile. Alles Unerwartete führt zu `nil`, nie zu einem Absturz.
    public static func parse(line: Data) -> HookEvent? {
        guard !line.isEmpty, line.count <= maxLineBytes else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: line),
              let d = object as? [String: Any] else { return nil }
        guard let version = d["v"] as? NSNumber, version.intValue == 1 else { return nil }
        guard let rawName = d["e"] as? String, Validation.isIdentifier(rawName, maxLength: 40) else { return nil }
        guard let session = d["s"] as? String, Validation.isIdentifier(session, maxLength: 80) else { return nil }
        guard let ts = (d["ts"] as? NSNumber)?.doubleValue, ts.isFinite, ts > 0, ts < 1e11 else { return nil }

        let hostRaw = d["h"] as? String ?? ""
        let host = Validation.isHostSession(hostRaw) ? hostRaw : nil
        let background = (d["b"] as? NSNumber)?.intValue ?? 0
        var context: Int?
        if let raw = d["c"] as? NSNumber, !(d["c"] is Bool), raw.doubleValue.isFinite, raw.doubleValue >= 0, raw.doubleValue <= 100_000_000 {
            context = raw.intValue
        }

        var event = HookEvent(
            name: rawName,
            session: session,
            host: host,
            tool: Validation.printable(d["t"] as? String ?? "", maxLength: 80),
            notification: Validation.printable(d["n"] as? String ?? "", maxLength: 40),
            agent: Validation.printable(d["a"] as? String ?? "", maxLength: 80),
            reason: Validation.printable(d["r"] as? String ?? "", maxLength: 40),
            hasAsk: (d["q"] as? Bool) ?? false,
            backgroundTasks: max(0, min(background, 1000)),
            contextTokens: context,
            timestamp: ts
        )
        event.origin = Validation.printable(d["o"] as? String ?? "", maxLength: 24)
        event.agentType = Validation.printable(d["at"] as? String ?? "", maxLength: 40)
        // Die Beschreibung ist freier Text und darf Umlaute enthalten: Steuerzeichen raus, auf 60 Zeichen gekürzt.
        event.agentName = TitleParser.clean(d["ad"] as? String ?? "").map { String($0.prefix(60)) } ?? ""
        event.agentModel = Validation.printable(d["am"] as? String ?? "", maxLength: 40)
        event.agentEffort = Validation.printable(d["ae"] as? String ?? "", maxLength: 12)
        event.model = Validation.printable(d["m"] as? String ?? "", maxLength: 60)
        event.effort = Validation.printable(d["ef"] as? String ?? "", maxLength: 12)
        event.folder = Validation.folderPath(d["d"] as? String ?? "") ?? ""
        event.title = TitleParser.clean(d["ct"] as? String ?? "") ?? ""
        return event
    }
}

/// Zerlegt angehängte Bytes in Zeilen und verwirft überlange Zeilen, ohne unbegrenzt Speicher zu belegen.
public struct LineBuffer: Sendable {
    private var pending = Data()
    private var skipping = false
    public let maxLine: Int

    public init(maxLine: Int = EventParser.maxLineBytes) {
        self.maxLine = maxLine
    }

    public mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = []
        var start = chunk.startIndex
        while start < chunk.endIndex, let newline = chunk[start...].firstIndex(of: 0x0A) {
            let part = chunk[start..<newline]
            if skipping {
                skipping = false
            } else if pending.count + part.count <= maxLine {
                pending.append(part)
                if !pending.isEmpty { lines.append(pending) }
            }
            pending = Data()
            start = chunk.index(after: newline)
        }
        if start < chunk.endIndex, !skipping {
            let rest = chunk[start...]
            if pending.count + rest.count > maxLine {
                skipping = true
                pending = Data()
            } else {
                pending.append(rest)
            }
        }
        return lines
    }
}
