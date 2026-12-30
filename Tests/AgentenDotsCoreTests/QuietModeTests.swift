import Testing
@testable import AgentenDotsCore

@Suite("Augen-Knopf", .german)
struct QuietModeTests {
    let start = 1_798_000_000.0

    @Test("Zur Wahl stehen 10, 15, 30, 45, 60 Minuten und unendlich")
    func choices() {
        #expect(QuietMode.choices.map(QuietMode.title) ==
                ["10 Minuten", "15 Minuten", "30 Minuten", "45 Minuten", "60 Minuten", "Unendlich"])
    }

    @Test("Nach der gewählten Zeit endet die Ruhe", arguments: [10, 15, 30, 45, 60])
    func endsOnTime(minutes: Int) {
        let end = start + Double(minutes) * 60
        #expect(QuietMode.isActive(since: start, minutes: minutes, now: start))
        #expect(QuietMode.isActive(since: start, minutes: minutes, now: end - 1))
        #expect(!QuietMode.isActive(since: start, minutes: minutes, now: end))
        #expect(QuietMode.remaining(since: start, minutes: minutes, now: end - 1) == 1)
        #expect(QuietMode.remaining(since: start, minutes: minutes, now: end) == nil)
    }

    @Test("Unendlich endet nie von selbst")
    func endless() {
        #expect(QuietMode.isActive(since: start, minutes: 0, now: start + 365 * 24 * 3600))
        #expect(QuietMode.remaining(since: start, minutes: 0, now: start + 60) == nil)
    }

    @Test("Ausgeschaltet oder unbrauchbarer Beginn heißt keine Ruhe")
    func inactive() {
        for since in [nil, 0, -5, .nan, .infinity] as [Double?] {
            #expect(!QuietMode.isActive(since: since, minutes: 0, now: start))
            #expect(!QuietMode.isActive(since: since, minutes: 10, now: start))
        }
    }

    @Test("Zurückgestellte Uhr verlängert die Ruhe nicht")
    func clockSetBack() {
        #expect(!QuietMode.isActive(since: start, minutes: 10, now: start - 3600))
    }

    @Test("Unbekannte Dauer gilt als unendlich")
    func validation() {
        #expect(QuietMode.validMinutes(nil) == 0)
        #expect(QuietMode.validMinutes(7) == 0)
        #expect(QuietMode.validMinutes(-10) == 0)
        #expect(QuietMode.validMinutes(45) == 45)
    }

    @Test("Hauptbildschirm, Zweitbildschirm oder alle")
    func screens() {
        func covered(_ s: QuietMode.Screens) -> [Bool] { [s.covers(isMainScreen: true), s.covers(isMainScreen: false)] }
        #expect(QuietMode.Screens.allCases.map(\.title) == ["Nur Hauptbildschirm", "Nur Zweitbildschirm", "Alle Bildschirme"])
        #expect(covered(.main) == [true, false])
        #expect(covered(.second) == [false, true])
        #expect(covered(.all) == [true, true])
    }

    @Test("Die Wahl von früher bleibt erhalten, eine neue geht vor")
    func storedScreens() {
        #expect(QuietMode.Screens.stored(nil, oldAllScreens: nil) == .main)
        #expect(QuietMode.Screens.stored(nil, oldAllScreens: false) == .main)
        #expect(QuietMode.Screens.stored(nil, oldAllScreens: true) == .all)
        #expect(QuietMode.Screens.stored("second", oldAllScreens: true) == .second)
        #expect(QuietMode.Screens.stored("unbekannt", oldAllScreens: nil) == .main)
    }

    @Test("Erklärung nennt die Restzeit, aufgerundet auf Minuten")
    func help() {
        #expect(QuietMode.help(active: false, remaining: nil) == "Punkte ausblenden (Rechtsklick: Dauer)")
        #expect(QuietMode.help(active: true, remaining: nil) == "Punkte wieder zeigen")
        #expect(QuietMode.help(active: true, remaining: 61) == "Punkte wieder zeigen (noch 2 Min.)")
        #expect(QuietMode.help(active: true, remaining: 1) == "Punkte wieder zeigen (noch 1 Min.)")
    }
}
