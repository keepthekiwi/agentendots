import Testing
@testable import AgentenDotsCore

@Suite("Start beim Anmelden", .german)
struct LoginStartTests {
    let now = "/Users/test/Applications/AgentenDots.app"
    let old = "/Users/test/Applications/Vorher.app"

    @Test("Nach einer Umbenennung wird der Eintrag erneuert, auch wenn der alte Ort unbekannt ist")
    func renewsAfterRename() {
        #expect(LoginStart.needsRenewal(enabled: true, pending: false, registeredPath: old, currentPath: now))
        #expect(LoginStart.needsRenewal(enabled: true, pending: false, registeredPath: nil, currentPath: now))
    }

    @Test("Stimmt der Ort, bleibt der Eintrag unberührt")
    func keepsCurrent() {
        #expect(!LoginStart.needsRenewal(enabled: true, pending: false, registeredPath: now, currentPath: now))
    }

    @Test("Abgeschaltet bleibt abgeschaltet")
    func staysOff() {
        #expect(!LoginStart.needsRenewal(enabled: false, pending: false, registeredPath: old, currentPath: now))
        #expect(!LoginStart.needsRenewal(enabled: false, pending: false, registeredPath: nil, currentPath: now))
    }

    @Test("Eine gescheiterte Erneuerung wird nachgeholt")
    func retriesPending() {
        #expect(LoginStart.needsRenewal(enabled: false, pending: true, registeredPath: now, currentPath: now))
    }

    @Test("Eine Fassung aus dem Projektordner trägt sich nie um")
    func ignoresBuildFolder() {
        #expect(!LoginStart.needsRenewal(enabled: true, pending: true, registeredPath: old,
                                         currentPath: "/Users/test/AgentenDots/build/AgentenDots.app"))
    }
}
