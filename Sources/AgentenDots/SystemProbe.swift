import Foundation
import IOKit
import AgentenDotsCore

// Temperatursensoren: macOS bietet dafür keine offizielle Schnittstelle. Diese Funktionen gehören zu macOS,
// sind aber nicht dokumentiert und können mit einem Systemupdate wegfallen. Dann zeigt die App die grobe
// offizielle Stufe (normal, erhöht, hoch, kritisch). Gelesen wird nur lokal, ohne zusätzliche Berechtigung.
@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ client: AnyObject, _ match: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: AnyObject, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: AnyObject, _ field: Int32) -> Double

/// Liest Arbeitsspeicher-Auslastung und Temperatur des Mac. Gemessen wird nur auf Anforderung,
/// also nur solange die Liste der Insel offen ist.
@MainActor
final class SystemProbe {
    private let host = mach_host_self()
    /// Die Verbindung zu den Sensoren muss so lange leben wie die Sensoren selbst.
    /// Gibt man sie früher frei, stürzt der nächste Lesezugriff ab.
    private var client: AnyObject?
    private var sensors: [(name: String, service: AnyObject)]?

    func memoryPercent() -> Int? {
        memory()?.percent
    }

    /// Belegung in Prozent und in Bytes aus einer einzigen Systemabfrage.
    func memory() -> (percent: Int, bytes: Double)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let total = ProcessInfo.processInfo.physicalMemory
        let i = UInt64(stats.internal_page_count), p = UInt64(stats.purgeable_count)
        let w = UInt64(stats.wire_count), c = UInt64(stats.compressor_page_count)
        guard let percent = SystemReadout.memoryPercent(internalPages: i, purgeablePages: p, wiredPages: w, compressorPages: c,
                                                        pageSize: UInt64(pageSize), totalBytes: total),
              let bytes = SystemReadout.memoryUsedBytes(internalPages: i, purgeablePages: p, wiredPages: w, compressorPages: c,
                                                        pageSize: UInt64(pageSize), totalBytes: total) else { return nil }
        return (percent, bytes)
    }

    /// Nur für Prüfungen: der eigene Speicherbedarf, so wie ihn die Aktivitätsanzeige nennt, in MB.
    func ownFootprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }

    func temperature() -> Int? {
        let list = sensors ?? findSensors()
        sensors = list
        var readings: [(name: String, celsius: Double)] = []
        for sensor in list {
            // Ereignistyp 15 ist "Temperatur", das Feld darin der Wert in Grad Celsius.
            guard let event = IOHIDServiceClientCopyEvent(sensor.service, 15, 0, 0)?.takeRetainedValue() else { continue }
            readings.append((sensor.name, IOHIDEventGetFloatValue(event, 15 << 16)))
        }
        return SystemReadout.chipTemperature(readings)
    }

    /// Freier Platz auf der Festplatte in Bytes, so wie ihn der Finder nennt. Der Wert ändert sich langsam,
    /// darum wird höchstens alle 30 Sekunden neu gefragt.
    func diskFreeBytes() -> Double? {
        let now = Date().timeIntervalSince1970
        if let cached = diskCache, now - cached.at < 30 { return cached.bytes }
        let url = URL(fileURLWithPath: NSHomeDirectory())
        var bytes: Double?
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, v > 0 {
            bytes = Double(v)
        } else if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            bytes = Double(v)
        }
        if let bytes { diskCache = (now, bytes) }
        return bytes
    }
    private var diskCache: (at: Double, bytes: Double)?

    var thermalFallback: String? {
        SystemReadout.thermalLabel(level: ProcessInfo.processInfo.thermalState.rawValue)
    }

    private func findSensors() -> [(name: String, service: AnyObject)] {
        guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return [] }
        self.client = client
        // Anbieterseite 0xff00, Verwendung 5: Temperatursensoren.
        _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let services = (IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as? [AnyObject]) ?? []
        let all = services.prefix(128).map { service -> (name: String, service: AnyObject) in
            let name = (IOHIDServiceClientCopyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String) ?? ""
            return (String(name.prefix(64)), service)
        }
        // Sparsam: später werden nur die Chip-Sensoren abgefragt, nicht alle.
        let chip = all.filter { $0.name.lowercased().contains("tdie") }
        return chip.isEmpty ? all : chip
    }
}
