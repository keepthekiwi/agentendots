import AppKit
import AgentenDotsCore

/// Ein laufender Subagent in der Liste, die beim Verweilen über einer Zeile erscheint.
struct SubRow: Equatable {
    let name: String
    let status: SessionStatus
    /// Art, Modell und Reasoning-Stufe, zum Beispiel "Explore · Opus 5.5 · Mittel".
    var detail: String?
    /// Füllstand seines Kontextfensters, 0 bis 1.
    var context: Double?
    /// Zeitpunkt, zu dem der Subagent sich zum ersten Mal gemeldet hat (Sekunden seit 1970). Daraus wird seine Laufzeit.
    var started: Double?
    /// Bei Unterhaltungen einer Sammelzeile: Kennung der Sitzung, zu der ein Klick springt. `nil` bei Subagenten.
    var target: String?
}

/// Eine Zeile der Anzeige: eine Sitzung mit Zustand und Titel.
struct Row: Equatable {
    let id: String
    let host: String?
    let status: SessionStatus
    let title: String
    /// Lila Markierung: 0 keine, 1 ein Ring (dauerhaft), 2 zwei Ringe (einmalig).
    var mark = 0
    /// Markiert und fertig: Die Blase "ready" gilt für diese Sitzung.
    var ready = false
    /// Füllstand des Kontextfensters von 0 bis 1, falls bekannt und in den Einstellungen eingeschaltet.
    var context: Double?
    /// Der Balken ist eingeschaltet: Platz dafür freihalten, auch wenn für diese Sitzung noch kein Wert vorliegt.
    var contextSlot = false
    /// Kurze Kennzeichnung der Herkunft, zum Beispiel "VS Code". Claude Desktop hat keine.
    var tag: String?
    /// Projektordner (nur bei VS Code), für den Sprung.
    var folder = ""
    /// Woher die Sitzung kommt ("claude-desktop", "claude-vscode", "codex").
    var origin = ""
    /// Laufende Subagenten dieser Sitzung. Ihre Anzahl steht hinter dem Titel.
    var subagents: [SubRow] = []
    /// Modell und Reasoning-Stufe, zum Beispiel "Fable 5.2 · Hoch". Nur in der offenen Insel sichtbar.
    var detail: String?
    /// Fertig und seit 15 Minuten ruhig: rechts steht statt des Balkens der Vorschlag "close".
    var suggestClose = false
    /// Überschrift der Liste beim Verweilen, wenn sie keine Subagenten zeigt, sondern die Unterhaltungen einer
    /// Sammelzeile (zum Beispiel "Unterhaltungen in T3 Code"). `nil` heißt: Subagenten.
    var childHeading: String?
    /// Ein Doppelklick auf den Namen ändert ihn (Sitzungen der Claude-App, Modus "Code").
    var renamable = false
    /// Trennlinie direkt über dieser Zeile.
    var line: Line?

    struct Line: Equatable {
        let id: String
        /// Leer heißt: schlichte Linie ohne Namen.
        let name: String
    }

    /// Der Bereich einer Zeile, in dem ein Klick dem Namen gilt: hinter dem Punkt bis vor den Statustext.
    static func nameRect(in row: NSRect) -> NSRect {
        let left = row.minX + Draw.titleInset - NameEditor.inset
        return NSRect(x: left, y: row.minY, width: max(60, row.maxX - RightClickTarget.statusZone - 14 - left), height: row.height)
    }
}

/// Gemeinsame Spaltenbreiten aller Zeilen einer Liste. Damit stehen Statustext, Modell und Reasoning-Stufe
/// in allen Zeilen bündig untereinander, egal wie lang der Statustext der einzelnen Zeile ist.
struct RowColumns: Equatable {
    /// Breite der Spalte für den Statustext ("fertig", "arbeitet", "wartet auf dich").
    var status: CGFloat = 0
    /// Breiten der Teile von Modell und Reasoning-Stufe ("Fable 5.2", "Hoch"), von links nach rechts.
    var detail: [CGFloat] = []

    static let separator = " · "

    @MainActor
    static func statusFont(for row: Row) -> NSFont {
        Theme.font(12, row.status == .needsDecision || row.ready ? .medium : .regular)
    }

    static func statusLabel(for row: Row) -> String {
        row.ready ? "ready" : StatusSummary.label(for: row.status)
    }

    static func parts(of detail: String?) -> [String] {
        (detail ?? "").components(separatedBy: separator).filter { !$0.isEmpty }
    }

    @MainActor
    static func of(_ rows: [Row]) -> RowColumns {
        var columns = RowColumns()
        let detailFont = Theme.font(11)
        for row in rows {
            columns.status = max(columns.status, Draw.width(statusLabel(for: row), font: statusFont(for: row)))
            for (i, part) in parts(of: row.detail).enumerated() {
                let w = Draw.width(part, font: detailFont)
                if i < columns.detail.count { columns.detail[i] = max(columns.detail[i], w) } else { columns.detail.append(w) }
            }
        }
        return columns
    }
}

/// Was ein Rechtsklick an einer Stelle bewirkt.
enum RightClickTarget: Equatable {
    /// Auf dem Statustext rechts in der Zeile: kleines Menü mit "Schließen".
    case close(String)
    /// Auf Punkt oder Titel: lila Markierung weiterschalten.
    case mark(String)
    /// Auf dem Augen-Knopf: Dauer und Bildschirm wählen.
    case quiet
    /// Auf dem Fokus-Knopf: Bildschirm und Pause wählen.
    case focus
    /// Daneben: das allgemeine Menü.
    case menu

    /// Breite des Bereichs rechts in einer Zeile (Statustext und Balken), in dem der Rechtsklick "Schließen" anbietet.
    static let statusZone: CGFloat = 130
}

/// Eine Zeile oder Trennlinie wird gerade mit der Maus an eine andere Stelle gezogen.
struct RowDrag {
    /// Stelle in der Liste, Trennlinien mitgezählt.
    var index: Int
    var startY: CGFloat
    var offset: CGFloat = 0
    /// Erst nach ein paar Punkten Bewegung gilt es als Ziehen, davor ist es ein Klick.
    var active = false
}

/// Farben und Schriften nach Entwurf A (macOS nativ).
@MainActor
enum Theme {
    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    // Auf Wunsch des Nutzers: gelb = arbeitet, grün = fertig, orange mit Ring = wartet auf Entscheidung.
    static let working = rgb(0xFFD60A)
    static let decision = rgb(0xFF9F0A)
    static let done = rgb(0x30D158)
    /// Grau: fertig und so lange ruhig, dass das Schließen vorgeschlagen wird ("×").
    static let idle = rgb(0x8E8E93)
    static let island = NSColor.black
    static let islandBorder = NSColor(white: 1, alpha: 0.10)
    static let surface = rgb(0x1C1C1E)
    static let raised = rgb(0x2C2C2E)
    static let hover = NSColor(white: 1, alpha: 0.07)
    static let border = NSColor(white: 1, alpha: 0.12)
    static let textPrimary = NSColor.white
    static let textSecondary = rgb(0x98989F)
    static let accentLight = rgb(0x64B5FF)
    static let accent = rgb(0x0A84FF)
    /// Lila für die Markierung "Bescheid geben, wenn fertig".
    static let mark = rgb(0xBF5AF2)
    /// Rot für ein fast volles Kontextfenster.
    static let critical = rgb(0xFF453A)

    static func color(_ status: SessionStatus) -> NSColor {
        switch status {
        case .working: return working
        case .needsDecision: return decision
        case .done: return done
        }
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
}

/// Zeichenhilfen. Alles wird direkt gezeichnet, ohne Bilder und ohne Unteransichten.
@MainActor
enum Draw {
    /// Abstand des Namens vom linken Rand der Zeile.
    nonisolated static let titleInset: CGFloat = 36

    /// Ein Statuspunkt. Orange trägt zusätzlich einen Ring, damit es sich nicht nur über die Farbe unterscheidet.
    /// `idle`: Die Sitzung ist fertig und länger ruhig, das Schließen wird vorgeschlagen. Dann ist der Punkt grau.
    static func dot(center: CGPoint, status: SessionStatus, scale: CGFloat = 1, mark: Int = 0, idle: Bool = false) {
        if mark > 0 {
            // Ein oder zwei lila Ringe außen um den Punkt.
            let first: CGFloat = status == .needsDecision ? 19 : 16
            Theme.mark.setStroke()
            for i in 0..<min(mark, 2) {
                let d = (first + CGFloat(i) * 5) * scale
                let ring = NSBezierPath(ovalIn: NSRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d))
                ring.lineWidth = 1.5 * scale
                ring.stroke()
            }
        }
        let color = idle ? Theme.idle : Theme.color(status)
        color.setFill()
        color.setStroke()
        func oval(_ d: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d))
        }
        if status == .needsDecision {
            oval(8 * scale).fill()
            let ring = oval(14.5 * scale)
            ring.lineWidth = 1.5 * scale
            ring.stroke()
        } else {
            oval(10 * scale).fill()
        }
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    static func width(_ s: String, font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Zeichnet eine Zeile Text, vertikal mittig in `rect`, bei Bedarf mit Auslassungspunkten gekürzt.
    static func text(_ s: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
        guard rect.width > 4 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        let h = lineHeight(font)
        let target = NSRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            .draw(with: target, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// Ein Systemsymbol, mittig in `rect`.
    static func symbol(_ name: String, in rect: NSRect, pointSize: CGFloat, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: color))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = image.size
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Der Balken für den Füllstand eines Kontextfensters.
    static func contextBar(_ track: NSRect, fraction: Double) {
        roundedFill(track, radius: 3, color: NSColor(white: 1, alpha: 0.16))
        let filled = max(6, track.width * CGFloat(max(0, min(1, fraction))))
        // Ab 80 % orange, ab 90 % rot: bald wird zusammengefasst oder es wird eng.
        let color: NSColor
        switch ContextWindow.level(fraction: fraction) {
        case .normal: color = Theme.accent
        case .high: color = Theme.decision
        case .critical: color = Theme.critical
        }
        roundedFill(NSRect(x: track.minX, y: track.minY, width: filled, height: track.height), radius: 3, color: color)
    }

    /// Die feste Spalte ganz rechts in einer Zeile: so breit wie der Balken für das Kontextfenster.
    /// Statt des Balkens kann dort ein kleines "×" stehen, der Vorschlag zum Schließen.
    static let closeFont = NSFont.systemFont(ofSize: 13, weight: .medium)

    static func closeBubbleRect(in rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - 12 - 26, y: rect.midY - 9, width: 26, height: 18)
    }

    /// Die lila Blase "ready" neben der Insel. Bei mehreren fertigen Sitzungen steht die Anzahl dabei.
    static let readyFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    static func readyText(count: Int) -> String {
        count > 1 ? "ready \(count)" : "ready"
    }

    static func readyBubbleWidth(count: Int) -> CGFloat {
        width(readyText(count: count), font: readyFont) + 18
    }

    static func readyBubble(in rect: NSRect, count: Int) {
        roundedFill(rect, radius: rect.height / 2, color: Theme.mark)
        text(readyText(count: count), in: rect, font: readyFont, color: .white, alignment: .center)
    }

    static func roundedFill(_ rect: NSRect, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// Eine Sitzungszeile: Punkt, Titel, rechts der Zustand.
    static func sessionRow(_ row: Row, in rect: NSRect, hovered: Bool, columns: RowColumns? = nil) {
        if row.status == .needsDecision {
            roundedFill(rect, radius: 10, color: Theme.raised)
        } else if hovered {
            roundedFill(rect, radius: 10, color: Theme.hover)
        }
        dot(center: CGPoint(x: rect.minX + 18, y: rect.midY), status: row.status, mark: row.mark, idle: row.suggestClose)

        // Ganz rechts: kleiner Balken, wie voll das Kontextfenster ist.
        var right = rect.maxX - 12
        // Ganz rechts gibt es eine feste Spalte für Balken und "close". So stehen die Statustexte davor
        // in allen Zeilen bündig untereinander.
        let slot = closeBubbleRect(in: rect)
        if row.contextSlot || row.suggestClose { right = slot.minX - 8 }
        if row.suggestClose {
            // Fertig und länger ruhig: Vorschlag, den Punkt zu schließen. Ein Klick darauf schließt ihn.
            let bubble = NSRect(x: slot.midX - 9, y: slot.midY - 9, width: 18, height: 18)
            roundedFill(bubble, radius: 9, color: NSColor(white: 1, alpha: 0.16))
            text("×", in: bubble, font: closeFont, color: Theme.textPrimary, alignment: .center)
        } else if let fraction = row.context {
            contextBar(NSRect(x: slot.minX, y: rect.midY - 3, width: slot.width, height: 6), fraction: fraction)
        }

        let waiting = row.status == .needsDecision
        let statusFont = RowColumns.statusFont(for: row)
        let label = RowColumns.statusLabel(for: row)
        // Die Spalte ist so breit wie der längste Statustext der Liste, der Text steht darin rechtsbündig.
        let statusWidth = max(columns?.status ?? 0, width(label, font: statusFont))
        let statusRect = NSRect(x: right - statusWidth, y: rect.minY, width: statusWidth, height: rect.height)
        text(label, in: statusRect, font: statusFont,
             color: row.ready ? Theme.mark : (waiting ? Theme.decision : Theme.textSecondary), alignment: .right)

        // Links vom Statustext: Modell und Reasoning-Stufe, klein und zurückhaltend. Jeder Teil hat seine eigene
        // Spalte mit gemeinsamer Breite, damit gleiche Angaben in allen Zeilen genau untereinander stehen.
        var titleEnd = statusRect.minX - 10
        let parts = RowColumns.parts(of: row.detail)
        let detailFont = Theme.font(11)
        let separatorWidth = width(RowColumns.separator, font: detailFont)
        var widths = columns?.detail ?? []
        for (i, part) in parts.enumerated() {
            let w = width(part, font: detailFont)
            if i < widths.count { widths[i] = max(widths[i], w) } else { widths.append(w) }
        }
        if !widths.isEmpty, rect.width >= 420 {
            let total = widths.reduce(0, +) + separatorWidth * CGFloat(widths.count - 1)
            var x = titleEnd - total
            let detailColor = Theme.textSecondary.withAlphaComponent(0.75)
            for (i, part) in parts.enumerated() {
                text(part, in: NSRect(x: x, y: rect.minY, width: widths[i], height: rect.height), font: detailFont, color: detailColor)
                if i + 1 < parts.count {
                    text(RowColumns.separator, in: NSRect(x: x + widths[i], y: rect.minY, width: separatorWidth + 1, height: rect.height),
                         font: detailFont, color: detailColor)
                }
                x += widths[i] + separatorWidth
            }
            titleEnd -= total + 12
        }
        let titleX = rect.minX + titleInset
        var titleWidth = titleEnd - titleX
        let titleFont = Theme.font(13, .medium)
        // Kleine Kennzeichnungen direkt hinter dem Titel: Herkunft (VS Code, ChatGPT) und Anzahl laufender Subagenten.
        var badges: [String] = []
        if let tag = row.tag { badges.append(tag) }
        if !row.subagents.isEmpty { badges.append("+\(row.subagents.count)") }
        if !badges.isEmpty {
            let tagFont = Theme.font(10, .medium)
            let widths = badges.map { width($0, font: tagFont) + 10 }
            let total = widths.reduce(0, +) + CGFloat(badges.count) * 6
            titleWidth = min(width(row.title, font: titleFont), max(20, titleWidth - total))
            var x = titleX + titleWidth + 6
            for (badge, w) in zip(badges, widths) {
                let tagRect = NSRect(x: x, y: rect.midY - 8, width: w, height: 16)
                roundedFill(tagRect, radius: 4, color: NSColor(white: 1, alpha: 0.14))
                text(badge, in: tagRect, font: tagFont, color: Theme.textSecondary, alignment: .center)
                x += w + 6
            }
        }
        let titleRect = NSRect(x: titleX, y: rect.minY, width: titleWidth, height: rect.height)
        text(row.title, in: titleRect, font: titleFont, color: Theme.textPrimary)
    }
}
