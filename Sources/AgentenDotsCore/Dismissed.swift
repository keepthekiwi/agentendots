import Foundation

/// Vom Nutzer geschlossene Punkte. Ein geschlossener Punkt bleibt weg, auch nach einem Neustart der App,
/// bis die Sitzung sich mit etwas Neuem meldet.
public struct DismissedSessions: Sendable, Equatable {
    public static let maxRemembered = 200
    /// Länger als einen Tag muss sich niemand an einen geschlossenen Punkt erinnern.
    public static let lifetime: Double = 24 * 3600

    /// Sitzung → Zeitpunkt des Schließens.
    public private(set) var closedAt: [String: Double] = [:]

    public init() {}

    public init(stored: [String: Double]) {
        for (id, ts) in stored.sorted(by: { $0.value > $1.value }).prefix(Self.maxRemembered) {
            guard Validation.isIdentifier(id, maxLength: 90), ts.isFinite, ts > 0 else { continue }
            closedAt[id] = ts
        }
    }

    public var stored: [String: Double] { closedAt }

    public mutating func dismiss(_ id: String, now: Double) {
        guard Validation.isIdentifier(id, maxLength: 90) else { return }
        closedAt[id] = now
        if closedAt.count > Self.maxRemembered, let oldest = closedAt.min(by: { $0.value < $1.value }) {
            closedAt[oldest.key] = nil
        }
    }

    /// Ob eine Sitzung verborgen bleibt: Sie wurde geschlossen und hat seitdem nichts Neues gemeldet.
    public func hides(_ id: String, lastEvent: Double) -> Bool {
        guard let ts = closedAt[id] else { return false }
        return lastEvent <= ts
    }

    /// Vergisst Einträge, die älter als ein Tag sind oder deren Sitzung sich inzwischen neu gemeldet hat.
    @discardableResult
    public mutating func prune(now: Double, lastEvents: [String: Double]) -> Bool {
        let before = closedAt.count
        closedAt = closedAt.filter { id, ts in
            if now - ts > Self.lifetime { return false }
            if let last = lastEvents[id], last > ts { return false }
            return true
        }
        return closedAt.count != before
    }
}
