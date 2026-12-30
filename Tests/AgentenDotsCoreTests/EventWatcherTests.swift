import Foundation
import Testing
@testable import AgentenDotsCore

/// Prüft das Mitlesen der Ereignisdatei an einem echten Ordner: vorhandene Zeilen, neue Zeilen, Dateiwechsel.
@MainActor
@Suite("Ereignisdatei mitlesen", .serialized)
struct EventWatcherTests {
    let dir: URL
    var log: URL { dir.appendingPathComponent("events.log") }
    var oldLog: URL { dir.appendingPathComponent("events.log.1") }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agentendots-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func line(_ name: String, _ host: String, _ ts: Double) -> String {
        #"{"v":1,"ts":\#(ts),"e":"\#(name)","s":"s","h":"\#(host)","t":"","n":"","a":"","r":"","q":false,"b":0}"# + "\n"
    }

    func append(_ text: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    /// Wartet, bis die Bedingung gilt, höchstens zwei Sekunden.
    func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("Vorhandene Zeilen werden beim Start gelesen, auch aus der rotierten Datei, in der richtigen Reihenfolge")
    func readsExisting() async throws {
        try append(line("UserPromptSubmit", "local_alt", 1), to: oldLog)
        try append(line("UserPromptSubmit", "local_a", 2) + line("Stop", "local_a", 3), to: log)
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        #expect(seen.map(\.host) == ["local_alt", "local_a", "local_a"])
        #expect(seen.last?.name == "Stop")
    }

    @Test("Neue Zeilen kommen ohne Abfrage im Takt an")
    func picksUpAppends() async throws {
        try append(line("UserPromptSubmit", "local_a", 1), to: log)
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        try append(line("PermissionRequest", "local_a", 2), to: log)
        await wait { seen.count == 2 }
        #expect(seen.map(\.name) == ["UserPromptSubmit", "PermissionRequest"])
        // Eine Zeile, die in zwei Teilen geschrieben wird, zählt erst, wenn sie vollständig ist.
        let whole = line("Stop", "local_a", 3)
        try append(String(whole.prefix(20)), to: log)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(seen.count == 2)
        try append(String(whole.dropFirst(20)), to: log)
        await wait { seen.count == 3 }
        #expect(seen.last?.name == "Stop")
    }

    @Test("Die Datei entsteht erst nach dem Start")
    func fileAppearsLater() async throws {
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        try append(line("UserPromptSubmit", "local_spaet", 1), to: log)
        await wait { seen.count == 1 }
        #expect(seen.first?.host == "local_spaet")
    }

    @Test("Dateiwechsel: nichts geht verloren, nichts kommt doppelt")
    func rotation() async throws {
        try append(line("UserPromptSubmit", "local_a", 1), to: log)
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        for round in 0..<5 {
            // So rotiert das Hook-Skript: alte Datei umbenennen, dann in eine neue schreiben.
            try append(line("PreToolUse", "local_a", Double(10 * round + 2)), to: log)
            _ = try? FileManager.default.removeItem(at: oldLog)
            try FileManager.default.moveItem(at: log, to: oldLog)
            try append(line("Stop", "local_a", Double(10 * round + 3)), to: log)
            let expected = 1 + 2 * (round + 1)
            await wait { seen.count >= expected }
            #expect(seen.count == expected)
        }
        #expect(seen.last?.name == "Stop")
        #expect(seen.filter { $0.name == "PreToolUse" }.count == 5)
    }

    @Test("Ein symbolischer Link an Stelle der Datei wird nicht gelesen")
    func ignoresSymlink() async throws {
        let target = dir.appendingPathComponent("fremd.txt")
        try append(line("UserPromptSubmit", "local_fremd", 1), to: target)
        try FileManager.default.createSymbolicLink(at: log, withDestinationURL: target)
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        try? await Task.sleep(for: .milliseconds(80))
        #expect(seen.isEmpty)
    }

    @Test("Müll in der Datei stört die gültigen Zeilen nicht")
    func garbage() async throws {
        let junk = "kaputt\n" + String(repeating: "x", count: 20_000) + "\n{\"v\":1}\n\n"
        try append(junk + line("UserPromptSubmit", "local_a", 1) + junk + line("Stop", "local_a", 2), to: log)
        var seen: [HookEvent] = []
        let watcher = EventWatcher(dir: dir)
        watcher.onEvents = { seen += $0 }
        watcher.start()
        defer { watcher.stop() }
        #expect(seen.map(\.name) == ["UserPromptSubmit", "Stop"])
    }
}
