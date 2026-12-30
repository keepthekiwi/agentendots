import Foundation

/// Lila Markierung "Bescheid geben, wenn fertig".
///
/// Jeder Rechtsklick auf eine Sitzung schaltet eine Stufe weiter:
/// keine Markierung → ein Ring (dauerhaft) → zwei Ringe (einmalig) → keine Markierung.
/// Wird eine markierte Sitzung fertig, erscheint neben der Insel die Blase "ready".
public struct SessionMarks: Sendable, Equatable {
    public enum Level: Int, Sendable {
        case none = 0
        /// Ein Ring: Die Markierung bleibt. Die Blase kommt jedes Mal wieder, wenn die Sitzung fertig wird.
        case keep = 1
        /// Zwei Ringe: Nach dem Klick auf die Blase verschwinden Blase und Markierung.
        case once = 2

        var next: Level {
            switch self {
            case .none: return .keep
            case .keep: return .once
            case .once: return .none
            }
        }
    }

    public static let maxRemembered = 100

    private var levels: [String: Level] = [:]
    /// Sitzungen, deren Blase für die laufende Fertig-Phase schon angeklickt wurde.
    private var acknowledged: Set<String> = []

    public init() {}

    /// Übernimmt gespeicherte Markierungen. Ungültiges wird verworfen.
    public init(stored: [String: Int]) {
        for (id, raw) in stored.sorted(by: { $0.key < $1.key }).prefix(Self.maxRemembered) {
            guard Validation.isIdentifier(id, maxLength: 90), let level = Level(rawValue: raw), level != .none else { continue }
            levels[id] = level
        }
    }

    /// Zum Speichern.
    public var stored: [String: Int] {
        levels.mapValues(\.rawValue)
    }

    public func level(_ id: String) -> Level {
        levels[id] ?? .none
    }

    /// Schaltet die Markierung einer Sitzung eine Stufe weiter und gibt die neue Stufe zurück.
    @discardableResult
    public mutating func cycle(_ id: String) -> Level {
        guard Validation.isIdentifier(id, maxLength: 90) else { return .none }
        let next = level(id).next
        if next == .none {
            levels[id] = nil
        } else if levels[id] != nil || levels.count < Self.maxRemembered {
            levels[id] = next
        }
        // Eine frisch gesetzte Markierung meldet sich auch dann, wenn die Sitzung gerade schon fertig ist.
        acknowledged.remove(id)
        return level(id)
    }

    /// Gleicht mit dem aktuellen Stand ab: Verschwundene Sitzungen verlieren ihre Markierung,
    /// und sobald eine Sitzung nicht mehr fertig ist, darf ihre Blase beim nächsten Mal wieder erscheinen.
    /// `awaited`: Zeilen, die nur noch nicht gelesen sind. Sie behalten alles.
    public mutating func sync(statuses: [String: SessionStatus], awaited: (String) -> Bool = { _ in false }) {
        levels = levels.filter { statuses[$0.key] != nil || awaited($0.key) }
        acknowledged = acknowledged.filter { statuses[$0] == .done || (statuses[$0] == nil && awaited($0)) }
    }

    /// Ob für diese Sitzung gerade die Blase "ready" gilt.
    public func isReady(_ id: String, status: SessionStatus) -> Bool {
        status == .done && level(id) != .none && !acknowledged.contains(id)
    }

    /// Klick auf die Blase: Bei "einmalig" verschwindet die Markierung, bei "dauerhaft" nur die Blase.
    public mutating func acknowledge(_ id: String) {
        switch level(id) {
        case .none: break
        case .keep: acknowledged.insert(id)
        case .once: levels[id] = nil
        }
    }
}
