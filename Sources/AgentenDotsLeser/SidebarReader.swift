import AppKit
import ApplicationServices
import AgentenDotsBasis

/// Liest die Seitenleiste der Claude-App über die Bedienungshilfen von macOS.
///
/// Gelesen werden nur zwei Dinge: der Umschalter "Modus" und die Einträge der Seitenleiste, jeweils Titel und
/// Zustandsangabe. In den Hauptbereich mit der Unterhaltung steigt der Leser nie hinab.
///
/// Die Claude-App baut das Abbild ihrer Oberfläche für die Bedienungshilfen erst auf Anforderung auf. Das kostet
/// sie Arbeitsspeicher und Rechenzeit. Deshalb wird es nur für die Dauer eines Lesevorgangs eingeschaltet
/// (wenige Sekunden) und danach wieder ausgeschaltet.
@MainActor
enum SidebarReader {
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    private static let manualAccessibility = "AXManualAccessibility" as CFString
    private static let maxNodes = 4000
    private static let maxDepth = 30

    /// Schaltet das Abbild der Oberfläche kurz ein, sucht die Seitenleiste und übergibt sie an `body`.
    /// `nil`, wenn die Claude-App nicht läuft oder ihre Seitenleiste nicht lesbar ist.
    private static func withSidebar<T>(_ body: (AXUIElement) -> T?) -> T? {
        guard let claude = NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).first else { return nil }
        let root = AXUIElementCreateApplication(claude.processIdentifier)
        // Antwortet die Claude-App nicht, wartet der Leser je Abfrage höchstens zwei Sekunden.
        AXUIElementSetMessagingTimeout(root, 2)

        // Hat schon jemand anderes (ein Bildschirmleser) das Abbild eingeschaltet, bleibt es danach an.
        let wasOn = (attribute(root, manualAccessibility) as? Bool) ?? false
        if !wasOn { AXUIElementSetAttributeValue(root, manualAccessibility, kCFBooleanTrue) }
        defer { if !wasOn { AXUIElementSetAttributeValue(root, manualAccessibility, kCFBooleanFalse) } }

        // Das Abbild braucht zwei bis vier Sekunden. Länger als acht wird nicht gewartet.
        guard let sidebar = waitForSidebar(root, timeout: 8) else { return nil }
        return body(sidebar)
    }

    private static func waitForSidebar(_ root: AXUIElement, timeout: TimeInterval) -> AXUIElement? {
        let started = Date()
        while Date().timeIntervalSince(started) < timeout {
            var budget = maxNodes
            for window in (attribute(root, kAXWindowsAttribute as CFString) as? [AXUIElement]) ?? [] {
                if let found = find(window, depth: 0, budget: &budget, where: { string($0, kAXSubroleAttribute) == "AXLandmarkComplementary" }) {
                    return found
                }
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return nil
    }

    private static func modeButtons(in sidebar: AXUIElement) -> [(element: AXUIElement, title: String, selected: Bool)] {
        var budget = maxNodes
        guard let group = find(sidebar, depth: 0, budget: &budget, where: { string($0, kAXRoleAttribute) == "AXRadioGroup" }) else { return [] }
        return children(group).prefix(8).compactMap { radio in
            let title = string(radio, kAXTitleAttribute)
            guard !title.isEmpty else { return nil }
            let selected = (attribute(radio, kAXValueAttribute as CFString) as? NSNumber)?.boolValue ?? false
            return (radio, String(title.prefix(120)), selected)
        }
    }

    private static func links(in sidebar: AXUIElement) -> [(element: AXUIElement, item: SidebarSnapshot.Item)] {
        var budget = maxNodes
        var found: [AXUIElement] = []
        collect(sidebar, depth: 0, budget: &budget, into: &found, where: { string($0, kAXRoleAttribute) == "AXLink" })
        return found.prefix(200).compactMap { link in
            var texts: [AXUIElement] = []
            var small = 40
            collect(link, depth: 0, budget: &small, into: &texts, where: { string($0, kAXRoleAttribute) == "AXStaticText" })
            let parts = texts.map { string($0, kAXValueAttribute) }.filter { !$0.isEmpty }
            guard let title = parts.first else { return nil }
            // Im Modus "Code" steht die Zustandsangabe als eigener Text neben dem Titel ("Läuft"). Im Chat- und
            // Cowork-Bereich steht sie nur im Namen des Eintrags, hinter dem Titel ("… Warte auf Antwort").
            var state = parts.dropFirst().joined(separator: " ")
            if state.isEmpty {
                let name = string(link, kAXTitleAttribute)
                if name.hasPrefix(title) { state = String(name.dropFirst(title.count)).trimmingCharacters(in: .whitespaces) }
            }
            return (link, .init(title: String(title.prefix(120)), state: String(state.prefix(80))))
        }
    }

    /// Liest Umschalter und Einträge der Seitenleiste.
    static func read() -> SidebarSnapshot? {
        withSidebar { sidebar in
            SidebarSnapshot(modes: modeButtons(in: sidebar).map { .init(title: $0.title, selected: $0.selected) },
                            items: links(in: sidebar).map(\.item))
        }
    }

    /// Zeigt in der Claude-App das, wofür die Zeile `id` steht: Bei der Sammelzeile schaltet der Leser auf den
    /// Chat- und Cowork-Bereich um, bei einer einzelnen Sitzung öffnet er sie. Das ist derselbe Klick, den der
    /// Nutzer in der Seitenleiste selbst machen würde, und sonst nichts.
    static func show(id: String) -> Bool {
        withSidebar { sidebar -> Bool? in
            let modes = modeButtons(in: sidebar)
            // Sammelzeile: der Umschalter mit diesem Namen.
            if let mode = modes.first(where: { "cowork-modus-" + CoworkInterpreter.hash(CoworkInterpreter.splitMode($0.title).name) == id }) {
                return mode.selected || AXUIElementPerformAction(mode.element, kAXPressAction as CFString) == .success
            }
            if pressLink(id: id, in: sidebar) { return true }
            // Einzelne Sitzung, aber die Claude-App steht im Modus "Code": erst umschalten, dann die Sitzung suchen.
            let selected = modes.first(where: \.selected).map { CoworkInterpreter.splitMode($0.title).name.lowercased() } ?? ""
            guard selected == "code",
                  let other = modes.first(where: { !$0.selected && CoworkInterpreter.splitMode($0.title).name.lowercased() != "code" }),
                  AXUIElementPerformAction(other.element, kAXPressAction as CFString) == .success else { return false }
            Thread.sleep(forTimeInterval: 1.5)
            return pressLink(id: id, in: sidebar)
        } ?? false
    }

    /// Drückt den Eintrag der Seitenleiste, dessen Titel zur Kennung `id` gehört.
    private static func pressLink(id: String, in sidebar: AXUIElement) -> Bool {
        for link in links(in: sidebar) {
            guard let title = TitleParser.clean(link.item.title), "cowork-" + CoworkInterpreter.hash(title) == id else { continue }
            return AXUIElementPerformAction(link.element, kAXPressAction as CFString) == .success
        }
        return false
    }

    // MARK: Hilfen

    private static func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        (attribute(element, name as CFString) as? String) ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement]) ?? []
    }

    /// Der Hauptbereich mit der Unterhaltung. Dort hinein wird nie gelesen.
    private static func isMainArea(_ element: AXUIElement) -> Bool {
        let subrole = string(element, kAXSubroleAttribute)
        return subrole == "AXLandmarkRegion" || subrole == "AXLandmarkMain"
    }

    private static func find(_ element: AXUIElement, depth: Int, budget: inout Int, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        guard depth < maxDepth, budget > 0 else { return nil }
        budget -= 1
        if match(element) { return element }
        if isMainArea(element) { return nil }
        for child in children(element) {
            if let found = find(child, depth: depth + 1, budget: &budget, where: match) { return found }
        }
        return nil
    }

    private static func collect(_ element: AXUIElement, depth: Int, budget: inout Int, into out: inout [AXUIElement],
                                where match: (AXUIElement) -> Bool) {
        guard depth < maxDepth, budget > 0 else { return }
        budget -= 1
        if match(element) {
            out.append(element)
            return
        }
        if isMainArea(element) { return }
        for child in children(element) { collect(child, depth: depth + 1, budget: &budget, into: &out, where: match) }
    }
}
