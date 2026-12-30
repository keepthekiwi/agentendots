// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "AgentenDots",
    platforms: [.macOS(.v14)],
    targets: [
        // Reine Logik ohne Oberfläche: Ereignisse lesen, Zustand je Sitzung, Link bauen.
        // Grundstock, den auch der Leser braucht. Selten ändern: Jede Änderung hier ändert den Leser, und der
        // Nutzer muss ihn dann unter Bedienungshilfen neu freigeben.
        .target(name: "AgentenDotsBasis", swiftSettings: strict),
        .target(name: "AgentenDotsCore", dependencies: ["AgentenDotsBasis"], swiftSettings: strict),
        // Die App selbst (AppKit, kein SwiftUI, kein WebKit, kein Netzwerk).
        .executableTarget(name: "AgentenDots", dependencies: ["AgentenDotsCore"], swiftSettings: strict),
        // Getrennter Leser für Chat- und Cowork-Sitzungen: liest die Seitenleiste der Claude-App über die
        // Bedienungshilfen. Das geht nicht aus der Sandbox heraus, deshalb ist er ein eigenes kleines Programm.
        .executableTarget(name: "AgentenDotsLeser", dependencies: ["AgentenDotsBasis"], swiftSettings: strict),
        // Helfer zum Umbenennen im App-Paket (XPC-Dienst): Nur er darf schreiben, und nur bei den Sitzungen von Claude Code.
        .executableTarget(name: "AgentenDotsNamen", dependencies: ["AgentenDotsCore"], swiftSettings: strict),
        .testTarget(name: "AgentenDotsCoreTests", dependencies: ["AgentenDotsCore"], swiftSettings: strict),
    ]
)
