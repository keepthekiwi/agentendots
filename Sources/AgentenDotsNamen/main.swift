import AgentenDotsCore
import Foundation

// Der Helfer zum Umbenennen, ein XPC-Dienst im Paket von AgentenDots. macOS startet ihn erst, wenn ein Name geändert wird,
// und nur AgentenDots kann ihn ansprechen. Er hat eine eigene Sandbox: Schreiben darf er nur im Ordner der Sitzungen von
// Claude Code, Netzwerk hat er keines. AgentenDots selbst behält damit reinen Lesezugriff. Danach beendet er sich.

final class NameService: NSObject, NSXPCListenerDelegate, NameHelper, @unchecked Sendable {
    private let lock = NSLock()
    private var connections = 0

    /// Der echte Benutzerordner. In der Sandbox zeigt `NSHomeDirectory()` auf den Container.
    private static let projects: URL? = {
        guard let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir else { return nil }
        // Die Testfassung hat einen eigenen Ordner und kommt an die echten Sitzungen nicht heran.
        let folder = Bundle.main.object(forInfoDictionaryKey: "APProjects") as? String ?? SessionNaming.projects
        return URL(fileURLWithPath: String(cString: home), isDirectory: true).appendingPathComponent(folder, isDirectory: true)
    }()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: NameHelper.self)
        connection.exportedObject = self
        lock.withLock { connections += 1 }
        connection.invalidationHandler = { [self] in
            if lock.withLock({ connections -= 1; return connections == 0 }) { exit(0) }
        }
        connection.resume()
        return true
    }

    func rename(session: String, title: String, reply: @escaping @Sendable (Int) -> Void) {
        let outcome = lock.withLock {
            Self.projects.map { SessionNaming.write(title: title, session: session, projects: $0, now: Date()) } ?? .failed
        }
        reply(outcome.rawValue)
    }
}

let service = NameService()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
