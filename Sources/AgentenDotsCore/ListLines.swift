import Foundation

/// Trennlinien zwischen den Sitzungen, mit denen der Nutzer seine Liste in Kategorien teilt.
///
/// Eine Linie steht mit eigener Kennung mitten in der Reihenfolge (`SessionOrder`) und gilt für die Sitzungen unter ihr
/// bis zur nächsten Linie. Hier liegen nur ihre Namen.
public struct ListLines: Sendable, Equatable {
    public static let prefix = "linie_"
    /// So viele Linien gibt es höchstens.
    public static let maxCount = 30
    public static let maxNameLength = 40
    /// Die Linie über T3 Code. Sie entsteht von selbst und steht mit T3 Code am Ende, nur "Neu" kommt noch danach (`SessionOrder.pinToEnd`).
    public static let t3 = prefix + "t3"

    /// Die Linie "Neu": Unter ihr sammeln sich am Ende Sitzungen, die der Nutzer noch keiner Kategorie zugeordnet hat
    /// (`SessionOrder.arrange`). Ihr Name folgt der Sprache und wird nicht gespeichert.
    public static let fresh = prefix + "neu"
    public static var freshName: String { L("New", "Neu") }

    /// Kennung → Name. Ein leerer Name heißt: schlichte Linie.
    public private(set) var names: [String: String]

    public init(stored: [String: String] = [:]) {
        names = Dictionary(uniqueKeysWithValues: stored.filter { Self.isLine($0.key) && Validation.isIdentifier($0.key, maxLength: 90) }
            .sorted { $0.key == Self.t3 || ($1.key != Self.t3 && $0.key < $1.key) }.prefix(Self.maxCount).map { ($0.key, Self.clean($0.value)) })
    }

    public static func isLine(_ id: String) -> Bool { id.hasPrefix(prefix) }

    public static func clean(_ name: String) -> String {
        String((TitleParser.clean(name) ?? "").prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Der Name, der in der Liste steht.
    public func name(of id: String) -> String { id == Self.fresh ? Self.freshName : names[id] ?? "" }

    /// Legt eine neue, noch namenlose Linie an. `nil`, wenn es schon zu viele gibt.
    public mutating func create() -> String? {
        guard names.count < Self.maxCount else { return nil }
        let id = Self.prefix + UUID().uuidString.lowercased()
        names[id] = ""
        return id
    }

    /// Benennt die Linie über T3 Code: wie die Linie, die der Nutzer dort selbst gesetzt hatte (`adopted`), sonst wie
    /// zuletzt, beim ersten Mal "T3". Liefert, ob sich etwas geändert hat.
    public mutating func nameT3(adopting adopted: String?) -> Bool {
        let before = names
        let old = adopted.flatMap { names.removeValue(forKey: $0) } ?? ""
        if !old.isEmpty { names[Self.t3] = old } else if names[Self.t3] == nil { names[Self.t3] = "T3" }
        return names != before
    }

    /// Eigene Linien, die genauso heißen wie die über T3 Code. Sie waren für T3 Code gedacht, stehen aber noch über
    /// Sitzungen, die nur dazugekommen sind. Neben der festen Linie sind sie doppelt.
    public var t3Twins: [String] {
        guard let name = names[Self.t3], !name.isEmpty else { return [] }
        return names.filter { $0.key != Self.t3 && $0.value.caseInsensitiveCompare(name) == .orderedSame }.map(\.key)
    }

    /// Ändert den Namen. Liefert, ob sich etwas geändert hat.
    @discardableResult
    public mutating func rename(_ id: String, to name: String) -> Bool {
        guard let old = names[id] else { return false }
        names[id] = Self.clean(name)
        return names[id] != old
    }

    /// Vergisst Linien, die nicht mehr in der Reihenfolge stehen. Der Name über T3 Code bleibt für das nächste Mal. Liefert, ob sich etwas geändert hat.
    @discardableResult
    public mutating func keep(_ ids: Set<String>) -> Bool {
        let before = names.count
        names = names.filter { ids.contains($0.key) || $0.key == Self.t3 }
        return names.count != before
    }
}

/// Wo die Teile der Liste stehen: Zeilen und Trennlinien, verschieden hoch, untereinander.
public struct ListLayout: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let height: Double
        public init(id: String, height: Double) { (self.id, self.height) = (id, height) }
        public var isLine: Bool { ListLines.isLine(id) }
    }

    public let items: [Item]
    public let gap: Double

    public init(items: [Item], gap: Double) { (self.items, self.gap) = (items, gap) }

    public var height: Double {
        items.reduce(0) { $0 + $1.height } + gap * Double(max(0, items.count - 1))
    }

    /// Abstand jedes Teils vom oberen Rand der Liste, wenn die Teile in dieser Reihenfolge stehen.
    public func tops(_ order: [Int]? = nil) -> [Double] {
        var tops = Array(repeating: 0.0, count: items.count), y = 0.0
        for i in order ?? Array(items.indices) {
            tops[i] = y
            y += items[i].height + gap
        }
        return tops
    }

    /// Reihenfolge, nachdem Teil `index` an die Stelle `target` gerückt ist.
    public func order(moving index: Int, to target: Int) -> [Int] {
        var order = Array(items.indices)
        order.insert(order.remove(at: index), at: target)
        return order
    }

    /// Eine Linie braucht unter sich eine Sitzung und darf nicht direkt an eine andere Linie stoßen: Sonst stünde eine
    /// von beiden über nichts und verschwände. Sitzungen dürfen überall hin.
    private func allows(moving index: Int, to target: Int) -> Bool {
        guard items[index].isLine else { return true }
        let order = order(moving: index, to: target)
        guard target + 1 < order.count, !items[order[target + 1]].isLine else { return false }
        return target == 0 || !items[order[target - 1]].isLine
    }

    /// Stelle, an der Teil `index` beim Loslassen landet, wenn es um `offset` gezogen wurde: die nächstgelegene erlaubte.
    public func target(moving index: Int, offset: Double) -> Int {
        guard items.indices.contains(index) else { return 0 }
        let wanted = tops()[index] + offset
        func distance(_ target: Int) -> Double { abs(tops(order(moving: index, to: target))[index] - wanted) }
        return items.indices.filter { $0 == index || allows(moving: index, to: $0) }.min { distance($0) < distance($1) } ?? index
    }
}
