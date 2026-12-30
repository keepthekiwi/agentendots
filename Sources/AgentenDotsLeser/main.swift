import AppKit

// AgentenDots Leser: liest etwa einmal pro Minute die Seitenleiste der Claude-App und meldet den Zustand
// der Chat- und Cowork-Sitzungen an AgentenDots. Kein Fenster, kein Dock-Symbol, kein Netzwerk.
let app = NSApplication.shared
let delegate = ReaderDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
