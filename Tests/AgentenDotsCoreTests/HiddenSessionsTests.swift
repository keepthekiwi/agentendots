import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Ausblendliste", .german)
struct HiddenSessionsTests {
    @Test("Ausblenden und wieder einblenden")
    func hideAndUnhide() {
        var list = HiddenSessions()
        let first = list.hide("cowork-1111111111111111", title: "Newsletter", tag: "Cowork", now: 100)
        #expect(first)
        #expect(list.contains("cowork-1111111111111111"))
        // Zweimal dieselbe Zeile ergibt keinen zweiten Eintrag.
        let again = list.hide("cowork-1111111111111111", title: "Newsletter", tag: "Cowork", now: 200)
        #expect(again == false)
        #expect(list.entries.count == 1)
        let removed = list.unhide("cowork-1111111111111111")
        #expect(removed)
        #expect(list.contains("cowork-1111111111111111") == false)
        let removedAgain = list.unhide("cowork-1111111111111111")
        #expect(removedAgain == false)
    }

    @Test("Neueste zuerst, bleibt nach einem Neustart erhalten")
    func persistence() {
        var list = HiddenSessions()
        list.hide("local_a", title: "Erste", tag: "", now: 100)
        list.hide("cowork-b", title: "Zweite", tag: "Cowork", now: 200)
        #expect(list.entries.map(\.id) == ["cowork-b", "local_a"])
        let restored = HiddenSessions(stored: list.stored)
        #expect(restored == list)
    }

    @Test("Ungültiges fällt beim Laden weg, Titel werden gekürzt und bereinigt")
    func sanitizes() {
        let long = String(repeating: "x", count: 500)
        let restored = HiddenSessions(stored: [
            ["id": "ok", "title": "Zeile\nmit Umbruch", "tag": "Cowork", "ts": 5.0],
            ["id": "../böse", "title": "x", "ts": 5.0],
            ["id": "ohne-zeit", "title": "x"],
            ["id": "nan", "title": "x", "ts": Double.nan],
            ["id": "ok", "title": "doppelt", "ts": 6.0],
            ["id": "lang", "title": long, "ts": 4.0],
        ])
        #expect(restored.entries.map(\.id) == ["ok", "lang"])
        #expect(restored.entries[0].title == "Zeilemit Umbruch")
        #expect(restored.entries[1].title.count == HiddenSessions.maxTitleLength)
        var list = HiddenSessions()
        let invalid = list.hide("mit leer", title: "x", tag: "", now: 1)
        #expect(invalid == false)
        #expect(list.entries.isEmpty)
    }

    @Test("Höchstens 200 Einträge, der älteste fällt heraus")
    func capped() {
        var list = HiddenSessions()
        for i in 0..<(HiddenSessions.maxEntries + 5) {
            list.hide("s\(i)", title: "\(i)", tag: "", now: Double(i + 1))
        }
        #expect(list.entries.count == HiddenSessions.maxEntries)
        #expect(list.contains("s0") == false)
        #expect(list.contains("s\(HiddenSessions.maxEntries + 4)"))
    }

    @Test("Ungelesene Cowork-Antwort: nur Cowork und nur fertig")
    func unreadCowork() {
        #expect(UnreadCowork.applies(origin: CoworkOrigin.name, status: .done))
        #expect(UnreadCowork.applies(origin: CoworkOrigin.name, status: .needsDecision) == false)
        #expect(UnreadCowork.applies(origin: CoworkOrigin.name, status: .working) == false)
        #expect(UnreadCowork.applies(origin: SessionOrigin.vscode, status: .done) == false)
    }
}
