import Testing
@testable import AgentenDotsCore

@Suite("Fokus-Knopf", .german)
struct FocusModeTests {
    private func running(at now: Double = 100) -> FocusMode {
        var f = FocusMode()
        f.toggle(now: now)
        return f
    }

    @Test("Ein Klick macht schwarz, ein zweiter beendet den Fokus, auch wenn es gerade hell ist")
    func toggles() {
        var f = FocusMode()
        #expect(!f.isOn && !f.isDark)
        f.toggle(now: 100)
        #expect(f.isOn && f.isDark)
        f.lift(now: 101)
        #expect(f.isOn && !f.isDark)
        f.toggle(now: 102)
        #expect(!f.isOn && !f.isDark)
        f.lift(now: 103)
        #expect(!f.isOn && !f.isLifted, "Ohne Fokus gibt es nichts aufzuhellen")
    }

    @Test("Nach der Wahl einer Sitzung hell, nach der Pause wieder schwarz", arguments: FocusMode.choices)
    func darkAgain(pause: Int) {
        var f = running()
        f.lift(now: 200)
        f.update(now: 200 + Double(pause) - 0.5, mouse: nil, keys: nil, pause: pause)
        #expect(!f.isDark)
        f.update(now: 200 + Double(pause), mouse: nil, keys: nil, pause: pause)
        #expect(f.isDark)
    }

    @Test("Maus und Tippen auf dem Bildschirm verlängern, danach zählt die Pause ab der letzten Benutzung")
    func usage() {
        var f = running()
        f.lift(now: 200)
        f.update(now: 209, mouse: 1, keys: nil, pause: 10)
        f.update(now: 217, mouse: nil, keys: 0, pause: 10)
        f.update(now: 226, mouse: nil, keys: nil, pause: 10)
        #expect(!f.isDark)
        f.update(now: 227, mouse: 40, keys: nil, pause: 10)
        #expect(f.isDark)
    }

    @Test("Schwarz: Die Maus weckt nicht, Tippen in ein verdecktes Fenster schon, aber nur neues")
    func wakes() {
        var f = running(at: 100)
        f.update(now: 105, mouse: 0, keys: nil, pause: 10)
        #expect(f.isDark)
        f.update(now: 105, mouse: 0, keys: 8, pause: 10)
        #expect(f.isDark, "Das Tippen war vor dem Klick auf den Knopf")
        f.update(now: 106, mouse: nil, keys: 0.5, pause: 10)
        #expect(!f.isDark)
        f.update(now: 116, mouse: nil, keys: 10.5, pause: 10)
        #expect(f.isDark)
        f.update(now: 117, mouse: nil, keys: 11.5, pause: 10)
        #expect(f.isDark, "Dasselbe Tippen weckt nicht noch einmal")
    }

    @Test("Auswahl: Pausen, Bildschirme, Erklärung")
    func texts() {
        #expect(FocusMode.choices.map(FocusMode.title) == ["5 Sekunden", "10 Sekunden", "30 Sekunden", "1 Minute", "5 Minuten"])
        #expect(FocusMode.validPause(nil) == 10 && FocusMode.validPause(7) == 10 && FocusMode.validPause(60) == 60)
        #expect(FocusMode.Screen.allCases.map(\.title) == ["Hauptbildschirm", "Zweitbildschirm"])
        #expect(FocusMode.Screen.main.covers(isMainScreen: true) && !FocusMode.Screen.main.covers(isMainScreen: false))
        #expect(!FocusMode.Screen.second.covers(isMainScreen: true) && FocusMode.Screen.second.covers(isMainScreen: false))
        #expect(FocusMode.help(on: false, screen: .second) == "Zweitbildschirm schwarz machen (Rechtsklick: Auswahl)")
        #expect(FocusMode.help(on: true, screen: .main) == "Hauptbildschirm nicht mehr schwarz halten")
    }
}
