import AppKit
import RunnerCore
import SwiftUI

/// The settings window: AppKit's toolbar tabs, each tab a SwiftUI form. Opened from the menu.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    private static let titles: [() -> String] = [{ L.general }, { L.ciRunner }, { L.macOS }, { L.linux }, { L.items }]

    func show(_ controller: Controller) {
        build(controller)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build(_ controller: Controller) {
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            add(tabs, "gearshape", GeneralTab().environmentObject(controller))
            add(tabs, "shippingbox", RunnerTab().environmentObject(controller))
            add(tabs, "apple.logo", MacOSTab().environmentObject(controller))
            add(tabs, "terminal", LinuxTab().environmentObject(controller))
            add(tabs, "list.bullet", ItemsTab().environmentObject(controller))
            self.tabs = tabs
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            relabel()
        }
    }

    /// Names the tabs, and the window after the open tab, in the chosen language. Called on every tick, so
    /// a language changed anywhere shows within a moment.
    func relabel() {
        guard let tabs else { return }
        for (item, title) in zip(tabs.tabViewItems, Self.titles) {
            let text = title()
            guard item.label != text else { continue }
            item.label = text
            item.viewController?.title = text      // the window takes the open tab's title from here
        }
        let selected = tabs.selectedTabViewItemIndex
        if selected >= 0, selected < Self.titles.count, window?.title != Self.titles[selected]() {
            window?.title = Self.titles[selected]()
        }
    }

    private func add(_ tabs: NSTabViewController, _ symbol: String, _ view: some View) {
        let host = NSHostingController(rootView: view.frame(width: 500))
        host.sizingOptions = .preferredContentSize
        let item = NSTabViewItem(viewController: host)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        tabs.addTabViewItem(item)
    }
}

#if DEBUG
extension SettingsWindow {
    /// Debug builds only: draws every tab of the settings window, as it is with this Mac's settings, into
    /// <dir>/settings-<n>.png, off screen and without starting the runner. `ci-runner --snapshot-settings <dir>`.
    static func snapshot(to dir: URL) {
        let controller = Controller()
        controller.prepareForSnapshot()
        let settings = SettingsWindow()
        settings.build(controller)
        guard let window = settings.window, let tabs = settings.tabs else { return }
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFront(nil)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in tabs.tabViewItems.indices {
            tabs.selectedTabViewItemIndex = i
            settings.relabel()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            guard let frame = window.contentView?.superview else { continue }
            guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("settings-\(i + 1).png"))
        }
        window.orderOut(nil)
        for (i, entries) in controller.menuSnapshots().enumerated() {
            let image = StatusMenu.snapshot(entries)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { continue }
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menu-\(i + 1).png"))
        }
    }
}
#endif
