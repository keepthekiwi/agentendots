import Testing
@testable import AgentenDotsCore

/// Die Tests prüfen die deutschen Texte. Dieser Zusatz an einer Testgruppe schaltet sie für deren Dauer ein.
struct GermanTexts: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await Language.$scoped.withValue(.german) { try await function() }
    }
}

extension Trait where Self == GermanTexts {
    static var german: Self { Self() }
}

@Suite("Sprache")
struct LanguageTests {
    @Test("Ohne eigene Wahl ist die Oberfläche englisch, Zahlen eingeschlossen")
    func english() {
        #expect(StatusSummary.label(for: .needsDecision) == "needs you")
        #expect(SystemReadout.gigabytes(6.4 * 1_073_741_824) == "6.4 GB")
        #expect(SystemReadout.diskFree(7_400_000_000) == "7.4 GB free")
        #expect(QuietMode.help(active: true, remaining: 61) == "Show the dots again (2 min left)")
    }

    @Test("Auf Deutsch stehen die deutschen Texte da", .german)
    func german() {
        #expect(StatusSummary.label(for: .needsDecision) == "wartet auf dich")
        #expect(SystemReadout.gigabytes(6.4 * 1_073_741_824) == "6,4 GB")
    }
}
