import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Reihenfolge per Ziehen", .german)
struct SessionOrderTests {
    @Test("Ohne Eingriff gilt die Reihenfolge des ersten Auftretens, Neues kommt ans Ende")
    func defaultOrder() {
        var order = SessionOrder()
        #expect(order.arrange(["a", "b", "c"]) == ["a", "b", "c"])
        #expect(order.arrange(["a", "b", "c", "d"]) == ["a", "b", "c", "d"])
    }

    @Test("Verschieben nach oben, nach unten, ans Ende und an dieselbe Stelle")
    func move() {
        var order = SessionOrder()
        var shown = order.arrange(["a", "b", "c", "d"])
        order.move("d", toDisplayIndex: 0, among: shown)
        shown = order.arrange(["a", "b", "c", "d"])
        #expect(shown == ["d", "a", "b", "c"])
        order.move("d", toDisplayIndex: 2, among: shown)
        shown = order.arrange(["a", "b", "c", "d"])
        #expect(shown == ["a", "b", "d", "c"])
        order.move("a", toDisplayIndex: 3, among: shown)
        shown = order.arrange(["a", "b", "c", "d"])
        #expect(shown == ["b", "d", "c", "a"])
        order.move("d", toDisplayIndex: 1, among: shown)
        #expect(order.arrange(["a", "b", "c", "d"]) == ["b", "d", "c", "a"])
    }

    @Test("Eine Sammelzeile zieht alle ihre Sitzungen mit")
    func moveGroup() {
        var order = SessionOrder(ids: ["a", "b", "x", "y"])
        order.move("a", toDisplayIndex: 2, among: ["a", "x", "y"], followers: ["b"])
        #expect(order.ids == ["x", "y", "a", "b"])
        order.move("a", toDisplayIndex: 1, among: ["x", "y", "a"], followers: ["b"])
        #expect(order.ids == ["x", "a", "b", "y"])
    }

    @Test("Ungültige Ziele werden begrenzt, unbekannte Sitzungen ignoriert")
    func clamped() {
        var order = SessionOrder()
        let shown = order.arrange(["a", "b", "c"])
        order.move("a", toDisplayIndex: 99, among: shown)
        #expect(order.arrange(["a", "b", "c"]) == ["b", "c", "a"])
        order.move("a", toDisplayIndex: -5, among: order.arrange(["a", "b", "c"]))
        #expect(order.arrange(["a", "b", "c"]) == ["a", "b", "c"])
        order.move("gibtesnicht", toDisplayIndex: 0, among: ["a", "b", "c"])
        #expect(order.arrange(["a", "b", "c"]) == ["a", "b", "c"])
        var single = SessionOrder()
        single.move("x", toDisplayIndex: 0, among: single.arrange(["x"]))
        #expect(single.arrange(["x"]) == ["x"])
    }

    @Test("Eine Sitzung, die verschwindet und wiederkommt, behält ihren Platz")
    func remembersAbsent() {
        var order = SessionOrder()
        order.move("c", toDisplayIndex: 0, among: order.arrange(["a", "b", "c"]))
        #expect(order.arrange(["a", "b"]) == ["a", "b"])
        #expect(order.arrange(["a", "b", "c"]) == ["c", "a", "b"])
    }

    @Test("Verschieben bezieht sich auf die sichtbaren Zeilen, auch wenn dazwischen Unsichtbares liegt")
    func moveAmongVisible() {
        var order = SessionOrder(ids: ["a", "x", "b", "y", "c"])
        let shown = order.arrange(["a", "b", "c"])
        #expect(shown == ["a", "b", "c"])
        order.move("c", toDisplayIndex: 1, among: shown)
        #expect(order.arrange(["a", "b", "c"]) == ["a", "c", "b"])
        #expect(order.arrange(["a", "b", "c", "x", "y"]) == ["a", "x", "c", "b", "y"])
    }

    @Test("Gespeicherte Liste: Ungültiges und Doppeltes fällt weg, die Reihenfolge überlebt einen Neustart")
    func persistence() {
        var order = SessionOrder()
        order.move("local_b", toDisplayIndex: 0, among: order.arrange(["local_a", "local_b"]))
        let restored = SessionOrder(ids: order.ids)
        #expect(restored == order)
        var again = restored
        #expect(again.arrange(["local_a", "local_b", "local_c"]) == ["local_b", "local_a", "local_c"])

        let dirty = SessionOrder(ids: ["ok", "ok", "../etc", "mit leer", "", String(repeating: "z", count: 200), "auch-ok"])
        #expect(dirty.ids == ["ok", "auch-ok"])
    }

    @Test("Die Liste wächst nicht unbegrenzt und vergisst zuerst, was nicht angezeigt wird")
    func bounded() {
        var order = SessionOrder()
        _ = order.arrange(["bleibt"])
        for i in 0..<500 { _ = order.arrange(["bleibt", "s\(i)"]) }
        #expect(order.ids.count == SessionOrder.maxRemembered)
        #expect(order.ids.contains("bleibt"))
        #expect(order.ids.contains("s499"))
        #expect(!order.ids.contains("s0"))
        #expect(SessionOrder(ids: (0..<500).map { "x\($0)" }).ids.count == SessionOrder.maxRemembered)
    }
}
