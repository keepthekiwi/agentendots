import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Systemwerte in der Fußzeile", .german)
struct SystemReadoutTests {
    @Test("Arbeitsspeicher: Rechnung wie in der Aktivitätsanzeige")
    func memory() {
        // 8 GB, 16-KB-Seiten: 6 GB belegt = 75 %
        let page: UInt64 = 16384, total: UInt64 = 8 * 1_073_741_824
        let sixGB = 6 * 1_073_741_824 / page
        #expect(SystemReadout.memoryPercent(internalPages: sixGB - 100_000 + 20_000, purgeablePages: 20_000, wiredPages: 60_000,
                                            compressorPages: 40_000, pageSize: page, totalBytes: total) == 75)
        #expect(SystemReadout.memoryPercent(internalPages: 0, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                            pageSize: page, totalBytes: total) == 0)
    }

    @Test("Arbeitsspeicher: unsinnige Zähler führen nie zu Werten außerhalb von 0 bis 100")
    func memoryBounds() {
        let page: UInt64 = 16384, total: UInt64 = 8 * 1_073_741_824
        #expect(SystemReadout.memoryPercent(internalPages: .max / 2, purgeablePages: 0, wiredPages: .max / 2, compressorPages: 0,
                                            pageSize: page, totalBytes: total) == 100)
        // Mehr freigebbar als belegt gemeldet: kein Unterlauf.
        #expect(SystemReadout.memoryPercent(internalPages: 10, purgeablePages: 500, wiredPages: 0, compressorPages: 0,
                                            pageSize: page, totalBytes: total) == 0)
        #expect(SystemReadout.memoryPercent(internalPages: 1, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                            pageSize: 0, totalBytes: total) == nil)
        #expect(SystemReadout.memoryPercent(internalPages: 1, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                            pageSize: page, totalBytes: 0) == nil)
    }

    @Test("Temperatur: Mittel der Chip-Sensoren, Akku und Speicherchip zählen nicht")
    func temperature() {
        let sensors: [(name: String, celsius: Double)] = [
            ("PMU tdie1", 58), ("PMU tdie2", 60), ("PMU2 tdie1", 56), ("PMU tdev3", 44), ("gas gauge battery", 35), ("NAND CH0 temp", 52),
        ]
        #expect(SystemReadout.chipTemperature(sensors) == 58)
    }

    @Test("Temperatur: ohne Chip-Sensoren die übrigen, ohne brauchbare Werte gar nichts")
    func temperatureFallbacks() {
        #expect(SystemReadout.chipTemperature([("PMU tdev1", 40), ("PMU tdev2", 50), ("gas gauge battery", 30)]) == 45)
        #expect(SystemReadout.chipTemperature([("gas gauge battery", 30), ("NAND CH0 temp", 50)]) == nil)
        #expect(SystemReadout.chipTemperature([]) == nil)
        #expect(SystemReadout.chipTemperature([("PMU tdie1", -40), ("PMU tdie2", 900), ("PMU tdie3", .nan), ("PMU tdie4", .infinity)]) == nil)
        // Ein Ausreißer verfälscht das Mittel nicht.
        #expect(SystemReadout.chipTemperature([("PMU tdie1", 60), ("PMU tdie2", 5000)]) == 60)
    }

    @Test("Text für die Fußzeile")
    func text() {
        #expect(SystemReadout.text(memoryPercent: 78, temperature: 59, thermalFallback: "normal") == "RAM 78 % · 59 °C")
        #expect(SystemReadout.text(memoryPercent: 78, temperature: nil, thermalFallback: nil) == "RAM 78 %")
        #expect(SystemReadout.text(memoryPercent: nil, temperature: 59, thermalFallback: nil) == "59 °C")
        #expect(SystemReadout.text(memoryPercent: nil, temperature: nil, thermalFallback: "erhöht") == "Temp. erhöht")
        #expect(SystemReadout.text(memoryPercent: nil, temperature: nil, thermalFallback: nil) == "")
        // Freier Festplattenspeicher steht am Ende und ist einzeln zeigbar.
        #expect(SystemReadout.text(memoryPercent: 78, temperature: 59, thermalFallback: nil, diskFreeBytes: 23_400_000_000) == "RAM 78 % · 59 °C · 23 GB frei")
        #expect(SystemReadout.text(memoryPercent: nil, temperature: nil, thermalFallback: nil, diskFreeBytes: 7_440_000_000) == "7,4 GB frei")
        #expect(SystemReadout.diskFree(9_960_000_000) == "10 GB frei")
        #expect(SystemReadout.diskFree(0) == "0,0 GB frei")
        #expect(SystemReadout.diskFree(-5) == "0,0 GB frei")
        #expect(SystemReadout.diskFree(512_000_000_000) == "512 GB frei")
        #expect(SystemReadout.text(memoryPercent: 250, temperature: nil, thermalFallback: nil) == "RAM 100 %")
    }

    @Test("Arbeitsspeicher in GB: eine Nachkommastelle, einzeln oder zusammen mit Prozent")
    func gigabytes() {
        #expect(SystemReadout.gigabytes(6.64 * 1_073_741_824) == "6,6 GB")
        #expect(SystemReadout.gigabytes(0) == "0,0 GB")
        #expect(SystemReadout.gigabytes(15.96 * 1_073_741_824) == "16,0 GB")
        #expect(SystemReadout.gigabytes(-5) == "0,0 GB")
        let gb = 6.6 * 1_073_741_824
        #expect(SystemReadout.text(memoryPercent: 83, memoryBytes: gb, temperature: 60, thermalFallback: nil) == "RAM 83 % · 6,6 GB · 60 °C")
        #expect(SystemReadout.text(memoryPercent: nil, memoryBytes: gb, temperature: nil, thermalFallback: nil) == "RAM 6,6 GB")
        #expect(SystemReadout.text(memoryPercent: 83, memoryBytes: nil, temperature: nil, thermalFallback: nil) == "RAM 83 %")
        let page: UInt64 = 16384, total: UInt64 = 8 * 1_073_741_824
        #expect(SystemReadout.memoryUsedBytes(internalPages: .max / 2, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                              pageSize: page, totalBytes: total) == Double(total))
    }

    @Test("Grobe Stufe von macOS als Ersatz")
    func thermal() {
        #expect(SystemReadout.thermalLabel(level: 0) == "normal")
        #expect(SystemReadout.thermalLabel(level: 3) == "kritisch")
        #expect(SystemReadout.thermalLabel(level: 9) == nil)
    }
}
