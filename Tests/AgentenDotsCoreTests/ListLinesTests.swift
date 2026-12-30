import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Trennlinien", .german)
struct ListLinesTests {
    private let k = "linie_k", p = "linie_p"

    @Test("Eine Linie steht über ihrer Zeile und übersteht Speichern und Laden")
    func insert() {
        var order = SessionOrder(ids: ["a", "b", "c"])
        let inserted = order.insert(line: k, above: "b", rows: ["a", "b", "c"])
        #expect(inserted && order.ids == ["a", k, "b", "c"])
        #expect(SessionOrder(ids: order.ids).lines(above: ["a", "b", "c"]) == ["b": k])
        #expect(order.arrange(["a", "b", "c"]) == ["a", "b", "c"])
        let twice = order.insert(line: p, above: "b", rows: ["a", "b", "c"])
        #expect(!twice)
    }

    @Test("Schließt man die erste Sitzung unter der Linie, rückt die Linie zur nächsten. Sind alle zu, ist sie weg")
    func disappears() {
        let order = SessionOrder(ids: ["a", k, "b", "c", p, "d"])
        #expect(order.lines(above: ["a", "c", "d"]) == ["c": k, "d": p])
        #expect(order.lines(above: ["a", "d"]) == ["d": p])
        #expect(order.lines(above: ["a"]).isEmpty)
        #expect(order.lines(above: ["a", "b", "c", "d"]) == ["b": k, "d": p])
    }

    @Test("Eine neue Sitzung landet nie unter einer verschwundenen Linie")
    func newSession() {
        var order = SessionOrder(ids: ["a", k, "b"])
        _ = order.arrange(["a", "neu", "neu2"])
        #expect(order.ids == ["a", "neu", "neu2", k, "b"])
        #expect(order.lines(above: ["a", "neu", "neu2"]).isEmpty)
        var visible = SessionOrder(ids: ["a", k, "b"])
        _ = visible.arrange(["a", "b", "neu"])
        #expect(visible.ids == ["a", k, "b", "neu"])
    }

    @Test("Umstellen vergisst verschwundene Linien, sichtbare bleiben")
    func dropEmpty() {
        var order = SessionOrder(ids: ["a", k, "weg", p, "d"])
        order.dropEmptyLines(rows: ["a", "d"])
        #expect(order.ids == ["a", "weg", p, "d"])
    }

    @Test("Verschieben: Zeile über die Linie, Linie über Zeilen")
    func move() {
        var order = SessionOrder(ids: ["a", k, "b", "c"])
        order.move("a", toDisplayIndex: 1, among: ["a", k, "b", "c"])
        #expect(order.ids == [k, "a", "b", "c"])
        order.move(k, toDisplayIndex: 2, among: [k, "a", "b", "c"])
        #expect(order.ids == ["a", "b", k, "c"])
        order.remove(line: k)
        order.remove(line: "a")
        #expect(order.ids == ["a", "b", "c"])
    }

    @Test("Auch bei voller Merkliste gehen Linien nicht verloren")
    func surplus() {
        var order = SessionOrder(ids: [k] + (0..<199).map { "s\($0)" })
        _ = order.arrange(["neu1", "neu2", "s198"])
        #expect(order.ids.contains(k) && order.ids.count == SessionOrder.maxRemembered)
    }

    @Test("Namen: gesäubert, gekürzt, leer erlaubt, Fremdes verworfen")
    func names() {
        var lines = ListLines(stored: [k: "  Kunden\n ", "local_x": "nein", p: String(repeating: "x", count: 99)])
        #expect(lines.names[k] == "Kunden" && lines.names["local_x"] == nil && lines.names[p]?.count == ListLines.maxNameLength)
        let changed = lines.rename(k, to: "   ")
        #expect(changed && lines.names[k] == "")
        let unknown = lines.rename("linie_fremd", to: "x")
        #expect(!unknown)
        lines.keep([k])
        #expect(lines.names == [k: ""])
        let id = lines.create()
        #expect(id.map { ListLines.isLine($0) && Validation.isIdentifier($0, maxLength: 90) } == true)
        for _ in 0..<50 { _ = lines.create() }
        #expect(lines.names.count == ListLines.maxCount)
    }

    private func layout(_ ids: String...) -> ListLayout {
        ListLayout(items: ids.map { .init(id: $0, height: ListLines.isLine($0) ? 20 : 34) }, gap: 2)
    }

    @Test("Plätze: Linien sind flacher als Zeilen")
    func places() {
        let l = layout("a", k, "b")
        #expect(l.tops() == [0, 36, 58] && l.height == 92)
        #expect(layout().height == 0)
    }

    @Test("Ziehen ohne Linien rastet wie bisher bei der halben Zeile ein und bleibt in der Liste")
    func dragRows() {
        let l = layout("a", "b", "c")
        #expect(l.target(moving: 0, offset: 17) == 0 && l.target(moving: 0, offset: 19) == 1)
        #expect(l.target(moving: 0, offset: 72) == 2 && l.target(moving: 0, offset: 900) == 2)
        #expect(l.target(moving: 2, offset: -900) == 0)
    }

    @Test("Eine Linie bleibt nie am Ende und nie direkt an einer anderen liegen")
    func dragLine() {
        #expect(layout("a", k, "b").target(moving: 1, offset: 900) == 1)
        #expect(layout("a", k, "b").target(moving: 1, offset: -900) == 0)
        let two = layout("a", k, "b", "c", p, "d")
        for offset in stride(from: -200.0, through: 200, by: 5) {
            let order = two.order(moving: 1, to: two.target(moving: 1, offset: offset)).map { two.items[$0] }
            #expect(!order[order.count - 1].isLine)
            #expect(!zip(order, order.dropFirst()).contains { $0.isLine && $1.isLine })
        }
    }
}
