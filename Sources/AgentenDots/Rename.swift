import AppKit
import AgentenDotsCore

/// Unterscheidet auf dem Namen einer Sitzung den einfachen vom doppelten Klick. Der einfache wartet dafür kurz.
@MainActor
final class TitleClicks: NSObject {
    private var waiting: (() -> Void)?
    /// Kürzer als die Frist von macOS (bis zu einer halben Sekunde), damit der Sprung zur Sitzung flott bleibt.
    static var delay: Double { min(NSEvent.doubleClickInterval, 0.3) }

    func click(count: Int, single: @escaping () -> Void, double: () -> Void) {
        cancel()
        if count >= 2 { return double() }
        waiting = single
        perform(#selector(fire), with: nil, afterDelay: Self.delay, inModes: [.common])
    }

    func cancel() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        waiting = nil
    }

    @objc private func fire() {
        let action = waiting
        waiting = nil
        action?()
    }
}

/// Kleines Fenster mit dem Textfeld, genau über dem Namen in der Zeile. Insel und Widget nehmen selbst nie die Tastatur an.
final class NamePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// AgentenDots hat keine Menüleiste, über die macOS Kopieren und Einsetzen sonst verteilt.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let actions: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                                           "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))]
        if flags == .command, let action = actions[event.charactersIgnoringModifiers ?? ""] {
            return firstResponder?.tryToPerform(action, with: nil) ?? false
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Bearbeitet den Namen einer Sitzung oder Trennlinie. Enter oder ein Klick daneben speichert, Esc bricht ab.
@MainActor
final class NameEditor: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private var panel: NamePanel?
    private let field = NSTextField()
    private(set) var id: String?
    /// Wo der Name gerade steht (Bildschirm). `nil`, wenn es die Zeile nicht mehr gibt.
    private var place: (() -> NSRect?)?
    private var ended: (() -> Void)?
    private var clickMonitor: Any?
    var onCommit: ((String, String) -> Void)?

    /// `makeKey: false` ist nur für Prüfungen da: Das Fenster nimmt dann niemandem die Tastatur weg.
    func open(id: String, name: String, hint: String = "", size: CGFloat = 13, level: NSWindow.Level, makeKey: Bool = true, place: @escaping () -> NSRect?, ended: @escaping () -> Void) {
        finish(save: true)
        guard let frame = place() else { return ended() }
        let panel = NamePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = NSWindow.Level(rawValue: level.rawValue + 1)
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.finish(save: false) }

        let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.raised.cgColor
        box.layer?.borderColor = Theme.accent.cgColor
        box.layer?.borderWidth = 1.5
        box.layer?.cornerRadius = 6
        field.stringValue = name
        field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.font: Theme.font(size), .foregroundColor: Theme.textSecondary])
        field.font = Theme.font(size, .medium)
        field.textColor = Theme.textPrimary
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.setAccessibilityLabel(ListLines.isLine(id) ? L("Name of the divider", "Name der Trennlinie") : L("Name of the session", "Name der Sitzung"))
        let height = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: Self.inset - 2, y: round((frame.height - height) / 2), width: frame.width - 2 * Self.inset + 4, height: height)
        box.addSubview(field)
        panel.contentView = box
        (self.panel, self.id, self.place, self.ended) = (panel, id, place, ended)
        if Hidden.on { panel.alphaValue = 0 }
        // Insel und Widget nehmen nie die Tastatur an. Ein Klick dorthin nähme sie dem Feld also nicht weg.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { if let self, event.window !== self.panel { self.finish(save: true) } }
            return event
        }
        if makeKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// So weit ragt der Rahmen links und rechts über den Namen hinaus.
    nonisolated static let inset: CGFloat = 7

    /// Die Liste hat sich geändert: Das Feld folgt seiner Zeile. Gibt es sie nicht mehr, schließt es sich.
    func follow() {
        guard let panel, let place else { return }
        guard let frame = place() else { return finish(save: false) }
        if panel.frame.origin != frame.origin { panel.setFrameOrigin(frame.origin) }
    }

    func finish(save: Bool) {
        guard let panel, let id else { return }
        let text = field.stringValue, ended = ended
        // Zuerst alles abmelden: Das Schließen meldet den Verlust der Tastatur und käme sonst ein zweites Mal hier an.
        (self.panel, self.id, place, self.ended) = (nil, nil, nil, nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        panel.delegate = nil
        field.delegate = nil
        panel.orderOut(nil)
        field.removeFromSuperview()
        panel.contentView = nil
        if save { onCommit?(id, text) }
        ended?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): finish(save: true)
        case #selector(NSResponder.cancelOperation(_:)): finish(save: false)
        default: return false
        }
        return true
    }

    private var longest: Int { id.map(ListLines.isLine) == true ? ListLines.maxNameLength : TitleParser.maxTitleLength }

    func controlTextDidChange(_ notification: Notification) {
        // Länger zeigt AgentenDots Namen nicht an. Während eines zusammengesetzten Zeichens (Akzent) nicht eingreifen.
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue.count > longest else { return }
        field.stringValue = String(field.stringValue.prefix(longest))
    }

    func windowDidResignKey(_ notification: Notification) { finish(save: true) }

    // MARK: Prüfhilfen

    var frameForTesting: NSRect? { panel?.frame }
    var textForTesting: String { field.stringValue }

    /// Nur für Prüfungen: tippt den Text, ohne abzuschließen.
    func typeForTesting(_ text: String) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// Nur für Prüfungen: tippt den Text und drückt Enter oder Esc, über denselben Weg wie die Tastatur.
    func typeForTesting(_ text: String, enter: Bool) {
        typeForTesting(text)
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.doCommand(by: enter ? #selector(NSResponder.insertNewline(_:)) : #selector(NSResponder.cancelOperation(_:)))
    }
}

/// Nur für Prüfungen ("--unsichtbar"): Alle Fenster der Testfassung bleiben durchsichtig und ohne Klicks. So stört ein
/// Selbsttest niemanden, der gerade am Mac arbeitet.
enum Hidden {
    static let on = CommandLine.arguments.contains("--unsichtbar")
}

/// Gibt einen neuen Namen an den Helfer im App-Paket weiter. AgentenDots selbst darf nirgends schreiben.
enum NameSender {
    static func send(session: String, title: String, done: @escaping @MainActor @Sendable (SessionNaming.Outcome) -> Void) {
        // Der Verbindung ist es gleich, aus welchem Thread sie beendet wird (so dokumentiert, nur nicht so gekennzeichnet).
        nonisolated(unsafe) let connection = NSXPCConnection(serviceName: (Bundle.main.bundleIdentifier ?? "local.agentendots") + ".namen")
        connection.remoteObjectInterface = NSXPCInterface(with: NameHelper.self)
        // Antwort und Abbruch können sich überschneiden. Es zählt, was zuerst kommt.
        let answer = Once { outcome in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(outcome) } }
        }
        connection.interruptionHandler = { answer.give(.failed) }
        connection.invalidationHandler = { answer.give(.failed) }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in answer.give(.failed) } as? NameHelper
        guard let proxy else {
            answer.give(.failed)
            return connection.invalidate()
        }
        proxy.rename(session: session, title: title) { raw in
            answer.give(SessionNaming.Outcome(rawValue: raw) ?? .failed)
            connection.invalidate()
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var action: (@Sendable (SessionNaming.Outcome) -> Void)?
        init(_ action: @escaping @Sendable (SessionNaming.Outcome) -> Void) { self.action = action }
        func give(_ outcome: SessionNaming.Outcome) {
            let action = lock.withLock { () -> (@Sendable (SessionNaming.Outcome) -> Void)? in
                defer { self.action = nil }
                return self.action
            }
            action?(outcome)
        }
    }
}
