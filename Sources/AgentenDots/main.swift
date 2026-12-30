import AppKit

// AgentenDots: zeigt je Claude-Sitzung einen Punkt. Kein Dock-Symbol, kein Netzwerk.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
