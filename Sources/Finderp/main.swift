import AppKit

let app = NSApplication.shared
let delegate = AppDelegate(connector: .system, browser: .bonjour, diskAccess: .system, updates: .system())
app.delegate = delegate
ShadeMessage.send = ShadeMessage.post
app.setActivationPolicy(.regular)
app.run()
