import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Laufzeit der Subagenten", .german)
struct ElapsedTimeTests {
    @Test("Minuten und Sekunden, ab einer Stunde mit Stunden")
    func label() {
        #expect(ElapsedTime.label(seconds: 0) == "0:00")
        #expect(ElapsedTime.label(seconds: 7.9) == "0:07")
        #expect(ElapsedTime.label(seconds: 59) == "0:59")
        #expect(ElapsedTime.label(seconds: 60) == "1:00")
        #expect(ElapsedTime.label(seconds: 754) == "12:34")
        #expect(ElapsedTime.label(seconds: 3599) == "59:59")
        #expect(ElapsedTime.label(seconds: 3600) == "1:00:00")
        #expect(ElapsedTime.label(seconds: 3735) == "1:02:15")
    }

    @Test("Unsinnige Werte: negativ, unendlich, riesig")
    func oddValues() {
        #expect(ElapsedTime.label(seconds: -30) == "0:00")
        #expect(ElapsedTime.label(seconds: .nan) == "0:00")
        #expect(ElapsedTime.label(seconds: .infinity) == "0:00")
        #expect(ElapsedTime.label(seconds: 1e12) == "99:59:59")
    }

    @Test("Arbeitende Subagenten zeigen die Laufzeit, wartende den Hinweis")
    func statusText() {
        #expect(ElapsedTime.statusText(status: .working, started: 1000, now: 1125, enabled: true) == "2:05")
        #expect(ElapsedTime.statusText(status: .needsDecision, started: 1000, now: 1125, enabled: true) == "wartet auf dich")
        #expect(ElapsedTime.statusText(status: .done, started: 1000, now: 1125, enabled: true) == "fertig")
        // Uhr des Mac zurückgestellt: nie eine negative Zeit.
        #expect(ElapsedTime.statusText(status: .working, started: 1000, now: 900, enabled: true) == "0:00")
    }

    @Test("Ausgeschaltet oder ohne bekannten Beginn bleibt der übliche Text")
    func fallback() {
        #expect(ElapsedTime.statusText(status: .working, started: 1000, now: 1125, enabled: false) == "arbeitet")
        #expect(ElapsedTime.statusText(status: .working, started: nil, now: 1125, enabled: true) == "arbeitet")
        #expect(ElapsedTime.statusText(status: .working, started: 0, now: 1125, enabled: true) == "arbeitet")
    }

    @Test("Der Sekundentakt läuft nur, wenn wirklich eine Laufzeit zu sehen ist")
    func ticking() {
        #expect(ElapsedTime.isTicking(status: .working, started: 1000, enabled: true))
        #expect(!ElapsedTime.isTicking(status: .working, started: 1000, enabled: false))
        #expect(!ElapsedTime.isTicking(status: .needsDecision, started: 1000, enabled: true))
        #expect(!ElapsedTime.isTicking(status: .working, started: nil, enabled: true))
    }
}
