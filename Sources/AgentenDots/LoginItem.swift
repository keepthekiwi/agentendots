import AppKit
import AgentenDotsCore
import ServiceManagement

/// Schalter "Beim Anmelden starten": trägt die App in macOS als Anmeldeobjekt ein oder aus.
@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        let prefs = Prefs.shared
        prefs.loginPending = false
        do {
            if on {
                // Erst austragen: Ein alter Eintrag kann noch auf einen früheren Ort der App zeigen.
                if isOn { try SMAppService.mainApp.unregister() }
                try SMAppService.mainApp.register()
                prefs.loginPath = Bundle.main.bundlePath
            } else {
                try SMAppService.mainApp.unregister()
                prefs.loginPath = nil
            }
        } catch {
            // Gesperrt oder ein verwaister alter Eintrag im Weg: Beides löst nur der Nutzer in den
            // Systemeinstellungen, also gleich dorthin.
            if on {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                NSSound.beep()
            }
        }
    }

    /// Beim Start der App: zeigt der Eintrag noch auf einen alten Ort, wird er erneuert.
    static func renewIfMoved() {
        let prefs = Prefs.shared
        let path = Bundle.main.bundlePath
        // Stimmt der gemerkte Ort, muss macOS gar nicht erst gefragt werden.
        guard prefs.loginPending || prefs.loginPath != path,
              LoginStart.needsRenewal(enabled: isOn, pending: prefs.loginPending,
                                      registeredPath: prefs.loginPath, currentPath: path) else { return }
        // Bleibt gesetzt, falls das Eintragen scheitert: Dann versucht es der nächste Start noch einmal.
        prefs.loginPending = true
        do {
            if isOn { try SMAppService.mainApp.unregister() }
            try SMAppService.mainApp.register()
            prefs.loginPath = path
            prefs.loginPending = false
        } catch {
            NSLog("Anmeldeobjekt nicht erneuert: %@", error.localizedDescription)
        }
    }
}
