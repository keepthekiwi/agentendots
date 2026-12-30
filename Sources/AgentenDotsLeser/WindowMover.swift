import AppKit
import ApplicationServices
import AgentenDotsBasis

/// Verschiebt eine Sitzung der Claude-App in ein eigenes Fenster, so wie es der Nutzer über das Menü
/// "Fenster" → "In Fenster verschieben" → "Neues Fenster" selbst tun würde.
///
/// Einen Link dafür gibt es nicht. Der Leser öffnet die Sitzung deshalb zuerst im Hauptfenster, prüft am Fenstertitel,
/// dass wirklich diese Sitzung zu sehen ist, und drückt dann den Menüpunkt. Gelesen werden nur Fenstertitel und
/// das Menü "Fenster", nie der Inhalt eines Fensters.
///
/// Schließt außerdem eigene Fenster, wenn der Nutzer in AgentenDots einen Punkt schließt oder aufräumen lässt. Dafür
/// genügt der rote Knopf des Fensters: Nichts kommt nach vorn, und das Hauptfenster bleibt, wie es ist.
@MainActor
final class WindowMover: NSObject {
    private struct Request {
        let id: String
        let expires: Date
    }
    private var queue: [Request] = []
    private var closing: [(link: WindowLink, expires: Date)] = []
    private var timer: Timer?
    private var isStepping = false
    /// Wird gerufen, wenn nichts mehr ansteht.
    var onIdle: (() -> Void)?

    /// So lange wartet eine Bitte auf eine Tipp-Pause. Kürzer als der Abstand, in dem AgentenDots erneut bittet.
    private static let patience: TimeInterval = 540
    private static let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)

    var isBusy: Bool { !queue.isEmpty || !closing.isEmpty }

    func request(id: String) {
        guard Validation.isHostSession(id), queue.count < 20, !queue.contains(where: { $0.id == id }) else { return }
        queue.append(Request(id: id, expires: Date().addingTimeInterval(Self.patience)))
        startTimer()
    }

    /// Schließen wartet nicht auf eine Tipp-Pause: Der Nutzer hat gerade selbst darum gebeten.
    func close(_ link: WindowLink) {
        guard closing.count < 50 else { return }
        // Was zugehen soll, wird nicht vorher noch geöffnet.
        if case .close(let id) = link { queue.removeAll { $0.id == id } }
        if case .tidy(let keep, _) = link { queue.removeAll { !keep.contains($0.id) } }
        // Fehlt die Erlaubnis (zum Beispiel nach einem Update), fragt macOS jetzt danach. So lange wartet die Bitte.
        if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        closing.append((link, Date().addingTimeInterval(120)))
        startTimer()
        perform(#selector(step), with: nil, afterDelay: 0.05)
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(step), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func step() {
        // Während des Verschiebens läuft der Wecker weiter. Dann nicht noch einmal eintreten.
        guard !isStepping else { return }
        isStepping = true
        defer { isStepping = false }
        closing.removeAll { $0.expires < Date() }
        if AXIsProcessTrusted() {
            while !closing.isEmpty {
                let link = closing.removeFirst().link
                _ = Self.closeAndConfirm(link)
                if case .tidy(_, let open) = link { open.forEach(request) }
            }
        }
        queue.removeAll { $0.expires < Date() }
        if let next = queue.first, AXIsProcessTrusted(), !Self.userIsBusy() {
            queue.removeFirst()
            _ = Self.move(id: next.id)
        }
        if !isBusy {
            timer?.invalidate()
            timer = nil
            onIdle?()
        }
    }

    // MARK: Rücksicht auf den Nutzer

    /// Der Nutzer tippt oder klickt gerade, der Bildschirm ist gesperrt, oder eine andere App läuft im Vollbild
    /// (zum Beispiel eine Präsentation). Dann wird gewartet.
    static func userIsBusy() -> Bool {
        func since(_ type: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
        if since(.keyDown) < 10 || since(.leftMouseDown) < 3 || since(.leftMouseDragged) < 3 || since(.scrollWheel) < 3 { return true }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool == true { return true }
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != SidebarReader.claudeBundleID else { return false }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return false }
        return attribute(window, "AXFullScreen") as? Bool ?? false
    }

    // MARK: Verschieben

    enum Outcome: String {
        case moved = "verschoben"
        case alreadyThere = "hat schon ein Fenster"
        case unknownWindows = "Fensterliste nicht lesbar"
        case noTitle = "kein Titel"
        case notShown = "Sitzung erschien nicht im Hauptfenster"
        case noMenu = "Menüpunkt nicht gefunden oder gesperrt"
        case notConfirmed = "neues Fenster nicht bestätigt"
    }

    static func move(id: String) -> Outcome {
        guard Validation.isHostSession(id), let windows = ClaudeWindows.read(home: home) else { return .unknownWindows }
        if windows.contains(id) { return .alreadyThere }
        guard let file = sessionFile(id: id), title(file) != nil else { return .noTitle }
        guard let claude = NSRunningApplication.runningApplications(withBundleIdentifier: SidebarReader.claudeBundleID).first,
              let appURL = claude.bundleURL, let link = URL(string: "claude://claude.ai/epitaxy/" + id) else { return .notShown }
        let root = AXUIElementCreateApplication(claude.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 2)

        // Merken, wo der Nutzer gerade ist, und ihn danach dorthin zurückbringen.
        let front = NSWorkspace.shared.frontmostApplication
        let focused = front?.processIdentifier == claude.processIdentifier ? element(root, kAXFocusedWindowAttribute) : nil
        let before = windowList(root).map { string($0, kAXTitleAttribute) }.first(where: ClaudeWindows.isMainWindow)
        defer {
            if let before { showAgain(before, except: id, root: root, app: appURL) }
            giveBack(front: front, window: focused)
        }
        open(link, with: appURL)

        // Der Titel kann sich gerade ändern (die Claude-App benennt neue Sitzungen), deshalb jedes Mal neu lesen.
        guard let main = wait(8, for: { () -> AXUIElement? in
            guard let wanted = title(file) else { return nil }
            return windowList(root).first { ClaudeWindows.mainWindow(title: string($0, kAXTitleAttribute), shows: wanted) }
        }) else { return .notShown }
        // Das Menü gilt für das vorderste Fenster. Vorn muss also das Hauptfenster stehen, nicht eines der eigenen.
        AXUIElementPerformAction(main, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(main, kAXMainAttribute as CFString, kCFBooleanTrue)
        guard wait(3, for: { element(root, kAXFocusedWindowAttribute).flatMap { CFEqual($0, main) ? true : nil } }) != nil,
              let item = wait(3, for: { newWindowItem(root) }) else { return .noMenu }
        // Unmittelbar vor dem Druck noch einmal prüfen: Sonst könnte eine andere Sitzung verschoben werden.
        guard let wanted = title(file), ClaudeWindows.mainWindow(title: string(main, kAXTitleAttribute), shows: wanted) else { return .notShown }
        guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { return .noMenu }
        // Die Claude-App schreibt ihre Fensterliste etwa eine Sekunde nach jeder Änderung.
        return wait(6, for: { ClaudeWindows.read(home: home)?.contains(id) == true ? true : nil }) == nil ? .notConfirmed : .moved
    }

    private static func open(_ link: URL, with app: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: config)
    }

    /// Nach dem Verschieben steht im Hauptfenster eine leere Startseite. War dort vorher eine andere Sitzung zu sehen,
    /// wird sie wieder geöffnet. Bekannt ist nur ihr Titel: Passt er zu keiner oder zu mehreren Sitzungen, bleibt es dabei.
    private static func showAgain(_ mainTitle: String, except id: String, root: AXUIElement, app: URL) {
        func isShown() -> Bool { windowList(root).contains { string($0, kAXTitleAttribute) == mainTitle } }
        guard !isShown() else { return }
        let matches = recentSessionFiles().filter { file in
            title(file).map { ClaudeWindows.mainWindow(title: mainTitle, shows: $0) } ?? false
        }
        guard matches.count == 1, let previous = matches.first?.deletingPathExtension().lastPathComponent, previous != id,
              Validation.isHostSession(previous), let link = URL(string: "claude://claude.ai/epitaxy/" + previous) else { return }
        open(link, with: app)
        _ = wait(5, for: { isShown() ? true : nil })
    }

    /// Bringt die App und das Fenster wieder nach vorn, in denen der Nutzer vorher war.
    private static func giveBack(front: NSRunningApplication?, window: AXUIElement?) {
        guard let front, !front.isTerminated else { return }
        if let window {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(front.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// Der freigegebene Menüpunkt "Neues Fenster" (bzw. "In neues Fenster verschieben") im Menü "Fenster".
    private static func newWindowItem(_ root: AXUIElement) -> AXUIElement? {
        guard let bar = element(root, kAXMenuBarAttribute) else { return nil }
        for menu in children(bar) where ["Fenster", "Window"].contains(string(menu, kAXTitleAttribute)) {
            for item in children(menu).flatMap(children) {
                let title = string(item, kAXTitleAttribute)
                var found: AXUIElement?
                if ClaudeWindows.isMoveMenu(title) {
                    found = children(item).flatMap(children).first { ClaudeWindows.isNewWindowItem(string($0, kAXTitleAttribute)) }
                } else if ClaudeWindows.isMoveToNewWindow(title) {
                    found = item
                }
                if let found { return attribute(found, kAXEnabledAttribute) as? Bool == true ? found : nil }
            }
        }
        return nil
    }

    // MARK: Schließen

    /// Schließt die Fenster zu `link` und prüft an der Fensterliste nach, ob sie weg sind. Die Claude-App nimmt einen
    /// Druck nicht immer an (zum Beispiel, während gerade ein Fenster verschoben wird). Dann folgen weitere Versuche.
    static func closeAndConfirm(_ link: WindowLink) -> (closed: [String], left: Int)? {
        var closed: [String] = []
        for _ in 0..<maxCloseAttempts {
            guard let titles = close(link) else { return nil }
            closed += titles
            // Die Claude-App schreibt ihre Fensterliste etwa eine Sekunde nach jeder Änderung.
            if wait(3, for: { left(link) == 0 ? true : nil }) != nil { return (closed, 0) }
        }
        return (closed, left(link) ?? 0)
    }

    private static let maxCloseAttempts = 4

    private static func left(_ link: WindowLink) -> Int? {
        ClaudeWindows.readListed(home: home).map { ClaudeWindows.targets(of: link, in: $0).count }
    }

    /// Ein Versuch, die Fenster zu `link` zu schließen. Liefert ihre Titel. Mit `dryRun` wird nur ermittelt, was zuginge.
    /// `nil`, wenn die Claude-App nicht läuft oder ihre Fensterliste nicht lesbar ist: Dann bleibt alles offen.
    static func close(_ link: WindowLink, dryRun: Bool = false) -> [String]? {
        guard let claude = NSRunningApplication.runningApplications(withBundleIdentifier: SidebarReader.claudeBundleID).first,
              var listed = ClaudeWindows.readListed(home: home) else { return nil }
        // Der Titel in der Fensterliste kann älter sein als der in der Sitzungsdatei. Beide zählen.
        for i in listed.indices {
            listed[i].titles.formUnion(listed[i].sessions.compactMap { sessionFile(id: $0).flatMap(title) })
        }
        let root = AXUIElementCreateApplication(claude.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 2)
        let windows = windowList(root)
        let open = windows.map { ClaudeWindows.Open(title: string($0, kAXTitleAttribute), bounds: frame($0)) }
        let targets = ClaudeWindows.targets(of: link, in: listed)
        var duplicates = false
        if case .tidy = link { duplicates = true }
        let indices = ClaudeWindows.toClose(open: open, listed: listed, duplicates: duplicates) { targets.contains($0) }
        return indices.compactMap { i in
            // Unmittelbar vor dem Druck noch einmal prüfen, dass es noch dasselbe Fenster ist.
            guard let button = element(windows[i], kAXCloseButtonAttribute),
                  string(windows[i], kAXTitleAttribute) == open[i].title else { return nil }
            return dryRun || AXUIElementPerformAction(button, kAXPressAction as CFString) == .success ? open[i].title : nil
        }
    }

    private static func frame(_ window: AXUIElement) -> CGRect {
        var origin = CGPoint.zero, size = CGSize.zero
        if let value = attribute(window, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
            AXValueGetValue(value as! AXValue, .cgPoint, &origin)
        }
        if let value = attribute(window, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
            AXValueGetValue(value as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: origin, size: size)
    }

    // MARK: Hilfen

    /// Die Datei, die die Claude-App zu dieser Sitzung führt. Gelesen wird daraus nur der Titel.
    private static func sessionFile(id: String) -> URL? {
        let fm = FileManager.default
        let base = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
        for a in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
            for b in (try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)) ?? [] {
                let file = b.appendingPathComponent(id + ".json")
                if fm.fileExists(atPath: file.path) { return file }
            }
        }
        return nil
    }

    /// Die zuletzt geänderten Sitzungsdateien, höchstens 60.
    private static func recentSessionFiles() -> [URL] {
        let fm = FileManager.default
        let base = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
        var found: [(url: URL, modified: Date)] = []
        for a in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
            for b in (try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)) ?? [] {
                for file in (try? fm.contentsOfDirectory(at: b, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    found.append((file, modified ?? .distantPast))
                }
            }
        }
        return found.sorted { $0.modified > $1.modified }.prefix(60).map(\.url)
    }

    private static func title(_ file: URL) -> String? {
        autoreleasepool { (try? Data(contentsOf: file)).flatMap(TitleParser.title(fromSessionFile:)) }
    }

    /// Fragt bis zu `timeout` Sekunden lang nach, bis `probe` etwas liefert.
    private static func wait<T>(_ timeout: TimeInterval, for probe: () -> T?) -> T? {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if let value = probe() { return value }
            guard Date() < end else { return nil }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    private static func windowList(_ root: AXUIElement) -> [AXUIElement] {
        (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String { attribute(element, name) as? String ?? "" }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }
}
