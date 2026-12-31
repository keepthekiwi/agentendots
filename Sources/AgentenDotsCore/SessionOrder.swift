import Foundation

/// Die vom Nutzer per Ziehen festgelegte Reihenfolge der Sitzungen.
/// Neue Sitzungen kommen ans Ende. Die Reihenfolge bleibt über einen Neustart der App erhalten.
public struct SessionOrder: Sendable, Equatable {
    /// So viele Sitzungen merkt sich die Reihenfolge höchstens, auch wenn sie gerade nicht angezeigt werden.
    public static let maxRemembered = 200

    public private(set) var ids: [String]

    /// Übernimmt eine gespeicherte Liste. Ungültige und doppelte Einträge werden verworfen.
    public init(ids: [String] = []) {
        var seen = Set<String>()
        self.ids = ids.filter { Validation.isIdentifier($0, maxLength: 90) && seen.insert($0).inserted }
        if self.ids.count > Self.maxRemembered { self.ids.removeFirst(self.ids.count - Self.maxRemembered) }
    }

    /// Liefert die vorhandenen Sitzungen in Anzeige-Reihenfolge.
    /// `present` ist die Standard-Reihenfolge (nach erstem Auftreten); Unbekanntes wird hinten angefügt.
    ///
    /// Teilt der Nutzer seine Liste mit eigenen Linien ein, kommen neue Sitzungen, für die `fresh` gilt, unter die Linie
    /// "Neu" ganz am Ende. Sonst sähe es aus, als gehörten sie zur letzten Kategorie. "Neu" bleibt immer der letzte
    /// Abschnitt, auch wenn etwas dahinter gerät.
    public mutating func arrange(_ present: [String], fresh: (String) -> Bool = { _ in false }) -> [String] {
        var known = Set(ids)
        let presentSet = Set(present)
        let hasOwnLines = ids.contains { ListLines.isLine($0) && $0 != ListLines.t3 && $0 != ListLines.fresh }
        var new: [String] = []
        for id in present where known.insert(id).inserted {
            if hasOwnLines, fresh(id) { new.append(id) } else { ids.insert(id, at: endOfList(presentSet)) }
        }
        let place = section(of: ListLines.fresh)
        if place != nil || !new.isEmpty {
            let block = (place.map { Array(ids[$0]) } ?? [ListLines.fresh]) + new
            if let place { ids.removeSubrange(place) }
            ids += block
        }
        if ids.count > Self.maxRemembered {
            // Zuerst die ältesten Einträge vergessen, die gerade nicht angezeigt werden.
            // Unter "Neu" und bei T3 Code geht dabei nichts verloren: Dort landen sie von selbst wieder.
            var surplus = ids.count - Self.maxRemembered
            let loose = Set([ListLines.fresh, ListLines.t3].compactMap(section).flatMap { ids[$0] })
            for pass in [loose, Set(ids)] {
                ids.removeAll { id in
                    guard surplus > 0, pass.contains(id), !presentSet.contains(id), !ListLines.isLine(id) else { return false }
                    surplus -= 1
                    return true
                }
            }
        }
        return ids.filter { presentSet.contains($0) }
    }

    /// Verschiebt eine Sitzung an die Stelle `index` der angezeigten Liste `displayed`.
    /// `followers` sind weitere Sitzungen derselben Sammelzeile. Sie stehen danach direkt hinter ihr: Bliebe eine
    /// zurück, stünde die Sammelzeile wieder an deren Stelle.
    public mutating func move(_ id: String, toDisplayIndex index: Int, among displayed: [String], followers: [String] = []) {
        guard displayed.contains(id), ids.contains(id) else { return }
        let block = [id] + followers.filter { $0 != id && ids.contains($0) }
        let others = displayed.filter { $0 != id }
        let target = max(0, min(index, others.count))
        ids.removeAll { block.contains($0) }
        if target < others.count, let before = ids.firstIndex(of: others[target]) {
            ids.insert(contentsOf: block, at: before)
        } else if let last = others.last, let after = ids.firstIndex(of: last) {
            ids.insert(contentsOf: block, at: after + 1)
        } else {
            ids.append(contentsOf: block)
        }
    }

    // MARK: Trennlinien

    /// Eine Linie und alles unter ihr bis zur nächsten. `nil`, wenn es sie nicht gibt.
    private func section(of line: String) -> Range<Int>? {
        guard let start = ids.firstIndex(of: line) else { return nil }
        return start..<(ids[(start + 1)...].firstIndex(where: ListLines.isLine) ?? ids.count)
    }

    /// Wo eine neue Sitzung hinkommt: ans Ende, aber vor eine Trennlinie, deren Sitzungen alle geschlossen sind.
    /// Sonst erschiene diese Linie wieder, und zwar über einer Sitzung, die nicht zu ihr gehört.
    private func endOfList(_ present: Set<String>) -> Int {
        let last = ids.lastIndex { present.contains($0) } ?? -1
        return ids[(last + 1)...].firstIndex(where: ListLines.isLine) ?? ids.count
    }

    /// Die sichtbaren Linien: zu jeder angezeigten Zeile die Linie direkt über ihr. Eine Linie, unter der bis zur
    /// nächsten keine angezeigte Zeile steht, fehlt: Ihre Sitzungen sind geschlossen.
    public func lines(above rows: [String]) -> [String: String] {
        let shown = Set(rows)
        var result: [String: String] = [:], pending: String?
        for id in ids {
            if ListLines.isLine(id) {
                pending = id
            } else if shown.contains(id), let line = pending {
                result[id] = line
                pending = nil
            }
        }
        return result
    }

    /// Setzt eine Linie direkt über diese Zeile. Steht dort schon eine, passiert nichts.
    @discardableResult
    public mutating func insert(line: String, above row: String, rows: [String]) -> Bool {
        dropEmptyLines(rows: rows)
        guard ListLines.isLine(line), !ids.contains(line), lines(above: rows)[row] == nil, let place = ids.firstIndex(of: row) else { return false }
        ids.insert(line, at: place)
        return true
    }

    public mutating func remove(line: String) {
        ids.removeAll { $0 == line && ListLines.isLine($0) }
    }

    /// Tauscht eine Linie an ihrer Stelle gegen eine andere aus.
    public mutating func replace(line: String, with other: String) {
        guard ListLines.isLine(line), ListLines.isLine(other), !ids.contains(other), let place = ids.firstIndex(of: line) else { return }
        ids[place] = other
    }

    /// Schiebt diese Sitzungen ans Ende, mit der Linie `line` direkt darüber. Ihre Reihenfolge untereinander bleibt.
    /// Nur "Neu" steht noch darunter.
    ///
    /// Eine eigene Linie des Nutzers, unter der nur solche Sitzungen stehen, zieht mit. Stünde sie danach direkt unter
    /// `line`, ersetzt `line` sie, und ihre Kennung kommt zurück. Linien, unter denen auch anderes steht, bleiben dort.
    /// Ist keine der Sitzungen da, passiert nichts.
    public mutating func pinToEnd(_ members: Set<String>, under line: String, present: Set<String>) -> String? {
        guard ids.contains(where: { members.contains($0) && present.contains($0) }) else { return nil }
        // Abschnitte: eine Linie und alles bis zur nächsten. Der erste hat womöglich keine Linie.
        var sections: [(line: String?, ids: [String])] = [(nil, [])]
        for id in ids {
            if ListLines.isLine(id) { sections.append((id, [])) } else { sections[sections.count - 1].ids.append(id) }
        }
        var rest: [String] = [], block: [String] = [], fresh: [String] = []
        for section in sections {
            if section.line == ListLines.fresh {
                fresh += [ListLines.fresh] + section.ids.filter { !members.contains($0) }
                block += section.ids.filter(members.contains)
                continue
            }
            let shown = section.ids.filter(present.contains), pinned = section.ids.filter(members.contains)
            if let own = section.line, own != line {
                if !shown.isEmpty, shown.allSatisfy(members.contains) { block.append(own) } else { rest.append(own) }
            }
            rest += section.ids.filter { !members.contains($0) }
            block += pinned
        }
        let replaced = block.first.flatMap { ListLines.isLine($0) ? $0 : nil }
        if replaced != nil { block.removeFirst() }
        ids = rest + [line] + block + fresh
        return replaced
    }

    /// Vergisst die Linien, die gerade nicht zu sehen sind. Das geschieht, sobald der Nutzer selbst etwas umstellt.
    /// Bis dahin bleiben sie gemerkt: Startet die Claude-App neu, stehen Sitzungen und Linien wieder wie vorher.
    public mutating func dropEmptyLines(rows: [String]) {
        let visible = Set(lines(above: rows).values)
        // Was unter "Neu" stand und zu ist, hatte noch keine Kategorie. Ohne die Linie gälte es als Teil der vorigen.
        if !visible.contains(ListLines.fresh), let place = section(of: ListLines.fresh) { ids.removeSubrange(place) }
        ids.removeAll { ListLines.isLine($0) && !visible.contains($0) }
    }
}
