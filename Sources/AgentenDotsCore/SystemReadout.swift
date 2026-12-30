import Foundation

/// Rechnen und Formatieren der kleinen Systemwerte in der Fußzeile (Arbeitsspeicher, Temperatur).
/// Das Auslesen selbst passiert in der App; hier steht nur, was sich ohne Mac prüfen lässt.
public enum SystemReadout {
    /// Belegter Arbeitsspeicher in Prozent, gerechnet wie "Verwendeter Speicher" in der Aktivitätsanzeige:
    /// Programmspeicher (ohne freigebbaren Anteil) plus reservierter plus komprimierter Speicher.
    public static func memoryPercent(
        internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64,
        pageSize: UInt64, totalBytes: UInt64
    ) -> Int? {
        guard totalBytes > 0, let used = memoryUsedBytes(
            internalPages: internalPages, purgeablePages: purgeablePages, wiredPages: wiredPages,
            compressorPages: compressorPages, pageSize: pageSize, totalBytes: totalBytes) else { return nil }
        let percent = used / Double(totalBytes) * 100
        guard percent.isFinite else { return nil }
        return Int(max(0, min(100, percent.rounded())))
    }

    /// Belegter Arbeitsspeicher in Bytes, nie mehr als der vorhandene.
    public static func memoryUsedBytes(
        internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64,
        pageSize: UInt64, totalBytes: UInt64
    ) -> Double? {
        guard totalBytes > 0, pageSize > 0 else { return nil }
        let app = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let used = (Double(app) + Double(wiredPages) + Double(compressorPages)) * Double(pageSize)
        guard used.isFinite else { return nil }
        return max(0, min(Double(totalBytes), used))
    }

    /// "6,6 GB": eine Nachkommastelle, auf Englisch mit Punkt.
    public static func gigabytes(_ bytes: Double) -> String {
        let tenths = Int((max(0, bytes) / 1_073_741_824 * 10).rounded())
        return "\(tenths / 10)\(L(".", ","))\(tenths % 10) GB"
    }

    /// Temperatur des Chips in Grad Celsius: Mittel der Chip-Sensoren ("tdie").
    /// Gibt es keine, das Mittel aller übrigen Sensoren außer Akku und Speicherchip. Unplausible Werte zählen nicht.
    public static func chipTemperature(_ sensors: [(name: String, celsius: Double)]) -> Int? {
        let plausible = sensors.filter { $0.celsius.isFinite && $0.celsius > 0 && $0.celsius < 130 }
        let die = plausible.filter { $0.name.lowercased().contains("tdie") }
        let pool = die.isEmpty
            ? plausible.filter { !$0.name.lowercased().contains("battery") && !$0.name.lowercased().contains("nand") }
            : die
        guard !pool.isEmpty else { return nil }
        return Int((pool.map(\.celsius).reduce(0, +) / Double(pool.count)).rounded())
    }

    /// Die grobe offizielle Stufe von macOS, falls keine Gradzahl lesbar ist.
    public static func thermalLabel(level: Int) -> String? {
        switch level {
        case 0: return "normal"
        case 1: return L("raised", "erhöht")
        case 2: return L("high", "hoch")
        case 3: return L("critical", "kritisch")
        default: return nil
        }
    }

    /// Freier Festplattenspeicher, gezählt wie im Finder (1 GB = 1 Milliarde Bytes):
    /// ab 10 GB ganze Zahlen ("23 GB frei"), darunter eine Nachkommastelle ("7,4 GB frei").
    public static func diskFree(_ bytes: Double) -> String {
        let gb = max(0, bytes) / 1_000_000_000
        if gb >= 9.95 { return "\(Int(gb.rounded())) GB " + L("free", "frei") }
        let tenths = Int((gb * 10).rounded())
        return "\(tenths / 10)\(L(".", ","))\(tenths % 10) GB " + L("free", "frei")
    }

    /// Der Text für die Fußzeile, zum Beispiel "RAM 78 % · 59 °C". Leer, wenn nichts anzuzeigen ist.
    public static func text(memoryPercent: Int?, memoryBytes: Double? = nil, temperature: Int?, thermalFallback: String?,
                            diskFreeBytes: Double? = nil) -> String {
        var parts: [String] = []
        var memory: [String] = []
        if let memoryPercent { memory.append("\(max(0, min(100, memoryPercent))) %") }
        if let memoryBytes { memory.append(gigabytes(memoryBytes)) }
        if !memory.isEmpty { parts.append("RAM " + memory.joined(separator: " · ")) }
        if let temperature {
            parts.append("\(temperature) °C")
        } else if let thermalFallback, !thermalFallback.isEmpty {
            parts.append("Temp. \(thermalFallback)")
        }
        if let diskFreeBytes, diskFreeBytes.isFinite { parts.append(diskFree(diskFreeBytes)) }
        return parts.joined(separator: " · ")
    }
}
