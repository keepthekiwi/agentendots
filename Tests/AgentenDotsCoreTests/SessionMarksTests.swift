import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Lila Markierung und ready-Blase", .german)
struct SessionMarksTests {
    @Test("Jeder Rechtsklick schaltet eine Stufe weiter: aus, ein Ring, zwei Ringe, aus")
    func cycle() {
        var marks = SessionMarks()
        #expect(marks.level("a") == .none)
        #expect(marks.cycle("a") == .keep)
        #expect(marks.cycle("a") == .once)
        #expect(marks.cycle("a") == .none)
        #expect(marks.cycle("a") == .keep)
        #expect(marks.level("b") == .none)
    }

    @Test("Blase nur für markierte, fertige Sitzungen")
    func readyOnlyWhenDone() {
        var marks = SessionMarks()
        marks.cycle("a")
        #expect(marks.isReady("a", status: .working) == false)
        #expect(marks.isReady("a", status: .needsDecision) == false)
        #expect(marks.isReady("a", status: .done) == true)
        #expect(marks.isReady("unmarkiert", status: .done) == false)
    }

    @Test("Ein Ring: Klick auf die Blase lässt die Markierung stehen, die Blase kommt beim nächsten Fertigwerden wieder")
    func keepLevel() {
        var marks = SessionMarks()
        marks.cycle("a")
        marks.sync(statuses: ["a": .done])
        #expect(marks.isReady("a", status: .done))
        marks.acknowledge("a")
        #expect(marks.level("a") == .keep)
        #expect(marks.isReady("a", status: .done) == false)
        // Solange die Sitzung fertig bleibt, kommt die Blase nicht zurück.
        marks.sync(statuses: ["a": .done])
        #expect(marks.isReady("a", status: .done) == false)
        // Sie arbeitet wieder und wird erneut fertig: Blase ist wieder da.
        marks.sync(statuses: ["a": .working])
        marks.sync(statuses: ["a": .done])
        #expect(marks.isReady("a", status: .done))
    }

    @Test("Ein Ring ohne Klick: Die Blase verschwindet, sobald die Sitzung wieder arbeitet")
    func keepWithoutClick() {
        var marks = SessionMarks()
        marks.cycle("a")
        marks.sync(statuses: ["a": .done])
        #expect(marks.isReady("a", status: .done))
        marks.sync(statuses: ["a": .working])
        #expect(marks.isReady("a", status: .working) == false)
        #expect(marks.level("a") == .keep)
    }

    @Test("Zwei Ringe: Nach dem Klick auf die Blase sind Blase und Markierung weg")
    func onceLevel() {
        var marks = SessionMarks()
        marks.cycle("a")
        marks.cycle("a")
        #expect(marks.level("a") == .once)
        #expect(marks.isReady("a", status: .done))
        marks.acknowledge("a")
        #expect(marks.level("a") == .none)
        #expect(marks.isReady("a", status: .done) == false)
    }

    @Test("Frisch markiert, während die Sitzung schon fertig ist: Blase erscheint sofort, auch nach früherem Klick")
    func markWhileDone() {
        var marks = SessionMarks()
        marks.cycle("a")
        marks.acknowledge("a")
        #expect(marks.isReady("a", status: .done) == false)
        marks.cycle("a")
        #expect(marks.level("a") == .once)
        #expect(marks.isReady("a", status: .done))
    }

    @Test("Verschwundene Sitzungen verlieren ihre Markierung")
    func syncDropsGone() {
        var marks = SessionMarks()
        marks.cycle("a")
        marks.cycle("b")
        // Noch nicht gelesene Zeilen (Chat und Cowork nach dem Start) behalten sie.
        marks.sync(statuses: ["b": .working]) { $0 == "a" }
        #expect(marks.level("a") != .none)
        marks.sync(statuses: ["b": .working])
        #expect(marks.level("a") == .none)
        #expect(marks.level("b") == .keep)
    }

    @Test("Speichern und Laden, Ungültiges fällt weg, die Menge ist begrenzt")
    func persistence() {
        var marks = SessionMarks()
        marks.cycle("local_a")
        marks.cycle("local_b")
        marks.cycle("local_b")
        let restored = SessionMarks(stored: marks.stored)
        #expect(restored.level("local_a") == .keep && restored.level("local_b") == .once)

        let dirty = SessionMarks(stored: ["ok": 1, "../x": 1, "null": 0, "zu-hoch": 7, "mit leer": 2])
        #expect(dirty.stored == ["ok": 1])

        var many = SessionMarks()
        for i in 0..<300 { many.cycle("s\(i)") }
        #expect(many.stored.count == SessionMarks.maxRemembered)
        #expect(SessionMarks(stored: Dictionary(uniqueKeysWithValues: (0..<300).map { ("s\($0)", 1) })).stored.count == SessionMarks.maxRemembered)
        #expect(many.cycle("../böse") == .none)
    }
}
