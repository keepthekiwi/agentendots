import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Punkt schließen", .german)
struct DismissedTests {
    @Test("Ein geschlossener Punkt bleibt weg, bis die Sitzung sich mit etwas Neuem meldet")
    func hidesUntilNewActivity() {
        var closed = DismissedSessions()
        closed.dismiss("local_a", now: 100)
        #expect(closed.hides("local_a", lastEvent: 90))
        #expect(closed.hides("local_a", lastEvent: 100))
        #expect(closed.hides("local_a", lastEvent: 101) == false)
        #expect(closed.hides("local_b", lastEvent: 50) == false)
    }

    @Test("Bleibt nach einem Neustart erhalten, Ungültiges fällt weg")
    func persistence() {
        var closed = DismissedSessions()
        closed.dismiss("local_a", now: 100)
        let restored = DismissedSessions(stored: closed.stored)
        #expect(restored.hides("local_a", lastEvent: 99))
        let dirty = DismissedSessions(stored: ["ok": 5, "../x": 5, "minus": -1, "nan": .nan, "mit leer": 3])
        #expect(dirty.stored == ["ok": 5])
        closed.dismiss("../böse", now: 1)
        #expect(closed.stored.count == 1)
    }

    @Test("Aufräumen: nach einem Tag oder sobald die Sitzung wieder aktiv war")
    func prune() {
        var closed = DismissedSessions()
        closed.dismiss("alt", now: 0)
        closed.dismiss("wieder-aktiv", now: 10_000)
        closed.dismiss("bleibt", now: 10_000)
        let now = 24.0 * 3600 + 100
        let changed = closed.prune(now: now, lastEvents: ["wieder-aktiv": 20_000, "bleibt": 500])
        #expect(changed)
        #expect(closed.stored.keys.sorted() == ["bleibt"])
        #expect(closed.prune(now: now, lastEvents: [:]) == false)
    }

    @Test("Die Liste wächst nicht unbegrenzt")
    func bounded() {
        var closed = DismissedSessions()
        for i in 0..<500 { closed.dismiss("s\(i)", now: Double(i)) }
        #expect(closed.stored.count == DismissedSessions.maxRemembered)
        #expect(closed.stored["s499"] != nil && closed.stored["s0"] == nil)
        #expect(DismissedSessions(stored: Dictionary(uniqueKeysWithValues: (0..<500).map { ("x\($0)", Double($0 + 1)) })).stored.count == DismissedSessions.maxRemembered)
    }
}
