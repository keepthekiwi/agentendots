import Foundation

/// Liest die Ereignisdatei und meldet neue Zeilen. Arbeitet ereignisgesteuert:
/// Das System weckt die App nur, wenn sich die Datei ändert. Es gibt keine Abfrage im Takt.
@MainActor
public final class EventWatcher {
    private let dir: URL
    private var logFD: Int32 = -1
    private var dirFD: Int32 = -1
    private var logSource: DispatchSourceFileSystemObject?
    private var dirSource: DispatchSourceFileSystemObject?
    private var buffer = LineBuffer()
    private var retry: Timer?
    public var onEvents: (([HookEvent]) -> Void)?

    private var logPath: String { dir.appendingPathComponent("events.log").path }
    private var oldLogPath: String { dir.appendingPathComponent("events.log.1").path }

    public init(dir: URL) {
        self.dir = dir
    }

    public func start() {
        replay(path: oldLogPath)
        openDirectory()
        openLog()
    }

    public func stop() {
        retry?.invalidate()
        retry = nil
        closeLog()
        dirSource?.cancel()
        dirSource = nil
        dirFD = -1
    }

    /// Liest die vorige, bereits rotierte Datei einmal ein, damit nach einem Neustart nichts fehlt.
    private func replay(path: String) {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard isOwnRegularFile(fd) else { return }
        var local = LineBuffer()
        deliver(readAll(fd, into: &local))
    }

    private func openDirectory() {
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else {
            // Der Ordner fehlt noch (App vor der Einrichtung gestartet): gelegentlich erneut versuchen.
            retry?.invalidate()
            let timer = Timer(timeInterval: 30, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.openDirectory()
                    self?.openLog()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            retry = timer
            return
        }
        dirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.directoryChanged() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        dirSource = source
    }

    private func directoryChanged() {
        if logFD < 0 {
            openLog()
            return
        }
        // Wurde die Datei ersetzt, ohne dass wir es über die Datei selbst erfahren haben?
        var mine = stat(), current = stat()
        if fstat(logFD, &mine) == 0, lstat(logPath, &current) == 0, mine.st_ino != current.st_ino {
            drain()
            closeLog()
            openLog()
        }
    }

    private func openLog() {
        guard logFD < 0 else { return }
        let fd = open(logPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        guard isOwnRegularFile(fd) else {
            close(fd)
            return
        }
        logFD = fd
        buffer = LineBuffer()
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.extend, .write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let flags = source?.data ?? []
            MainActor.assumeIsolated { self?.logChanged(flags) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        logSource = source
        drain()
    }

    private func logChanged(_ flags: DispatchSource.FileSystemEvent) {
        drain()
        if flags.contains(.delete) || flags.contains(.rename) {
            closeLog()
            openLog()
        }
    }

    private func closeLog() {
        logSource?.cancel()
        logSource = nil
        logFD = -1
    }

    private func drain() {
        guard logFD >= 0 else { return }
        deliver(readAll(logFD, into: &buffer))
    }

    private func deliver(_ events: [HookEvent]) {
        if !events.isEmpty { onEvents?(events) }
    }

    /// Nur gewöhnliche Dateien des eigenen Benutzers werden gelesen.
    private func isOwnRegularFile(_ fd: Int32) -> Bool {
        var info = stat()
        guard fstat(fd, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG && info.st_uid == getuid()
    }

    private func readAll(_ fd: Int32, into lineBuffer: inout LineBuffer) -> [HookEvent] {
        var events: [HookEvent] = []
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            for line in lineBuffer.append(Data(chunk[0..<n])) {
                if let e = EventParser.parse(line: line) { events.append(e) }
            }
        }
        return events
    }
}
