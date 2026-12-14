#if os(macOS)
import AppKit
let app = NSApplication.shared
let delegate = FreefallDelegate()
app.delegate = delegate
app.run()
#else
print("Freefall requires macOS 14 or later.")
#endif
