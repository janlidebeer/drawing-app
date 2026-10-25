import AppKit

// Entry point. The delegate lives in a global because NSApplication only keeps a weak reference to it.
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
