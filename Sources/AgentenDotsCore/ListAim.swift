import CoreGraphics

/// Ob die Maus auf dem Weg zur Liste neben der Insel ist.
///
/// Der Weg von einer Zeile zur Liste führt über den Rand der Insel und oft schräg über andere Zeilen.
/// Solange die Maus auf die Liste zuläuft, bleibt die Liste deshalb stehen. Geprüft wird ein Dreieck:
/// die Spitze ist die letzte Stelle der Maus, die Grundseite die zugewandte Kante der Liste.
/// Liegt die neue Stelle darin, läuft die Maus auf die Liste zu.
/// Koordinaten wie bei macOS: y wächst nach oben.
public enum ListAim {
    /// Ab diesem Weg (in Punkten) wird die Richtung neu beurteilt. Kürzere Wege können Zittern sein.
    public static let step: CGFloat = 4

    /// `slack` verlängert die Kante der Liste oben und unten, damit ein leicht schiefer Weg noch zählt.
    public static func isHeading(from last: CGPoint, to point: CGPoint, list: CGRect, slack: CGFloat = 16) -> Bool {
        let low = list.minY - slack, high = list.maxY + slack
        let edge: CGFloat
        if last.x <= list.minX {
            edge = list.minX
        } else if last.x >= list.maxX {
            edge = list.maxX
        } else {
            // Schon auf Höhe der Liste: Es zählt nur noch, ob die Maus senkrecht bei ihr bleibt.
            return point.y >= low && point.y <= high
        }
        let total = edge - last.x
        guard total != 0 else { return point.y >= low && point.y <= high }
        // Anteil des Wegs bis zur Kante. Null oder weniger heißt: seitwärts oder von der Liste weg.
        let t = (point.x - last.x) / total
        guard t > 0 else { return false }
        if t >= 1 { return point.y >= low && point.y <= high }
        let lowAt = last.y + t * (low - last.y), highAt = last.y + t * (high - last.y)
        return point.y >= lowAt && point.y <= highAt
    }
}
