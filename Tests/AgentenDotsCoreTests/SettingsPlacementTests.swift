import CoreGraphics
import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Platz der Einstellungen", .german)
struct SettingsPlacementTests {
    /// Bildschirm 1710 × 1107, nutzbar bis unter die Menüleiste (wie das MacBook des Nutzers), mit 8 Punkten Rand.
    let area = CGRect(x: 8, y: 8, width: 1694, height: 1057)
    let size = CGSize(width: 620, height: 624)

    @Test("Unter der Insel, mittig, mit Abstand und ohne Überdeckung")
    func belowIsland() {
        let island = CGRect(x: 600, y: 1107 - 265, width: 510, height: 265)
        let frame = SettingsPlacement.frame(tool: island, size: size, area: area)
        #expect(frame.maxY == island.minY - SettingsPlacement.gap)
        #expect(frame.midX == island.midX)
        #expect(!frame.intersects(island))
        #expect(area.contains(frame))
        #expect(frame.size == size)
    }

    @Test("Anzeige am linken oder rechten Rand: Fenster bleibt ganz auf dem Bildschirm")
    func clampedSideways() {
        let left = CGRect(x: 17, y: 700, width: 200, height: 120)
        let a = SettingsPlacement.frame(tool: left, size: size, area: area)
        #expect(a.minX == area.minX && a.maxY == left.minY - SettingsPlacement.gap)
        let right = CGRect(x: 1500, y: 700, width: 200, height: 120)
        let b = SettingsPlacement.frame(tool: right, size: size, area: area)
        #expect(b.maxX == area.maxX && b.maxY == right.minY - SettingsPlacement.gap)
    }

    @Test("Kein Platz darunter: Fenster weicht nach oben aus")
    func aboveWhenNoRoomBelow() {
        let widget = CGRect(x: 700, y: 40, width: 220, height: 160)
        let frame = SettingsPlacement.frame(tool: widget, size: size, area: area)
        #expect(frame.minY == widget.maxY + SettingsPlacement.gap)
        #expect(!frame.intersects(widget))
        #expect(area.contains(frame))
    }

    @Test("Weder darunter noch darüber Platz: rechts daneben, sonst links daneben")
    func besideWhenTall() {
        let tallLeft = CGRect(x: 100, y: 300, width: 300, height: 700)
        let a = SettingsPlacement.frame(tool: tallLeft, size: size, area: area)
        #expect(a.minX == tallLeft.maxX + SettingsPlacement.gap)
        #expect(!a.intersects(tallLeft) && area.contains(a))
        let tallRight = CGRect(x: 1300, y: 300, width: 300, height: 700)
        let b = SettingsPlacement.frame(tool: tallRight, size: size, area: area)
        #expect(b.maxX == tallRight.minX - SettingsPlacement.gap)
        #expect(!b.intersects(tallRight) && area.contains(b))
    }

    @Test("Nirgends Platz: am unteren Rand, ganz auf dem Bildschirm")
    func lastResort() {
        // Sehr lange Liste der Insel auf einem kleinen Bildschirm.
        let small = CGRect(x: 8, y: 8, width: 1264, height: 760)
        let island = CGRect(x: 380, y: 800 - 500, width: 520, height: 500)
        let frame = SettingsPlacement.frame(tool: island, size: size, area: small)
        #expect(frame.minY == small.minY)
        #expect(small.contains(frame))
    }

    @Test("Fenster größer als der Bildschirm: linker und oberer Rand bleiben sichtbar")
    func largerThanScreen() {
        let tiny = CGRect(x: 0, y: 0, width: 500, height: 400)
        let frame = SettingsPlacement.frame(tool: CGRect(x: 200, y: 380, width: 100, height: 20), size: size, area: tiny)
        #expect(frame.minX == tiny.minX)
        #expect(frame.maxY == tiny.maxY)
    }

    @Test("Zweiter Bildschirm links mit negativen Koordinaten")
    func secondScreen() {
        let screen = CGRect(x: -1912, y: 35, width: 1904, height: 1064)
        let island = CGRect(x: -1215, y: 1107 - 250, width: 510, height: 250)
        let frame = SettingsPlacement.frame(tool: island, size: size, area: screen)
        #expect(frame.maxY == island.minY - SettingsPlacement.gap)
        #expect(screen.contains(frame) && !frame.intersects(island))
    }
}

@Suite("Platz der Subagenten-Liste", .german)
struct SubagentListPlacementTests {
    /// MacBook des Nutzers: 1710 Punkte breit, aufgeklappte Insel 567 Punkte breit in der Mitte.
    let screen = CGRect(x: 0, y: 0, width: 1710, height: 1107)
    let island = CGRect(x: 571.5, y: 800, width: 567, height: 307)

    @Test("Passt die Liste rechts ganz hin, steht sie rechts in voller Breite")
    func fitsRight() {
        let p = SubagentListPlacement.beside(full: 400, minimum: 300, island: island, area: screen)
        #expect(p.x == island.maxX + 8)
        #expect(p.width == 400)
    }

    @Test("Zu breit für rechts (gemessener Fall vom 21.12.): Liste wird schmaler und bleibt rechts")
    func shrinksToStayRight() {
        let p = SubagentListPlacement.beside(full: 587, minimum: 467, island: island, area: screen)
        #expect(p.x == island.maxX + 8)
        #expect(p.width < 587 && p.width >= 467)
        #expect(p.x + p.width <= screen.maxX - 8)
    }

    @Test("Selbst die schmalste Fassung passt rechts nicht: Liste weicht nach links aus")
    func fallsBackLeft() {
        let wide = CGRect(x: 205, y: 800, width: 1300, height: 307)
        let p = SubagentListPlacement.beside(full: 500, minimum: 300, island: wide, area: screen)
        #expect(p.x + p.width == wide.minX - 8)
        #expect(p.width >= 300)
    }

    @Test("Zweiter Bildschirm links mit negativen Koordinaten")
    func secondScreen() {
        let left = CGRect(x: -1920, y: 27, width: 1920, height: 1080)
        let isl = CGRect(x: -1243.5, y: 800, width: 567, height: 307)
        let p = SubagentListPlacement.beside(full: 587, minimum: 467, island: isl, area: left)
        #expect(p.x == isl.maxX + 8 && p.width == 587)
    }
}

@Suite("Weg der Maus zur Liste neben der Insel", .german)
struct ListAimTests {
    /// Liste rechts neben der Insel: linke Kante bei x = 1146, oben bündig mit der Zeile (y wächst nach oben).
    let list = CGRect(x: 1146, y: 880, width: 350, height: 160)
    /// Maus am rechten Ende der Zeile, auf halber Höhe der Zeile.
    let start = CGPoint(x: 1120, y: 1023)

    @Test("Waagerecht nach rechts über den Rand der Insel: unterwegs zur Liste")
    func straightRight() {
        #expect(ListAim.isHeading(from: start, to: CGPoint(x: 1132, y: 1023), list: list))
    }

    @Test("Schräg nach unten rechts auf eine untere Zeile der Liste: unterwegs zur Liste")
    func diagonalDown() {
        #expect(ListAim.isHeading(from: start, to: CGPoint(x: 1128, y: 1012), list: list))
    }

    @Test("Senkrecht nach unten oder oben: nicht unterwegs zur Liste")
    func vertical() {
        #expect(!ListAim.isHeading(from: start, to: CGPoint(x: 1120, y: 1000), list: list))
        #expect(!ListAim.isHeading(from: start, to: CGPoint(x: 1120, y: 1040), list: list))
    }

    @Test("Nach links, von der Liste weg: nicht unterwegs zur Liste")
    func away() {
        #expect(!ListAim.isHeading(from: start, to: CGPoint(x: 1100, y: 1023), list: list))
    }

    @Test("Zu steil nach unten, an der Liste vorbei: nicht unterwegs zur Liste")
    func tooSteep() {
        #expect(!ListAim.isHeading(from: start, to: CGPoint(x: 1122, y: 990), list: list))
    }

    @Test("Schon über die Kante hinaus: Es zählt, ob die Maus auf Höhe der Liste ist")
    func pastTheEdge() {
        #expect(ListAim.isHeading(from: start, to: CGPoint(x: 1160, y: 950), list: list))
        #expect(!ListAim.isHeading(from: start, to: CGPoint(x: 1160, y: 700), list: list))
    }

    @Test("Liste links neben der Insel: Der Weg nach links zählt, der nach rechts nicht")
    func listOnTheLeft() {
        let left = CGRect(x: 200, y: 880, width: 350, height: 160)
        let from = CGPoint(x: 600, y: 1023)
        #expect(ListAim.isHeading(from: from, to: CGPoint(x: 590, y: 1020), list: left))
        #expect(!ListAim.isHeading(from: from, to: CGPoint(x: 610, y: 1020), list: left))
    }
}
