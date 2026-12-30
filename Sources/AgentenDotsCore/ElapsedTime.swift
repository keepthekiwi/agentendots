import Foundation

/// Laufzeit eines Subagenten als Text, zum Beispiel "0:45", "12:34" oder "1:02:15".
public enum ElapsedTime {
    /// Länger wird nicht gezählt (99 Stunden).
    public static let maxSeconds = 99 * 3600 + 59 * 60 + 59

    /// Minuten und Sekunden, ab einer Stunde zusätzlich die Stunden. Unsinnige und negative Werte gelten als null.
    public static func label(seconds: Double) -> String {
        let total = seconds.isFinite ? Int(max(0, min(seconds, Double(maxSeconds)))) : 0
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }

    /// Text der Spalte "Zustand" für einen Subagenten: Solange er arbeitet, steht dort seine Laufzeit.
    /// Wartet er auf eine Entscheidung, bleibt der Hinweis stehen, denn der ist wichtiger als die Zeit.
    /// Ohne bekannten Beginn oder bei ausgeschalteter Anzeige steht dort der übliche Text.
    public static func statusText(status: SessionStatus, started: Double?, now: Double, enabled: Bool) -> String {
        guard enabled, status == .working, let started, started > 0 else { return StatusSummary.label(for: status) }
        return label(seconds: now - started)
    }

    /// Ob die Spalte gerade eine laufende Zeit zeigt (dann muss sie jede Sekunde neu gezeichnet werden).
    public static func isTicking(status: SessionStatus, started: Double?, enabled: Bool) -> Bool {
        enabled && status == .working && (started ?? 0) > 0
    }
}
