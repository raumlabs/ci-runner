import AppKit
import RunnerCore
import SwiftUI

/// The settings window: AppKit's toolbar tabs, each tab a SwiftUI form. Opened from the menu.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    private static let titles: [() -> String] = [{ L.general }, { L.ciRunner }, { L.items }]

    func show(_ controller: Controller) {
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            add(tabs, "gearshape", GeneralTab().environmentObject(controller))
            add(tabs, "shippingbox", RunnerTab().environmentObject(controller))
            add(tabs, "list.bullet", ItemsTab().environmentObject(controller))
            self.tabs = tabs
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            relabel()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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
