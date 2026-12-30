import Foundation

/// Start beim Anmelden: wann der Eintrag in macOS erneuert werden muss.
///
/// macOS merkt sich den Ort der App. Wird sie umbenannt oder verschoben, zeigt der Eintrag ins Leere. macOS meldet
/// ihn trotzdem weiter als eingeschaltet, startet beim Anmelden aber nichts (so geschehen bei der Umbenennung von
/// "AgentenDots" in "AgentenDots").
///
/// Selbst erneuern kann die App den Eintrag nur, wenn sie verschoben, aber nicht neu gebaut wurde: macOS erkennt sie am
/// eingetragenen Ort oder an der Signatur vom ersten Eintragen, und ohne festes Zertifikat hat jede Fassung eine
/// andere. Treffen Umbenennung und neue Fassung zusammen, muss der alte Eintrag erst gelöscht werden (README).
public enum LoginStart {
    /// `enabled`: macOS führt den Eintrag als eingeschaltet. Hat der Nutzer ihn abgeschaltet, bleibt er aus.
    /// `pending`: Eine frühere Erneuerung ist nach dem Austragen gescheitert und wird nachgeholt.
    /// `registeredPath`: Ort der App beim letzten Eintragen, `nil` bei Einträgen aus älteren Fassungen.
    /// Nur eine App in einem Programme-Ordner trägt sich um, nie eine frisch gebaute Fassung aus dem Projektordner.
    public static func needsRenewal(enabled: Bool, pending: Bool, registeredPath: String?, currentPath: String) -> Bool {
        guard enabled || pending, currentPath.contains("/Applications/") else { return false }
        return pending || registeredPath != currentPath
    }
}
