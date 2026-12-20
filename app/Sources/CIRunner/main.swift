import AppKit

// A menu bar app: Info.plist's LSUIElement keeps it out of the Dock, so there is no main window, only
// the status item and the settings window.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
