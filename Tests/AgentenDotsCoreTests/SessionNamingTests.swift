import Foundation
import Testing
@testable import AgentenDotsCore

@Suite("Sitzung umbenennen", .german)
struct SessionNamingTests {
    let session = "0f6a2c1e-1111-4222-8333-444455556666"
    let now = Date(timeIntervalSince1970: 1_798_488_248.318)

    /// Ein eigener Ordner je Test, danach wieder weg.
    func withProjects(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("namen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("-Users-x-Projekt"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }
    func transcript(_ dir: URL, _ folder: String = "-Users-x-Projekt") -> URL { dir.appendingPathComponent("\(folder)/\(session).jsonl") }
    func object(_ data: Data) throws -> [String: String] { try #require(JSONSerialization.jsonObject(with: data) as? [String: String]) }

    @Test("Name wird bereinigt, leer oder unverändert zählt nicht")
    func newTitle() {
        #expect(SessionNaming.newTitle("  Angebot \n Müller ", current: "Angebot") == "Angebot Müller")
        #expect(SessionNaming.newTitle(" Angebot ", current: "Angebot") == nil)
        #expect(SessionNaming.newTitle(" \n\t ", current: "Angebot") == nil)
        #expect(SessionNaming.newTitle(String(repeating: "ä", count: 200), current: "")?.count == TitleParser.maxTitleLength)
        #expect(SessionNaming.newTitle(String(repeating: "a", count: 79) + " bc", current: "")?.count == 79)
    }

    @Test("Kennung kommt aus der Sitzungsdatei und muss eine UUID sein")
    func cliSession() {
        #expect(SessionNaming.cliSession(fromSessionFile: Data(#"{"cliSessionId":"\#(session)"}"#.utf8)) == session)
        for bad in ["../../etc/passwd", "", "0f6a2c1e", session + "/x"] {
            #expect(SessionNaming.cliSession(fromSessionFile: Data(#"{"cliSessionId":"\#(bad)"}"#.utf8)) == nil)
        }
        #expect(SessionNaming.cliSession(fromSessionFile: Data("kaputt".utf8)) == nil)
    }

    @Test("Beide Stellen nennen denselben Namen, Bestehendes bleibt")
    func write() throws {
        try withProjects { dir in
            let old = #"{"type":"user","text":"bleibt"}"# + "\n"
            try Data(old.utf8).write(to: transcript(dir))
            let title = #"Angebot "Müller" \ 1/2 🎉"#
            #expect(SessionNaming.write(title: title, session: session, projects: dir, now: now) == .written)
            let text = try String(contentsOf: transcript(dir), encoding: .utf8)
            #expect(text.hasPrefix(old) && text.hasSuffix("\n"))
            let lines = text.split(separator: "\n")
            #expect(lines.count == 2 && lines[1].hasPrefix(#"{"type":"custom-title","#))
            #expect(try object(Data(lines[1].utf8)) == ["type": "custom-title", "customTitle": title, "sessionId": session])
            let folder = dir.appendingPathComponent("-Users-x-Projekt/\(session)")
            #expect(try object(Data(contentsOf: folder.appendingPathComponent("custom-title.json")))
                == ["customTitle": title, "by": "user", "at": "2026-12-28T20:04:08.318Z"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["custom-title.json"])
            // Ein zweites Mal: ersetzt die Namensdatei und hängt wieder nur eine Zeile an.
            #expect(SessionNaming.write(title: "Neu", session: session, projects: dir, now: now) == .written)
            #expect(try object(Data(contentsOf: folder.appendingPathComponent("custom-title.json")))["customTitle"] == "Neu")
            #expect(try String(contentsOf: transcript(dir), encoding: .utf8).split(separator: "\n").count == 3)
        }
    }

    @Test("Endet das Protokoll mitten in einer Zeile, beginnt der Name trotzdem in einer neuen")
    func openLine() throws {
        try withProjects { dir in
            try Data(#"{"a":1}"#.utf8).write(to: transcript(dir))
            #expect(SessionNaming.write(title: "Neu", session: session, projects: dir, now: now) == .written)
            #expect(try String(contentsOf: transcript(dir), encoding: .utf8).split(separator: "\n").first == #"{"a":1}"#)
        }
    }

    @Test("Ohne eindeutiges Protokoll, mit Verweisen oder ungültigen Angaben wird nichts geschrieben")
    func refuses() throws {
        try withProjects { dir in
            let fm = FileManager.default
            #expect(SessionNaming.write(title: "Neu", session: session, projects: dir, now: now) == .notFound)
            #expect(SessionNaming.write(title: "Neu", session: "../x", projects: dir, now: now) == .invalid)
            #expect(SessionNaming.write(title: " Neu\n", session: session, projects: dir, now: now) == .invalid)
            let outside = dir.appendingPathComponent("fremd.txt")
            try Data("fremd".utf8).write(to: outside)
            try fm.createSymbolicLink(at: transcript(dir), withDestinationURL: outside)
            #expect(SessionNaming.write(title: "Neu", session: session, projects: dir, now: now) == .notFound)
            #expect(try String(contentsOf: outside, encoding: .utf8) == "fremd")
            try fm.removeItem(at: transcript(dir))
            try fm.createDirectory(at: dir.appendingPathComponent("zwei"), withIntermediateDirectories: true)
            for folder in ["-Users-x-Projekt", "zwei"] { try Data("{}\n".utf8).write(to: transcript(dir, folder)) }
            #expect(SessionNaming.write(title: "Neu", session: session, projects: dir, now: now) == .notFound)
            #expect(try String(contentsOf: transcript(dir), encoding: .utf8) == "{}\n")
        }
    }

    @Test("Neuer Name gilt sofort, bis die Claude-App ihn übernommen hat")
    func pending() {
        var names = PendingNames()
        names.set("Neu", for: "local_a", stored: "Alt", now: 100)
        #expect(names.title(for: "local_a") == "Neu" && names.title(for: "local_b") == nil && names.title(for: nil) == nil)
        let early = names.settle(now: 110) { _ in "Alt" }
        #expect(!early && names.title(for: "local_a") == "Neu")
        let taken = names.settle(now: 120) { _ in "Neu" }
        #expect(taken && names.title(for: "local_a") == nil)
    }

    @Test("Zweimal umbenannt: Der erste neue Name verdrängt den zweiten nicht")
    func twice() {
        var names = PendingNames()
        names.set("B", for: "local_a", stored: "A", now: 100)
        names.set("C", for: "local_a", stored: "A", now: 105)
        _ = names.settle(now: 110) { _ in "B" }
        #expect(names.title(for: "local_a") == "C")
        // In der Claude-App selbst umbenannt: Das gilt.
        _ = names.settle(now: 115) { _ in "Dort geändert" }
        #expect(names.title(for: "local_a") == nil)
    }

    @Test("Nicht übernommen: höchstens zwei weitere Versuche, nach zehn Minuten gilt wieder der alte Name")
    func retries() {
        var names = PendingNames()
        names.set("Neu", for: "local_a", stored: "Alt", now: 100)
        var counts: [Int] = []
        for now in [130.0, 160, 170, 220, 280, 340] { counts.append(names.retries(now: now).count) }
        #expect(counts == [0, 1, 0, 1, 0, 0])
        #expect(names.mayRewrite("Neu", for: "local_a", stored: "Alt") && names.mayRewrite("Neu", for: "local_a", stored: nil))
        // Übernommen, dort selbst umbenannt oder hier inzwischen anders benannt: Finger weg.
        #expect(!names.mayRewrite("Neu", for: "local_a", stored: "Neu") && !names.mayRewrite("Neu", for: "local_a", stored: "Dort geändert"))
        #expect(!names.mayRewrite("Älter", for: "local_a", stored: "Alt") && !names.mayRewrite("Neu", for: "local_b", stored: "Alt"))
        _ = names.settle(now: 100 + PendingNames.lifetime) { _ in "Alt" }
        #expect(names.title(for: "local_a") == nil)
    }
}
