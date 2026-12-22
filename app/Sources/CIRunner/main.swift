import AppKit

// A menu bar app: Info.plist's LSUIElement keeps it out of the Dock, so there is no main window, only
// the status item and the settings window.
MainActor.assumeIsolated {
    #if DEBUG
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--snapshot-settings"), i + 1 < args.count {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        SettingsWindow.snapshot(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
    #endif
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
