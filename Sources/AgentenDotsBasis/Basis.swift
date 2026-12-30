import Foundation

// Der kleine, selten geänderte Grundstock, den AgentenDots und der getrennte Leser für Chat und Cowork teilen.
//
// Der Leser hängt nur von diesem Teil ab. Das ist Absicht: macOS knüpft seine Erlaubnis für die Bedienungshilfen
// an genau eine Fassung des Programms. Solange sich hier und im Leser selbst nichts ändert, bleibt der Leser bei
// Updates von AgentenDots derselbe, und die Erlaubnis bleibt bestehen. Änderungen hier also nur, wenn nötig.

public enum SessionStatus: String, Sendable {
    /// Gelb: der Agent arbeitet.
    case working
    /// Orange: der Nutzer muss etwas entscheiden.
    case needsDecision
    /// Grün: fertig, nichts offen.
    case done
}

public enum Validation {
    /// Nur ASCII-Buchstaben, Ziffern, `_` und `-`.
    public static func isIdentifier(_ s: String, maxLength: Int) -> Bool {
        guard !s.isEmpty, s.utf8.count <= maxLength else { return false }
        return s.utf8.allSatisfy { c in
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x2D
        }
    }

    /// Sitzungs-ID der Desktop-App: `local_` gefolgt von 1 bis 64 Zeichen aus Buchstaben, Ziffern und `-`.
    public static func isHostSession(_ s: String) -> Bool {
        let prefix = "local_"
        guard s.hasPrefix(prefix) else { return false }
        let rest = String(s.dropFirst(prefix.count))
        return isIdentifier(rest, maxLength: 64) && !rest.contains("_")
    }

    /// Ein Projektordner: absoluter Pfad ohne Steuerzeichen und ohne "..", höchstens 512 Zeichen.
    public static func folderPath(_ s: String) -> String? {
        guard s.hasPrefix("/"), s.count <= 512, s.count > 1 else { return nil }
        guard !s.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }) else { return nil }
        guard !s.split(separator: "/").contains("..") else { return nil }
        return s
    }

    /// Kürzt auf druckbare ASCII-Zeichen.
    public static func printable(_ s: String, maxLength: Int) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }.prefix(maxLength)))
    }
}

/// Liest den Sitzungstitel aus der Datei, die die Claude-App je Sitzung führt.
public enum TitleParser {
    public static let maxFileBytes = 4 * 1024 * 1024
    public static let maxTitleLength = 80

    public static func title(fromSessionFile data: Data) -> String? {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any],
              let raw = dict["title"] as? String else { return nil }
        return clean(raw)
    }

    /// Entfernt Steuerzeichen und Zeilenumbrüche und kürzt.
    public static func clean(_ raw: String) -> String? {
        let scalars = raw.unicodeScalars.map { s -> Unicode.Scalar in
            (s.properties.generalCategory == .control || s.properties.generalCategory == .format
                || s.properties.generalCategory == .lineSeparator || s.properties.generalCategory == .paragraphSeparator) ? " " : s
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(maxTitleLength))
    }
}
